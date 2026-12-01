import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: StoreAccess
    @Environment(\.dismiss) private var dismiss
    @State private var screen: Screen = .settings
    @State private var confirmingClear = false
    @State private var confirmingDelete = false
    @State private var deleting: MealPreset?
    @State private var showsPaywall = false
    @State private var premiumRequest: PremiumRequest?
    @State private var collectionID: String?
    @State private var namingCollection = false
    @State private var collectionName = ""
    @State private var editingCollection: MealCollection?
    @State private var removingCollection = false

    private enum Screen {
        case settings, presets, edit(MealPreset?), card(DinnerMath.Result, [MealPrep]), milestone, history, theme
    }

    var body: some View {
        Group {
            switch screen {
            case .settings: settings
            case .presets: presets
            case .edit(let preset):
                PresetEditor(preset: preset, onClose: { screen = .presets }) { name in
                    if model.savePreset(name: name, collectionID: collectionID, replacing: preset) { screen = .presets }
                    else { showsPaywall = true }
                }
            case .card(let result, let prep):
                CardView(timing: result, prep: prep, onClose: { screen = .presets }, autoShare: true)
            case .milestone: CardView(onClose: { screen = .settings })
            case .history: HistoryView(onClose: { screen = .settings }, onUpgrade: { showsPaywall = true })
            case .theme: themes
            }
        }
        .premiumPrompt($premiumRequest)
        .sheet(isPresented: $showsPaywall) { PaywallView() }
    }

    private var settings: some View {
        Page(L.t("settings.title"), closeID: "settings.done", onClose: { dismiss() }) {
            if !store.free {
                Button { showsPaywall = true } label: {
                    PremiumHero(detail: premiumStatus, compact: true, purchased: store.entitlement.purchasedPro)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.pro")
            }
            groupButton("settings.savedPlans", detail: nil, id: "settings.savedPlans") { screen = .presets }
            groupButton("history.title", detail: nil, id: "settings.history") { screen = .history }
            groupButton("theme.title", detail: nil, id: "settings.theme") { screen = .theme }
            groupButton("reminder.advance", detail: advanceDetail, id: "settings.advanceReminders") {
                if !model.hasPro && model.data.sampledFeatures.contains(.advanceReminders) {
                    showsPaywall = true
                } else if model.canScheduleAdvanceReminder {
                    model.requestPremium(.advanceReminders, prompt: $premiumRequest,
                                         locked: { showsPaywall = true }, action: model.enableAdvanceReminders)
                }
            }
            .disabled(!model.canScheduleAdvanceReminder &&
                      (model.hasPro || !model.data.sampledFeatures.contains(.advanceReminders)))
            if model.data.hasMilestone {
                groupButton("share.milestone", detail: nil, id: "settings.milestone") { screen = .milestone }
            }
            groupButton("settings.clearMeal", detail: nil, id: "settings.clearMeal") { confirmingClear = true }
            if let mail = URL(string: "mailto:2522855586@qq.com?subject=Dinner%20Prep%20" + feedbackVersion + "%20Feedback") {
                Link(destination: mail) {
                    DetailRow(title: L.t("settings.feedback"), detail: "2522855586@qq.com", value: "›")
                }
                .buttonStyle(.plain)
                .panel()
                .accessibilityIdentifier("settings.feedback")
            }
            Note(text: L.t("settings.privacy"))
        }
        .alert(L.t("settings.clearTitle"), isPresented: $confirmingClear) {
            Button(L.t("settings.clearMeal"), role: .destructive) {
                model.clearMeal()
                dismiss()
            }
            Button(L.t("action.cancel"), role: .cancel) {}
        } message: {
            Text(L.t("settings.clearHint"))
        }
    }

    private var premiumStatus: String {
        let days = store.entitlement.remainingDays(at: model.now)
        if !store.entitlement.purchasedPro, model.hasPro, days > 0 {
            return L.f(days == 1 ? "store.dayLeft" : "store.daysLeft", days)
        }
        return L.t(store.entitlement.purchasedPro ? "store.oneTime" : "store.settingsBenefit")
    }

    private var advanceDetail: String {
        if model.data.reminder?.advanceMinutes?.isEmpty == false { return L.t("reminder.advanceSet") }
        if !model.hasPro && model.data.sampledFeatures.contains(.advanceReminders) { return L.t("store.title") }
        return L.t(model.canScheduleAdvanceReminder ? "reminder.advanceHint" : "reminder.advanceUnavailable")
    }

    private var feedbackVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private func groupButton(_ title: String, detail: String?, id: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            DetailRow(title: L.t(title), detail: detail, value: "›")
        }
        .buttonStyle(.plain)
        .panel()
        .accessibilityIdentifier(id)
    }

    private var presets: some View {
        Page(L.t("settings.savedPlans"), detail: L.t("presets.subtitle"), close: "action.back",
             closeID: "presets.back", onClose: { screen = .settings }) {
            if !model.data.collections.isEmpty {
                Picker(L.t("presets.collection"), selection: $collectionID) {
                    Text(L.t("presets.defaultCollection")).tag(nil as String?)
                    ForEach(model.data.collections) { collection in
                        Text(verbatim: collection.name).tag(Optional(collection.id))
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("presets.collection")
            }
            let plans = model.data.presets.filter { $0.collectionID == collectionID }
            if plans.isEmpty { Note(text: L.t("presets.empty")) }
            ForEach(Array(plans.enumerated()), id: \.element.id) { index, preset in
                presetRow(preset, index: index, plans: plans)
            }
            Button(L.t("presets.saveMeal")) {
                if model.canAddPreset { screen = .edit(nil) } else { showsPaywall = true }
            }
                .buttonStyle(DinnerButtonStyle(primary: true))
                .disabled(model.timing == nil && model.canAddPreset)
                .accessibilityIdentifier("presets.save")
            Button(L.t("presets.addCollection")) {
                if model.hasPro {
                    editingCollection = nil
                    collectionName = ""
                    namingCollection = true
                } else { showsPaywall = true }
            }
            .buttonStyle(LinkButtonStyle())
            .accessibilityIdentifier("presets.addCollection")
            if let selected = model.data.collections.first(where: { $0.id == collectionID }) {
                Menu(L.t("presets.manageCollection")) {
                    Button(L.t("action.rename")) {
                        editingCollection = selected
                        collectionName = selected.name
                        namingCollection = true
                    }
                    Button(L.t("action.delete"), role: .destructive) {
                        editingCollection = selected
                        removingCollection = true
                    }
                }
                .frame(minHeight: 44)
            }
        }
        .alert(L.t("presets.deleteTitle"), isPresented: $confirmingDelete, presenting: deleting) { preset in
            Button(L.t("action.delete"), role: .destructive) { model.removePreset(preset) }
            Button(L.t("action.cancel"), role: .cancel) {}
        } message: { _ in
            Text(L.t("presets.deleteHint"))
        }
        .alert(L.t(editingCollection == nil ? "presets.addCollection" : "action.rename"),
               isPresented: $namingCollection) {
            TextField(L.t("field.name"), text: $collectionName)
            Button(L.t("action.save")) {
                guard let name = PrepCode.cleanedName(collectionName) else { return }
                if let editingCollection { model.renameCollection(editingCollection, to: name) }
                else if let collection = model.addCollection(name: name) { collectionID = collection.id }
                else { showsPaywall = true }
            }
            .disabled(PrepCode.cleanedName(collectionName) == nil)
            Button(L.t("action.cancel"), role: .cancel) {}
        }
        .alert(L.t("presets.removeCollection"), isPresented: $removingCollection, presenting: editingCollection) { item in
            Button(L.t("action.delete"), role: .destructive) {
                model.removeCollection(item)
                collectionID = nil
            }
            Button(L.t("action.cancel"), role: .cancel) {}
        } message: { _ in
            Text(L.t("presets.removeCollectionHint"))
        }
    }

    private func presetRow(_ preset: MealPreset, index: Int, plans: [MealPreset]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            let result = try? preset.meal.timing()
            DetailRow(title: preset.name, detail: presetDetail(preset, result: result))
            if !preset.meal.prep.isEmpty {
                ForEach(preset.meal.prep) { item in
                    Note(text: L.f("share.item", item.displayName, L.minutes(item.minutes)))
                        .padding(.horizontal, 12)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { presetActions(preset, result: result) }
                VStack(alignment: .leading, spacing: 4) { presetActions(preset, result: result) }
            }
            .padding(.horizontal, 8)
            Menu {
                Button(L.t("action.rename")) { screen = .edit(preset) }
                    .accessibilityIdentifier("presets.rename." + preset.id)
                if index > 0 {
                    Button(L.t("presets.moveUp")) {
                        model.movePreset(preset, beside: plans[index - 1])
                    }
                    .accessibilityIdentifier("presets.up." + preset.id)
                }
                if index < plans.count - 1 {
                    Button(L.t("presets.moveDown")) {
                        model.movePreset(preset, beside: plans[index + 1])
                    }
                    .accessibilityIdentifier("presets.down." + preset.id)
                }
                Button(L.t("action.delete"), role: .destructive) {
                    deleting = preset
                    confirmingDelete = true
                }
                .accessibilityIdentifier("presets.delete." + preset.id)
            } label: {
                Label(L.t("presets.manage"), systemImage: "ellipsis.circle")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .padding(.horizontal, 12)
            .accessibilityIdentifier("presets.manage." + preset.id)
        }
        .padding(.bottom, 5)
        .panel()
    }

    @ViewBuilder private func presetActions(_ preset: MealPreset, result: DinnerMath.Result?) -> some View {
        Button(L.t("presets.use")) {
            if model.applyPreset(preset) { dismiss() }
        }
        .buttonStyle(LinkButtonStyle())
        .accessibilityIdentifier("presets.use." + preset.id)
        if let result {
            Button(L.t("action.share")) { screen = .card(result, preset.meal.prep) }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("presets.share." + preset.id)
        }
    }

    private func presetDetail(_ preset: MealPreset, result: DinnerMath.Result?) -> String? {
        guard let result else { return nil }
        let zone = TimeZone(identifier: preset.meal.zoneID) ?? model.zone
        return L.f("presets.summary", L.time(result.dinner, zone: zone), L.minutes(result.recipe), L.minutes(result.buffer))
    }

    private var themes: some View {
        Page(L.t("theme.title"), close: "action.back", closeID: "theme.back",
             onClose: { screen = .settings }) {
            ForEach(DinnerTheme.allCases) { theme in
                Button {
                    if theme == .golden { model.setTheme(theme) }
                    else if theme != model.data.theme {
                        model.requestPremium(.theme, prompt: $premiumRequest, locked: { showsPaywall = true }) {
                            model.setTheme(theme)
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 9).fill(theme.accent).frame(width: 34, height: 34)
                            .accessibilityHidden(true)
                        Text(themeName(theme)).font(.headline)
                        Spacer(minLength: 0)
                        if theme == model.data.theme {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.accentText)
                                .accessibilityLabel(L.t("theme.selected"))
                        }
                    }
                    .padding(10)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panel(fill: theme.tint)
                .accessibilityIdentifier("theme." + theme.rawValue)
                .accessibilityAddTraits(theme == model.data.theme ? .isSelected : [])
            }
        }
    }

    private func themeName(_ theme: DinnerTheme) -> String {
        switch theme {
        case .golden: L.t("theme.golden")
        case .herb: L.t("theme.herb")
        case .plum: L.t("theme.plum")
        }
    }
}

struct PresetEditor: View {
    let preset: MealPreset?
    let onClose: () -> Void
    let onSave: (String) -> Void
    @State private var name: String

    init(preset: MealPreset?, onClose: @escaping () -> Void, onSave: @escaping (String) -> Void) {
        self.preset = preset
        self.onClose = onClose
        self.onSave = onSave
        _name = State(initialValue: preset?.name ?? "")
    }

    var body: some View {
        let clean = PrepCode.cleanedName(name)
        Page(L.t(preset == nil ? "presets.saveMeal" : "action.rename"), close: "action.cancel",
             closeID: "presetEdit.cancel", onClose: onClose) {
            TextField(L.t("field.name"), text: $name)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("presetEdit.name")
            if !name.isEmpty && clean == nil { Note(text: L.t("field.nameLimit")) }
            Button(L.t("action.save")) { if let clean { onSave(clean) } }
                .buttonStyle(DinnerButtonStyle(primary: true))
                .disabled(clean == nil)
                .accessibilityIdentifier("presetEdit.save")
        }
    }
}
