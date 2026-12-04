# mhxy-watcher

原生 macOS Swift CLI，用于在「iPhone镜像」窗口中极速、稳定地执行《梦幻西游互通版》宝石商人「神兽涎」查价与自动退回角色选择（停计费）流程，供 Grok Bot 等本地 Agent 单命令调用。

## 特点

- **跑快**：编译后的原生二进制 + macOS `ScreenCaptureKit` 纯内存静默采图 + Apple `Vision` 本地中文 OCR + 全链路连招一气呵成，整轮仅 **16 秒左右**、内存采图仅 **4~6 次**（零 `screencapture` 命令行弹窗/落盘）。
- **跑稳**：实时读取 `iPhone镜像` 窗口位置与尺寸（窗口挪动不漂移）；严格只看价不点购买；无论中途哪步失败/超时，强制执行最多 3 轮退出并验证回到登录界面，防止持续扣点卡。
- **跑顺**：一条命令输出标准单行 JSON（含 `--help` 帮助说明），Grok Bot 直接读结果汇报。

## 编译与自测

```bash
bash tools/mhxy-watcher/build.sh
~/.local/bin/mhxy-watcher --self-test
```

## 常用命令

```bash
# 执行完整一轮：登录 → 宝石商人 → 查神兽涎单价与现金 → 退回角色选择停计费
~/.local/bin/mhxy-watcher run --max-price 1510000

# 只读检查当前界面状态（不点击）
~/.local/bin/mhxy-watcher status

# 紧急强退并确认停计费
~/.local/bin/mhxy-watcher logout
```
