import XCTest

final class EntitlementTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private struct LegacyEntitlement: Encodable {
        let firstOpen: Date
        var proStartedAt: Date?
        var trialClaimedAt: Date?
        var lastSeen: Date?
        var purchasedPro = false
    }

    private func decodeLegacy(_ saved: LegacyEntitlement) throws -> Entitlement {
        try JSONDecoder().decode(Entitlement.self, from: JSONEncoder().encode(saved))
    }

    func testLegacyArchiveWithoutTrialDaysKeepsOriginalWindow() throws {
        let paidStart = start.addingTimeInterval(200 * 86_400)
        let access = try decodeLegacy(LegacyEntitlement(firstOpen: start, proStartedAt: paidStart))
        XCTAssertEqual(access.trialDays, 30)
        XCTAssertEqual(access.trialStart, paidStart)
        XCTAssertEqual(access.remainingDays(at: paidStart), 30)
        XCTAssertTrue(access.hasPro(at: paidStart.addingTimeInterval(30 * 86_400 - 1), free: false))
        XCTAssertFalse(access.hasPro(at: paidStart.addingTimeInterval(30 * 86_400), free: false))
    }

    func testLegacyFreeBuildUpgradeStillUsesItsFirstPaidOpen() throws {
        let upgrade = start.addingTimeInterval(200 * 86_400)
        var access = try decodeLegacy(LegacyEntitlement(firstOpen: start))
        access.observe(start, free: true)
        XCTAssertNil(access.proStartedAt)
        XCTAssertTrue(access.hasPro(at: upgrade, free: true))
        access.observe(upgrade, free: false)
        XCTAssertEqual(access.trialStart, upgrade)
        XCTAssertEqual(access.remainingDays(at: upgrade), 30)
    }

    func testNewInstallationStartsFreeAndPersistsZeroDays() throws {
        var access = Entitlement(firstOpen: start)
        access.observe(start, free: false)
        let reloaded = try JSONDecoder().decode(Entitlement.self, from: JSONEncoder().encode(access))
        XCTAssertEqual(reloaded.trialDays, 0)
        XCTAssertEqual(reloaded.trialEnd, start)
        XCTAssertEqual(reloaded.remainingDays(at: start.addingTimeInterval(-1)), 0)
        XCTAssertFalse(reloaded.hasPro(at: start, free: false))
        XCTAssertFalse(reloaded.hasPro(at: start.addingTimeInterval(1), free: false))
        access.purchasedPro = true
        XCTAssertTrue(access.hasPro(at: start, free: false))
    }

    func testLegacyReceiptRestoreUsesOriginalDateAndNeverRestartsAccess() throws {
        var existing = try decodeLegacy(LegacyEntitlement(firstOpen: start, proStartedAt: start))
        existing.applyTrialReceipt(originalDate: start.addingTimeInterval(4 * 86_400))
        XCTAssertEqual(existing.trialStart, start)

        var reinstalled = Entitlement(firstOpen: start)
        let originalDate = start.addingTimeInterval(-20 * 86_400)
        reinstalled.applyTrialReceipt(originalDate: originalDate)
        reinstalled.observe(start, free: false)
        reinstalled.applyTrialReceipt(originalDate: start)
        XCTAssertEqual(reinstalled.trialStart, originalDate)
        XCTAssertEqual(reinstalled.remainingDays(at: start), 10)
        XCTAssertTrue(reinstalled.hasPro(at: start, free: false))
        XCTAssertFalse(reinstalled.hasPro(at: start.addingTimeInterval(10 * 86_400), free: false))
    }

    func testClockRollbackVerifiedPurchaseAndRefund() throws {
        var access = try decodeLegacy(LegacyEntitlement(firstOpen: start))
        access.observe(start, free: false)
        let expired = start.addingTimeInterval(40 * 86_400)
        access.observe(expired, free: false)
        XCTAssertFalse(access.hasPro(at: start, free: false))
        access.purchasedPro = true
        var cached = try JSONDecoder().decode(Entitlement.self, from: JSONEncoder().encode(access))
        XCTAssertTrue(cached.hasPro(at: expired, free: false))
        cached.purchasedPro = false
        XCTAssertFalse(cached.hasPro(at: expired, free: false))
    }

    func testPersonalItemLimitOnlyRestrictsNewSlots() {
        XCTAssertEqual(PrepAccess.availableSlots(currentCount: 4, hasPro: false), 0)
        XCTAssertEqual(PrepAccess.availableSlots(currentCount: 2, hasPro: false), 1)
        XCTAssertEqual(PrepAccess.availableSlots(currentCount: 4, hasPro: true), .max)
    }
}
