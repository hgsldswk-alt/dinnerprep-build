import Foundation

struct PrepItem: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var minutes: Int?
    var pinned = false
    var builtIn = false

    var displayName: String { builtIn ? L.t(name) : name }

    static let examples = [
        PrepItem(id: "meat", name: "prep.meat", minutes: 15, pinned: true, builtIn: true),
        PrepItem(id: "rice", name: "prep.rice", minutes: 20, builtIn: true),
        PrepItem(id: "thaw", name: "prep.thaw", minutes: nil, builtIn: true)
    ]
}

struct MealPrep: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var minutes: Int
    var builtIn = false

    var displayName: String { builtIn ? L.t(name) : name }
}

struct SideDish: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var minutes: Int
    var steps: [DishStep]? = nil

    mutating func addStep(_ name: String, minutes: Int) {
        var list = steps ?? []
        list.append(DishStep(name: String(name.prefix(30)), minutes: minutes))
        steps = list
        self.minutes = min(DinnerMath.maxMinutes, list.reduce(0) { $0 + $1.minutes })
    }

    mutating func removeStep(_ id: String) {
        var list = steps ?? []
        list.removeAll { $0.id == id }
        steps = list.isEmpty ? nil : list
        if !list.isEmpty { minutes = min(DinnerMath.maxMinutes, list.reduce(0) { $0 + $1.minutes }) }
    }

    func stepStarts(from start: Date) -> [(step: DishStep, start: Date)] {
        var at = start
        return (steps ?? []).map { step in
            defer { at = at.addingTimeInterval(Double(step.minutes) * 60) }
            return (step, at)
        }
    }
}

struct DishStep: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var minutes: Int
}

struct TimerRow: Identifiable, Equatable {
    enum State: Equatable { case waiting(seconds: Int), running(left: Int), done }

    let id: String
    let title: String
    let start: Date
    let end: Date

    func state(at now: Date) -> State {
        if now < start { return .waiting(seconds: Int(start.timeIntervalSince(now).rounded(.up))) }
        if now < end { return .running(left: Int(end.timeIntervalSince(now).rounded(.up))) }
        return .done
    }
}

struct MealDraft: Codable, Equatable {
    var id = UUID().uuidString
    var dinner: Date
    var zoneID: String
    var recipe: Int?
    var prep: [MealPrep] = []
    var buffer = 0
    var started = false
    var dishes: [SideDish] = []

    init(dinner: Date, zoneID: String, recipe: Int? = nil) {
        self.dinner = dinner
        self.zoneID = zoneID
        self.recipe = recipe
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        dinner = try values.decode(Date.self, forKey: .dinner)
        zoneID = try values.decodeIfPresent(String.self, forKey: .zoneID) ?? TimeZone.current.identifier
        recipe = try values.decodeIfPresent(Int.self, forKey: .recipe)
        prep = try values.decodeIfPresent([MealPrep].self, forKey: .prep) ?? []
        buffer = try values.decodeIfPresent(Int.self, forKey: .buffer) ?? 0
        started = try values.decodeIfPresent(Bool.self, forKey: .started) ?? false
        dishes = try values.decodeIfPresent([SideDish].self, forKey: .dishes) ?? []
    }

    func dishStarts() -> [(dish: SideDish, start: Date)] {
        let end = DinnerMath.minute(dinner)
        return dishes.filter { (1...DinnerMath.maxMinutes).contains($0.minutes) }
            .map { ($0, end.addingTimeInterval(-Double($0.minutes + buffer) * 60)) }
            .sorted { $0.start < $1.start }
    }

    func timerRows() -> [TimerRow] {
        dishStarts().flatMap { row -> [TimerRow] in
            let steps = row.dish.stepStarts(from: row.start)
            guard !steps.isEmpty else {
                return [TimerRow(id: row.dish.id, title: row.dish.name, start: row.start,
                                 end: row.start.addingTimeInterval(Double(row.dish.minutes) * 60))]
            }
            return steps.map {
                TimerRow(id: row.dish.id + "." + $0.step.id, title: row.dish.name + " · " + $0.step.name,
                         start: $0.start, end: $0.start.addingTimeInterval(Double($0.step.minutes) * 60))
            }
        }.sorted { $0.start < $1.start }
    }

    static func fresh(now: Date, calendar: Calendar) -> MealDraft {
        MealDraft(dinner: DinnerCalendar.nextClock(hour: 19, minute: 0, after: now, in: calendar),
                  zoneID: calendar.timeZone.identifier)
    }

    mutating func rollIfPast(now: Date, calendar: Calendar) -> Bool {
        guard dinner <= now else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: dinner)
        dinner = DinnerCalendar.nextClock(hour: parts.hour ?? 19, minute: parts.minute ?? 0,
                                          after: now, in: calendar)
        zoneID = calendar.timeZone.identifier
        id = UUID().uuidString
        started = false
        return true
    }

    func timing() throws -> DinnerMath.Result {
        try DinnerMath.calculate(dinner: dinner, recipe: recipe, prep: prep.map(\.minutes), buffer: buffer)
    }

    mutating func setPrepMinutes(_ minutes: Int, for item: PrepItem) {
        if let index = prep.firstIndex(where: { $0.id == item.id }) {
            prep[index].minutes = minutes
        } else {
            prep.append(MealPrep(id: item.id, name: item.name, minutes: minutes, builtIn: item.builtIn))
        }
    }
}

