# Apps neu gedacht – Umsetzungsplan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Mac und iPhone nach dem Entwurf vom 24.12.2026 umbauen: freie Zeit sichtbar, Mac mit Seitenleiste und Popover, iPhone mit Tabs und Heute-Zeitleiste.

**Architecture:** Neue Rechnung (Lücken, Zeitleiste, Überschneidungen) als reine Funktionen in LichtungKit mit Tests. Die SwiftUI-Schicht in `apple/App` bekommt neue Ansichten (`MacSidebar`, `EventPopover`, `TodayView`, `PhoneCalendarView`, `PhoneMonthView`, `NewEventSheet`) und verliert `InspectorColumn` und die eigene Leiste unten.

**Tech Stack:** Swift 6, SwiftUI, LichtungKit (Foundation only), XCTest.

**Spec:** `docs/superpowers/specs/2026-12-24-apple-apps-neu-gedacht-design.md`

## Global Constraints

- Mindestversionen iOS 18.0, macOS 15.0; neuere APIs hinter `#if compiler(>=6.2)` und `#available`.
- LichtungKit importiert nur Foundation (`swift test` unter Linux, Docker `swift:6.1-noble`).
- Texte deutsch, ganze Sätze, keine mit „·“ verketteten Angaben, keine Großbuchstaben-Etiketten.
- Lücken nur ab 30 Minuten, Tagesrahmen 7–22 Uhr.
- Kein Wechsel an Server, Sync-API, MCP.

## Review Focus

- Tag mit Termin über Mitternacht (22–6 Uhr): Lücken dürfen am Folgetag nicht vor 6 Uhr beginnen. Test in Task 1.
- Heute nach 22 Uhr: keine Lücken, „Als Nächstes“ entfällt, kein Absturz. Test in Task 1/2.
- Termin mit `availability == .free` oder abgesagt: belegt nicht. Test in Task 1.
- Schnelleingabe ohne Zeit (`timing == .unspecified`): keine Konfliktprüfung. Test in Task 3.
- Lokal ausgeblendeter Kalender, der danach am Server gelöscht wird: Filter ignoriert unbekannte IDs (Task 5, kein Test, nur Set-Filter).

---

### Task 1: Freie Zeiten (`Features/FreeTime.swift`)

**Files:** Create `apple/LichtungKit/Sources/LichtungKit/Features/FreeTime.swift`, Test `apple/LichtungKit/Tests/LichtungKitTests/FreeTimeTests.swift`

**Interfaces – Produces:**
- `public struct FreeGap: Hashable, Sendable { start: Date; end: Date; minutes: Int; isOpenEnded: Bool; startsNow: Bool }`
- `public enum FreeTime { static func gaps(_ occurrences: [Occurrence], on day: LocalDate, now: Date, calendar: Calendar, window: ClosedRange<Int> = 7...22, minimumMinutes: Int = 30) -> [FreeGap]; static func label(_ gap: FreeGap, calendar: Calendar) -> String; static func durationText(minutes: Int) -> String }`

- [ ] Tests: `testGapsBetweenEvents` (7:00–7:45, 9:00–10:00, now 6:00 ⇒ Lücken 7:45–9:00 (75), 10:00–22:00 openEnded), `testTodayStartsAtNow` (now 10:29, Termin 11:00 ⇒ erste Lücke 10:29–11:00 nicht gezeigt, da 31 ≥ 30 ⇒ gezeigt, `startsNow`, Label „Frei bis 11:00“), `testShortGapsDropped` (25 min), `testFreeAndCancelledDoNotBlock`, `testPastDayHasNoGaps`, `testAfterWindowNoGaps` (now 22:30), `testOvernightEventBlocksMorning`, Labels: 45 ⇒ „45 Minuten frei“, 60 ⇒ „1 Stunde frei“, 90 ⇒ „1½ Stunden frei“, 75 ⇒ „75 Minuten frei“, 120 ⇒ „2 Stunden frei“, 215 ⇒ „3½ Stunden frei“, openEnded ab 18:00 ⇒ „Ab 18:00 frei“.
- [ ] Implementieren, `swift test --filter FreeTimeTests` grün, Commit.

### Task 2: Zeitleiste Heute (`Views/TodayTimeline.swift`)

**Interfaces – Consumes:** Task 1. **Produces:**
- `public struct TimelineSection: Hashable, Sendable, Identifiable { date: LocalDate; heading: String?; rows: [TimelineRow] }`
- `public enum TimelineRow: Hashable, Sendable, Identifiable { case allDay(Occurrence), event(Occurrence, isPast: Bool), gap(FreeGap), now(Date) }`
- `public struct NextUp: Hashable, Sendable { occurrence: Occurrence; sentence: String }`
- `public enum TodayTimeline { static func sections(_ occurrences: [Occurrence], now: Date, calendar: Calendar, days: Int = 3) -> [TimelineSection]; static func next(_ occurrences: [Occurrence], now: Date, calendar: Calendar) -> NextUp? }`

