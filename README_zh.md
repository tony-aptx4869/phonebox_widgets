# PhoneBox Widgets

PhoneBox 自定义 HTML Widget。每个 Widget 都是单个自包含 HTML 片段：无需构建、无外部资源、无依赖。

## 文件

| 文件 | 用途 |
| --- | --- |
| `wbstats-widget.html` | WorkBuddy 状态：WORKING / AVAILABLE / QUESTION / 离线 |
| `gas-widget.html` | 油价与下次调价预测 |
| `xbox-widget.html` | Xbox 资料、正在玩、玩家统计 KPI 与最近玩 |
| `update-phonebox.sh` | 更新 macOS 端 PhoneBoxAgent 与安卓音箱端 PhoneBox APK |

## 安装

1. 在 PhoneBox 中添加 **自定义 HTML** Widget。
2. 将目标 HTML 文件全文粘贴到 Widget。
3. 通过 PhoneBox push 数据向 Widget 提供数据。

三个 Widget 都会在启动时从 `phonebox.data.push` 渲染一次，并在 `phonebox.on('push', ...)` 时重绘。WorkBuddy 与油价每次 push 立即渲染；Xbox 会跳过相同载荷并节流（见下文）。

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

| `state` | 显示 | 视觉 |
| --- | --- | --- |
| `WORKING` | 搬砖ing | 绿色 `#39d98a` 旋转虚线齿轮 + 抖动 |
| `AVAILABLE` | 觉觉ing | 天蓝 `#7ec8ff` 飘浮 `z z z` |
| `QUESTION` | 请回答 | 琥珀色 `#f5b74d` 脉冲圆环 |
| 其他 / 缺失 | 网不通 | 灰色 `#8b95a7` 裂开的爱心 |

- `IDLE`（及任何未知状态）隐藏整个元信息区；`AVAILABLE` 隐藏 session 行；`WORKING` 与 `QUESTION` 同时显示 session 与时间。
- `session_id` / `timestamp` 缺失时显示 `—`。
- 外部数据均通过 `textContent` 写入；左上角 WorkBuddy 图标为内嵌 base64 PNG。

## 油价 Widget

数据路径：`phonebox.data.push.gas.data`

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

- 文件顶部的 `GAS_ORDER` 控制油品显示顺序，默认 `[92, 95, 98, 0]`；缺失或未知油品按默认顺序补齐，最终固定渲染 4 行。
- 每行显示油品号 `#`、两位小数价格与预测：`predict_change_l > 0` 显示红色 `#ff6b6b` 上箭头，`< 0` 显示绿色 `#39d98a` 下箭头，`0` / 缺失 / 非法值显示灰色 `#8b95a7` 的 `-`。预测数值为变化量绝对值，保留两位小数。
- 顶部左侧 `⛽️` + `prov`（`prov` 缺失时仅显示 `⛽️`），右侧 `NEXT MM-DD`（从 `next_change_date` 提取，缺失时 `NEXT —`）。
- 价格缺失或非法时显示 `—`。
- 布局：行数随高度变化——`< 240px` 1 行、`≥ 240px` 2 行、`≥ 370px` 3 行、`≥ 500px` 4 行；宽度 `≥ 400px` 时改为两列：高度 `≥ 370px` 为 2×2（显示全部 4 项），否则两列 1 行（显示前 2 项）。
- 行字号在渲染和 resize 时自动缩放，使首个可见行约占网格单元宽度的 90%（限制在 8–200px）。
- 预测箭头带上下浮动动画（上/下 1s，搁浅左右摇摆 1.8s），`prefers-reduced-motion` 时停止。
- 所有外部数据均通过 `textContent` 写入，不解析为 HTML。

## Xbox Widget

数据路径：`phonebox.data.push.xbox.data`

```json
{
  "account": { "profileUsers": [] },
  "presence": { "state": "Online", "devices": [] },
  "titles": { "titles": [], "achievementSummary": {} }
}
```

每个成员都是 Xbox API 响应的 `content` 解包结果；带 `{ "content": ... }` 包装的值同样兼容。

