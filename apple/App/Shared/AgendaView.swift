import LichtungKit
import SwiftUI

/// Endlose Terminliste: Sie öffnet bei heute, nach oben liegen die vergangenen
/// Tage, nach unten die kommenden. Am Rand wächst der Ausschnitt nach
/// (`AgendaWindow.grown`), beim Zurückscrollen bleibt die Stelle stehen,
/// weil die Scroll-Position am obersten Tag hängt. Der ausgewählte Tag folgt
/// dem obersten sichtbaren Tag (Titel, „Heute“-Knopf); springt er von außen
/// (Heute, ⌘←/⌘→, Mini-Monat), springt die Liste mit.
struct AgendaView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var window: AgendaWindow?
    /// Oberster sichtbarer Tag; gesetzt scrollt die Liste dorthin.
    @State private var position: LocalDate?
    /// Leerer Tag, der als Sprungziel trotzdem in der Liste steht.
    @State private var target: LocalDate?
    /// Ränder, hinter denen auch nach langem Suchen nichts mehr kam.
    @State private var exhausted: Set<AgendaWindow.Edge> = []
    /// Erst nach dem Sprung zu heute laden die Ränder nach und folgt die Auswahl.
    @State private var ready = false

    var body: some View {
        ScrollView {
            if let window {
                AgendaDays(window: window, anchor: target, exhausted: exhausted, reachEdge: grow)
            }
        }
        .scrollPosition(id: $position, anchor: .top)
        // Grund wie Kopf und Leiste (Spec §4), nicht das Weiß bzw. Schwarz des Systems.
        .background(Theme.shade)
        .onAppear(perform: start)
        .onChange(of: position) { _, day in
            guard ready, let day, day != model.selectedDay else { return }
            model.selectedDay = day
        }
        .onChange(of: model.selectedDay) { _, day in
            if day != position { jump(to: day) }
        }
        .onChange(of: model.todayRequests) { jump(to: model.today) }
    }

    /// Öffnet bei heute, mit frischem Ausschnitt.
    private func start() {
        let today = model.today
        ready = false
        exhausted = []
        target = nil
        window = AgendaWindow(around: today)
        if model.selectedDay != today { model.focus(today) }
        position = today
        // Ein Durchlauf später steht die Liste; dann den Sprung festhalten.
        DispatchQueue.main.async {
            position = today
            DispatchQueue.main.async { ready = true }
        }
    }

    private func jump(to day: LocalDate) {
        guard let current = window else { return }
        let near = position.map { abs($0.days(until: day)) <= 31 } ?? false
        if !current.contains(day) {
            window = AgendaWindow(around: day)
            exhausted = []
        }
        target = day
        DispatchQueue.main.async {
            if near && !reduceMotion {
                withAnimation(.snappy) { position = day }
            } else {
                position = day
            }
        }
    }

    /// Am Rand angekommen: Ausschnitt verlängern, bis wieder Termine kommen.
    private func grow(_ edge: AgendaWindow.Edge) {
        guard ready, let current = window, !exhausted.contains(edge) else { return }
        let result = current.grown(edge) { span in
            !model.occurrences(from: span.start, days: span.count).isEmpty
        }
        window = result.window
        // Ohne Stand (erster Start) ist leer kein Ende.
        if result.exhausted && !model.state.events.isEmpty { exhausted.insert(edge) }
    }
}

/// Die Tage des Ausschnitts. Eigene Ansicht, damit Scrollen (Position,
/// ausgewählter Tag) die Liste nicht neu rechnet.
private struct AgendaDays: View {
    @Environment(AppModel.self) private var model
    let window: AgendaWindow
    let anchor: LocalDate?
    let exhausted: Set<AgendaWindow.Edge>
    let reachEdge: @MainActor (AgendaWindow.Edge) -> Void