- [ ] Tests (`TodayTimelineTests`): Reihenfolge ganztägig, Termine, Lücke, now an richtiger Stelle; Folgetag mit Überschrift „Morgen, Mi 11.“; leerer Folgetag fehlt; `next` Sätze „Als Nächstes, in 31 Minuten“, „Läuft noch bis 11:45“, „Als Nächstes, um 14:00“, nil nach letztem Termin.
- [ ] Implementieren, Tests grün, Commit.

### Task 3: Überschneidungen (`QuickEntry/QuickEntryConflicts.swift`)

**Produces:** `public struct QuickEntryConflict: Hashable, Sendable { conflicts: [Occurrence]; suggestions: [Date]; message: String? }`, `public enum QuickEntryConflicts { static func check(start: Date, end: Date, occurrences: [Occurrence], calendar: Calendar, now: Date) -> QuickEntryConflict }`

- [ ] Tests: ein Konflikt ⇒ Text „Überschneidet sich mit Abschluss Werkstatt, 14:00 bis 15:00.“, Vorschläge in Lücken, halbstündig gerundet, max. 4, nächstgelegene zuerst; zwei Konflikte ⇒ „Überschneidet sich mit 2 Terminen.“; kein Konflikt ⇒ leer, message nil; freie/abgesagte zählen nicht.
- [ ] Implementieren, Tests grün, Commit.

### Task 4: Raster gleich breit, Termin-Stil, Lücken im Raster

**Files:** Modify `apple/App/Shared/DayGridView.swift`, `apple/App/Shared/Theme.swift`
- [ ] `ColumnWidths(columns:focus: nil)` immer; `isFocus` steuert nur noch Kopf-Schrift (Tagesansicht), Termintext `.standard` statt `.condensed`, `maxColumns` 4 (Mac) / 3 (iOS).
- [ ] Termin-Fläche ohne Farbkante nach Spec §7; Einladung gestrichelt.
- [ ] In der Spalte von heute Lücken aus Task 1 als gestrichelte Flächen hinter den Terminen; Tipp ⇒ `model.newEvent(on:at:)`.
- [ ] Theme hell: `shade` `#FFFFFF`, `lit` `#FBFAF6`.
- [ ] CI-Build, Commit.

### Task 5: Mac – Seitenleiste, Popover, rechte Spalte weg

**Files:** Create `apple/App/macOS/MacSidebar.swift`, `apple/App/macOS/EventPopover.swift`; Modify `MacRootView.swift`, `AppModel.swift`, `DayGridView.swift`; Delete `InspectorColumn.swift`
- [ ] `AppModel.locallyHiddenCalendars: Set<String>` (UserDefaults `locallyHiddenCalendars`), in `mergedOccurrences` herausgefiltert.
- [ ] `AppModel.popoverOccurrence: Occurrence?`; Klick im Raster setzt Markierung und Popover; Doppelklick/Return ⇒ `edit`.
- [ ] `NavigationSplitView { MacSidebar() } detail: { … }`; Menü „Rechte Spalte“ und `inspectorFits` raus.
- [ ] CI-Build, Commit.

### Task 6: iPhone – Tabs, Heute, Kalender, Anfragen, Suche, Neuer Termin

**Files:** Create `apple/App/iOS/TodayView.swift`, `PhoneCalendarView.swift`, `PhoneMonthView.swift`, `NewEventSheet.swift`; Modify `PhoneRootView.swift`, `QuickEntryBar.swift`
- [ ] `PhoneRootView` = `TabView` mit gemerkter Tab (`phoneTab`), Eingabefeld unten in Heute und Kalender.
- [ ] `TodayView` aus Task 2; `PhoneCalendarView` Modi Tag/3 Tage/Monat (`phoneCalendarMode`, Migration alter Werte); `NewEventSheet` mit Task 3.
- [ ] CI-Build, Commit.

### Task 7: Prüfen und Abschluss

- [ ] `swift test` im Kit grün; CI `apps-macos` grün.
- [ ] Auf dem Mac (Remote Control) Demo-Modus macOS und iOS-Simulator, hell/dunkel, Bildschirmfotos nach `docs/superpowers/specs/assets/2026-12-24-*`.
- [ ] README `apple/README.md` anpassen, PR.
