# Konzept: Ausrichten sichtbar und steuerbar machen

Konzept hinter der Ansicht *Ausrichten* (Station Kombinieren, Taste A). Gebaut sind die Ansicht mit Bewertung, die
Restfehler-Karte, die manuelle Lage mit Anfassern, das Setzen von Passpunkten und das Verformen von Hand. Noch offen ist die eigene Automatik
mit sichtbaren Passpunkten; bis dahin richtet Apple Vision aus.

Ziel: Man sieht, welche Bilder womit ausgerichtet werden, beurteilt das Ergebnis in einer Vorschau und kann je
Ebene zwischen **Automatik** und **Manuell** umschalten und von Hand nachjustieren.

---

## 1. Ausgangslage

| Schritt | Was passiert | Sichtbar / steuerbar? |
|---|---|---|
| Aufbauen | Jede Aufnahme wird mit Apple Vision auf eine vorläufige Referenz ausgerichtet (Perspektive, 3×3-Matrix), danach auf die Basis (größter Bildwinkel) umgerechnet | nein – Vision liefert nur die Matrix, keine Passpunkte; Fehlschlag nur als Textzeile |
| Fein ausrichten | Restverschiebung per Kreuzkorrelation (nur Verschieben) | Ergebnis als „+1,2 / −0,4 px“ |
| Lokal ausrichten | Verformungsgitter aus Blockvergleich | Ergebnis als „bis 37 px verformt, Abweichung 4,9 → 4,9 %“ |
| Von Hand | Pfeiltasten verschieben (⇧ 10 px, ⌥ ¼ px) | nur Verschieben, kein Drehen/Skalieren/Perspektive |
| Kontrolle | Ansicht *Differenz* (D), *Ebene allein* | ganzes Bild, keine Lupe an kritischen Stellen |

Lücken:
1. Man sieht nicht, **welche Aufnahme Bezug** für welche ist und **worauf** sich die Automatik stützt.
2. Es gibt **keine Bewertung je Ebene** (wie gut passt sie, wo nicht).
3. Von Hand geht nur **Verschieben** – bei Aufnahmen aus der Hand fehlen Drehen, Skalieren, Perspektive.
4. **Neu aufbauen verwirft** jede Handkorrektur; Automatik und Hand lassen sich nicht trennen.
5. Gleichzeitige Prüfung an mehreren Stellen (Ecken, Horizont) fehlt – Fehler fallen erst im Ergebnis auf.

---

## 2. Zielbild

### 2.1 Ansicht „Ausrichten“ in Kombinieren