    var body: some View {
        let occurrences = model.occurrences(from: window.start, days: window.dayCount)
        let sections = AgendaBuilder.days(
            occurrences, from: window.start, days: window.dayCount, today: model.today, calendar: model.calendar, anchor: anchor
        )
        VStack(spacing: 0) {
            edge(.past)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    AgendaDaySection(section: section)
                }
            }
            .scrollTargetLayout()
            edge(.future)
        }
    }

    /// Rand der Liste: sichtbar geworden, lädt er nach; ist dort nichts mehr, steht es da.
    @ViewBuilder
    private func edge(_ edge: AgendaWindow.Edge) -> some View {
        if exhausted.contains(edge) {
            Text(edge == .past ? "Davor keine Termine" : "Danach keine Termine")
                .font(.footnote)
                .foregroundStyle(Theme.text2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        } else {
            Color.clear
                .frame(height: 1)
                .onScrollVisibilityChange(threshold: 0.01) { visible in
                    if visible { reachEdge(edge) }
                }
        }
    }
}

/// Ein Tag der Liste: Kopf, darunter seine Termine.
private struct AgendaDaySection: View {
    @Environment(AppModel.self) private var model
    let section: AgendaDay

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AgendaSectionHeader(section: section)
                .padding(.horizontal, 16)
                .padding(.top, 10)
            if section.items.isEmpty {
                Label("Nichts geplant", systemImage: "leaf")
                    .font(.callout)
                    .foregroundStyle(Theme.text2)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
            }
            ForEach(section.items) { item in
                AgendaRow(item: item)
                    .contentShape(Rectangle())
                    .modifier(OccurrenceTap(occurrence: item.occurrence)) // LIC-24
                    .contextMenu { OccurrenceMenu(occurrence: item.occurrence) }
                    .background(rowBackground(item.occurrence))
                    .padding(.horizontal, 8)
            }
        }
        .padding(.bottom, 6)
    }

    /// Markierter Termin (Mac, LIC-24) hinterlegt; sonst der Grund.
    private func rowBackground(_ occ: Occurrence) -> some View {
        RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
            .fill(model.highlightedOccurrence?.id == occ.id ? Theme.light.opacity(0.12) : Color.clear)
    }
}

/// Kopf eines Tages: große Tageszahl, daneben „Heute, Fr 23.“.
struct AgendaSectionHeader: View {
    let section: AgendaDay

