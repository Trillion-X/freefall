# agent-cursor

A click-through overlay that shows one named, infinitely customizable pointer per actor (human, AI, script, or raccoon) on the whole screen. It reads one JSON object per line on stdin and prints `ready` once the overlay is up.

## Protocol (JSONL on stdin)

- **Move / Glide along a cubic Bézier curve** (default actor `"xdive"`):
  `{"op":"point","agent":"xdive","x":412.0,"y":220.0,"text":"click 412,220","preset":"chromatic-prism","skin":{"scale":1.1},"groups":["builders"],"persist":false,"idleTimeout":3.5,"duration":0.32}`
  Glides the actor's cursor smoothly along a 60fps cubic Bézier curve from its previous/remembered position to `(x, y)` (top-left screen points) with organic perpendicular arc, velocity-aligned banking, optional wake trail (`dots` or `ribbon`), and `accessibilityReduceMotion` fallback. Set `"persist": true` (or `"idleTimeout": 0`) to keep a cursor parked without fading out.
- **Update step bubble without moving**:
  `{"op":"text","agent":"xdive","text":"type hello"}`
- **Customize cursor skin or preset**:
  `{"op":"style","agent":"Neon","preset":"liquid-glass","skin":{"shape":"path","points":[[0.1,0.1],[0.9,0.35],[0.55,0.55],[0.35,0.9]],"fill":{"type":"angular","colors":["#FF3B6B","#3A86FF","#FF3B6B"],"animated":true},"trailStyle":"ribbon","showLabel":true,"glowColor":"#818CF8","glowIntensity":1.2,"scale":1.15}}`
  Supported shapes: `pointer`, `chevron`, `ring`, `orb`, `spark`, `symbol` (any macOS SF Symbol via `symbolName`), `glyph` (any emoji/character via `glyph`), and `path` (normalized `[0..1, 0..1]` polyline/quad/cubic Bézier commands or `[x, y]` points).
  Supported fills: solid hex (`"#6366F1"`), multi-stop `linear` / `angular` / `radial` gradients (with `colors`, `angle`, `animated`), or `glass` (Liquid Glass prism).
- **Tag actor groups**:
  `{"op":"group","agent":"Neon","groups":["builders","team-a"]}`
- **N × N visibility filtering** (one actor, a group, all, none, or time-windowed via Unix epoch `until`):
  `{"op":"visibility","mode":"all"|"none"|"only"|"hide"|"show","actors":["Neon","Alec"],"groups":["team-a"],"until":1790000000}`
  Hidden actors keep updating their live position and state silently while ordered out, so revealing them shows them immediately at their live coordinates.
- **Dismiss an actor's cursor**:
  `{"op":"hide","agent":"xdive"}`

End of stdin quits the helper. The real pointer never moves.

## Files

| File | What it is |
|---|---|
| `Sources/*.swift` | AppKit + SwiftUI overlay: 60fps cubic Bézier flight (`CursorBezier.swift`), N × N visibility filtering (`CursorVisibility.swift`), per-actor skins & runtime collection loader (`CursorSkin.swift`), wake trail overlay (`CursorTrailOverlay.swift`), shapes & Liquid Glass renderer (`AgentCursorGlyph.swift`), colour assignment (`CursorTint.swift`), and JSONL controller (`main.swift`, `CursorCompanion.swift`). |
| `read-data/cursor-collection.json` | DATA file of built-in cursor presets (solid colours, linear/angular/radial gradients, animated chromatic prism, Liquid Glass, sculpted shapes, SF Symbols, glyphs, and custom normalized paths). |
| `build.sh` | Builds `build/agent-cursor` with `swiftc` (no Xcode project). |
| `LICENSE-OpenSkydive` | The MIT licence of the source this copy was taken from (OpenSkydive). Keep it with the code. |

## Origin

Adopted from OpenSkydive (MIT; notice in `LICENSE-OpenSkydive`). Upgraded with step bubbles, 60fps cubic Bézier curved flight, N × N visibility filtering, and customizable per-actor skins loaded from `read-data/cursor-collection.json`.
