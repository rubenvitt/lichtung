import LichtungKit
import SwiftUI

/// Blatt „Neuer Termin“ am iPhone (Spec 2026-12-24 §6.4): oben der Satz,
/// darunter Titel und Zeit, Überschneidungen mit freien Alternativen
/// (`QuickEntryConflicts`), Kalender und „Ort, Link, Wiederholung und Notiz“.
struct NewEventSheet: View {
    enum Result {
        /// Angelegt oder abgebrochen.
        case done
        /// Im Editor weiter, mit dem bisher Erkannten.
        case editor(QuickEntry)
    }

    @Environment(AppModel.self) private var model
    let finished: (Result) -> Void

    @State private var text = ""
    /// Beginn aus einem Vorschlag; gilt, bis sich der Satz ändert.
    @State private var overrideStart: Date?
    @FocusState private var focused: Bool
    /// Dauer, wenn der Satz keine nennt (LIC-53, `NewEventDuration`).
    @AppStorage(NewEventDuration.storageKey) private var storedMinutes = 0

    private var choices: [CalendarChoice] {
        model.writableCalendars.map { CalendarChoice(id: $0.id, name: $0.name) }
    }

    private func entry(now: Date) -> QuickEntry {
        var entry = QuickEntryParser(timeZone: model.timeZone, defaultDurationMinutes: NewEventDuration.minutes(stored: storedMinutes),
                                     calendars: choices).parse(text, now: now)
        if let overrideStart, case let .timed(start, end) = entry.timing {
            entry.timing = .timed(start: overrideStart, end: overrideStart.addingTimeInterval(end.timeIntervalSince(start)))
        }
        return entry
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let now = Date()
        let entry = entry(now: now)
        let preview = QuickEntryPreview(entry, now: now, timeZone: model.timeZone, calendars: choices)
        let calendarId = entry.calendarID ?? model.defaultCalendarId
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Zahnarzt Do 14 Uhr /privat", text: $text, axis: .vertical)
                        .font(.title3)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(create)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background.secondary))
                        .accessibilityLabel("Neuer Termin als Satz")
                    if !isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preview.title)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(Theme.text1)
                            Text(whenText(entry, preview: preview, now: now))
                                .foregroundStyle(Theme.text1)
                                .monospacedDigit()
                            if let recurrence = preview.recurrence {
                                Text(recurrence).foregroundStyle(Theme.text2)
                            }
                            if let location = preview.location {
                                Text(location).foregroundStyle(Theme.text2)
                            }
                        }
                        conflictSection(entry, now: now)
                        VStack(spacing: 0) {
                            Divider()
                            HStack {
                                Text("Kalender")
                                Spacer()
                                if let calendarId {
                                    CalendarDot(color: model.color(for: calendarId), size: 9)
                                }
                                Text(preview.calendarName ?? calendarId.flatMap { model.state.calendars[$0]?.name } ?? "Kein Kalender")
                                    .foregroundStyle(Theme.text2)
                            }
                            .frame(minHeight: 46)
                            .accessibilityElement(children: .combine)
                            Divider()
                        }
                    }
                    Button("Ort, Link, Wiederholung und Notiz") { finished(.editor(entry)) }
                        .font(.body)
                }
                .padding(16)
            }
            .navigationTitle("Neuer Termin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { finished(.done) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Eintragen", action: create)
                        .fontWeight(.semibold)
                        .disabled(isEmpty)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { focused = true }
        .onChange(of: text) { overrideStart = nil }
    }

    /// Zeit als Satz („Donnerstag, 14:00 bis 15:00“), ohne Zeit die Vorschau („Tag offen“).
    private func whenText(_ entry: QuickEntry, preview: QuickEntryPreview, now: Date) -> String {
        if case let .timed(start, end) = entry.timing {
            return AgendaBuilder.sentence(from: start, to: end, allDay: false, today: model.today, calendar: model.calendar)
        }
        return preview.when
    }

    @ViewBuilder
    private func conflictSection(_ entry: QuickEntry, now: Date) -> some View {
        if case let .timed(start, end) = entry.timing {
            let day = LocalDate(start, calendar: model.calendar)
            let occurrences = model.busyOccurrences(from: day.adding(days: -1), days: 16)
            let result = QuickEntryConflicts.check(start: start, end: end, occurrences: occurrences, calendar: model.calendar, now: now)
            if let message = result.message {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .foregroundStyle(Color(light: 0x8E2B22, dark: 0xF2A097))
                    if !result.suggestions.isEmpty {
                        Text("Frei wäre").font(.subheadline).foregroundStyle(Theme.text2)
                        HStack(spacing: 8) {
                            ForEach(result.suggestions, id: \.self) { suggestion in
                                Button(suggestionText(suggestion, relativeTo: day)) { overrideStart = suggestion }
                                    .buttonStyle(.bordered)
                                    .tint(Theme.text1)
                            }
                        }
                    }
                }
            }
        }
    }

    /// „15:00“ am selben Tag, sonst „Mo 11:00“.
    private func suggestionText(_ date: Date, relativeTo day: LocalDate) -> String {
        let other = LocalDate(date, calendar: model.calendar)
        let clock = DayGridView.clockText(date, calendar: model.calendar)
        return other == day ? clock : "\(QuickEntryPreview.weekdayShort[other.weekday.rawValue - 1]) \(clock)"
    }

    private func create() {
        guard !isEmpty else { return }
        let entry = entry(now: Date())
        text = ""
        Task { await model.create(from: entry) }
        finished(.done)
    }
}
