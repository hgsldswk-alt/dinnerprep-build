import Charts
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dinnerTheme) private var theme
    @State private var premiumRequest: PremiumRequest?
    @State private var showsAll = false
    @State private var showsChart = false
    @State private var exporting = false
    @State private var payload: SharePayload?
    @State private var exportFailed = false

    let onClose: () -> Void
    let onUpgrade: () -> Void

    private var history: [CookingDay] {
        model.data.cookingHistory(at: model.now, calendar: model.calendar, full: showsAll)
    }

    var body: some View {
        Page(L.t("history.title"), detail: L.t(showsAll ? "history.all" : "store.recentHistory"),
             close: "action.back", closeID: "history.back", onClose: onClose) {
            Button(L.t(showsAll ? "store.recentHistory" : "history.all")) {
                if showsAll {
                    showsAll = false
                } else {
                    model.requestPremium(.fullHistory, prompt: $premiumRequest, locked: onUpgrade) {
                        if model.usePremiumFeature(.fullHistory) { showsAll = true }
                    }
                }
            }
            .buttonStyle(DinnerButtonStyle())
            .disabled(model.data.days.isEmpty)
            .accessibilityIdentifier("history.range")
            Button(L.t(showsChart ? "history.hideChart" : "history.chart")) {
                if showsChart {
                    showsChart = false
                } else {
                    model.requestPremium(.charts, prompt: $premiumRequest, locked: onUpgrade) {
                        if model.usePremiumFeature(.charts) { showsChart = true }
                    }
                }
            }
            .buttonStyle(DinnerButtonStyle())
            .disabled(model.data.days.isEmpty)
            .accessibilityIdentifier("history.chart")
            if showsChart { chart }
            if history.isEmpty {
                Note(text: L.t("history.empty"))
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(history, id: \.key) { item in
                        if item != history.first { Divider() }
                        DetailRow(title: formattedDay(item.key), detail: L.t("history.cooked"))
                    }
                }
                .panel()
            }
            Button(L.t("history.export")) {
                model.requestPremium(.historyExport, prompt: $premiumRequest, locked: onUpgrade) {
                    Task { await export() }
                }
            }
            .buttonStyle(DinnerButtonStyle())
            .disabled(exporting || model.data.days.isEmpty)
            .accessibilityIdentifier("history.export")
            if exportFailed { Note(text: L.t("share.failed")) }
            ShareTestNotice()
        }
        .premiumPrompt($premiumRequest)
        .modifier(SharePresentation(payload: $payload, onCompletion: { completed in
            if completed { model.usePremiumFeature(.historyExport) }
        }))
    }

    private var chart: some View {
        let months = Dictionary(grouping: model.data.days) { String($0.key.prefix(7)) }
        let entries = months.keys.sorted().suffix(12)
        return VStack(alignment: .leading, spacing: 10) {
            Text(L.t("history.chart")).font(.headline)
            Note(text: L.t("history.chartDetail"))
            Chart(Array(entries), id: \.self) { month in
                let count = months[month]?.count ?? 0
                BarMark(x: .value(L.t("history.month"), month),
                        y: .value(L.t("history.count"), count))
                    .foregroundStyle(theme.accentText)
                    .accessibilityLabel(Text(verbatim: month))
                    .accessibilityValue(Text(verbatim: String(count)))
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3))
            }
            .frame(height: 170)
        }
        .padding(14)
        .panel(fill: theme.tint)
    }

    private func formattedDay(_ key: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = model.calendar
        formatter.timeZone = model.zone
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: key) else { return key }
        return L.day(date, relativeTo: model.now, calendar: model.calendar)
    }

    private func export() async {
        guard !exporting else { return }
        exporting = true
        defer { exporting = false }
        exportFailed = false
        model.shareBegan()
        let lines = model.data.cookingHistory(at: model.now, calendar: model.calendar, full: true)
            .map { $0.key + ",1" }
        let csv = (["date,cooked"] + lines).joined(separator: "\r\n") + "\r\n"
        do {
            let file = try await ShareFile.create(Data(csv.utf8), name: "dinner-prep-history.csv")
            guard model.hasPro || !model.data.sampledFeatures.contains(.historyExport) else {
                ShareFile.remove(file)
                onUpgrade()
                return
            }
            if model.test {
                model.usePremiumFeature(.historyExport)
                ShareFile.remove(file)
                model.shareFinished(completed: true)
            } else { payload = SharePayload(file: file) }
        } catch {
            exportFailed = true
        }
    }
}
