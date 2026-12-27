# PhoneBox Widgets

Custom HTML widgets for PhoneBox. Each widget is a single self-contained HTML fragment: no build step, no external assets, no dependencies.

## Files

| File | Purpose |
| --- | --- |
| `wbstats-widget.html` | WorkBuddy status: WORKING / AVAILABLE / QUESTION / offline |
| `gas-widget.html` | Gasoline prices and the next predicted price change |
| `xbox-widget.html` | Xbox profile, now playing, gamertag KPIs and recently played |
| `update-phonebox.sh` | Update the macOS PhoneBoxAgent server and the Android speaker APK |

## Install

1. Open PhoneBox and add a **Custom HTML** widget.
2. Paste the full contents of the desired HTML file into the widget.
3. Feed the widget data through PhoneBox push data.

All widgets render once from `phonebox.data.push` at startup and re-render on `phonebox.on('push', ...)`. The WorkBuddy and Gas widgets render on every push immediately; Xbox skips identical payloads and throttles updates (see below).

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

| `state` | Display | Visual |
| --- | --- | --- |
| `WORKING` | 搬砖ing | Green `#39d98a` spinning dashed gear with shake |
| `AVAILABLE` | 觉觉ing | Sky blue `#7ec8ff` drifting `z z z` |
| `QUESTION` | 请回答 | Amber `#f5b74d` pulsing rings |
| anything else / missing | 网不通 | Grey `#8b95a7` breaking heart |

- `IDLE` (and any unknown state) hides the whole metadata block; `AVAILABLE` hides the session row; `WORKING` and `QUESTION` show both session and timestamp.
- Missing `session_id` / `timestamp` render as `—`.
- Values are written via `textContent`. The WorkBuddy logo is an embedded base64 PNG in the top-left corner.

## Gas widget

Data path: `phonebox.data.push.gas.data`

```json
{
  "prov": "山东",
  "p0": 7.51,
  "p92": 7.59,
  "p95": 8.12,
  "p98": 9.10,
  "predict_change_l": -0.08,
  "next_change_date": "2026-12-11"
}
```

- `GAS_ORDER` at the top of the file controls grade order. Default: `[92, 95, 98, 0]`; missing or unknown grades are filled from the default order, so 4 rows are always rendered.
- Each row shows grade `#`, price to two decimals, and the prediction: `↑` (red `#ff6b6b`) when `predict_change_l > 0`, `↓` (green `#39d98a`) when `< 0`, and `-` (grey `#8b95a7`) when `0` / missing / invalid. The prediction number is the absolute delta to two decimals.
- Header: `⛽️` + `prov` on the left (`⛽️` only when `prov` is missing); `NEXT MM-DD` on the right (extracted from `next_change_date`, `NEXT —` when missing).
- Missing or invalid prices display `—`.
- Layout: rows follow widget height — 1 row below 240px, 2 rows at ≥240px, 3 rows at ≥370px, 4 rows at ≥500px. At width ≥400px the grid switches to 2 columns: 2×2 when height ≥370px, otherwise 2 columns × 1 row (first 2 grades).
- The row font size auto-fits on render and resize so the first visible row fills about 90% of the grid cell width (clamped 8–200px).
- Prediction arrows animate (up/down 1s, flat sway 1.8s) and stop under `prefers-reduced-motion`.
- All external values are written via `textContent`, not parsed as HTML.

## Xbox widget

Data path: `phonebox.data.push.xbox.data`

```json
{
  "account": { "profileUsers": [] },
  "presence": { "state": "Online", "devices": [] },
  "titles": { "titles": [], "achievementSummary": {} }
}
```

Each member is the unwrapped `content` of the Xbox API response; wrapped `{ "content": ... }` values are also accepted.

