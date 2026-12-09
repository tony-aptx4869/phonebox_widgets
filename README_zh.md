# PhoneBox Widgets

PhoneBox 自定义 HTML Widget。每个 Widget 都是单个自包含 HTML 片段：无需构建、无外部资源、无依赖。

## 文件

| 文件 | 用途 |
| --- | --- |
| `wbstats-widget.html` | WorkBuddy 状态：工作中 / 空闲 / 待回答 / 离线 |
| `gas-widget.html` | 油价与下次调价预测 |

## 安装

1. 在 PhoneBox 中添加 **自定义 HTML** Widget。
2. 将目标 HTML 文件全文粘贴到 Widget。
3. 通过 PhoneBox push 数据向 Widget 提供数据。

两个 Widget 都会在 `phonebox.on('push', ...)` 时重绘，并在启动时从 `phonebox.data.push` 渲染一次。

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

## 说明

- 适配 PhoneBox 透明背景、深色主题的自定义 HTML 区域。
- 支持 `prefers-reduced-motion`。
- 如需适配其他尺寸，直接调整 CSS / 媒体查询。
