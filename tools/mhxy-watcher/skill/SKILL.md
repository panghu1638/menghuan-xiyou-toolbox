---
name: mhxy-shenshouxian
description: >-
  《梦幻西游互通版》（macOS iPhone镜像）宝石商人「神兽涎」自动查价、达标抢购、账本统计与停计费 Skill。
  当用户提到梦幻西游、神兽涎、宝石商人、查价、扫货/抢购、改上限/数量、查战绩、暂停/恢复巡检或紧急下线停计费时激活。
---

# 梦幻西游 · 神兽涎自动查价与抢购协议（mhxy-shenshouxian）

本 Skill 将所有窗口定位、静默内存采图、OCR 识别、五道安全阀校验、价格账本与防烧点卡熔断固化在原生 CLI `~/.local/bin/mhxy-watcher` 中。

## 铁律（最高优先级，严禁违背）

1. **严禁使用 Computer Use / 视觉截屏 / 模拟鼠标点击操作游戏窗口**：不得自行截屏、不得自行点击 `iPhone镜像`，所有游戏交互**只能**通过本机终端调用 `~/.local/bin/mhxy-watcher` 完成。
2. **不靠聊天记忆猜价格或余额**：所有价格、库存、现金、买入记录、是否停计费，一律以 `mhxy-watcher` 返回的 JSON 为唯一事实来源，禁止编造数字。
3. **停计费优先于一切**：只要某轮返回 `billing_stopped: false`，必须立即执行 `~/.local/bin/mhxy-watcher logout` 兜底强退；若仍返回 `false`，立即向张哥告警。
4. **熔断暂停必须尊重**：当 JSON 返回 `pause_task: true` 或 `skipped_due_to_pause: true`，必须**立即停止/暂停后续定时或循环巡检**，并把 `pause_reason` 通知张哥；未经张哥说「恢复/继续」，禁止传 `--force` 或执行 `resume`。
5. **汇报简洁直接**：优先直接复述或轻度润色 JSON 里的 `report_text`，不要长篇废话。

---

## 意图路由表（张哥一句话 → 唯一命令）

| 用户意图示例 | 执行命令 |
|---|---|
| 「查一下 / 跑一轮 / 盯着低于 151 万就买」 | `~/.local/bin/mhxy-watcher run --auto-buy --max-price 1510000 --max-qty 5` |
| 「只查价，先别买」 | `~/.local/bin/mhxy-watcher run --max-price 1510000` |
| 「上限改成 150.5 万，一轮最多买 3 个」 | `~/.local/bin/mhxy-watcher run --auto-buy --max-price 1505000 --max-qty 3` |
| 「今天最低多少 / 买了几颗 / 花了多少钱 / 战绩」 | `~/.local/bin/mhxy-watcher stats --days 1`（近 7 天用 `--days 7`） |
| 「暂停任务 / 先停一下」 | `~/.local/bin/mhxy-watcher pause 用户手动暂停` |
| 「恢复任务 / 充好钱了继续」 | `~/.local/bin/mhxy-watcher resume`（恢复后再按需跑一轮 `run`） |
| 「现在游戏在哪个界面」（只读不点） | `~/.local/bin/mhxy-watcher status` |
| 「赶紧下线 / 停计费」 | `~/.local/bin/mhxy-watcher logout` |

> 默认参数说明：`--min-price` 默认 `1500000`（神兽涎系统底价，低于此值视为 OCR 异常直接拦截）；`--max-price` 默认 `1510000`；`--max-qty` 默认 `5`（逐个买入，每次按现金前后差额确认成交并重查单价，涨超上限立刻停手）。

---

## JSON 返回决策树

每次调用 `~/.local/bin/mhxy-watcher run ...` 后，按以下顺序读取 stdout 的单行 JSON：

1. **`billing_stopped == false`**（最高警报）：
   - 立刻补跑 `~/.local/bin/mhxy-watcher logout`。
   - 若补跑后仍 `billing_stopped == false`，立即高优告警通知张哥人工退出，防止继续扣点卡。
2. **`pause_task == true`**：
   - 本地已自动写入暂停锁（`~/.local/share/mhxy-watcher/state.json`），即使外部定时任务再次触发也会零登录直接跳过。
   - **同时取消/暂停你自己的定时或循环巡检任务**，汇报 `report_text` 与 `pause_reason`（常见原因：剩余现金不足、道具栏已满、安全锁/密码弹窗、连续失败 3 轮熔断）。
3. **`bought_count > 0`**：
   - 立刻向张哥报喜：汇报买入个数 `bought_count`、成交价列表 `buy_prices`、最新单价、剩余现金 `cash_after`、`billing_stopped` 状态。
   - 下一次定时严格按返回的 `next_interval_min` / `next_check_at` 设置（如果买完后单价仍 ≤ 上限会给 `2` 分钟立刻继续扫；如果买完后单价已涨高，会按新价差自动往后推，绝不白登录）。
4. **正常未买（`ok == true && bought_count == 0`）**：
   - 直接汇报 `report_text`（已包含单价、距上限差价、较上轮涨跌、现金、停计费确认与下次精准卡点时间）。
   - **精准对齐每 10 分钟 `:x0:10` 刷新周期（如 `05:10:10`），严禁高价时频繁登录空耗点卡！**
     - 神兽涎每 10 分钟的 `:x0:10` 刷新一次价格，无买盘时每次自然降价约 `7,500`（慢时约 `6,500`）。
     - 脚本已自动按 `ceil((unit_price - max_price) / 7500)` 算出**最早可能到价的那次 `:x0:10` 刷新（`next_refresh_at`）**，并只**提前 1 分钟（`next_check_at`，如 `05:09`）**安排启动。
     - 当 `mhxy-watcher run` 在 `:x0:10` 刷新前 1~2 分钟内启动时，脚本会自动保持**离线零点卡等待**，精准等到 `:x0:05` 再点登录，刚好在 `:x0:12`（刷新后第 2 秒）打开神兽涎看最新价并抢购！
     - 定时任务必须严格按 JSON 返回的 `next_check_at` 续约（例如 `05:09`）；若到点刷新后仍偏高，则按新价差继续跳到下一次目标 `:x0:10` 前 1 分钟。
5. **单次报错（`ok == false`）**：
   - 如实汇报 `error` 和 `billing_stopped` 状态；连续 3 轮失败会自动熔断暂停（`pause_task: true`）。

---

## 本地文件与故障排查

- 二进制入口：`~/.local/bin/mhxy-watcher`
- 源码与编译脚本：`/Users/huziyou/Desktop/git仓库🌟级排行/梦幻西游工具箱/tools/mhxy-watcher/`
- 本地状态与账本（只留本机，勿上传）：
  - `~/.local/share/mhxy-watcher/state.json`（暂停锁、连错计数、上轮价格/现金）
  - `~/.local/share/mhxy-watcher/history.jsonl`（历史巡检与成交流水）
- 自检命令：`~/.local/bin/mhxy-watcher --self-test`
- 常见异常：
  - 报 `未找到「iPhone镜像」窗口` → 提醒张哥打开 macOS「iPhone镜像」并保持梦幻西游在前台。
  - 报 `内存采图失败` → 提醒张哥检查系统设置中的屏幕录制权限。