    var body: some View {
        let tint: Color = section.isToday ? Theme.light : Theme.text1
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(section.date.day)")
                .font(Theme.digits(.title2, weight: .bold))
                .foregroundStyle(tint)
            Text(section.heading)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text2)
            Spacer(minLength: 0)
            if !section.items.isEmpty {
                Text(verbatim: "\(section.items.count)")
                    .font(Theme.digits(.caption, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.line))
                    .accessibilityLabel("\(section.items.count) Termine")
            }
        }
        .textCase(nil)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct AgendaRow: View {
    @Environment(AppModel.self) private var model
    let item: AgendaItem

    var body: some View {
        // Jede Minute neu, damit der Zustand (vorbei, läuft) auch bei offener Liste mitgeht.
        TimelineView(.everyMinute) { context in
            row(now: context.date)
        }
    }

    private func row(now: Date) -> some View {
        let occ = item.occurrence
        let color = model.color(for: occ.calendarId)
        // Drei Zustände über die Schrift (Spec §4): vorbei in Text 2, läuft halbfett.
        let state = Theme.state(of: occ, now: now)
        let isPast = state == .past
        return HStack(alignment: .center, spacing: 12) {
            timeColumn(isPast: isPast)
                .frame(width: 52, alignment: .trailing)
            CalendarBar(color: color.opacity(isPast ? 0.4 : 1))
                .frame(height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(occ.title)
                    .font(.body.weight(state == .running ? .semibold : .medium))
                    .foregroundStyle(isPast ? Theme.text2 : Theme.text1)
                    .strikethrough(occ.details.status == .cancelled)
                    .lineLimit(2)
                if state == .running {
                    // VoiceOver hört „läuft gerade“ schon über den Wert der Zeile.
                    Text("Läuft gerade")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.text1)
                        .accessibilityHidden(true)
                }
                if let location = occ.details.location, !location.isEmpty {
                    Label(location, systemImage: "mappin")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            // Videolink: „Beitreten“ kurz vor und während des Termins (LIC-42).
            JoinButton(occurrence: occ)
            if model.state.isPending(occ.eventId) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(Theme.text2)
                    .accessibilityLabel("Noch nicht synchronisiert")
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
        .accessibilityValue(EventBlockView.accessibilityValue(state))
    }

    /// Beginn kräftig, Ende gedämpft darunter („09:00“ / „09:30“); vorbei ganz in Text 2.
    @ViewBuilder
    private func timeColumn(isPast: Bool) -> some View {
        let parts = item.timeText.components(separatedBy: "–")
        if parts.count == 2 {
            VStack(alignment: .trailing, spacing: 1) {
                Text(parts[0])
                    .font(Theme.digits(.subheadline, weight: .semibold))
                    .foregroundStyle(isPast ? Theme.text2 : Theme.text1)
                Text(parts[1])
                    .font(Theme.digits(.caption))
                    .foregroundStyle(Theme.text2)
            }
        } else {
            Text(item.timeText)
                .font(Theme.digits(.caption, weight: .semibold))
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
    }
}

/// Wochenstreifen (Spec §5 iPhone): Mo bis So über die ganze Breite, Farbpunkte
/// je Kalender. Wischen blättert wochenweise, ein Tipp macht den Tag zum Fokus-Tag.
///
/// Virtualisiert über ±100 Jahre (LIC-67): Jede Zelle ist ein Tagesindex
/// (`DayTicker.index(of:)`), gebaut werden nur die sichtbaren. Farbpunkte und
/// Belegung entstehen für einen Ausschnitt um die sichtbaren Zellen
/// (`DayTicker.window`), der beim Wischen nur alle paar Tage neu berechnet wird.
struct DayTickerView: View {
    @Environment(AppModel.self) private var model
    /// Ausschnitt (Indizes) mit Farbpunkten und Belegung; leer bis zur ersten Messung.
    @State private var window: Range<Int> = 0..<0
    /// Sichtbare Zellen. Ein schlichtes Objekt statt `@State`-Wert, damit das
    /// Mitschreiben beim Wischen den Body nicht jedes Mal neu auswertet.
    @State private var visibility = TickerVisibility()

    var body: some View {
        let today = model.today
        let selected = DayTicker.index(of: model.selectedDay)
        // ±100 Jahre um heute und um die Auswahl: Liegt sie (z. B. über den
        // Monat) weiter weg, bleibt auch um sie herum genug Band zum Scrollen.
        let base = DayTicker.indexRange(around: today)
        let around = DayTicker.indexRange(around: model.selectedDay)
        // Beginnt an einem Montag, damit jede Seite eine ganze Woche ist.
        let first = Self.monday(min(base.lowerBound, around.lowerBound))
        let range = first..<max(base.upperBound, around.upperBound)
        let shown = window.isEmpty ? DayTicker.window(current: window, visible: selected...selected) : window
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                TickerStrip(range: range, window: shown, today: today)
            }
            .scrollTargetBehavior(.paging)
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.5) { ids in
                guard let lo = ids.min(), let hi = ids.max() else { return }
                visibility.range = lo...hi
                let next = DayTicker.window(current: window, visible: lo...hi)
                if next != window { window = next }
            }
            .frame(height: TickerCell.height + 8)
            .onAppear { reveal(model.selectedDay, proxy: proxy, animated: false) }
            // Wischen im Raster, Monatsansicht, „Heute“: das Band folgt, auch weit weg.
            .onChange(of: model.selectedDay) { _, day in reveal(day, proxy: proxy, animated: true) }
            .onChange(of: model.todayRequests) { reveal(model.selectedDay, proxy: proxy, animated: true) }
        }
    }

    /// Index des Montags der Woche von `index`.
    private static func monday(_ index: Int) -> Int {
        index - (DayTicker.day(at: index).weekday.rawValue - 1)
    }

    /// Blättert zur Woche des Tages, außer er ist schon zu sehen (Tippen auf eine Zelle).
    private func reveal(_ day: LocalDate, proxy: ScrollViewProxy, animated: Bool) {
        let index = DayTicker.index(of: day)
        if let visible = visibility.range, visible.contains(index) { return }
        // Belegung für das Ziel gleich mitrechnen, nicht erst nach der nächsten Messung.
        let next = DayTicker.window(current: window, visible: index...index)
        if next != window { window = next }
        let near = visibility.range.map { abs($0.lowerBound - index) <= 60 || abs($0.upperBound - index) <= 60 } ?? false
        let monday = Self.monday(index)
        if animated && near {
            withAnimation(.snappy) { proxy.scrollTo(monday, anchor: .leading) }
        } else {
            proxy.scrollTo(monday, anchor: .leading)
        }
    }
}

