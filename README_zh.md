# PhoneBox Widgets

PhoneBox 自定义 HTML Widget。每个 Widget 都是单个自包含 HTML 片段：无需构建、无外部资源、无依赖。

## 文件

| 文件 | 用途 |
| --- | --- |
| `wbstats-widget.html` | WorkBuddy 状态：工作中 / 空闲 / 待回答 / 离线 |
| `gas-widget.html` | 油价与下次调价预测 |
| `xbox-widget.html` | Xbox 资料、正在玩、玩家统计 KPI 与最近玩 |

## 安装

1. 在 PhoneBox 中添加 **自定义 HTML** Widget。
2. 将目标 HTML 文件全文粘贴到 Widget。
3. 通过 PhoneBox push 数据向 Widget 提供数据。

三个 Widget 都会在 `phonebox.on('push', ...)` 时重绘，并在启动时从 `phonebox.data.push` 渲染一次。

## AI 提示词

将下面提示词交给 AI Agent，让它把任意 HTML 部署到 PhoneBox 指定页面的自定义 HTML 中。

```text
你要把 HTML 部署到 PhoneBox。PhoneBox 可运行于 macOS、Windows、Linux。

目标：把我提供的 HTML 写入指定页面的某一个自定义 HTML Widget，其他内容一律不改。

规则：
1. 只有当我明确说「部署」「同步」或「写入」时，才可以修改 PhoneBox 配置。在此之前只做检查，并给出预览 diff。
2. 先识别操作系统。优先使用正在运行的 PhoneBox 本地 API，不要写死路径。配置路径参考：
   - macOS: ~/Library/Application Support/PhoneBox/config.json
   - Windows: %APPDATA%\PhoneBox\config.json
   - Linux: $XDG_CONFIG_HOME/PhoneBox/config.json 或 ~/.config/PhoneBox/config.json
3. 若目标页面或 Widget 不明确（例如同一页有多个自定义 HTML Widget），先问我确认，不要猜。
4. 编辑前备份配置。备份不要放进工作区；类 Unix 系统上要限制权限。
5. 从磁盘或完整配置接口取得可写的完整配置。如果 GET /api/config 返回的是脱敏视图，只用它取版本/状态，不要直接拿它当 PUT 请求体。
6. 深拷贝配置。只修改 pages[id=<page>].widgets[type=html][<target index>].options.html，或目标 Widget 对应的等价字段。
7. 递归 diff，确认除目标 HTML 外没有字段变化。幂等无变化可以接受。
8. 用 GET /api/config 取版本，带请求头 X-Config-Version，把完整配置 PUT 到 /api/settings。
9. 通过 API 和磁盘配置分别回读，确认部署后的 HTML 与源文件完全一致。
10. 跳转到目标页面（例如 /api/goto/<page>?countdown=0），条件允许时做可视化验证。若使用 ADB，先连接设备，等页面稳定后再截图。
11. 除非我明确要求，否则不要 commit 或 push 到 Git。未经要求，不要覆盖 HTML 中已有的用户文案或数据契约。

报告内容：操作系统、目标页面/Widget、备份路径、修改前后版本、diff 摘要、验证结果、剩余风险。
```

## WorkBuddy 状态 Widget

数据路径：`phonebox.data.push.wbstats.data`

```json
{
  "state": "WORKING",
  "timestamp": "2026-12-09 22:30",
  "session_id": "abc123"
}
```

状态：

| `state` | 显示 |
| --- | --- |
| `WORKING` | 搬砖ing |
| `AVAILABLE` | 觉觉ing |
| `QUESTION` | 请回答 |
| 其他 / 缺失 | 网不通 |

`IDLE` 隐藏下方两行元信息；`AVAILABLE` 隐藏 session 行。

## 油价 Widget

数据路径：`phonebox.data.push.gas.data`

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

- 文件顶部的 `GAS_ORDER` 控制油品显示顺序，默认 `[92, 95, 98, 0]`。
- `predict_change_t > 0`：上调；`< 0`：下调；`0` / 缺失：搁浅。
- `next_change_date` 显示为 `NEXT MM-DD`。
- 油价行数随 Widget 尺寸变化：高 Widget 显示 1 / 2 / 3 / 4 行，宽 Widget 使用两列布局。
- 所有外部数据均通过 `textContent` 写入，不解析为 HTML。

## Xbox Widget

数据路径：`phonebox.data.push.xbox.data`

```json
{
  "account": { "profileUsers": [] },
  "presence": { "state": "Online", "devices": [] },
  "summary": { "people": [] },
  "titles": { "titles": [], "achievementSummary": {} }
}
```

每个成员都是 Xbox API 响应的 `content` 解包结果；带 `{ "content": ... }` 包装的值同样兼容。

- **资料区**：头像（Xbox 官方绿 `#107C10` 外边框 + 随头像尺寸缩放的同色光晕）、Gamertag、真实姓名、Online / Offline 状态、账户等级与平台徽标。
- **平台徽标**：取自在线时的 `presence.devices[]`。设备下存在具名 `Full` + `Active` 标题时，该游戏作为正在玩；多个候选按设备类型优先级判定（`Scarlett` > `XboxOne` > `Windows*` > 移动端 > `Web`，未知类型优先级 0，同优先级取数组靠前者）。名为 `Home` 的 `Background` 标题显示 `Home` 占位。完整规则见 `../docs/xbox-device-priority.md`。
- **正在玩**：封面、平台、游戏名、Rich Presence。有成就数据时显示 `🅖 当前/总`（不加千位分隔符）、Crown 奖杯 + 已获成就数、神话图标（仅获得时显示）、靠右的百分比与进度条（`progressPercentage`，缺失时回退为 G 分数比值）。
- **KPI**：Gamerscore、Achievements、Mythics（`settings.Gamerscore`、`titles.achievementSummary.totalAchievementsUnlocked` / `mythicsUnlocked`）。
- **最近玩**：最多 5 条，排除当前正在玩的游戏，有 `titleHistory.lastTimePlayed` 时按其倒序排列；显示封面、名称、完成百分比。
- **神话成就**（`achievement.isMythic === true`）：正在玩切换为蓝色主题（标题与进度条 `#5897DC`、卡片蓝色边框与底色、封面蓝色边框）；最近玩条目标题后 15px 显示神话图标，名称、百分比、封面边框与光晕均为蓝色。非神话条目保持默认主题并隐藏神话图标。
- **在线强调色** `#58c04a`（在线圆点色）：用于 `Online` 文字以及资料区和正在玩的平台图标与文字。
- **尺寸**：12×6（≥900px）、6×6（≤899px 且高 ≥600px）、6×3（≤899px 且高 ≤599px）、3×3（≤499px）、3×2（≤499px 且高 ≤299px）。成就行间距按 50 / 25 / 12px 缩放；头像光晕随头像直径缩放。
- push 更新节流为每分钟最多渲染一次，新载荷覆盖旧载荷。
- 所有外部数据均通过 `textContent` 写入；图片地址升级为 `https`。

## 说明

- 适配 PhoneBox 透明背景、深色主题的自定义 HTML 区域。
- 支持 `prefers-reduced-motion`。
- 如需适配其他尺寸，直接调整 CSS / 媒体查询。
