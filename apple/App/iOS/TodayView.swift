import LichtungKit
import SwiftUI

/// Tab „Heute“ (Spec 2026-12-24 §6.1): oben „Als Nächstes“, darunter die
/// Zeitleiste mit freien Zeiten und Jetzt-Linie, danach morgen und übermorgen.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    /// Einmal zur Jetzt-Linie scrollen, nicht bei jedem neuen Stand.
    @State private var didScroll = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
        .navigationTitle("Heute")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarTitleDisplayMode(.large)
        .background(Theme.shade)
        .refreshable { await model.refresh() }
    }

    private func content(now: Date) -> some View {
        let today = LocalDate(now, calendar: model.calendar)
        let occurrences = model.occurrences(from: today, days: 3)
        let sections = TodayTimeline.sections(occurrences, busy: model.busyOccurrences(from: today, days: 1), now: now, calendar: model.calendar)
        let next = TodayTimeline.next(occurrences, now: now, calendar: model.calendar)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(Self.dateLine(today))
                        .font(.title3)
                        .foregroundStyle(Theme.text2)
                        .padding(.bottom, 14)
                    if let next {
                        NextUpPanel(next: next)
                            .padding(.bottom, 10)
                    }
                    ForEach(sections) { section in
                        if let heading = section.heading {
                            Text(heading)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Theme.text1)
                                .padding(.top, 22)
                                .padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(section.rows) { row in
                            rowView(row, nextId: next?.occurrence.id, now: now)
                                .id("\(section.id)#\(row.id)")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .onAppear {
                guard !didScroll else { return }
                didScroll = true
                proxy.scrollTo("\(today)#now", anchor: UnitPoint(x: 0, y: 0.3))
            }
        }
    }

    /// „Dienstag, 10. November“
    static func dateLine(_ day: LocalDate) -> String {
        "\(QuickEntryPreview.weekdayLong[day.weekday.rawValue - 1]), \(day.day). \(MonthTitle.monthName(day.month))"
    }

    @ViewBuilder
    private func rowView(_ row: TimelineRow, nextId: String?, now: Date) -> some View {
        switch row {
        case let .allDay(item):
            AllDayLine(item: item)
        case let .event(item, isPast):
            EventLine(item: item, isPast: isPast, showsJoin: item.occurrence.id == nextId, now: now)
        case let .gap(gap):
            GapLine(gap: gap)
        case let .now(date):
            HStack(spacing: 8) {
                Text(DayGridView.clockText(date, calendar: model.calendar))
                    .font(Theme.digits(.footnote, weight: .semibold))
                    .foregroundStyle(Theme.sun)
                    .frame(width: 58, alignment: .trailing)
                Circle().fill(Theme.sun).frame(width: 8, height: 8)
                Rectangle().fill(Theme.sun).frame(height: 1.5)
            }
            .frame(height: 22)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Jetzt, \(DayGridView.clockText(date, calendar: model.calendar))")
        }
    }
}

/// Fläche „Als Nächstes“ in der Kalenderfarbe getönt.
private struct NextUpPanel: View {
    @Environment(AppModel.self) private var model
    let next: NextUp

    var body: some View {
        let occ = next.occurrence
        let color = model.color(for: occ.calendarId)
        let ink = Theme.eventInk(color)
        let calendarName = model.state.calendars[occ.calendarId]?.name
        Button { model.open(occ) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(next.sentence)
                    .font(.subheadline.weight(.semibold))
                Text(occ.title)
                    .font(.title2.weight(.bold))
                    .lineLimit(2)
                Text([AgendaBuilder.timeText(occ, calendar: model.calendar).replacingOccurrences(of: "–", with: " bis "), calendarName]
                    .compactMap { $0 }.joined(separator: ", "))
                    .font(.subheadline)
                    .monospacedDigit()
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.eventFill(color)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Öffnet den Termin")
    }
}

/// Ganztägiger Termin oben im Tag.
struct AllDayLine: View {
    @Environment(AppModel.self) private var model
    let item: AgendaItem

    var body: some View {
        let occ = item.occurrence
        let color = model.color(for: occ.calendarId)
        Button { model.open(occ) } label: {
            HStack(spacing: 12) {
                Text("ganztägig")
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(Theme.text2)
                    .frame(width: 58, alignment: .trailing)
                Text(occ.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.eventInk(color))
                    // Lange Titel brechen um, statt abgeschnitten zu werden.
                    .lineLimit(2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.eventFill(color)))
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Zeile eines Termins: Uhrzeit (Ende klein darunter), Farbpunkt, Titel, Kalender oder Ort.
struct EventLine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let item: AgendaItem
    let isPast: Bool
    /// Beim nächsten Termin „Mit … beitreten“.
    let showsJoin: Bool
    let now: Date

    var body: some View {
        let occ = item.occurrence
        let color = model.color(for: occ.calendarId)
        let parts = item.timeText.components(separatedBy: "–")
        let calendarName = model.state.calendars[occ.calendarId]?.name
        let subtitle = [occ.details.location?.isEmpty == false ? occ.details.location : nil, calendarName].compactMap { $0 }.first
        let join = showsJoin && !isPast ? VideoLinkDetector.detect(in: occ.details) : nil
        let invites = InvitationActions.isInvitation(occ) && model.canRespond(occ) && occ.details.selfStatus == .needsAction
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(parts.first ?? item.timeText)
                    .font(Theme.digits(.subheadline))
                    .foregroundStyle(isPast ? Theme.text2 : Theme.text1)
                if parts.count > 1 {
                    Text(parts[1])
                        .font(Theme.digits(.caption))
                        .foregroundStyle(Theme.text2)
                }
            }
            .frame(width: 58, alignment: .trailing)
            .padding(.top, 2)
            Circle()
                .fill(color.opacity(isPast ? 0.4 : 1))
                .frame(width: 10, height: 10)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(occ.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isPast ? Theme.text2 : Theme.text1)
                    .strikethrough(occ.details.status == .cancelled)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                }
                if let join {
                    Button { JoinButton.join(join, with: openURL) } label: {
                        Label("Mit \(join.provider.displayName) beitreten", systemImage: "video.fill")
                    }
                    .buttonStyle(Theme.PrimaryButtonStyle())
                    .padding(.top, 6)
                }
                if invites {
                    InvitationDetailButtons(occurrence: occ, current: InvitationResponse(model.responseStatus(occ) ?? occ.details.selfStatus))
                        .padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { model.open(occ) }
        .contextMenu { OccurrenceMenu(occurrence: occ) }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isPast ? "vorbei" : (occ.isRunning(now: now) ? "läuft gerade" : ""))
        .accessibilityAddTraits(.isButton)
    }
}

/// Freie Zeit: gestrichelte Zeile mit Text, rechts „Eintragen“.
private struct GapLine: View {
    @Environment(AppModel.self) private var model
    let gap: FreeGap

    var body: some View {
        Button {
            model.newEvent(on: LocalDate(gap.start, calendar: model.calendar),
                           at: LocalDateTime(QuickEntryConflicts.roundUpToHalfHour(gap.start, calendar: model.calendar), calendar: model.calendar))
        } label: {
            HStack(spacing: 12) {
                Color.clear.frame(width: 58, height: 1)
                HStack {
                    Text(FreeTime.label(gap, calendar: model.calendar))
                        .foregroundStyle(Theme.text2)
                    Spacer(minLength: 8)
                    Text("Eintragen")
                        .foregroundStyle(Theme.text1)
                        .fontWeight(.medium)
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.gapLine, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(FreeTime.label(gap, calendar: model.calendar))
        .accessibilityHint("Trägt hier einen Termin ein")
    }
}