- **资料区**：头像取自 `GameDisplayPicRaw`（Xbox 官方绿 `#107C10` 2px 外边框 + 随头像尺寸缩放的同色光晕）、Gamertag（`Gamertag`，缺失回退 `ModernGamertag`）、真实姓名（`RealName`，缺失回退 `RealNameOverride`）、`Online` / `Offline` 状态、账户等级（`AccountTier`）与平台徽标。资料字段来自 `account.profileUsers[0].settings[]`。
- **平台徽标**：在线设备取自 `presence.devices[]`，离线回退到 `presence.lastSeen.deviceType`，未知或缺失类型回退为通用 `XBOX` 徽标。设备下存在具名 `Full` + `Active` 标题时，该游戏作为正在玩；多个候选按设备类型优先级判定（`Scarlett` > `XboxOne` > `Windows*` > 移动端 > `Web`，未知类型优先级 0，同优先级取数组靠前者）。无游戏正在玩时，名为 `Home` 的 `Background` + `Active` 标题显示 `Home` 占位。完整规则见 `../docs/xbox-device-priority.md`。
- **正在玩**：封面优先 `titles[].displayImage`，其次 `presence.displayImage`，再回退到 `titles.titles[]` 中匹配标题的封面，最后显示回退图标（Home 为 Xbox 图标，游戏为首字母）；同时显示平台、游戏名与 Rich Presence（`activity.richPresence`）。
- **封面放大**：正在玩标题 ID 为 `750323071`（Home）或 `1864271209`（Microsoft Store）时，封面以中心为原点放大 2 倍，超出部分由封面框裁切。
- **成就**（正在玩标题能按 `titleId` / `modernTitleId` 在 `titles.titles[]` 中匹配到带 `achievement` 数据的条目时显示）：`🅖 当前/总` G 分数（不加千位分隔符）、Crown 奖杯 + 已获成就数（带千位分隔符）、神话图标（仅 `achievement.isMythic === true` 时显示）、靠右百分比与进度条。百分比优先取 `progressPercentage` 并四舍五入、限制在 0–100，缺失时回退为 `currentGamerscore / totalGamerscore`；缺失值显示 `—`。
- **空闲（无游戏正在玩）**：在线显示 `Online` + `No game playing`；离线显示 `Offline` + `Last seen @ MM-DD HH:mm[: 标题名]`，来自 `presence.lastSeen`（UTC 固定换算为 UTC+8，不显示秒；缺失回退 `Not recently online`）。封面显示 Xbox 图标，成就区隐藏。
- **KPI**：Gamerscore（带 `🅖` 前缀）、Achievements（`titles.achievementSummary.totalAchievementsUnlocked`）、Mythics（`mythicsUnlocked`）；缺失显示 `—`。
- **最近玩**：最多 5 条，取 `type` 为 `Game` 或无 `type` 的条目，排除当前正在玩的游戏（按标题 ID 或名称匹配）；`titleHistory.visible === false` 或无 `lastTimePlayed` 的条目跳过；所有候选都有 `titleHistory.lastTimePlayed` 时按其倒序排列，否则保持 API 顺序（无 `titleHistory` 的条目保留，并强制使用 API 顺序）；每条显示封面（回退首字母）、名称与完成百分比（未知显示 `—`）。
- **神话成就**（`achievement.isMythic === true`）：正在玩切换为蓝色主题（标题与进度条 `#5897DC`、卡片蓝色边框与底色、封面蓝色边框，顶部行文字改为 `#9cc4ee`）；最近玩条目标题后 15px 显示神话图标，名称、百分比、封面边框与光晕均为蓝色。非神话条目保持默认主题并隐藏神话图标。
- **在线强调色** `#58c04a`：用于 `Online` 文字与圆点、资料区和正在玩的平台图标与文字、正在玩顶部行与进度条、3×2 在线紧凑状态行（神话主题覆盖处除外）。
- **3×2 紧凑布局**（宽 ≤499px 且高 ≤299px）：隐藏封面；紧凑行在线时显示 `Playing · <游戏名>` 或 `Online · No game playing`，离线时显示 `Last seen @ ...` 或 `Not recently online`。
- **尺寸**：12×6（≥900px）、6×6（≤899px 且高 ≥600px）、6×3（≤899px 且高 ≤599px）、3×3（≤499px）、3×2（≤499px 且高 ≤299px）。成就行间距按 50 / 25 / 12px 缩放；头像光晕随头像直径缩放。
- **刷新**：相同的 `xbox.data` 载荷会被跳过；最多每 15 秒渲染一次，等待期间新载荷覆盖旧载荷；不含 `xbox` 数据的载荷立即应用并重置节流窗口。首屏来自 `phonebox.data.push`，Widget 自身不发请求。已加载完成的同一图片地址不会重复赋值；图片 6 秒仍未完成时追加 `_xw` 参数重试一次。
- 所有外部数据均通过 `textContent` 写入；图片地址升级为 `https`。

## 说明

- 适配 PhoneBox 透明背景、深色主题的自定义 HTML 区域。
- 支持 `prefers-reduced-motion`。
- 如需适配其他尺寸，直接调整 CSS / 媒体查询。