- **Profile**: avatar from `GameDisplayPicRaw` (official Xbox green `#107C10` 2px ring + same-color glow scaled to avatar size), gamertag (`Gamertag`, fallback `ModernGamertag`), real name (`RealName`, fallback `RealNameOverride`), `Online` / `Offline` status, account tier (`AccountTier`) and platform badge. Profile fields come from `account.profileUsers[0].settings[]`.
- **Platform badge**: online devices come from `presence.devices[]`; offline falls back to `presence.lastSeen.deviceType`; unknown or missing types fall back to the generic `XBOX` badge. A device with a named `Full` + `Active` title owns Now Playing; multiple candidates resolve by device-type priority (`Scarlett` > `XboxOne` > `Windows*` > mobile > `Web`, unknown types rank 0, array order breaks ties). When no game is playing, a `Background` + `Active` title named `Home` shows the `Home` placeholder. Full rules: `../docs/xbox-device-priority.md`.
- **Now Playing**: cover from `titles[].displayImage` → `presence.displayImage` → matching `titles.titles[]` cover → fallback icon (Xbox icon for Home, first letter for a game). Also shows platform, game name and Rich Presence (`activity.richPresence`).
- **Cover zoom**: when the playing title ID is `750323071` (Home) or `1864271209` (Microsoft Store), the cover is scaled 2× around its center and clipped by the cover frame.
- **Achievements** (shown when the playing title matches an entry with `achievement` data in `titles.titles[]` by `titleId` / `modernTitleId`): `🅖 current/total` gamerscore without thousands separators, Crown trophy + unlocked achievements count (with thousands separators), mythic icon only when `achievement.isMythic === true`, right-aligned percentage, and progress bar. Percentage = rounded clamped `progressPercentage`, falling back to `currentGamerscore / totalGamerscore`; missing values show `—`.
- **Idle (no game playing)**: online shows `Online` with `No game playing`; offline shows `Offline` with `Last seen @ MM-DD HH:mm[: titleName]` from `presence.lastSeen` (UTC converted to fixed UTC+8, seconds omitted; fallback `Not recently online`). The cover shows the Xbox icon and achievements are hidden.
- **KPIs**: Gamerscore (with `🅖` prefix), Achievements (`titles.achievementSummary.totalAchievementsUnlocked`), Mythics (`mythicsUnlocked`); missing values show `—`.
- **Recently Played**: up to 5 entries with `type` = `Game` or no `type`, excluding the game currently playing (matched by title ID or name); entries whose `titleHistory` is hidden (`visible === false`) or has no `lastTimePlayed` are skipped; sorted by `titleHistory.lastTimePlayed` descending when all candidates provide it, otherwise API order (entries without `titleHistory` are kept and force API order); each row shows cover (first-letter fallback), name and completion percentage (`—` when unknown).
- **Mythic achievements** (`achievement.isMythic === true`): Now Playing switches to the blue theme (`#5897DC` title and progress bar, blue card border/background, blue-bordered cover, top row text `#9cc4ee`); Recently Played shows the mythic icon 15px after the name, with blue name, percentage, cover border and glow. Non-mythic entries keep the default theme and hide the mythic icon.
- **Online accent** `#58c04a`: used for the `Online` label and dot, platform icon/text in the profile and Now Playing, the Now Playing top row and progress bar, and the 3×2 compact status line when online (overridden by the mythic theme where noted).
- **3×2 compact layout** (≤499px wide and ≤299px tall): hides the cover; the compact line shows `Playing · <game>` or `Online · No game playing` when online, and `Last seen @ ...` or `Not recently online` when offline.
- **Sizes**: 12×6 (≥900px), 6×6 (≤899px and ≥600px tall), 6×3 (≤899px and ≤599px tall), 3×3 (≤499px), 3×2 (≤499px and ≤299px tall). Achievement-row gaps scale 50 / 25 / 12px; avatar glow scales with avatar diameter.
- **Refresh**: identical `xbox.data` payloads are skipped; updates render at most once every 15 seconds and the newest payload wins; payloads without `xbox` data apply immediately and reset the throttle window. The first render comes from `phonebox.data.push`; the widget never fetches data itself. Images already loaded for the same URL are not reassigned; an image still unfinished after 6 seconds is retried once with a `_xw` cache-busting query.
- All external values are written via `textContent`; image URLs are upgraded to `https://`.

## Notes

- Designed for PhoneBox's transparent, dark-themed custom HTML surface.
- Respects `prefers-reduced-motion`.
- Edit the CSS/media queries directly to tune layout for other widget sizes.
