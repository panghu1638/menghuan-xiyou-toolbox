# mhxy-watcher & mhxy-shenshouxian Skill

原生 macOS Swift CLI + 跨 Agent 标准 Skill，用于在「iPhone镜像」窗口中极速、稳定地执行《梦幻西游互通版》宝石商人「神兽涎」查价、达标自动逐个购买、**Mac 本机秒级精准值守**、价格账本统计与自动熔断停计费。

## 核心能力

- **准（Mac 本机原子时钟值守，误差 < 1 秒）**：内置 `watch-start / watch-stop / watch-status`，彻底摆脱云端例行任务 2~6 分钟漂移和隧道断连；按每 10 分钟 `:x0:10` 刷新周期与每次降价 `7,500` 精准推算最早到价点，在 `:x0:05` 准时登录、`:x0:12` 刷新后第 2 秒进店抢购，中间零点卡消耗；买到货/需补钱自动发 macOS 系统通知。
- **快**：原生编译二进制 + `ScreenCaptureKit` 纯内存静默采图 + Apple `Vision` 本地中文 OCR + 全链路连招，单轮约 10~16 秒、仅 4~6 次内存采图。
- **稳（五道购买安全阀 + 断连快退 + 本地熔断锁）**：
  1. 默认只查不买，显式传 `--auto-buy` 才触发买入；
  2. 悬浮窗强核验 `神兽涎` / `仙露丸子` 品名；
  3. 价格双边界（`1,500,000 ~ 1,510,000`）+ `单价 == 总价` 二次互验；
  4. 逐个买入（默认单轮上限 `--max-qty 10`），每次按现金前后差额实证成交并实时刷新买后最新单价，涨超上限立即停手；
  5. 识别 `iPhone镜像` 断连/锁屏并自动留证 `last_error.png`；现金低于 150 万、背包满、安全锁或连续失败 3 轮时自动熔断暂停并停掉值守，零点卡空耗。

## 编译、同步 Skill 与自测

```bash
bash tools/mhxy-watcher/build.sh
~/.local/bin/mhxy-watcher --self-test
```

## 常用命令

```bash
# 启动本机精准值守（推荐：替代云端定时）
~/.local/bin/mhxy-watcher watch-start --auto-buy --max-price 1510000 --max-qty 10 --immediate

# 查看值守状态与下次精准登录时间
~/.local/bin/mhxy-watcher watch-status

# 暂停任务并停止值守 / 补钱后恢复并续扫
~/.local/bin/mhxy-watcher pause 手动暂停
~/.local/bin/mhxy-watcher resume && ~/.local/bin/mhxy-watcher watch-start --auto-buy --max-price 1510000 --max-qty 10 --immediate

# 查看今日战绩
~/.local/bin/mhxy-watcher stats --days 1
```
