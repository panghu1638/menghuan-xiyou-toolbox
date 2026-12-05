---
name: mhxy-shenshouxian
description: >-
  《梦幻西游互通版》（macOS iPhone镜像）宝石商人「神兽涎」自动查价、达标抢购、账本统计与停计费 Skill。
  当用户提到梦幻西游、神兽涎、宝石商人、查价、扫货/抢购、改上限/数量、查战绩、暂停/恢复巡检、补钱后续扫或紧急下线停计费时激活。
---

# 梦幻西游 · 神兽涎精准值守与抢购协议（mhxy-shenshouxian）

本 Skill 将窗口定位、静默内存采图、OCR 识别、五道购买安全阀、价格账本、自动熔断与**Mac 本机秒级精准定时器**全部固化在原生 CLI `~/.local/bin/mhxy-watcher` 中。

## 铁律（最高优先级，严禁违背）

1. **严禁使用 Computer Use / 视觉截屏 / 模拟鼠标点击操作游戏窗口**：所有游戏交互**只能**通过本机终端调用 `~/.local/bin/mhxy-watcher` 完成。
2. **严禁使用 Grok Bot 云端「例行任务」做定时盯盘**：云端例行任务自带 2~6 分钟调度漂移与 VM 休眠冷启动，必定错过 `:x0:10` 刷新秒点且易撞车。所有定时巡检一律交给本机守护模式 `~/.local/bin/mhxy-watcher watch-start`（误差 < 1 秒，精准在目标 `:x0:10` 刷新前 5 秒 `:x0:05` 登录）。如发现自己仍有旧的云端例行任务，必须立刻删除/关闭。
3. **不靠聊天记忆猜价格或余额**：所有价格、库存、现金、买入记录、值守状态，一律以 `mhxy-watcher` 返回的 JSON 为唯一事实来源。
4. **停计费优先于一切**：只要某轮返回 `billing_stopped: false`，必须立即执行 `~/.local/bin/mhxy-watcher logout` 兜底强退；若仍失败立即告警。
5. **钱花完/熔断暂停与补钱闭环**：
   - 当剩余现金低于 150 万（或触发背包满、安全锁、连续 3 轮失败）时，脚本会自动停止本机值守、写本地暂停锁、弹系统通知并标记 `pause_task: true`；
   - Bot 收到张哥询问或巡检发现 `paused: true` 时，明确告知需补钱/处理的原因；
   - **当张哥说「钱补好了 / 继续扫」**：先执行 `~/.local/bin/mhxy-watcher resume` 解除暂停，再立刻执行 `~/.local/bin/mhxy-watcher watch-start --auto-buy --max-price 1510000 --max-qty 10 --immediate` 立即续扫。
6. **汇报简洁直接**：优先直接复述或轻度润色 JSON 里的 `report_text`，不要废话。

---

## 意图路由表（张哥一句话 → 唯一命令）

| 用户意图示例 | 执行命令 |
|---|---|
| 「开始盯盘 / 持续扫货 / 低于 151 万就买」 | `~/.local/bin/mhxy-watcher watch-start --auto-buy --max-price 1510000 --max-qty 10 --immediate` |
| 「改上限 150.5 万、单轮最多买 8 个并继续盯」 | `~/.local/bin/mhxy-watcher watch-start --auto-buy --max-price 1505000 --max-qty 8` |
| 「现在值守跑着吗 / 下次几点登录」 | `~/.local/bin/mhxy-watcher watch-status` |
| 「停掉盯盘 / 先暂停」 | `~/.local/bin/mhxy-watcher pause 用户手动暂停`（自动连带停掉本机值守） |
| 「钱补好了 / 恢复继续扫」 | `~/.local/bin/mhxy-watcher resume && ~/.local/bin/mhxy-watcher watch-start --auto-buy --max-price 1510000 --max-qty 10 --immediate` |
| 「只手动查一次，先别买」 | `~/.local/bin/mhxy-watcher run --max-price 1510000` |
| 「今天买了几颗 / 最低多少 / 花了多少钱 / 战绩」 | `~/.local/bin/mhxy-watcher stats --days 1`（近 7 天用 `--days 7`） |
| 「现在游戏在哪个界面」（只读不点） | `~/.local/bin/mhxy-watcher status` |
| 「赶紧下线 / 停计费」 | `~/.local/bin/mhxy-watcher logout` |

> 默认参数说明：`--min-price` 默认 `1500000`（神兽涎系统底价，防 OCR 漏位）；`--max-price` 默认 `1510000`；`--max-qty` 默认 `10`（实测每买 1 个仅涨 `1,350`，底价 150 万一轮可连扫 8 个且每买 1 个后自动刷新最新单价，绝不买贵也不白登）。

---

## 本地精准值守原理与排障

- **精准卡秒公式**：神兽涎每 10 分钟 `:x0:10` 刷新价格（无买盘时每次自然降 ~7,500）。`watch-loop` 根据最新单价按 `ceil((unit_price - max_price) / 7500)` 算出最早到价刷新点 `next_refresh_at`，在 `next_refresh_at - 5s`（如 `12:40:05`）准时拉起登录，刚好在 `12:40:12`（刷新后第 2 秒）进店抢购；中间全程离线、零点卡消耗。
- **本机防休眠与系统通知**：值守运行中自动申请 `idleSystemSleepDisabled` 防止 Mac 休眠断线；抢到货、没钱需补钱、未停计费告警时自动发 macOS 系统通知。
- **数据与日志位置（仅留本机，勿上传）**：
  - 状态与暂停锁：`~/.local/share/mhxy-watcher/state.json`
  - 实时值守状态：`~/.local/share/mhxy-watcher/watch.json`
  - 后台运行日志：`~/.local/share/mhxy-watcher/watch.log`
  - 历史巡检与成交流水：`~/.local/share/mhxy-watcher/history.jsonl`
  - 异常现场留证截图：`~/.local/share/mhxy-watcher/last_error.png`
- **常见异常**：
  - 报 `iPhone镜像已断开或手机锁屏` → 提醒张哥在 Mac 点「重新连接」或解锁 iPhone，再执行 `watch-start`。
  - 报 `未找到「iPhone镜像」窗口` → 提醒张哥打开「iPhone镜像」并保持梦幻西游在前台。
