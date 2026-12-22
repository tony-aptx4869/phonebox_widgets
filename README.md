# PhoneBox Widgets

Custom HTML widgets for PhoneBox. Each widget is a single self-contained HTML fragment: no build step, no external assets, no dependencies.

## Files

| File | Purpose |
| --- | --- |
| `wbstats-widget.html` | WorkBuddy status: working / available / question / offline |
| `gas-widget.html` | Gasoline prices and the next predicted price change |
| `xbox-widget.html` | Xbox profile, now playing, gamertag KPIs and recently played |

## Install

1. Open PhoneBox and add a **Custom HTML** widget.
2. Paste the full contents of the desired HTML file into the widget.
3. Feed the widget data through PhoneBox push data.

All widgets re-render on `phonebox.on('push', ...)` and also render once from `phonebox.data.push` at startup.

## AI agent prompt

Give this prompt to an AI agent to deploy arbitrary HTML into a PhoneBox Custom HTML widget.

```text
You are deploying HTML into PhoneBox. PhoneBox runs on macOS, Windows, and Linux.

Goal: put the HTML I provide into one specific page's Custom HTML widget. Change nothing else.

Rules:
1. Do not modify PhoneBox config until I explicitly say "deploy", "sync", or "write it". Until then, only inspect and show a preview diff.
2. Detect the OS first. Prefer the running app's local API over hardcoded paths. Config hints:
   - macOS: ~/Library/Application Support/PhoneBox/config.json
   - Windows: %APPDATA%\PhoneBox\config.json
   - Linux: $XDG_CONFIG_HOME/PhoneBox/config.json or ~/.config/PhoneBox/config.json
3. If the target page or widget is ambiguous (for example, several Custom HTML widgets on one page), ask me to choose. Never guess.
4. Back up the config before editing. Keep the backup outside the workspace; restrict permissions on Unix-like systems.
5. Get a writable full config from disk or a full-config endpoint. If GET /api/config is redacted, use it only for version/status, not as the PUT body.
6. Deep-copy the config. Change only pages[id=<page>].widgets[type=html][<target index>].options.html, or the equivalent field for the target widget.
7. Run a recursive diff and confirm no field other than the target HTML changed. An idempotent no-op is fine.
8. PUT the full config to /api/settings with header X-Config-Version from GET /api/config.
9. Re-read the config via the API and on disk. Confirm the deployed HTML matches the source exactly.
10. Navigate to the target page (for example /api/goto/<page>?countdown=0) and verify visually when possible. If using ADB, connect to the device first and capture a screenshot after the page settles.
11. Do not commit or push to Git unless I explicitly ask. Do not overwrite existing user text or data contracts in the HTML unless I request it.

Report: OS, target page/widget, backup path, version before/after, diff summary, verification results, and any remaining risk.
```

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

## Xbox widget

Data path: `phonebox.data.push.xbox.data`

```json
{
  "account": { "profileUsers": [] },
  "presence": { "state": "Online", "devices": [] },
  "summary": { "people": [] },
  "titles": { "titles": [], "achievementSummary": {} }
}
```

Each member is the unwrapped `content` of the Xbox API response; wrapped `{ "content": ... }` values are also accepted.

- **Profile**: avatar (official Xbox green `#107C10` ring + glow scaled to avatar size), gamertag, real name, Online / Offline status, account tier and platform badge.
- **Platform badge**: derived from online `presence.devices[]`. A device with a named `Full` + `Active` title owns Now Playing; multiple candidates resolve by device-type priority (`Scarlett` > `XboxOne` > `Windows*` > mobile > `Web`, unknown types rank 0, array order breaks ties). A `Background` title named `Home` shows the `Home` placeholder. Full rules: `../docs/xbox-device-priority.md`.
- **Now Playing**: cover, platform, game name, rich presence. With achievement data: `🅖 current/total` (no thousands separator), Crown trophy + unlocked count, mythic icon (only when earned), right-aligned percentage, and progress bar (`progressPercentage`, falling back to gamerscore ratio).
- **KPIs**: Gamerscore, Achievements, Mythics (`settings.Gamerscore`, `titles.achievementSummary.totalAchievementsUnlocked` / `mythicsUnlocked`).
- **Recently Played**: up to 5 titles, excluding the game currently playing, ordered by `titleHistory.lastTimePlayed` when present; cover, name, completion percentage.
- **Mythic achievements** (`achievement.isMythic === true`): Now Playing switches to the blue theme (`#5897DC` title and progress bar, blue card border/background, blue-bordered cover); Recently Played shows the mythic icon 15px after the name, with blue name, percentage, cover border and glow. Non-mythic entries keep the default theme and hide the mythic icon.
- **Online accent** `#58c04a` (presence dot): applied to the `Online` label and the platform icon/text in both the profile and Now Playing.
- **Sizes**: 12×6 (≥900px), 6×6 (≤899px and ≥600px tall), 6×3 (≤899px and ≤599px tall), 3×3 (≤499px), 3×2 (≤499px and ≤299px tall). Achievement-row gaps scale 50 / 25 / 12px; avatar glow scales with avatar diameter.
- Push updates are throttled to at most one render per minute; the newest payload wins.
- All external values are written via `textContent`; image URLs are upgraded to `https`.

## Notes

- Designed for PhoneBox's transparent, dark-themed custom HTML surface.
- Respects `prefers-reduced-motion`.
- Edit the CSS/media queries directly to tune layout for other widget sizes.
