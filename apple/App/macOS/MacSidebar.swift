import LichtungKit
import SwiftUI

/// Seitenleiste im Mac-Fenster (Spec 2026-12-24 §5): Mini-Monat, „Als Nächstes“,
/// Kalender nach Konto mit Häkchen (nur auf diesem Gerät) und „Anfragen“.
struct MacSidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let d = model.selectedDay
        List {
            Section {
                MiniMonthView(year: d.year, month: d.month)
                    .pageMotion(.month(d), nudgeAxis: .vertical, clips: true)
                    .padding(.vertical, 4)
            }
            Section("Als Nächstes") {
                TimelineView(.everyMinute) { context in
                    NextUpSummary(now: context.date)
                }
            }
            ForEach(accountGroups, id: \.account.id) { group in
                Section(group.account.name) {
                    ForEach(group.calendars) { calendar in
                        CalendarToggleRow(calendar: calendar)
                    }
                }
            }
            Section {
                Button { model.invitationsListRequests += 1 } label: {
                    HStack {
                        Text("Anfragen")
                        Spacer()
                        let count = model.invitations.badgeCount
                        if count > 0 {
                            Text(verbatim: "\(count)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Theme.onLight)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Theme.light))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
    }

    /// Sichtbare Kalender (ohne die in den Einstellungen ausgeblendeten) nach Konto.
    private var accountGroups: [(account: Account, calendars: [CalendarInfo])] {
        let calendars = model.state.calendars.values.filter { !$0.hidden }.sorted { $0.position < $1.position }
        let byAccount = Dictionary(grouping: calendars, by: \.accountId)
        return byAccount.compactMap { id, list in
            model.state.accounts[id].map { (account: $0, calendars: list) }
        }
        .sorted { ($0.calendars.first?.position ?? 0) < ($1.calendars.first?.position ?? 0) }
    }
}

/// Titel des nächsten Termins, Satz dazu und die Lücke danach.
private struct NextUpSummary: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        let today = model.occurrences(from: model.today, days: 1)
        if let next = TodayTimeline.next(today, now: now, calendar: model.calendar) {
            Button { model.highlight(next.occurrence) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(next.occurrence.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text1)
                        .lineLimit(2)
                    Text(next.sentence)
                        .foregroundStyle(Theme.text2)
                    if let after = gapAfter(next.occurrence, in: model.busyOccurrences(from: model.today, days: 1)) {
                        Text(after).foregroundStyle(Theme.text2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Text("Heute nichts mehr").foregroundStyle(Theme.text2)
        }
    }

    /// „Danach frei bis 13:00“, „Danach frei“ (bis zum Abend).
    private func gapAfter(_ occ: Occurrence, in occurrences: [Occurrence]) -> String? {
        let gaps = FreeTime.gaps(occurrences, on: model.today, now: now, calendar: model.calendar)
        guard let gap = gaps.first(where: { $0.start == occ.end }) else { return nil }
        return gap.isOpenEnded ? "Danach frei" : "Danach frei bis \(DayGridView.clockText(gap.end, calendar: model.calendar))"
    }
}

/// Kalender mit Häkchen in seiner Farbe.
private struct CalendarToggleRow: View {
    @Environment(AppModel.self) private var model
    let calendar: CalendarInfo

    var body: some View {
        let shown = !model.locallyHiddenCalendars.contains(calendar.id)
        Toggle(isOn: Binding(get: { shown }, set: { _ in model.toggleLocalVisibility(of: calendar.id) })) {
            Text(calendar.name).lineLimit(1)
        }
        .toggleStyle(.checkbox)
        .tint(model.color(for: calendar.id))
        .accessibilityValue(shown ? "eingeblendet" : "ausgeblendet")
    }
}
