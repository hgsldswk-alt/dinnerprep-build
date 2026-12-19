import Foundation

struct Entitlement: Codable, Equatable {
    var firstOpen = Date()
    var proStartedAt: Date?
    var trialClaimedAt: Date?
    var lastSeen: Date?
    var purchasedPro = false
    var trialDays = 0

    static let legacyTrialDays = 30

    init(firstOpen: Date = Date(), proStartedAt: Date? = nil, purchasedPro: Bool = false, trialDays: Int = 0) {
        self.firstOpen = firstOpen
        self.proStartedAt = proStartedAt
        self.purchasedPro = purchasedPro
        self.trialDays = trialDays
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        firstOpen = try values.decode(Date.self, forKey: .firstOpen)
        proStartedAt = try values.decodeIfPresent(Date.self, forKey: .proStartedAt)
        trialClaimedAt = try values.decodeIfPresent(Date.self, forKey: .trialClaimedAt)
        lastSeen = try values.decodeIfPresent(Date.self, forKey: .lastSeen)
        purchasedPro = try values.decodeIfPresent(Bool.self, forKey: .purchasedPro) ?? false
        trialDays = try values.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays
    }

    var trialStart: Date {
        let local = proStartedAt ?? firstOpen
        return min(local, trialClaimedAt ?? local)
    }

    var trialEnd: Date { trialStart.addingTimeInterval(Double(trialDays) * 86_400) }

    func observedTime(_ now: Date) -> Date { max(now, lastSeen ?? now) }

    func hasPro(at now: Date, free: Bool = Launch.isFree) -> Bool {
        let observed = observedTime(now)
        return free || purchasedPro || (trialDays > 0 && observed >= trialStart && observed < trialEnd)
    }

    mutating func observe(_ now: Date, free: Bool = Launch.isFree) {
        if !free, trialDays > 0, proStartedAt == nil { proStartedAt = now }
        lastSeen = observedTime(now)
    }

    mutating func applyTrialReceipt(originalDate: Date) {
        trialClaimedAt = min(trialClaimedAt ?? originalDate, originalDate)
        if trialDays == 0 { trialDays = Self.legacyTrialDays }
    }

    func remainingDays(at now: Date) -> Int {
        guard trialDays > 0 else { return 0 }
        return Int(ceil(min(Double(trialDays), max(0, trialEnd.timeIntervalSince(observedTime(now)) / 86_400))))
    }
}

enum PrepAccess {
    static let freeItems = 3
    static let freePins = 1
    static let freePresets = 1
    static let freeHistoryDays = 14
    static let freeSideDishes = 1

    static func availableSlots(currentCount: Int, hasPro: Bool) -> Int {
        hasPro ? .max : max(0, freeItems - currentCount)
    }
}

enum PremiumFeature: String, Codable, Hashable, Identifiable {
    case prepExport, historyExport, fullHistory, charts, theme, advanceReminders

    var id: Self { self }
}

enum DinnerTheme: String, Codable, CaseIterable, Identifiable {
    case golden, herb, plum

    var id: Self { self }
}