struct MealPreset: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var meal: MealDraft
    var collectionID: String?

    func nextMeal(now: Date, calendar: Calendar) -> MealDraft {
        let parts = calendar.dateComponents([.hour, .minute], from: meal.dinner)
        var next = meal
        next.id = UUID().uuidString
        next.dinner = DinnerCalendar.nextClock(hour: parts.hour ?? 19, minute: parts.minute ?? 0,
                                               after: now, in: calendar)
        next.zoneID = calendar.timeZone.identifier
        next.started = false
        return next
    }
}

struct MealCollection: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
}

struct CookingDay: Codable, Equatable {
    let key: String

    init(key: String) { self.key = key }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try values.decode(String.self, forKey: .key)
        let parts = saved.split(separator: "-").compactMap { Int($0) }
        key = parts.count == 3 ? String(format: "%04d-%02d-%02d", parts[0], parts[1], parts[2]) : saved
    }
}

struct ReminderTicket: Codable, Equatable {
    let mealID: String
    let start: Date
    let revision: UInt64
    var advanceMinutes: [Int]?
    var dishes: [DishReminder]?

    var identifier: String { "dinnerprep.start." + mealID }

    func notificationID(minutesEarly: Int) -> String {
        minutesEarly == 0 ? identifier : identifier + ".early.\(minutesEarly)"
    }

    func dishID(_ dish: DishReminder) -> String { identifier + ".dish." + dish.id }

    var notificationIDs: [String] {
        [identifier] + (advanceMinutes ?? []).map(notificationID(minutesEarly:)) + (dishes ?? []).map(dishID)
    }
}

struct DishReminder: Codable, Equatable {
    let id: String
    let name: String
    let start: Date
}

struct DinnerData: Codable, Equatable {
    var meal: MealDraft
    var items = PrepItem.examples
    var presets: [MealPreset] = []
    var days: [CookingDay] = []
    var milestoneDismissed = false
    var attemptedReviewVersion: String?
    var reminder: ReminderTicket?
    var reminderRevision: UInt64 = 0
    var autoRemind = false
    var welcomeOfferSeen: Bool? = false
    var sampledFeatures: Set<PremiumFeature> = []
    var theme: DinnerTheme = .golden
    var collections: [MealCollection] = []

    init(meal: MealDraft) { self.meal = meal }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        meal = try values.decode(MealDraft.self, forKey: .meal)
        items = try values.decodeIfPresent([PrepItem].self, forKey: .items) ?? PrepItem.examples
        presets = try values.decodeIfPresent([MealPreset].self, forKey: .presets) ?? []
        days = try values.decodeIfPresent([CookingDay].self, forKey: .days) ?? []
        milestoneDismissed = try values.decodeIfPresent(Bool.self, forKey: .milestoneDismissed) ?? false
        attemptedReviewVersion = try values.decodeIfPresent(String.self, forKey: .attemptedReviewVersion)
        reminder = try values.decodeIfPresent(ReminderTicket.self, forKey: .reminder)
        autoRemind = try values.decodeIfPresent(Bool.self, forKey: .autoRemind) ?? false
        welcomeOfferSeen = try values.decodeIfPresent(Bool.self, forKey: .welcomeOfferSeen)
        sampledFeatures = try values.decodeIfPresent(Set<PremiumFeature>.self, forKey: .sampledFeatures) ?? []
        theme = try values.decodeIfPresent(DinnerTheme.self, forKey: .theme) ?? .golden
        collections = try values.decodeIfPresent([MealCollection].self, forKey: .collections) ?? []
        reminderRevision = max(try values.decodeIfPresent(UInt64.self, forKey: .reminderRevision) ?? 0,
                               reminder?.revision ?? 0)
    }

    var personalIDs: [String] { items.filter { !$0.builtIn }.map(\.id) }
    var hasMilestone: Bool { days.count >= 7 }

    func cookingHistory(at now: Date, calendar: Calendar, full: Bool) -> [CookingDay] {
        let earliest = calendar.date(byAdding: .day, value: 1 - PrepAccess.freeHistoryDays, to: now) ?? now
        let cutoff = DinnerCalendar.dayKey(earliest, in: calendar)
        let today = DinnerCalendar.dayKey(now, in: calendar)
        return days.filter { full || ($0.key >= cutoff && $0.key <= today) }.sorted { $0.key > $1.key }
    }

    mutating func recordCooking(on date: Date, calendar: Calendar) {
        let key = DinnerCalendar.dayKey(date, in: calendar)
        guard !days.contains(where: { $0.key == key }) else { return }
        days.append(CookingDay(key: key))
    }
}
