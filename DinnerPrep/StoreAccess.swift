import Foundation
import StoreKit
import SwiftUI

@MainActor
final class StoreAccess: ObservableObject {
    @Published private(set) var entitlement = Entitlement()
    @Published private(set) var products: [String: Product] = [:]
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var ready = false

    private let vault = EntitlementVault()
    private let test: Bool
    private let legacy: Bool
    private let purchased: Bool
    private(set) var free: Bool
    private var updates: Task<Void, Never>?
    private var persistence: Task<Void, Never>?
    private var vaultAvailable = false
    private var loadedVault = false
    private var lastProUpdate: Date?
    private var legacyDataOnStartup = false
    private(set) var hasPriorInstallation = false
    private(set) var canIdentifyInstallation = false

    init(arguments: [String]) {
        let testing = arguments.contains("-ui-testing")
        test = testing
        legacy = testing && arguments.contains("-legacy")
        purchased = testing && arguments.contains("-purchased")
        free = Launch.isFree(arguments: arguments)
    }

    func hasPro(at now: Date) -> Bool { ready && entitlement.hasPro(at: now, free: free) }

    func start(at now: Date, hasLegacyData: Bool) async {
        guard !ready else { return }
        legacyDataOnStartup = hasLegacyData
        if test {
            entitlement = Entitlement(firstOpen: now, proStartedAt: legacy && !free ? now : nil,
                                      purchasedPro: purchased, trialDays: legacy ? Entitlement.legacyTrialDays : 0)
            hasPriorInstallation = legacy
            canIdentifyInstallation = true
            ready = true
            return
        }
        await loadVault(at: now, hasLegacyData: hasLegacyData)
        guard !free else { ready = true; return }
        updates = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = update, self.accept(transaction) {
                    await transaction.finish()
                }
            }
        }
        await refresh()
        ready = true
    }

    func observe(_ now: Date) {
        guard ready, vaultAvailable, !test else { return }
        var updated = entitlement
        updated.observe(now, free: free)
        if updated != entitlement { store(updated) }
    }

    func resume(at now: Date) async {
        guard ready, !test else { return }
        if loadedVault {
            let needsRetry = !vaultAvailable
            vaultAvailable = true
            observe(now)
            if needsRetry { store(entitlement) }
        } else { await loadVault(at: now, hasLegacyData: legacyDataOnStartup) }
        if !free { await refresh() }
    }

    private func loadVault(at now: Date, hasLegacyData: Bool = false) async {
        do {
            let saved = try await vault.load()
            hasPriorInstallation = saved != nil || hasLegacyData
            canIdentifyInstallation = true
            var loaded = saved ?? Entitlement(firstOpen: now,
                trialDays: hasLegacyData ? Entitlement.legacyTrialDays : 0)
            loaded.purchasedPro = loaded.purchasedPro || entitlement.purchasedPro
            if let receipt = entitlement.trialClaimedAt { loaded.applyTrialReceipt(originalDate: receipt) }
            loaded.observe(now, free: free)
            vaultAvailable = true
            loadedVault = true
            store(loaded)
        } catch {
            if !ready, hasLegacyData {
                entitlement = Entitlement(firstOpen: now, trialDays: Entitlement.legacyTrialDays)
            }
        }
    }

    private func store(_ value: Entitlement) {
        entitlement = value
        guard vaultAvailable else { return }
        let previous = persistence
        persistence = Task {
            await previous?.value
            do { try await vault.save(value) }
            catch { self.vaultAvailable = false }
        }
    }

    private func refresh(clearMissing: Bool = false) async {
        let updateAtStart = lastProUpdate
        var foundPro = false
        for await verification in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = verification else { continue }
            if transaction.productID == Launch.proID && transaction.revocationDate == nil { foundPro = true }
            _ = accept(transaction)
        }
        if !foundPro, entitlement.purchasedPro, let result = await StoreKit.Transaction.latest(for: Launch.proID),
           case .verified(let latest) = result, latest.revocationDate != nil {
            _ = accept(latest)
        } else if clearMissing && !foundPro && updateAtStart == lastProUpdate {
            var updated = entitlement
            updated.purchasedPro = false
            if updated != entitlement { store(updated) }
        }
    }

    private func accept(_ transaction: StoreKit.Transaction) -> Bool {
        var updated = entitlement
        switch transaction.productID {
        case Launch.proID:
            let effectiveDate = transaction.revocationDate ?? transaction.purchaseDate
            guard lastProUpdate.map({ $0 <= effectiveDate }) ?? true else { return true }
            lastProUpdate = effectiveDate
            updated.purchasedPro = transaction.revocationDate == nil
        case Launch.trialID:
            hasPriorInstallation = true
            if transaction.revocationDate == nil { updated.applyTrialReceipt(originalDate: transaction.originalPurchaseDate) }
        default:
            return false
        }
        if updated != entitlement { store(updated) }
        return true
    }

    func loadProducts() async {
        guard !free, !test else { return }
        do {
            let available = try await Product.products(for: [Launch.proID])
            let eligible = available.filter { $0.type == .nonConsumable }
            products = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, $0) })
            if eligible.isEmpty { message = L.t("store.unavailable") }
            else if message == L.t("store.unavailable") { message = nil }
        } catch {
            message = L.t("store.unavailable")
        }
    }

    func price() -> String? {
        test ? L.t("store.testPrice") : products[Launch.proID]?.displayPrice
    }

    func buyPro() async {
        guard !busy, !free, !test else { return }
        let id = Launch.proID
        busy = true
        message = nil
        defer { busy = false }
        if products[id] == nil { await loadProducts() }
        guard let product = products[id] else {
            message = L.t("store.unavailable")
            return
        }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                guard accept(transaction) else { return }
                await transaction.finish()
                message = L.t("store.unlocked")
            case .success(.unverified):
                message = L.t("store.verifyFailed")
            case .pending:
                message = L.t("store.pending")
            case .userCancelled:
                break
            @unknown default:
                message = L.t("store.unavailable")
            }
        } catch {
            message = L.t("store.unavailable")
        }
    }

    func restore() async {
        guard !busy, !free, !test else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh(clearMissing: true)
            message = L.t(entitlement.purchasedPro || entitlement.trialClaimedAt != nil
                ? "store.restored" : "store.nothingToRestore")
        } catch {
            message = L.t("store.restoreFailed")
        }
    }
}
