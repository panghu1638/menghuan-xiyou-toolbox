# mhxy-watcher & mhxy-shenshouxian Skill

原生 macOS Swift CLI + 跨 Agent 标准 Skill，用于在「iPhone镜像」窗口中极速、稳定地执行《梦幻西游互通版》宝石商人「神兽涎」查价、达标自动逐个购买、价格账本统计、智能巡检建议与自动熔断停计费。

## 核心能力

- **跑快**：原生编译二进制 + macOS `ScreenCaptureKit` 纯内存静默采图 + Apple `Vision` 本地中文 OCR + 全链路连招，单轮约 **10~16 秒**、仅 **4~6 次**内存采图（零 `screencapture` 弹窗）。
- **跑稳（五道购买安全阀 + 本地熔断锁）**：
  1. 默认只查不买，显式传 `--auto-buy` 才触发买入；
  2. 悬浮窗强核验 `神兽涎` / `仙露丸子` 品名；
  3. 价格双边界（`--min-price 1500000` ~ `--max-price 1510000`）+ `单价 == 总价` 二次互验；
  4. 逐个买入，按**现金前后差额**实证成交并复查最新单价，涨超上限或满 `--max-qty` 立即停手；
  5. 现金不足、背包满、安全锁或连续失败 3 轮时，自动写入本地暂停锁（`~/.local/share/mhxy-watcher/state.json`）并在 JSON 返回 `pause_task: true`；暂停期间后续调用零登录直接跳过、不烧点卡。
- **更聪明（外挂账本与动态调度）**：
  - 每次巡检自动写入 `~/.local/share/mhxy-watcher/history.jsonl`；
  - 自动输出 `price_delta`（较上轮涨跌）、按「每 10 分钟自然降价 ~7,500」精准推算的 `next_interval_min` / `next_check_at`（高价时直接跳至最早到价前 5 分钟、中间免登录省点卡；临近买点切 5~10 分钟紧盯；仍低于上限切 2 分钟连买）与现成中文总结 `report_text`；
  - 支持 `stats`、`pause`、`resume`、`status`、`logout` 管理子命令。

## 编译、同步 Skill 与自测

```bash
bash tools/mhxy-watcher/build.sh
~/.local/bin/mhxy-watcher --self-test
```

`build.sh` 会自动把 [SKILL.md](./skill/SKILL.md) 同步到 `~/.agents/skills/mhxy-shenshouxian/SKILL.md`，并建立软链供 Antigravity / Codex / Grok Bot 共用。