/// Zuletzt gemessene sichtbare Zellen des Bands (nicht beobachtet).
private final class TickerVisibility {
    var range: ClosedRange<Int>?
}

/// Die Zellen des Bands. Eigene Ansicht, damit ein Wechsel des ausgewählten
/// Tages nur die Zellen neu zeichnet und die Belegung nicht neu rechnet.
private struct TickerStrip: View {
    @Environment(AppModel.self) private var model
    let range: Range<Int>
    let window: Range<Int>
    let today: LocalDate

    var body: some View {
        let start = DayTicker.day(at: window.lowerBound)
        let occurrences = model.occurrences(from: start, days: window.count)
        let summaries = DayTicker.summaries(occurrences, in: window, today: today, calendar: model.calendar)
        LazyHStack(spacing: 0) {
            ForEach(range, id: \.self) { index in
                // Außerhalb des Ausschnitts (schnelles Wischen): Tag ohne Punkte, bis er nachgerechnet ist.
                let day = summaries[index] ?? DayTicker.day(DayTicker.day(at: index), today: today, calendar: model.calendar)
                TickerCell(day: day)
                    .containerRelativeFrame(.horizontal, count: 7, spacing: 0)
                    .contentShape(Rectangle())
                    .onTapGesture { model.focus(day.date) }
            }
        }
        .scrollTargetLayout()
        .padding(.vertical, 4)
    }
}

struct TickerCell: View {
    static let height: CGFloat = 62

    @Environment(AppModel.self) private var model
    let day: TickerDay

    var body: some View {
        let isSelected = day.date == model.selectedDay
        // Heute in Licht auf der Licht-Fläche, am Wochenende Text 2; ein anderer gewählter
        // Tag liegt auf einer stillen Fläche. Ist heute gewählt, bleibt es bei der Licht-Fläche.
        let numberColor: Color = day.isToday ? Theme.light : (day.isWeekend ? Theme.text2 : Theme.text1)
        VStack(spacing: 3) {
            Text(day.weekdayShort)
                .font(.caption)
                .foregroundStyle(Theme.text2)
            Text(verbatim: "\(day.dayNumber)")
                .font(Theme.digits(.body, weight: day.isToday || isSelected ? .bold : .regular))
                .foregroundStyle(numberColor)
            HStack(spacing: 2) {
                ForEach(day.calendarIds.prefix(4), id: \.self) { id in
                    CalendarDot(color: model.color(for: id), size: 5)
                }
            }
            .frame(height: 5)
            Capsule()
                .fill(Theme.text2.opacity(0.6))
                .frame(width: 26 * max(0.1, day.busyFraction), height: 2)
                .opacity(day.busyFraction > 0 ? 1 : 0)
        }
        // Feste Zellgröße des Bands; größere Schrift würde abgeschnitten.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .frame(width: 44, height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                .fill(day.isToday ? Theme.lit : (isSelected ? Theme.line : Color.clear))
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy(duration: 0.2), value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(day.weekdayShort) \(day.dayNumber)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
