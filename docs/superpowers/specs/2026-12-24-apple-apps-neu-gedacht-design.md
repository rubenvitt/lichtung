# Lichtung – Apps neu gedacht (Mac und iPhone)

- **Datum:** 2026-12-24
- **Status:** Konzept freigegeben (Entscheidung „Ja, so umsetzen“, 24.12.2026)
- **Ersetzt:** in `2026-11-10-apple-ui-redesign-design.md` §5 (Aufbau) die Teile Fokus-Tag, rechte Spalte, iPhone-Kopf und Leiste unten. §4 (Farben, Schrift, drei Zustände), §6 (Zusammenfassen) und die Rasterrechnung (Rahmen, „+n“) gelten weiter, soweit hier nichts anderes steht.
- **Vorlage:** Design-Canvas „Lichtung – neues Konzept für Mac und iPhone“ (https://claude.ai/artifact/TREs7fr8kfgFBqeYsUVGFe). Verbindlich für Aufbau und Rangfolge, nicht für jeden Pixel.

## 1. Warum

Der Nutzer findet UI und UX beider Apps auch nach der Neugestaltung vom 10.11. schlecht und will sie „komplett neu“ gedacht haben. Befund aus den Bildschirmfotos vom 10.11.:

- **iPhone:** Der Kopf (großer Titel, Satz, Wochenstreifen, Ganztägig-Zeile, Knopfgruppe) nimmt rund ein Drittel der Höhe; es bleiben etwa acht Stunden sichtbar. Die Woche mit Fokus-Tag zeigt in den schmalen Tagen nur „Lau…“, „Ret…“. Die Liste ist so locker gesetzt, dass sechs Termine einen Bildschirm füllen.
- **Mac:** Der breite Fokus-Tag zwingt die übrigen sechs Tage in schmale, halbfette 10-pt-Schrift. Kalender lassen sich nicht mit einem Klick aus- und einblenden (nur in den Einstellungen). Ein Termin öffnet ein Formular-Blatt wie am iPhone. Die rechte Spalte wiederholt, was im Raster steht.

## 2. Leitidee

**Lichtung zeigt die freie Zeit.** Eine Lichtung ist die Lücke im Kalender. Die Apps zeigen freie Zeiten ausdrücklich („75 Minuten frei“) und machen sie zum Ort für die nächste Handlung: dort eintragen, dort einen Buchungslink teilen. Sonst gilt: Aufbau und Bausteine wie bei Apple (Seitenleiste, Tabs, Popover), damit die Apps auf beiden Systemen zu Hause sind.

## 3. Ziele, Nicht-Ziele, Anti-Ziele

**Ziele**
1. Am iPhone sieht man nach dem Öffnen sofort: was als Nächstes kommt, wie der Rest des Tages aussieht, wo Luft ist.
2. Jeder Termintitel im Raster ist lesbar, auch in der Woche am Mac.
3. Kalender sind am Mac mit einem Klick ein- und ausblendbar.
4. Einen Termin ansehen und beitreten geht am Mac ohne Blatt.
5. Beim Eintragen sieht man Überschneidungen und freie Alternativen, bevor man speichert.

**Nicht-Ziele**
- Keine Änderung an Server, Sync-API oder MCP.
- Editor, Einstellungen, Anmeldung, Buchungslinks und Blocker behalten ihren Aufbau.
- Kein eigenes iPad-Layout (iPad wie iPhone).
- Bestehende Bedienung bleibt: Ziehen im Raster, Tastatur, Kontextmenüs, Kopieren/Einfügen, Rückgängig, Trackpad-Gesten, Zusammenfassen.

**Anti-Ziele**
- Baukasten-Optik (Karten mit Schatten, Leuchten, Kapseln überall, Großbuchstaben-Etiketten, mit „·“ verkettete Angaben, grelle Akzentfarbe).
- Abgeschnittene Titel wie „Lau…“ als Normalfall.
- Freie Zeiten als Lärm: Lücken unter 30 Minuten und außerhalb des Tagesrahmens werden nicht gezeigt.

## 4. Kern (LichtungKit, rein rechnend, mit Tests)

### 4.1 Freie Zeiten – `Features/FreeTime.swift`

`FreeTime.gaps(_ occurrences:, on day:, now:, calendar:, window: 7...22, minimumMinutes: 30) -> [FreeGap]`

- Belegt sind zeitgebundene Vorkommen mit `availability == .busy`, nicht abgesagt; ganztägige zählen nicht. Überschneidungen werden vereinigt.
- Rahmen des Tages: `window` (Stunden, Ende exklusiv; 22 = bis 22:00). Heute beginnt der Rahmen frühestens bei `now` (auf die Minute abgerundet); vergangene Tage haben keine Lücken.
- Eine Lücke hat `start`, `end`, `minutes` und `isOpenEnded` (reicht bis Rahmenende, nichts danach).
- Text (`FreeTime.label(_:)`): unter 60 Minuten „45 Minuten frei“; volle Stunden „1 Stunde frei“, „2 Stunden frei“; halbe „1½ Stunden frei“; sonst über 60 bis 119 Minuten „75 Minuten frei“, ab 120 auf halbe Stunden abgerundet „3½ Stunden frei“. Reicht die Lücke bis zum Rahmenende: „Ab 18:00 frei“. Eine Lücke, die gerade läuft (heute, beginnt bei `now`) und vor einem Termin endet: „Frei bis 11:00“.

### 4.2 Zeitleiste „Heute“ – `Views/TodayTimeline.swift`

`TodayTimeline.rows(_ occurrences:, now:, calendar:, days: 3) -> [TimelineSection]`

- Abschnitte: heute, morgen, übermorgen (Überschrift wie `AgendaBuilder.heading`, heute ohne Überschrift, da der Titel „Heute“ sagt). Leere Folgetage fehlen.
- Zeilen je Abschnitt: ganztägige zuerst (`allDay`), dann zeitgebundene nach `CalendarQuery.displayOrder`, heute dazwischen Lücken aus 4.1 (`gap`; Folgetage ohne Lücken, das wäre Lärm), dazu die Zeile `now` an ihrer Stelle (nach allem, was vor `now` begonnen hat).
- Vergangene Termine von heute bleiben in der Liste (gedimmt, Zustand `past`), damit man zurückscrollen kann; die Ansicht scrollt beim Öffnen zur Zeile `now`.
- `next`: der nächste oder laufende zeitgebundene Termin von heute für die Fläche „Als Nächstes“, mit Satz „Als Nächstes, in 31 Minuten“, „Läuft noch bis 11:45“, ab 60 Minuten „Als Nächstes, um 14:00“. Ohne: `nil` (Fläche entfällt, stattdessen die Lücke „Ab 10:30 frei“).

### 4.3 Überschneidungen beim Eintragen – `QuickEntry/QuickEntryConflicts.swift`

`QuickEntryConflicts.check(start:, end:, occurrences:, calendar:, now:) -> (conflicts: [Occurrence], suggestions: [Date])`

- Konflikte: zeitgebundene, belegte, nicht abgesagte Vorkommen, die sich mit dem Zeitraum überschneiden.
- Vorschläge (nur bei Konflikt): bis zu vier Beginnzeiten mit gleicher Dauer, die in Lücken (4.1) desselben Tages passen, auf volle halbe Stunden gerundet, nächstgelegene zuerst; reicht der Tag nicht, die erste passende am nächsten Werktag.
- Text: „Überschneidet sich mit Abschluss Werkstatt, 14:00 bis 15:00.“ bzw. bei mehreren „Überschneidet sich mit 2 Terminen.“

### 4.4 Rasterrechnung

- `ColumnWidths` ohne Fokus-Tag (alle Spalten gleich). `focusDay` bleibt im Modell nur für ←/→ und das Wandern; die Breiten hängen nicht mehr daran.
- `TimelineLayout.day(…, maxColumns:)`: 4 in jeder Wochenspalte am Mac, 3 am iPhone.

## 5. Mac

```
┌ Seitenleiste ─────┬ November 2026  ‹ Heute ›   [Eintragen oder suchen ⌘K]   [Tag Woche Monat Jahr] ┐
│ Mini-Monat        │ Mo 9   (Di 10)   Mi 11   Do 12   Fr 13   Sa 14   So 15                          │
│ Als Nächstes      │ ganztägig                                                                       │
│  Sport            │ ┌─────┬─────┬─────┬─────┬─────┬─────┬─────┐                                       │
│  in 31 Minuten    │ │     │frei │     │     │     │     │     │  ┌ Popover am Termin ┐               │
│ iCloud            │ │     │█████│     │     │     │     │     │  │ Titel, Zeit, Beitreten │          │
│  ☑ Privat         │ │     │     │     │     │     │     │     │  └────────────────────┘             │
│ Fastmail          │ └─────┴─────┴─────┴─────┴─────┴─────┴─────┘                                       │
│  ☑ Arbeit         │                                                                                 │
│ Anfragen  2       │                                                                                 │
└───────────────────┴─────────────────────────────────────────────────────────────────────────────────┘
```

- **Fenster:** `NavigationSplitView` mit Seitenleiste (ein-/ausblendbar wie überall am Mac, ⌃⌘S) und Kalender. Die rechte Spalte (`InspectorColumn`) und ihr Menüpunkt entfallen.
- **Seitenleiste** (`MacSidebar`), von oben: Mini-Monat (Klick springt; die angezeigte Woche ist hinterlegt), „Als Nächstes“ (Titel, Satz aus 4.2, danach „Danach frei bis 13:00“ bzw. „Heute nichts mehr“; Klick markiert den Termin), Kalender nach Konto gruppiert mit Häkchen in Kalenderfarbe, darunter „Anfragen“ mit Zahl (öffnet die bestehende Liste). Das Häkchen blendet nur auf diesem Gerät aus (`UserDefaults`, Schlüssel `locallyHiddenCalendars`); in den Einstellungen ausgeblendete Kalender erscheinen gar nicht. Das Menü „Kalender-Set“ bleibt in der Toolbar.
- **Toolbar:** links Titel „November 2026“ (Monat halbfett, Jahr in Text 2), Blättern und „Heute“; Mitte das bestehende Feld für Eintragen und Suchen (`CommandField`); rechts Ansicht, Kalender-Set, Anfragen.
- **Raster:** alle Tage gleich breit (4.4), Termintext in normaler Breite und 12 pt, Zeit darunter ab etwa 34 pt Höhe in allen Spalten. Heute: Zahl im dunklen Kreis, Spalte leicht getönt (`Theme.lit`). In der Spalte von heute stehen die Lücken aus 4.1 als gestrichelte Flächen mit Text; Klick legt dort einen Termin an (Länge wie `newEventMinutes`), ab 2 Stunden steht darunter „Als Buchungslink teilen“ (öffnet die Buchungslinks).
- **Termin ansehen:** Ein Klick markiert und öffnet ein Popover am Termin (`EventPopover`): Titel, Zeit als Satz, „in 2 Stunden 31 Minuten“ bzw. „läuft gerade“, Hauptknopf „Mit Teams beitreten“ (bei Videolink, nicht vorbei), Zu-/Absage bei Einladungen, Kalender, „Steht auch in“, Erinnerung, Ort, Notiz (gekürzt), unten „Bearbeiten“, „Duplizieren“, Löschen. Doppelklick und Return öffnen den Editor. Esc schließt das Popover und behält die Markierung. Ziehen und Tastatur bleiben wie bisher; beim Ziehen geht das Popover zu.
- Monat und Jahr behalten ihren Aufbau.

## 6. iPhone

- **Tabs** (`TabView`, Systemleiste): Heute, Kalender, Anfragen (mit Zahl), Suche (Suchrolle, wo das SDK sie kennt). Die zuletzt gewählte Tab bleibt gemerkt. Die eigene Leiste unten mit Umschalter und „+“ entfällt, ebenso die Knopfgruppe oben.
- **Eingabefeld unten** in Heute und Kalender, über der Tab-Leiste (`safeAreaInset`): „Eintragen, z. B. Zahnarzt Do 14 Uhr“. Antippen öffnet das Blatt „Neuer Termin“ (6.4) mit Fokus im Feld.
- **6.1 Heute:** großer Titel „Heute“, darunter „Dienstag, 10. November“; Zahnrad (Einstellungen) oben rechts. Fläche „Als Nächstes“ in der Kalenderfarbe getönt (kein Schatten). Darunter die Zeitleiste aus 4.2: Zeile mit Uhrzeit (Beginn, Ende klein darunter), Farbpunkt, Titel, Kalender oder Ort; Lücken als gestrichelte Zeile mit Text und rechts „Eintragen“ (ab 2 Stunden „Teilen“ für einen Buchungslink); die Zeile `now` in Sonne. Beim nächsten Termin mit Videolink „Mit Teams beitreten“, bei Einladungen Zusagen/Vielleicht/Absagen direkt in der Zeile. Tipp auf einen Termin öffnet das bestehende Detail-Blatt.
- **6.2 Kalender:** großer Titel „November 2026“, „Heute“ als Textknopf rechts. Darunter Umschalter Tag, 3 Tage, Monat (gemerkt).
  - Tag und 3 Tage: das bestehende Raster (`DayGridView`, 1 bzw. 3 Spalten, gleich breit), seitlich wischen blättert um 1 bzw. 3 Tage. Die 7-Tage-Woche entfällt am iPhone; ein gespeicherter Wert „Woche“ wird „3 Tage“, „Liste“ wird „Monat“.
  - Monat: kompakter Monat (Zahl und bis zu drei Farbpunkte je Tag), darunter die Termine des gewählten Tages als Liste. Tipp auf einen Tag wählt ihn; Doppeltipp öffnet ihn in „Tag“.
- **6.3 Anfragen:** die bestehende Liste der Terminanfragen als Tab (statt Blatt), oben ein Abschnitt „Buchungslinks“ mit den offenen Einmal-Links und „Neuer Link“ (öffnet die bestehende Ansicht aus den Einstellungen).
- **6.4 Neuer Termin (Blatt):** oben das Satzfeld; erkannte Teile werden getönt (Zeit blau, Kalender in Kalenderfarbe), darunter Titel und Zeit als Satz (`AgendaBuilder.sentence`), dann Überschneidung und Vorschläge aus 4.3 (Tippen setzt die Zeit), dann Kalender und Erinnerung als Zeilen, ganz unten „Ort, Link, Wiederholung und Notiz“ (öffnet den Editor mit dem Entwurf). „Eintragen“ oben rechts legt an.
- **6.5 Suche:** Suchfeld und die bestehenden Treffer (`SearchResultsView`).

## 7. Gestaltung (`Theme.swift`)

- Hell: Grund (`shade`) `#FFFFFF` statt `#ECEEE8`, Seitenleiste vom System; Licht-Fläche von heute `#FBFAF6`. Dunkel bleibt wie bisher.
- Termin im Raster ohne Farbkante: kommend getönte Fläche (hell 16 %, dunkel 30 %) mit Text in der abgedunkelten Kalenderfarbe (hell) bzw. Text 1 (dunkel); vorbei grau ohne Farbe; läuft volle Farbe; offene Einladung gestrichelter Rand in Kalenderfarbe ohne Fläche. Mindestkontrast 4,5:1 bleibt Pflicht, notfalls wird die Textfarbe weiter abgedunkelt.
- Lücken: 1 pt gestrichelt in `Theme.line`-Stärke ×2, Text in Text 2, Radius 5.

## 8. Umsetzung und Prüfung

- Reihenfolge: (1) Kern 4.1–4.4 mit Tests, (2) Theme und Termin-Darstellung, gleich breite Spalten, Lücken im Raster, (3) Mac: Seitenleiste, Popover, rechte Spalte weg, (4) iPhone: Tabs, Heute, Kalender, Anfragen, Suche, Blatt „Neuer Termin“, (5) README und Demo-Daten.
- `swift test` im Kit bleibt grün (Docker, siehe Projektnotizen). Die Apps baut die CI (`apps-macos`); jede Etappe wird zusätzlich auf dem Mac des Nutzers im Demo-Modus gebaut und hell/dunkel angesehen (macOS und iOS-Simulator), Bildschirmfotos unter `assets/2026-12-24-*`.
- Mindestversionen bleiben iOS 18 und macOS 15; was nur mit neuerem SDK geht (Suchrolle der Tabs), steht hinter `#if compiler(>=6.2)` und `#available`.

## 9. Dem Builder überlassen

- Maße, Abstände, Schriftgrößen innerhalb der Vorlage.
- Technik des Popovers am Termin (SwiftUI-`popover` am Block oder ein Anker über der Rasterfläche), solange Tastatur und VoiceOver gehen.
- Ob die Seitenleiste unter einer Fensterbreite von selbst einklappt.

## 10. Risiken

- **Popover statt Blatt** kann sich mit Ziehen und Tastatur beißen. Rückweg: Popover nur bei Klick ohne Bewegung, Blatt bleibt über Return.
- **Wegfall der 7-Tage-Woche am iPhone** nimmt eine gewohnte Ansicht. Rückweg: „Woche“ als vierte Stufe im Umschalter, nur quer.
- **Lücken im Raster** können bei vollem Tag unruhig wirken. Deshalb nur in der Spalte von heute und nur ab 30 Minuten.
