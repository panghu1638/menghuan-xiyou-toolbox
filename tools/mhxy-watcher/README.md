# mhxy-watcher

原生 macOS Swift CLI，用于在「iPhone镜像」窗口中极速、稳定地执行《梦幻西游互通版》宝石商人「神兽涎」查价、达标自动逐个购买与自动退回停计费流程，供 Grok Bot 等本地 Agent 单命令调用。

## 特点

- **跑快**：原生编译二进制 + macOS `ScreenCaptureKit` 纯内存静默采图 + Apple `Vision` 本地中文 OCR + 全链路连招一气呵成，整轮约 **16 秒**、仅 **4~6 次**内存采图（零 `screencapture` 命令行弹窗/落盘）。
- **跑稳（五道购买安全阀）**：
  1. 默认只查不买，仅显式传 `--auto-buy` 才触发购买；
  2. 悬浮窗强核验 `神兽涎` / `仙露丸子` 品名；
  3. 价格双边界（`--min-price 1500000` ~ `--max-price 1510000`）+ `单价 == 总价` 二次互验（防 OCR 漏位或数量异常）；
  4. 逐个购买，每次通过**现金前后差额**实证成交并复核最新单价，一旦涨破上限/现金不足/达到 `--max-qty` 立刻停手；
  5. 遇安全锁、密码框、背包满或现金不足时，JSON 返回 `pause_task: true` 与 `pause_reason`，供 Grok Bot 自动暂停定时任务并告警；无论中途是否异常，均强制执行退出并验证停计费。
- **跑顺**：单命令返回标准 JSON，Grok Bot 直接读结果汇报。

## 编译与自测

```bash
bash tools/mhxy-watcher/build.sh
~/.local/bin/mhxy-watcher --self-test
```

## 常用命令

```bash
# 只查价不买（默认安全模式）
~/.local/bin/mhxy-watcher run --max-price 1510000

# 达标自动逐个买（单价 150 万 ~ 151 万之间才买，单轮最多 5 个，买完自动停计费）
~/.local/bin/mhxy-watcher run --auto-buy --max-price 1510000 --max-qty 5

# 只读检查当前界面状态（不点击）
~/.local/bin/mhxy-watcher status

# 紧急强退并确认停计费
~/.local/bin/mhxy-watcher logout
```
