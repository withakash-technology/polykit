# Polykit logo

A multi-tool opened around one pivot: many tools, one app.

| File | Use |
|---|---|
| `app-icon.svg` / `.png` | App icon |
| `app-icon-dark.svg` / `.png` | Dark version: dark plate, white tool, red pivot |
| `app-icon-small.svg`, `app-icon-dark-small.svg` | The icon at 32 px and below |
| `mark-red`, `mark-black`, `mark-white` | The mark alone |
| `mark-dark.svg` | The mark on a dark background |
| `mark-small-*` | The mark at 32 px and below (menu bar) |
| `lockup-light`, `lockup-dark`, `lockup-black` | Mark with the name |

- Colors: red `#E33220`, dark `#1E1413`, white `#FFFFFF`.
- Keep free space around the logo at least as wide as one blade.
- At 32 px and below use the small version. The four blades run together there.
- Don't tilt or stretch it, recolor single blades, or put the red mark on the dark plate.

Run `python3 build.py` to write the SVG files again. The app draws the same shapes in `Sources/Polykit/UI/Glyph.swift`, so change both.