Ein eigener Modus der Station Kombinieren (Taste **A**, Umschalter in der Ansichtsleiste). Er ersetzt dort die
Ebenenmasken-Arbeit, solange er aktiv ist:

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ [Basis ★ _DSC0953] → [_DSC0952 ● 3,8 % gelb]  [ … ]        Automatik | Manuell │  Filmstreifen
├──────────────────────────────────────────────────────────┬───────────────────┤
│                                                          │ Prüfpunkte        │
│      Vergleich Basis ↔ gewählte Ebene                    │ ┌────┐ ┌────┐     │
│      (Überblenden · Blinken · Differenz · Kanten ·       │ │ oL │ │ oR │     │
│       Geteilt)                                           │ └────┘ └────┘     │
│                                                          │ ┌────┐ ┌────┐     │
│      darüber: Passpunkte (grün = verwendet, rot =        │ │ uL │ │ uR │     │
│      verworfen), Restfehler-Karte als Farbschleier       │ └────┘ └────┘     │
│                                                          │ ┌────┐ Mitte/frei │
├──────────────────────────────────────────────────────────┴───────────────────┤
│ Verfahren: Verschieben · Drehen+Skalieren · Perspektive · + Lokal   Bezug: Basis│
└──────────────────────────────────────────────────────────────────────────────┘
```

- **Filmstreifen**: alle Aufnahmen der Variante, die Basis markiert, Pfeil „richtet sich nach“. Je Ebene eine
  Ampel aus dem Restfehler (grün < 1 %, gelb < 3 %, rot darüber) und Kennzeichen *A* (Automatik) oder *M* (Manuell).
- **Vergleich**:
  - *Überblenden* mit Regler,
  - *Blinken*: Leertaste halten zeigt die Basis – das Auge sieht Versatz am schnellsten,
  - *Differenz*,
  - *Kanten*: Konturen der Ebene farbig über der Basis,
  - *Geteilt*: Schieber.
- **Prüfpunkte**: vier bis fünf Lupen (100 % oder 200 %) an Ecken und Mitte, jeweils im gewählten Vergleichsmodus.
  Ein Klick ins Bild setzt einen eigenen Prüfpunkt (z. B. auf den Horizont). So sieht man Fehler, die sich nur an
  den Rändern oder an einer Kante zeigen.
- **Restfehler-Karte**: Blockvergleich (schon vorhanden für *Lokal ausrichten*) als Farbschleier – zeigt *wo* es
  nicht passt.
- **Passpunkte**: Die Merkmale, auf die sich die Automatik stützt, als Punkte; verworfene rot. Dafür braucht es ein
  eigenes Verfahren mit Merkmalen (siehe 2.3), Vision gibt keine heraus.

### 2.2 Automatik und Manuell je Ebene

| | Automatik | Manuell |
|---|---|---|
| Woher kommt die Lage | wird beim Aufbauen berechnet, *Neu berechnen* wiederholt sie | eigene Matrix der Ebene |
| Neu aufbauen | rechnet neu | **bleibt unverändert** |
| Einstellungen | Verfahren (Verschieben · Drehen+Skalieren · Perspektive), *+ Lokal*, Bezug (Basis oder Nachbaraufnahme) | Werkzeuge siehe unten |
| Umschalten | Automatik → Manuell übernimmt die aktuelle Lage als Startwert | Manuell → Automatik verwirft die Handkorrektur (rückgängig machbar) |

Werkzeuge im Modus **Manuell**:
1. **Anfasser**:
   - innen ziehen = verschieben,
   - außen ziehen = drehen,
   - Kanten ziehen = skalieren,
   - ⌘ an einer Ecke = Perspektive.
2. **Zahlenfelder**: Versatz x/y (px), Drehung (°), Maßstab (%) – für kleine, reproduzierbare Schritte; Pfeiltasten
   wie bisher.
3. **Passpunkte setzen**: Punkt in der Basis anklicken, dann denselben Punkt in der Ebene (beide mit Lupe).
   - 1 Paar = verschieben,
   - 2 Paare = drehen + skalieren,
   - 4 oder mehr Paare = Perspektive.

   Für Fälle, in denen die Automatik danebenliegt (wenig Struktur, bewegtes Wasser, Nacht).
4. **Automatik von hier**: Die Automatik startet von der Handlage aus und verfeinert sie nur – grob von Hand,
   fein automatisch.

### 2.3 Automatik mit sichtbaren Passpunkten

Neues Standardverfahren aus den vorhandenen Bausteinen der Panoramafunktion:
- Merkmale suchen und zuordnen (schon vorhanden),
- RANSAC wählt aus den Zuordnungen die zusammenpassenden aus und rechnet daraus die Lage – je nach gewähltem
  Verfahren Verschieben, Ähnlichkeit oder Perspektive (neu).

Ergebnis: Lage plus verwendete und verworfene Passpunkte, die angezeigt werden. Vision bleibt als Rückfall, wenn
zu wenige Punkte gefunden werden (Nacht, Nebel).

Bezug *Nachbaraufnahme* (Kette): Bei langen Fokusreihen ändert sich die Schärfe von Aufnahme zu Aufnahme wenig,
zwischen erster und letzter stark. Jede Aufnahme wird auf ihre Nachbarin ausgerichtet und die Lagen werden
verkettet. Standard bleibt *Basis*.

### 2.4 Bewertung

Restversatz je Ebene in Pixeln der vollen Auflösung: Blockvergleich auf einem Gitter (24 Spalten) auf
**Kantenbildern** (Belichtung und Unschärfe spielen keine Rolle, weiche Verläufe wie Bokeh liefern keine
Scheintreffer), fein bei 2048 px und grob bei 512 px für große Versätze. Angezeigt: Median und 90-%-Wert; Ampel
grün ≤ 1,5 px, gelb ≤ 4 px, sonst rot; unter 4 messbaren Zellen grau. Gemessen 25.10.: Stativreihen grün
(0 px), eine Reihe aus der Hand rot (Horizont ≈ 180–260 px), Libelle rot (Insekt und Blatt bewegt). Wird nach jeder
Änderung der Lage im Hintergrund neu berechnet (≈ 0,4–0,9 s je Ebene). Die heutige Zahl aus *Lokal ausrichten* misst Helligkeit
und ist bei Belichtungsreihen unbrauchbar (Test: 69 %).

---

## 3. Datenmodell

`Layer` bekommt einen Block `alignment` (bleibt mit alten Varianten kompatibel, fehlt er, gilt Automatik):

```swift
struct LayerAlignment: Codable {
    var mode: Mode = .auto            // .auto, .manual
    var model: Model = .perspective    // .translate, .similarity, .perspective
    var local = false                  // + Lokal (heutiges localWarp)
    var reference: Reference = .base   // .base, .neighbour
    var manual: [Float]?               // 3×3, nur bei .manual
    var controlPoints: [PointPair] = []// von Hand gesetzte Passpunkte
    var quality: Quality?              // Restfehler, größte Abweichung, Zahl der Passpunkte (nur Anzeige)
}
```

`homography`, `nudge` und `localWarp` bleiben wie sie sind; die Automatik schreibt sie wie heute, die manuelle Lage
ersetzt `homography` + `nudge`. `CompositeEngine.build` überspringt Ebenen mit `mode == .manual`.
