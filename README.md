# PhoneBox Widgets

Custom HTML widgets for PhoneBox. Each widget is a single self-contained HTML fragment: no build step, no external assets, no dependencies.

## Files

| File | Purpose |
| --- | --- |
| `wbstats-widget.html` | WorkBuddy status: working / available / question / offline |
| `gas-widget.html` | Gasoline prices and the next predicted price change |

## Install

1. Open PhoneBox and add a **Custom HTML** widget.
2. Paste the full contents of the desired HTML file into the widget.
3. Feed the widget data through PhoneBox push data.

Both widgets re-render on `phonebox.on('push', ...)` and also render once from `phonebox.data.push` at startup.

## WorkBuddy status widget

Data path: `phonebox.data.push.wbstats.data`

```json
{
  "state": "WORKING",
  "timestamp": "2026-12-09 22:30",
  "session_id": "abc123"
}
```

States:

| `state` | Display |
| --- | --- |
| `WORKING` | 搬砖ing |
| `AVAILABLE` | 觉觉ing |
| `QUESTION` | 请回答 |
| anything else / missing | 网不通 |

`IDLE` hides the metadata rows. `AVAILABLE` hides the session row.

## Gas widget

Data path: `phonebox.data.push.gas.data`

```json
{
  "prov": "山东",
  "p0": 7.51,
  "p92": 7.59,
  "p95": 8.12,
  "p98": 9.10,
  "predict_change_t": -0.08,
  "next_change_date": "2026-12-11"
}
```

- `GAS_ORDER` at the top of the file controls grade order. Default: `[92, 95, 98, 0]`.
- `predict_change_t > 0`: price up; `< 0`: price down; `0` / missing: unchanged.
- `next_change_date` is shown as `NEXT MM-DD`.
- Price rows scale with the widget size: 1 / 2 / 3 / 4 rows on tall widgets, 2-column layout on wide widgets.
- All external values are written via `textContent`, not parsed as HTML.

## Notes

- Designed for PhoneBox's transparent, dark-themed custom HTML surface.
- Respects `prefers-reduced-motion`.
- Edit the CSS/media queries directly to tune layout for other widget sizes.
