import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dinnerTheme) private var theme
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .largeTitle) private var clockSize = 62.0
    @Binding var editorOpen: Bool
    @State private var editor: Edit?
    @State private var choosingPrepFile = false
    @State private var readingPrepFile = false
    @State private var prepFileError = false
    @State private var addingDish = false
    @State private var dishName = ""
    @State private var dishMinutes = ""
    @State private var stepDish: String?
    @State private var stepName = ""
    @State private var stepMinutes = ""
    @State private var importing = false
    @State private var importText = ""
    @State private var importBusy = false
    @State private var importFailed = false

    private enum Edit: Identifiable {
        case recipe, dinner, buffer, prep(PrepItem), dish(SideDish)

        var id: String {
            switch self {
            case .recipe: "recipe"
            case .dinner: "dinner"
            case .buffer: "buffer"
            case .prep(let item): item.id
            case .dish(let dish): "dish." + dish.id
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                header
                hero
                fields
                dishSection
                prepSection
                actions
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
        .pageSurface()
        .disabled(readingPrepFile)
        .modifier(PrepFilePicker(isPresented: $choosingPrepFile, reading: $readingPrepFile, onRead: { values in
            model.route = .fileImport(values)
        }, onError: { prepFileError = true }))
        .sheet(item: $editor) { edit in
            editing(edit)
        }
        .onChange(of: editor != nil || choosingPrepFile || readingPrepFile) { _, open in editorOpen = open }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text(L.t("app.name")).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            Button(L.t("settings.title")) { model.route = .settings }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("home.settings")
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let result = model.timing {
                switch result.status(at: model.now) {
                case .upcoming:
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .bottom) {
                            mainClock(result)
                            Spacer(minLength: 12)
                            dinnerClock(result, alignment: .trailing)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            mainClock(result)
                            dinnerClock(result, alignment: .leading)
                        }
                    }
                    breakdown(result)
                case .startNow(let late, let estimate):
                    Text(late == 0 ? L.t("home.onTime") : L.f("home.lateBy", L.minutes(late)))
                        .font(.footnote.bold()).foregroundStyle(Palette.accentText)
                        .accessibilityIdentifier("home.late")
                    Text(L.t("home.startNow")).font(.largeTitle.bold())
                        .accessibilityIdentifier("home.startTime")
                    Divider()
                    HStack {
                        Note(text: L.t("home.earliest"))
                        Spacer(minLength: 6)
                        Text(time(estimate)).font(.headline).monospacedDigit()
                            .accessibilityIdentifier("home.earliestTime")
                    }
                    Note(text: L.f("home.lateExplanation", time(model.now), L.minutes(result.total)))
                    dinnerClock(result, alignment: .leading)
                }
            } else {
                Text(L.t("home.startBy")).font(.footnote.bold()).foregroundStyle(Palette.accentText)
                Text(L.t(model.meal.recipe == nil ? "home.addRecipe" : "home.invalidPlan"))
                    .font(.title.bold())
                Note(text: L.t(model.meal.recipe == nil ? "home.recipeHint" : "home.totalLimit"))
            }
            if model.meal.zoneID != model.zone.identifier {
                Note(text: L.f("date.originalZone", model.meal.zoneID.replacingOccurrences(of: "_", with: " ")))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(fill: theme.tint)
    }

    private func mainClock(_ result: DinnerMath.Result) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(L.t("home.startBy")).font(.footnote.bold()).foregroundStyle(Palette.accentText)
            Text(time(result.start)).font(.system(size: clockSize, weight: .bold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.54)
                .accessibilityIdentifier("home.startTime")
            if !model.calendar.isDate(result.start, inSameDayAs: result.dinner) ||
                !model.calendar.isDate(result.start, inSameDayAs: model.now) {
                Note(text: day(result.start))
            }
        }
        .layoutPriority(1)
    }

    private func dinnerClock(_ result: DinnerMath.Result, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Note(text: L.t("home.dinner"))
            Text(time(result.dinner)).font(.subheadline.bold()).monospacedDigit()
            if !model.calendar.isDate(result.dinner, inSameDayAs: model.now) ||
                !model.calendar.isDate(result.start, inSameDayAs: result.dinner) {
                Note(text: day(result.dinner))
            }
        }
    }

    private func breakdown(_ result: DinnerMath.Result) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            let segments = [result.recipe, result.prep, result.buffer]
            let colors = [Palette.accentText, Palette.mid, Palette.soft]
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(segments.indices, id: \.self) { index in
                        if segments[index] > 0 {
                            Capsule().fill(colors[index])
                                .padding(.trailing, 2)
                                .frame(width: geometry.size.width * CGFloat(segments[index]) / CGFloat(result.total))
                        }
                    }
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 6) {
                measure("home.recipePart", L.minutes(result.recipe))
                measure("home.extra", L.f("minutes.plus", result.prep))
                measure("home.buffer", L.f("minutes.plus", result.buffer))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.breakdown")
    }

    private func measure(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Note(text: L.t(key))
            Text(value).font(.footnote.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fields: some View {
        HStack(alignment: .top, spacing: 8) {
            field("home.recipeTime", model.meal.recipe.map(L.minutes) ?? L.t("home.addMinutes"),
                  detail: nil, id: "home.recipe") { editor = .recipe }
            field("home.dinner", time(model.meal.dinner), detail: day(model.meal.dinner), id: "home.dinner") { editor = .dinner }
        }
    }

    private func field(_ key: String, _ value: String, detail: String?, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Note(text: L.t(key))
                Text(value).font(.headline).monospacedDigit()
                if let detail { Note(text: detail) }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
            .contentShape(Rectangle())
            .panel(radius: 14)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private var dishSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("dish.title")).font(.headline)
                    Note(text: L.t("dish.hint"))
                }
                Spacer(minLength: 6)
                Button(L.t("dish.add")) {
                    if model.canAddDish {
                        dishName = ""
                        dishMinutes = ""
                        addingDish = true
                    } else {
                        model.route = .paywall
                    }
                }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("home.addDish")
                Button(L.t("import.recipe")) {
                    if model.canAddDish {
                        importText = ""
                        importFailed = false
                        importing = true
                    } else {
                        model.route = .paywall
                    }
                }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("home.importRecipe")
            }
            let starts = model.meal.dishStarts()
            if !starts.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(starts, id: \.dish.id) { row in
                        if row.dish.id != starts.first?.dish.id { Divider() }
                        HStack(spacing: 10) {
                            Button { editor = .dish(row.dish) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.dish.name).font(.body.weight(.semibold))
                                    Note(text: L.f("dish.row", L.minutes(row.dish.minutes),
                                                   L.f("date.dayTime", day(row.start), time(row.start))))
                                }
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home.dish")
                            Button { model.removeDish(row.dish.id) } label: {
                                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(L.t("dish.remove"))
                            .accessibilityIdentifier("home.removeDish")
                        }
                        .padding(.horizontal, 12)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(row.dish.stepStarts(from: row.start), id: \.step.id) { item in
                                HStack(spacing: 8) {
                                    Text(time(item.start)).font(.subheadline.monospacedDigit().weight(.semibold))
                                        .frame(width: 58, alignment: .leading)
                                    Text(item.step.name).font(.subheadline)
                                    Spacer(minLength: 4)
                                    Text(L.minutes(item.step.minutes)).font(.caption).foregroundStyle(.secondary)
                                    Button { model.removeDishStep(item.step.id, dish: row.dish.id) } label: {
                                        Image(systemName: "minus.circle").foregroundStyle(.secondary).frame(width: 36, height: 36)
                                    }
                                    .accessibilityLabel(L.t("step.remove"))
                                }
                                .accessibilityIdentifier("home.dishStep")
                            }
                            Button {
                                stepDish = row.dish.id
                                stepName = ""
                                stepMinutes = ""
                            } label: {
                                Label(L.t("step.add"), systemImage: "plus").font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 40)
                            }
                            .buttonStyle(.plain).foregroundStyle(.tint)
                            .accessibilityIdentifier("home.addStep")
                        }
                        .padding(.leading, 24).padding(.trailing, 12).padding(.bottom, 6)
                    }
                }
                .panel()
            }
        }
        .sheet(isPresented: $importing) { importSheet }
        .alert(L.t("dish.add"), isPresented: $addingDish) {
            TextField(L.t("dish.name"), text: $dishName).accessibilityIdentifier("dish.name")
            TextField(L.t("dish.minutes"), text: $dishMinutes).keyboardType(.numberPad).accessibilityIdentifier("dish.minutes")
            Button(L.t("dish.save")) {
                if let minutes = DinnerMath.parse(dishMinutes, in: 1...DinnerMath.maxMinutes) {
                    model.addDish(name: dishName, minutes: minutes)
                }
            }
            Button(L.t("dish.cancel"), role: .cancel) {}
        } message: {
            Text(L.t("dish.addHint"))
        }
        .alert(L.t("step.add"), isPresented: Binding(get: { stepDish != nil }, set: { if !$0 { stepDish = nil } })) {
            TextField(L.t("step.name"), text: $stepName).accessibilityIdentifier("step.name")
            TextField(L.t("dish.minutes"), text: $stepMinutes).keyboardType(.numberPad).accessibilityIdentifier("step.minutes")
            Button(L.t("dish.save")) {
                if let id = stepDish, let minutes = DinnerMath.parse(stepMinutes, in: 1...DinnerMath.maxMinutes) {
                    model.addDishStep(stepName, minutes: minutes, dish: id)
                }
                stepDish = nil
            }
            Button(L.t("dish.cancel"), role: .cancel) { stepDish = nil }
        } message: {
            Text(L.t("step.hint"))
        }
    }

    private var prepSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("home.extra")).font(.headline)
                    Note(text: L.t("home.extraHint"))
                }
                Spacer(minLength: 6)
                Button(L.t("library.title")) { model.route = .library }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("home.library")
            }
            let items = model.homeItems
            if !items.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        if item.id != items.first?.id { Divider() }
                        PrepChoice(item: item, scope: "home") { editor = .prep(item) }
                    }
                }
                .panel()
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    bufferButton
                    Spacer(minLength: 8)
                    importFileButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    bufferButton
                    importFileButton
                }
            }
            if prepFileError { Note(text: L.t("import.invalidFile")).accessibilityIdentifier("home.importNotice") }
        }
    }

    private var bufferButton: some View {
        Button(model.meal.buffer > 0 ? L.f("home.bufferFormat", L.minutes(model.meal.buffer)) : L.t("home.addBuffer")) {
            editor = .buffer
        }
        .buttonStyle(LinkButtonStyle())
        .accessibilityIdentifier("home.buffer")
    }

    private var importFileButton: some View {
        Button(L.t("library.importFile")) {
            prepFileError = false
            choosingPrepFile = true
        }
        .buttonStyle(LinkButtonStyle())
        .accessibilityIdentifier("home.importFile")
    }

    private var actions: some View {
        VStack(spacing: 7) {
            if let count = model.testReminderCount {
                Text(String(count)).accessibilityIdentifier("test.reminderCount")
            }
            if model.storageWarning { Note(text: L.t("storage.unavailable")) }
            if let notice = model.notice {
                Note(text: L.t(notice.rawValue)).accessibilityIdentifier("reminder.notice")
                if notice == .denied {
                    Button(L.t("reminder.openSettings")) {
                        if model.test {
                            model.allowTestNotifications()
                        } else if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("reminder.settings")
                }
            }
            if model.meal.started {
                Note(text: L.t("home.cookingRecorded")).accessibilityIdentifier("home.cookingRecorded")
                let rows = model.meal.timerRows()
                if !rows.isEmpty {
                    TimelineView(.periodic(from: .now, by: model.test ? 3600 : 1)) { context in
                        timerBoard(rows, now: model.test ? model.now : context.date)
                    }
                }
            } else if let timing = model.timing,
                      case .startNow(_, let estimate) = timing.status(at: model.now) {
                if timing.dinner != estimate {
                    Button(L.f("home.useTime", time(estimate))) { model.setSuggestedDinner(estimate) }
                        .buttonStyle(DinnerButtonStyle(primary: true))
                        .accessibilityIdentifier("home.suggest")
                }
                Button(L.t("home.startedCooking")) { model.startedCooking() }
                    .buttonStyle(DinnerButtonStyle(primary: timing.dinner == estimate))
                    .accessibilityIdentifier("home.started")
            } else if let ticket = model.data.reminder {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L.t(model.confirmedReminder == nil ? "reminder.saving" : "reminder.set"))
                            .font(.subheadline.bold()).accessibilityIdentifier("reminder.status")
                        Note(text: L.f("date.dayTime", day(ticket.start), time(ticket.start)))
                            .accessibilityIdentifier("reminder.time")
                    }
                    Spacer(minLength: 8)
                    Button(L.t("reminder.cancel")) { model.cancelReminderByUser() }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("reminder.cancel")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .panel(fill: Palette.tint, radius: 13)
            } else {
                Button(model.timing.map { L.f("reminder.at", time($0.start)) } ?? L.t("reminder.action")) {
                    model.enableReminder()
                }
                .buttonStyle(DinnerButtonStyle(primary: true))
                .disabled(model.timing == nil)
                .accessibilityIdentifier("reminder.enable")
            }
            if model.timing != nil {
                Button(L.t("share.plan")) { model.route = .planCard }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("home.planCard")
            }
            if model.data.hasMilestone && !model.data.milestoneDismissed {
                HStack {
                    Button(L.t("share.milestone")) { model.route = .milestone }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("home.milestone")
                    Spacer()
                    Button(L.t("action.hide")) { model.dismissMilestone() }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("home.hideMilestone")
                }
                .padding(.horizontal, 8)
                .panel(fill: Palette.tint)
            }
        }
    }

    @ViewBuilder private func editing(_ edit: Edit) -> some View {
        switch edit {
        case .recipe:
            MinutesEditor(title: "home.recipeTime", initial: model.meal.recipe, range: 1...DinnerMath.maxMinutes,
                          hint: "home.recipeHint", id: "recipe",
                          canRemind: { value in
                guard !model.meal.started, let result = editedTiming({ $0.recipe = value }) else { return false }
                return result.start > model.now
            }, onRemind: { value in
                model.updateMeal(remind: true) { $0.recipe = value }
            }, preview: { value in
                previewStart { $0.recipe = value }
            }) { value in
                model.updateMeal { $0.recipe = value }
            }
        case .buffer:
            MinutesEditor(title: "home.buffer", initial: model.meal.buffer, range: 0...DinnerMath.maxBuffer,
                          hint: "home.bufferHint", id: "buffer", preview: { value in
                previewStart { $0.buffer = value }
            }) { value in
                model.updateMeal { $0.buffer = value }
            }
        case .prep(let item):
            MinutesEditor(title: "home.mealMinutes", initial: model.meal.prep.first(where: { $0.id == item.id })?.minutes ?? item.minutes,
                          range: 1...DinnerMath.maxMinutes, hint: "home.mealMinutesHint", id: "prep", preview: { value in
                previewStart { $0.setPrepMinutes(value, for: item) }
            }) { value in
                model.setMealMinutes(value, for: item)
            }
        case .dish(let dish):
            MinutesEditor(title: "dish.minutes", initial: dish.minutes, range: 1...DinnerMath.maxMinutes,
                          hint: "dish.hint", id: "dish", preview: { value in
                var edited = model.meal
                if let index = edited.dishes.firstIndex(where: { $0.id == dish.id }) { edited.dishes[index].minutes = value }
                guard let start = edited.dishStarts().first(where: { $0.dish.id == dish.id })?.start else { return nil }
                return L.f("home.previewStart", L.f("date.dayTime", day(start), time(start)))
            }) { value in
                model.setDishMinutes(value, id: dish.id)
            }
        case .dinner:
            DinnerTimeEditor(initial: model.meal.dinner, calendar: model.calendar, preview: { value in
                previewStart { $0.dinner = value }
            }) { value in
                model.setSuggestedDinner(value)
            }
        }
    }

    private func previewStart(_ change: (inout MealDraft) -> Void) -> String? {
        guard let result = editedTiming(change) else { return nil }
        return L.f("home.previewStart", L.f("date.dayTime", day(result.start), time(result.start)))
    }

    private func editedTiming(_ change: (inout MealDraft) -> Void) -> DinnerMath.Result? {
        var edited = model.meal
        change(&edited)
        return try? edited.timing()
    }

    private var importSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Note(text: L.t("import.hint"))
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first { importText = first }
                }
                .accessibilityIdentifier("import.paste")
                TextEditor(text: $importText)
                    .frame(minHeight: 180)
                    .padding(6)
                    .panel(fill: Palette.surface, radius: 12)
                    .accessibilityIdentifier("import.text")
                if importFailed {
                    Note(text: L.t("import.failed")).accessibilityIdentifier("import.failed")
                }
                Spacer()
            }
            .padding(16)
            .navigationTitle(L.t("import.recipe"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("dish.cancel")) { importing = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if importBusy {
                        ProgressView()
                    } else {
                        Button(L.t("import.go")) { Task { await runImport() } }
                            .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("import.go")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func runImport() async {
        let input = importText.trimmingCharacters(in: .whitespacesAndNewlines)
        importBusy = true
        defer { importBusy = false }
        var draft: RecipeImport.Draft?
        if let url = URL(string: input), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
           !input.contains(" ") {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
            if let (data, _) = try? await URLSession.shared.data(for: request) {
                let html = String(decoding: data, as: UTF8.self)
                draft = RecipeImport.parse(html: html, fallbackName: url.host() ?? L.t("import.recipe"), prepName: L.t("import.prep"))
            }
        } else {
            draft = RecipeImport.parse(text: input, fallbackName: L.t("import.recipe"))
        }
        if let draft, model.addImportedDish(draft) {
            importing = false
            importText = ""
        } else {
            let paywall: Bool = { if case .paywall = model.route { true } else { false } }()
            importFailed = !paywall
            if paywall { importing = false }
        }
    }

    private func timerBoard(_ rows: [TimerRow], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("timer.title")).font(.subheadline.bold())
            ForEach(rows) { row in
                let state = row.state(at: now)
                HStack(spacing: 10) {
                    Image(systemName: state == .done ? "checkmark.circle.fill" : "timer")
                        .foregroundStyle(state == .done ? Palette.accentText : theme.accent)
                    Text(row.title).font(.subheadline).lineLimit(1)
                    Spacer(minLength: 6)
                    switch state {
                    case .waiting(let seconds):
                        Note(text: L.f("timer.startsIn", clock(seconds)))
                    case .running(let left):
                        Text(clock(left)).font(.headline).monospacedDigit().foregroundStyle(theme.accent)
                    case .done:
                        Note(text: L.t("timer.done"))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("timer.row")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(fill: Palette.tint, radius: 13)
        .accessibilityIdentifier("home.timerBoard")
    }

    private func clock(_ seconds: Int) -> String {
        seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                        : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func time(_ date: Date) -> String { L.time(date, zone: model.zone) }
    private func day(_ date: Date) -> String { L.day(date, relativeTo: model.now, calendar: model.calendar) }
}

struct PrepChoice: View {
    @EnvironmentObject private var model: AppModel
    let item: PrepItem
    let scope: String
    let edit: () -> Void

    private var selection: MealPrep? { model.meal.prep.first { $0.id == item.id } }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                if item.minutes != nil || selection != nil { model.togglePrep(item) } else { edit() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: selection == nil ? "square" : "checkmark.square.fill")
                        .foregroundStyle(Palette.accentText).accessibilityHidden(true)
                    Text(verbatim: selection?.displayName ?? item.displayName).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection == nil ? [] : .isSelected)
            .accessibilityIdentifier(scope + ".toggle." + item.id)

            Button((selection?.minutes ?? item.minutes).map(L.minutes) ?? L.t("library.setTime"), action: edit)
                .buttonStyle(LinkButtonStyle())
                .padding(.trailing, 6)
                .accessibilityLabel(L.f("library.editLabel", selection?.displayName ?? item.displayName))
                .accessibilityIdentifier(scope + ".minutes." + item.id)
        }
    }
}
