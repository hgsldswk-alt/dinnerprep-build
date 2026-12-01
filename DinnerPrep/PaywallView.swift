import SwiftUI

struct PremiumRequest {
    let action: () -> Void
}

extension AppModel {
    func requestPremium(_ feature: PremiumFeature, prompt: Binding<PremiumRequest?>,
                        locked: () -> Void, action: @escaping () -> Void) {
        if hasPro { action() }
        else if data.sampledFeatures.contains(feature) { locked() }
        else { prompt.wrappedValue = PremiumRequest(action: action) }
    }
}

extension View {
    func premiumPrompt(_ request: Binding<PremiumRequest?>) -> some View {
        alert(L.t("store.sampleTitle"), isPresented: Binding(
            get: { request.wrappedValue != nil },
            set: { if !$0 { request.wrappedValue = nil } }
        ), presenting: request.wrappedValue) { request in
            Button(L.t("store.sampleAction"), action: request.action)
                .accessibilityIdentifier("premium.sample.confirm")
            Button(L.t("action.cancel"), role: .cancel) {}
        } message: { _ in
            Text(L.t("store.sampleDetail"))
        }
    }
}

struct PremiumHero: View {
    let detail: String
    var compact = false
    var purchased = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "fork.knife")
                    .rotationEffect(.degrees(-16))
                Image(systemName: "timer")
                    .font(.system(size: compact ? 30 : 48, weight: .semibold, design: .rounded))
                if !compact {
                    Image(systemName: "flame.fill")
                        .rotationEffect(.degrees(16))
                }
            }
            .font(.system(size: compact ? 16 : 24, weight: .semibold))
            .foregroundStyle(Palette.accentText)
            .accessibilityHidden(true)

            Text(L.t(purchased ? "store.unlocked" : "store.title"))
                .font(compact ? .title3.bold() : .largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("paywall.status")
            Text(verbatim: detail)
                .font(.subheadline)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(compact ? 16 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Palette.tint, Palette.accent.opacity(0.58)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Palette.accent.opacity(0.5))
            .allowsHitTesting(false))
        .shadow(color: Palette.ink.opacity(0.07), radius: 12, x: 0, y: 4)
    }
}

struct PaywallView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: StoreAccess
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var tileSize = 38.0
    @Environment(\.dynamicTypeSize) private var typeSize
    let firstLaunch: Bool
    let onClose: (() -> Void)?

    init(firstLaunch: Bool = false, onClose: (() -> Void)? = nil) {
        self.firstLaunch = firstLaunch
        self.onClose = onClose
    }

    private var purchased: Bool { store.entitlement.purchasedPro }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                Button {
                    if let onClose { onClose() } else { dismiss() }
                } label: {
                    Label(L.t(firstLaunch && !purchased ? "store.continueFree" : "action.close"),
                          systemImage: "xmark.circle.fill")
                }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("paywall.close")
            }
            .padding(.horizontal, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PremiumHero(detail: L.t("store.headline"), purchased: purchased)
                    if !purchased, model.hasPro && !store.free {
                        let days = store.entitlement.remainingDays(at: model.now)
                        if days > 0 {
                            Note(text: L.f(days == 1 ? "store.dayLeft" : "store.daysLeft", days))
                                .accessibilityIdentifier("paywall.legacyAccess")
                        }
                    }
                    features
                    comparison
                    if typeSize.isAccessibilitySize { purchaseControls }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            if !typeSize.isAccessibilitySize {
                Divider()
                purchaseControls.padding(.horizontal, 20).padding(.top, 10)
            }
        }
        .pageSurface()
        .task { await store.loadProducts() }
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 14) {
            feature(L.t("store.morePrep"), L.t("store.morePrepBenefit"), "list.bullet.rectangle.fill", Palette.accentText)
            feature(L.t("store.reuse"), L.t("store.reuseBenefit"), "books.vertical.fill", .teal)
            feature(L.t("store.history"), L.t("store.historyBenefit"), "chart.bar.xaxis", .indigo)
            feature(L.t("store.export"), L.t("store.exportBenefit"), "square.and.arrow.up.fill", .teal)
            feature(L.t("store.reminders"), L.t("store.remindersBenefit"), "bell.badge.fill", Palette.accentText)
            feature(L.t("store.theme"), L.t("store.themeBenefit"), "paintpalette.fill", .indigo)
        }
        .padding(14)
        .panel()
    }

    private func feature(_ title: String, _ detail: String, _ icon: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .frame(width: tileSize, height: tileSize)
                .foregroundStyle(color)
                .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.subheadline.bold())
                Note(text: detail)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var comparison: some View {
        VStack(spacing: 0) {
            comparisonRow(L.t("store.stillFree"), L.t("store.premium"), header: true)
                .background(Palette.tint)
            Divider()
            comparisonRow(L.t("store.freePrep"), L.t("store.premiumPrep"))
            Divider()
            comparisonRow(L.t("store.freePlans"), L.t("store.premiumPlans"))
            Divider()
            comparisonRow(L.t("store.recentHistory"), L.t("store.history"))
            Divider()
            comparisonRow(L.t("store.freeReminder"), L.t("store.reminders"))
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .panel()
        .accessibilityElement(children: .contain)
    }

    private func comparisonRow(_ free: String, _ premium: String, header: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: free).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: premium).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Palette.accentText)
        }
        .font(header ? .subheadline.bold() : .footnote)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private var purchaseControls: some View {
        VStack(spacing: 2) {
            if !purchased {
                Button {
                    Task {
                        if store.price() != nil { await store.buyPro() }
                        else { await store.loadProducts() }
                    }
                } label: {
                    Label(store.price().map { L.f("store.buyPrice", $0) } ?? L.t("store.loadPrice"),
                          systemImage: "lock.open.fill")
                        .frame(minHeight: 52)
                }
                .buttonStyle(DinnerButtonStyle(primary: true))
                .disabled(store.busy)
                .accessibilityIdentifier("paywall.buy")
                Text(L.t("store.oneTime")).font(.footnote.weight(.semibold))
            }
            Note(text: L.t("store.noSubscription"))
            Button(L.t("store.restore")) { Task { await store.restore() } }
                .buttonStyle(LinkButtonStyle())
                .disabled(store.busy)
                .accessibilityIdentifier("paywall.restore")
            if let message = store.message {
                Note(text: message).accessibilityIdentifier("paywall.message")
            }
        }
        .frame(maxWidth: .infinity)
    }
}
