import LichtungKit
import SwiftUI

/// Tab „Kalender“ (Spec 2026-12-24 §6.2): Tag, 3 Tage, Monat mit Tagesliste
/// oder die endlose Liste ab heute.
struct PhoneCalendarView: View {
    @Environment(AppModel.self) private var model

    enum Mode: String, CaseIterable, Identifiable {
        case day, threeDays, month, list
        var id: String { rawValue }

        /// Frühere Werte: „Woche“ wird „3 Tage“.
        init?(rawValue: String) {
            switch rawValue {
            case "day": self = .day
            case "threeDays", "week": self = .threeDays
            case "month": self = .month
            case "list": self = .list
            default: return nil
            }
        }

        var label: String {
            switch self {
            case .day: "Tag"
            case .threeDays: "3 Tage"
            case .month: "Monat"
            case .list: "Liste"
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
                .pageMotion(.day(model.selectedDay, scope: 0)) { model.page(days: $0) }
        case .threeDays:
            DayGridView(start: model.selectedDay, dayCount: 3)
                .pageMotion(.day(model.selectedDay, scope: 1)) { model.page(days: $0 * 3) }
        case .month:
            PhoneMonthView { withAnimation(.snappy) { mode = .day } }
        case .list:
            AgendaView()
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
        // Der ausgewählte Tag folgt dem obersten Tag der Liste.
        case .list: return model.selectedDay == today
        }
    }
}

/// Kompakter Monat mit Farbpunkten, darunter die Termine des gewählten Tages.
struct PhoneMonthView: View {
    @Environment(AppModel.self) private var model
    /// Doppeltipp auf einen Tag: in die Tagesansicht.
    let openDay: @MainActor () -> Void

    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let selected = model.selectedDay
        let weeks = MonthGrid.weeks(year: selected.year, month: selected.month)
        let days = weeks.flatMap { $0 }
        let occurrences = model.occurrences(from: days[0], days: days.count)
        let agenda = AgendaBuilder.days(occurrences, from: selected, days: 1, today: model.today, calendar: model.calendar,
                                        includeEmpty: true)
        let items = agenda.first?.items ?? []
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(QuickEntryPreview.weekdayShort, id: \.self) { wd in
                    Text(wd)
                        .font(.caption)
                        .foregroundStyle(Theme.text2)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            // Ziehen: Der Monat folgt dem Finger, nach oben oder links blättert vor.
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(weeks, id: \.first) { week in
                    GridRow {
                        ForEach(week, id: \.self) { day in
                            dayCell(day, inMonth: day.month == selected.month, occurrences: occurrences)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .pageMotion(.month(selected), axes: .both, nudgeAxis: .vertical, clips: true) { step in
                model.selectedDay = LocalDate(year: selected.year, month: selected.month, day: 1).adding(months: step)
            }
            Rectangle().fill(Theme.line).frame(height: 0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(TodayView.dateLine(selected))
                        .font(.headline)
                        .foregroundStyle(Theme.text1)
                        .padding(.top, 14)
                        .padding(.bottom, 6)
                        .accessibilityAddTraits(.isHeader)
                    if items.isEmpty {
                        Text("Nichts geplant")
                            .foregroundStyle(Theme.text2)
                            .padding(.vertical, 8)
                    }
                    ForEach(items) { item in
                        if DayGridView.isAllDayRow(item.occurrence) {
                            AllDayLine(item: item)
                        } else {
                            EventLine(item: item, isPast: item.occurrence.end < Date(), showsJoin: false, now: Date())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Anderer Tag: die Liste blendet weich über.
                .id(selected)
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: selected)
        }
        .background(Theme.shade)
    }

    /// Ring des gewählten Tags; gleitet beim Tippen zum neuen Tag.
    private var selectionRing: some View {
        Circle()
            .strokeBorder(Theme.text1, lineWidth: 1.5)
            .matchedGeometryEffect(id: "selection", in: selection)
    }

    private func dayCell(_ day: LocalDate, inMonth: Bool, occurrences: [Occurrence]) -> some View {
        let ticker = DayTicker.day(day, touching: occurrences, today: model.today, calendar: model.calendar)
        let isToday = day == model.today
        let isSelected = day == model.selectedDay
        return VStack(spacing: 3) {
            Text(verbatim: "\(day.day)")
                .font(Theme.digits(.body, weight: isToday || isSelected ? .semibold : .regular))
                .foregroundStyle(isToday ? Theme.onLight : (inMonth ? Theme.text1 : Theme.text3))
                .frame(width: 32, height: 32)
                .background {
                    if isToday {
                        Circle().fill(Theme.light)
                    }
                    if isSelected && !isToday {
                        selectionRing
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
        .onTapGesture {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { model.focus(day) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(TodayView.dateLine(day)), \(ticker.calendarIds.isEmpty ? "keine Termine" : "mit Terminen")")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
