# Playroom Shelf Format (`*.playroom.json`)

Shared format between `~/Projects/playroom/index.html` and `playroom scan`.

## Schema

```json
{
  "playroom": 1,
  "name": "Project Name",
  "created": "2026-12-02T19:00:00Z",
  "sections": [
    {
      "id": "project-slug",
      "title": "Project Name",
      "css": ":root { --bg: #0b0c0e; } .card { background: var(--bg); }",
      "items": [
        {
          "id": "card",
          "name": "Confirm card",
          "w": 335,
          "h": 210,
          "html": "<div class=\"card\">...</div>"
        }
      ]
    }
  ]
}
```

## Rules

- **Version:** `"playroom": 1`.
- **Sections:** Each section has a unique slug `id`, display `title` (<= 60 chars), section-level `css`, and an `items` array.
- **CSS scoping:** Playroom scopes every section's `css` under `.s-<id>` on load (and `.pr-<id>` for custom prefixes). Use `:root` for the section's dark/default tokens and `.pr-light :root` for light-mode tokens. Optional board knobs: `--g-acc`, `--g-acc-fill`, `--g-display`, `--g-body`, `--g-r`, `--g-d`.
- **Items:** Each item has `id`, `name` (<= 60 chars), natural `w` and `h` in px (`4..4000`), and `html` (a single root element or fragment).
- **Trust boundary / no scripts:** Never include `<script>`, `<iframe>`, `<object>`, `<embed>`, `<meta>`, `<base>`, or `on*` inline event attributes. Playroom strips them on import, and `playroom scan` strips them at harvest time.
- **File location:** Scanned shelves live in `~/Projects/playroom/shelves/<slug>.playroom.json` and can be dropped directly onto Playroom in the browser or loaded via Import.
