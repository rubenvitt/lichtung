import LichtungKit
import SwiftUI

/// Tab „Kalender“ (Spec 2026-12-24 §6.2): Tag, 3 Tage oder Monat mit Tagesliste.
struct PhoneCalendarView: View {
    @Environment(AppModel.self) private var model

    enum Mode: String, CaseIterable, Identifiable {
        case day, threeDays, month
        var id: String { rawValue }

        /// Frühere Werte: „Woche“ wird „3 Tage“, „Liste“ wird „Monat“.
        init?(rawValue: String) {
            switch rawValue {
            case "day": self = .day
            case "threeDays", "week": self = .threeDays
            case "month", "list": self = .month
            default: return nil
            }
        }

        var label: String {
            switch self {
            case .day: "Tag"
            case .threeDays: "3 Tage"
            case .month: "Monat"
            }
        }
    }

    /// Gemerkt unter dem alten Schlüssel, damit die frühere Wahl übernommen wird.
    @AppStorage("phoneViewMode") private var mode: Mode = .day

    var body: some View {
        let day = model.selectedDay
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 8) {
                    Picker("Ansicht", selection: $mode.animation(.snappy)) {
                        ForEach(Mode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if mode == .day {
                        DayTickerView()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .background(Theme.shade)
            }
            .navigationTitle("\(MonthTitle.monthName(day.month)) \(String(day.year))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !isShowingToday {
                        Button("Heute") { model.goToToday() }
                    }
                }
            }
            .background(Theme.shade)
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .day:
            DayGridView(start: model.selectedDay, dayCount: 1, showsHeader: false)
                .gesture(swipe(days: 1))
        case .threeDays:
            DayGridView(start: model.selectedDay, dayCount: 3)
                .gesture(swipe(days: 3))
        case .month:
            PhoneMonthView { mode = .day }
        }
    }

    private var isShowingToday: Bool {
        let today = model.today
        switch mode {
        case .day: return model.selectedDay == today
        case .threeDays:
            let offset = model.selectedDay.days(until: today)
            return offset >= 0 && offset < 3
        case .month: return model.selectedDay.year == today.year && model.selectedDay.month == today.month
        }
    }

    /// Nur ein klar waagerechter Wisch blättert; senkrecht scrollt (LIC-65).
    private func swipe(days: Int) -> some Gesture {
        DragGesture(minimumDistance: 40).onEnded { value in
            guard let step = SwipeStep.horizontal(dx: value.translation.width, dy: value.translation.height) else { return }
            model.page(days: step * days)
        }
    }
}

/// Kompakter Monat mit Farbpunkten, darunter die Termine des gewählten Tages.
struct PhoneMonthView: View {
    @Environment(AppModel.self) private var model
    /// Doppeltipp auf einen Tag: in die Tagesansicht.
    let openDay: @MainActor () -> Void

    var body: some View {
        let selected = model.selectedDay
        let weeks = MonthGrid.weeks(year: selected.year, month: selected.month)
        let days = weeks.flatMap { $0 }
        let occurrences = model.occurrences(from: days[0], days: days.count)
        let agenda = AgendaBuilder.days(occurrences, from: selected, days: 1, today: model.today, calendar: model.calendar,
                                        includeEmpty: true)
        VStack(spacing: 0) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(QuickEntryPreview.weekdayShort, id: \.self) { wd in
                        Text(wd)
                            .font(.caption)
                            .foregroundStyle(Theme.text2)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 4)
                    }
                }
                ForEach(weeks, id: \.first) { week in
                    GridRow {
                        ForEach(week, id: \.self) { day in
                            dayCell(day, inMonth: day.month == selected.month, occurrences: occurrences)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .gesture(DragGesture(minimumDistance: 40).onEnded { value in
                guard let step = SwipeStep.vertical(dx: value.translation.width, dy: value.translation.height)
                    ?? SwipeStep.horizontal(dx: value.translation.width, dy: value.translation.height) else { return }
                model.selectedDay = LocalDate(year: selected.year, month: selected.month, day: 1).adding(months: step)
            })
            Divider().padding(.top, 6)
            List {
                Section(TodayView.dateLine(selected)) {
                    let items = agenda.first?.items ?? []
                    if items.isEmpty {
                        Text("Nichts geplant").foregroundStyle(Theme.text2)
                    }
                    ForEach(items) { item in
                        Button { model.open(item.occurrence) } label: {
                            HStack(spacing: 12) {
                                Text(item.timeText.components(separatedBy: "–").first ?? item.timeText)
                                    .font(Theme.digits(.subheadline))
                                    .foregroundStyle(Theme.text2)
                                    .frame(width: 64, alignment: .leading)
                                CalendarDot(color: model.color(for: item.occurrence.calendarId), size: 10)
                                Text(item.occurrence.title)
                                    .foregroundStyle(Theme.text1)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if item.occurrence.details.selfStatus == .needsAction {
                                    Text("Einladung").font(.caption).foregroundStyle(Theme.text2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu { OccurrenceMenu(occurrence: item.occurrence) }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func dayCell(_ day: LocalDate, inMonth: Bool, occurrences: [Occurrence]) -> some View {
        let ticker = DayTicker.day(day, touching: occurrences, today: model.today, calendar: model.calendar)
        let isToday = day == model.today
        let isSelected = day == model.selectedDay
        return VStack(spacing: 3) {
            Text(verbatim: "\(day.day)")
                .font(Theme.digits(.body, weight: isToday || isSelected ? .semibold : .regular))
                .foregroundStyle(isToday ? Theme.onLight : (inMonth ? (ticker.isWeekend ? Theme.text2 : Theme.text1) : Theme.text3))
                .frame(width: 32, height: 32)
                .background {
                    if isToday {
                        Circle().fill(Theme.light)
                    } else if isSelected {
                        Circle().strokeBorder(Theme.text1, lineWidth: 1.5)
                    }
                }
            HStack(spacing: 2) {
                ForEach(inMonth ? Array(ticker.calendarIds.prefix(3)) : [], id: \.self) { id in
                    Circle().fill(model.color(for: id)).frame(width: 5, height: 5)
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity, minHeight: 46)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            model.focus(day)
            openDay()
        }
        .onTapGesture { model.focus(day) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(TodayView.dateLine(day)), \(ticker.calendarIds.isEmpty ? "keine Termine" : "mit Terminen")")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
