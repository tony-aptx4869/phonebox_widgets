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
