import XCTest

final class DinnerMathTests: XCTestCase {
    func testRecentHistoryIncludesTodayAndMigratesUnpaddedArchiveDates() throws {
        let calendar = DinnerCalendar.calendar(in: TimeZone(secondsFromGMT: 0)!)
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 3))!
        let historicDays = try JSONDecoder().decode([CookingDay].self, from: Data("""
            [{"key":"2026-9-19"},{"key":"2026-10-3"},{"key":"2026-9-20"}]
            """.utf8))
        var data = DinnerData(meal: .fresh(now: now, calendar: calendar))
        data.days = historicDays
        data.recordCooking(on: now, calendar: calendar)
        XCTAssertEqual(data.days.count, 3)
        XCTAssertEqual(data.cookingHistory(at: now, calendar: calendar, full: false).map(\.key),
                       ["2026-10-03", "2026-09-20"])
        XCTAssertEqual(data.cookingHistory(at: now, calendar: calendar, full: true).map(\.key),
                       ["2026-10-03", "2026-09-20", "2026-09-19"])
    }

    func testPremiumSampleFlagsAndThemeRoundTripIndependently() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var data = DinnerData(meal: .fresh(now: date, calendar: DinnerCalendar.calendar()))
        data.welcomeOfferSeen = true
        data.sampledFeatures = [.prepExport, .theme]
        data.theme = .plum
        let decoded = try JSONDecoder().decode(DinnerData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(decoded.welcomeOfferSeen, true)
        XCTAssertEqual(decoded.sampledFeatures, [.prepExport, .theme])
        XCTAssertFalse(decoded.sampledFeatures.contains(.historyExport))
        XCTAssertEqual(decoded.theme, .plum)
    }
    private let utc = DinnerCalendar.calendar(in: TimeZone(secondsFromGMT: 0)!)

    private func date(_ day: Int = 23, _ hour: Int, _ minute: Int, calendar: Calendar? = nil) -> Date {
        (calendar ?? utc).date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    func testBackplanAndUncheckingPrep() throws {
        let first = try DinnerMath.calculate(dinner: date(23, 19, 0), recipe: 35, prep: [15], buffer: 5)
        XCTAssertEqual(first.start, date(23, 18, 5))
        XCTAssertEqual(first.total, 55)
        XCTAssertEqual(first.status(at: date(23, 18, 4).addingTimeInterval(59)), .upcoming)

        let unchecked = try DinnerMath.calculate(dinner: first.dinner, recipe: 35, prep: [], buffer: 5)
        XCTAssertEqual(unchecked.start, date(23, 18, 20))
    }

    func testLateAndExactlyOnTime() throws {
        let result = try DinnerMath.calculate(dinner: date(23, 19, 0), recipe: 35, prep: [15], buffer: 5)
        XCTAssertEqual(result.status(at: date(23, 18, 5)), .startNow(late: 0, earliestDinner: result.dinner))
        XCTAssertEqual(result.status(at: date(23, 18, 18).addingTimeInterval(48)),
                       .startNow(late: 13, earliestDinner: date(23, 19, 13)))
    }

    func testCrossMidnightAndTimeZoneConversion() throws {
        let result = try DinnerMath.calculate(dinner: date(24, 0, 50), recipe: 35, prep: [15], buffer: 5)
        XCTAssertEqual(result.start, date(23, 23, 55))
        let japan = DinnerCalendar.calendar(in: TimeZone(identifier: "Asia/Tokyo")!)
        XCTAssertEqual(japan.component(.hour, from: result.start), 8)
        XCTAssertEqual(japan.component(.day, from: result.start), 24)
        XCTAssertEqual(result.dinner.timeIntervalSince(result.start), 55 * 60)
    }

    func testDSTRejectsGapAndOffersBothOffsets() {
        let zone = TimeZone(identifier: "America/New_York")!
        let calendar = DinnerCalendar.calendar(in: zone)
        let spring = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
        XCTAssertTrue(DinnerCalendar.times(on: spring, hour: 2, minute: 30, in: calendar).isEmpty)
        let fall = date(1, 12, 0, calendar: calendar)
        let choices = DinnerCalendar.times(on: fall, hour: 1, minute: 30, in: calendar)
        XCTAssertEqual(choices.map { DinnerCalendar.offset($0, in: zone) }, ["UTC−04:00", "UTC−05:00"])
        XCTAssertEqual(choices.last?.timeIntervalSince(choices.first ?? fall), 3_600)
    }

    func testInvalidInputsAndLimits() throws {
        let dinner = date(23, 19, 0)
        let invalid: [(Int?, [Int], Int, DinnerMath.Invalid)] = [
            (nil, [], 0, .recipe), (0, [], 0, .recipe), (2_881, [], 0, .recipe),
            (35, [0], 0, .prep), (35, [2_881], 0, .prep),
            (35, [], -1, .buffer), (35, [], 121, .buffer),
            (2_880, [2_880, 2_880, 1_320], 121, .buffer),
            (2_880, [2_880, 2_880, 1_321], 120, .total)
        ]
        for (recipe, prep, buffer, expected) in invalid {
            XCTAssertThrowsError(try DinnerMath.calculate(dinner: dinner, recipe: recipe, prep: prep, buffer: buffer)) {
                XCTAssertEqual($0 as? DinnerMath.Invalid, expected)
            }
        }
        XCTAssertEqual(try DinnerMath.calculate(dinner: dinner, recipe: 2_880, prep: [2_880, 2_880, 1_320],
                                                buffer: 120).total, 10_080)
        for input in ["", "—", "1.5", "+10", "1 0", "½", "12:30", "99999999999999999", "2881"] {
            XCTAssertNil(DinnerMath.parse(input, in: 1...2_880), input)
        }
        XCTAssertEqual(DinnerMath.parse(" ３５ ", in: 1...2_880), 35)
        XCTAssertEqual(DinnerMath.parse("0", in: 0...120), 0)
    }

    func testNextDinnerPreservesDraftAndClearsStartedFlag() {
        var meal = MealDraft(dinner: date(23, 19, 0), zoneID: utc.timeZone.identifier, recipe: 35)
        let firstID = meal.id
        meal.prep = [MealPrep(id: "meat", name: "prep.meat", minutes: 15, builtIn: true)]
        meal.buffer = 5
        meal.started = true
        XCTAssertTrue(meal.rollIfPast(now: date(23, 19, 10), calendar: utc))
        XCTAssertEqual(meal.dinner, date(24, 19, 0))
        XCTAssertNotEqual(meal.id, firstID)
        XCTAssertEqual(meal.prep.first?.minutes, 15)
        XCTAssertEqual(meal.recipe, 35)
        XCTAssertEqual(meal.buffer, 5)
        XCTAssertFalse(meal.started)
    }

    func testOldDraftDefaultsAndStorageRoundTrip() throws {
        let legacy = Data(#"{"meal":{"dinner":10000,"recipe":35}}"#.utf8)
        let migrated = try JSONDecoder().decode(DinnerData.self, from: legacy)
        XCTAssertEqual(migrated.meal.recipe, 35)
        XCTAssertEqual(migrated.meal.zoneID, TimeZone.current.identifier)
        XCTAssertEqual(migrated.meal.buffer, 0)
        XCTAssertTrue(migrated.meal.prep.isEmpty)
        XCTAssertEqual(migrated.items, PrepItem.examples)
        XCTAssertEqual(try JSONDecoder().decode(DinnerData.self, from: JSONEncoder().encode(migrated)), migrated)
    }

    func testMilestoneCountsDistinctLocalDays() {
        var data = DinnerData(meal: .fresh(now: date(23, 9, 0), calendar: utc))
        for day in 1...6 {
            data.recordCooking(on: date(day, 18, 0), calendar: utc)
            data.recordCooking(on: date(day, 20, 0), calendar: utc)
        }
        XCTAssertEqual(data.days.count, 6)
        XCTAssertFalse(data.hasMilestone)
        data.recordCooking(on: date(7, 18, 0), calendar: utc)
        XCTAssertTrue(data.hasMilestone)
    }

    func testSideDishesGetOwnStartTimesAndReminderIDs() throws {
        var meal = MealDraft(dinner: date(23, 19, 0), zoneID: utc.timeZone.identifier, recipe: 35)
        meal.buffer = 5
        meal.dishes = [SideDish(id: "rice", name: "Rice", minutes: 40), SideDish(id: "salad", name: "Salad", minutes: 10)]
        let starts = meal.dishStarts()
        XCTAssertEqual(starts.map(\.dish.id), ["rice", "salad"])
        XCTAssertEqual(starts[0].start, date(23, 18, 15))
        XCTAssertEqual(starts[1].start, date(23, 18, 45))
        let ticket = ReminderTicket(mealID: "m", start: date(23, 18, 20), revision: 1, advanceMinutes: nil,
                                    dishes: starts.map { DishReminder(id: $0.dish.id, name: $0.dish.name, start: $0.start) })
        XCTAssertEqual(ticket.notificationIDs, ["dinnerprep.start.m", "dinnerprep.start.m.dish.rice", "dinnerprep.start.m.dish.salad"])
        let legacy = try JSONDecoder().decode(MealDraft.self, from: JSONEncoder().encode(MealDraft(dinner: date(23, 19, 0), zoneID: "UTC")))
        XCTAssertTrue(legacy.dishes.isEmpty)
        XCTAssertEqual(PrepAccess.freeSideDishes, 1)
    }

    func testDishStepsSumAndScheduleInOrder() throws {
        var dish = SideDish(id: "pork", name: "Pork", minutes: 30)
        dish.addStep("Marinate", minutes: 15)
        dish.addStep("Braise", minutes: 40)
        XCTAssertEqual(dish.minutes, 55)
        var meal = MealDraft(dinner: date(23, 19, 0), zoneID: "UTC")
        meal.dishes = [dish]
        let start = try XCTUnwrap(meal.dishStarts().first?.start)
        XCTAssertEqual(start, date(23, 18, 5))
        let steps = dish.stepStarts(from: start)
        XCTAssertEqual(steps.map(\.step.name), ["Marinate", "Braise"])
        XCTAssertEqual(steps[1].start, date(23, 18, 20))
        dish.removeStep(steps[0].step.id)
        XCTAssertEqual(dish.minutes, 40)
        dish.removeStep(steps[1].step.id)
        XCTAssertNil(dish.steps)
        let old = Data(#"{"id":"a","name":"Rice","minutes":20}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(SideDish.self, from: old).steps)
    }

    func testTimerRowsCountDownPerDishAndStep() {
        var pork = SideDish(id: "pork", name: "Pork", minutes: 30)
        pork.addStep("Marinate", minutes: 15)
        pork.addStep("Braise", minutes: 40)
        var meal = MealDraft(dinner: date(23, 19, 0), zoneID: "UTC")
        meal.dishes = [SideDish(id: "rice", name: "Rice", minutes: 20), pork]
        let rows = meal.timerRows()
        XCTAssertEqual(rows.map(\.title), ["Pork · Marinate", "Pork · Braise", "Rice"])
        XCTAssertEqual(rows[1].start, date(23, 18, 20))
        XCTAssertEqual(rows[1].end, date(23, 19, 0))
        XCTAssertEqual(rows[1].state(at: date(23, 18, 10)), .waiting(seconds: 600))
        XCTAssertEqual(rows[1].state(at: date(23, 18, 58)), .running(left: 120))
        XCTAssertEqual(rows[1].state(at: date(23, 19, 0)), .done)
    }

    func testRecipeImportFromRealPages() throws {
        let lasagna = #"<html><script type="application/ld+json">{"@context": "https://schema.org", "@type": "Recipe", "name": "World\u2019s Best Lasagna", "totalTime": "PT195M", "prepTime": "PT30M", "cookTime": "PT150M", "recipeInstructions": [{"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/RFBMw1O5cZzkCX4aNbIa03bk5RU=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-step-01-1064-5dd7c3348e624ec2a266785d22dd52e3.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "Gather all your ingredients."}, {"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/o1GbrfyoaJfaDxZezIRbN9ucQPs=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-step-01-1-1066-a60ebdd7ec5a40ed8754b1f4df8ff1f4.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "Cook sausage, ground beef, onion, and garlic in a Dutch oven over medium heat until well browned."}, {"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/8DiuDWYx1LJRNP0mvGBykI5FxBk=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-step-02-1079-42d9226098f54647a6d052fc836d3a79.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "Stir in crushed tomatoes, tomato sauce, tomato paste, and water. Season with sugar, 2 tablespoons parsley, basil, 1 teaspoon salt, Italian seasoning, fennel seeds, and pepper. Simmer, covered, for about 1 \u00bd hours, stirring occasionally."}, {"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/e0ZwUJIh5DLJsu8tW_Hc8OBvXQw=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-step-03-1065-3a965c2fd99344a7aee647cabc22f3a4.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "Bring a large pot of lightly salted water to a boil. Cook lasagna noodles in boiling water for 8 to 10 minutes. Drain noodles, and rinse with cold water."}, {"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/K98CxHUyusSF-aWsCV6UrGa5J5g=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-step-04-1071-882506befd1744c0857897a6604c21da.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "In a mixing bowl, combine ricotta cheese with egg, remaining 2 tablespoons parsley, and 1/2 teaspoon salt."}, {"@type": "HowToStep", "text": "Preheat the oven to 375 degrees F (190 degrees C)."}, {"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/L-jOhTEclPgjyuVZkek6GC9LR9w=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-step-09-1077-69a136de5295490d9c072b8971b65848.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "To assemble, spread 1 \u00bd cups of meat sauce in the bottom of a 9x13-inch baking dish. Arrange 6 noodles lengthwise over meat sauce, overlapping slightly. Spread with 1/2 of the ricotta cheese mixture. Top with 1/3 of the mozzarella cheese slices. Spoon 1 \u00bd cups meat sauce over mozzarella, and sprinkle with 1/4 cup Parmesan cheese."}, {"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/4vyfmxUpdyyxOcuO70zMS_QOo9k=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-step-11-1081-cc17503b338f465580ef6a42fe7ce80f.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "Repeat layers, and top with remaining mozzarella and Parmesan cheese. Cover with foil: to prevent sticking, either spray foil with cooking spray or make sure the foil does not touch the cheese."}, {"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/34sYThEOyIv80Ek7vPLCBT599QY=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-step-12-1164-f66803089cf547bf8470f06943bdc8c4.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "Bake in the preheated oven for 25 minutes. Remove the foil and bake for an additional 25 minutes."}, {"@type": "HowToStep", "image": [{"@type": "ImageObject", "contentUrl": "https://www.allrecipes.com/thmb/htylprTl3RuTsFquG9YtbU1pzy0=/1500x0/filters:no_upscale():max_bytes(150000):strip_icc()/23600-worlds-best-lasagna-DDMFS-4x3-1196-24c5401652934ffb96d3d94bc9fbe2d7.jpg", "creditText": "Dotdash Meredith Food Studios"}], "text": "Let the lasagna rest at room temperature for about 15 minutes before cutting; this helps it set and firm up."}]}</script></html>"#
        let curry = #"<html><script type="application/ld+json">[{"@type":"WebPage"},{"@context": "https://schema.org", "@type": "Recipe", "name": "Easy chicken curry", "totalTime": "PT50M", "prepTime": "PT5M", "cookTime": "PT45M", "recipeInstructions": [{"@type": "HowToStep", "text": "Heat the oil in a flameproof casserole dish\u00a0or large frying pan over a medium heat. Add the onion and a generous pinch of salt and fry for 8-10 mins, or until the onion has turned golden brown and sticky."}, {"@type": "HowToStep", "text": "Add the garlic and ginger, cooking for a further minute."}, {"@type": "HowToStep", "text": "Chop the chicken into chunky 3cm pieces, add to the pan and fry for 5 mins before stirring through the spice paste and tomatoes, along with 250ml water. Bring to the boil, lower to a simmer and cook on a gentle heat uncovered for 25-30 mins or until rich and slightly reduced."}, {"@type": "HowToStep", "text": "Stir though the yogurt, coriander and ground almonds, season and serve with warm naan or fluffy basmati rice."}]}]</script></html>"#
        let a = try XCTUnwrap(RecipeImport.parse(html: lasagna, fallbackName: "x", prepName: "Prep"))
        XCTAssertEqual(a.steps.map(\.minutes), [30, 90, 10, 50, 15])
        XCTAssertEqual(a.steps.first?.name, "Prep")
        XCTAssertEqual(a.steps.reduce(0) { $0 + $1.minutes }, 195)
        let b = try XCTUnwrap(RecipeImport.parse(html: curry, fallbackName: "x", prepName: "Prep"))
        XCTAssertEqual(b.name, "Easy chicken curry")
        XCTAssertEqual(b.steps.map(\.minutes), [5, 10, 35])
        XCTAssertNil(RecipeImport.parse(html: "<html>no recipe</html>", fallbackName: "x", prepName: "Prep"))
    }

    func testRecipeImportFromTextAndDurations() throws {
        let text = "Braised pork\n1. Blanch pork 5 min\n2. Add 2 minced garlic\n3. Simmer 1 \u{00BD} hours\n4. \u{7096} 20\u{5206}\u{949F}"
        let draft = try XCTUnwrap(RecipeImport.parse(text: text, fallbackName: "x"))
        XCTAssertEqual(draft.name, "Braised pork")
        XCTAssertEqual(draft.steps.map(\.minutes), [5, 90, 20])
        XCTAssertEqual(draft.steps.first?.name, "Blanch pork 5 min")
        XCTAssertEqual(RecipeImport.isoMinutes("PT1H30M"), 90)
        XCTAssertEqual(RecipeImport.isoMinutes("PT195M"), 195)
        XCTAssertEqual(RecipeImport.minutes(in: "Cook noodles for 8 to 10 minutes"), 10)
        XCTAssertNil(RecipeImport.minutes(in: "Add 2 minced garlic"))
    }
}
