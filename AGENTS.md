# 工作区开发约定

## 喊话对准双端同步规则

本项目的「喊话对准」功能同时维护**网页版**与**桌面软件版**两套实现，**任何对喊话对准算法、字宽表、拆条规则、补齐策略、折行预览或交互功能的修改，必须两端同步更新**：

- **网页版**：
  - `chat.html`
  - `chat-aligner.js`
  - `chat.css`
  - 测试：`chat-page.test.js`
- **桌面单文件网页版**（若存在，需同步重生成）：
  - `C:\Users\zzz\Desktop\梦幻西游喊话对准器.html`
- **桌面软件版**（桌面快捷方式 `C:\Users\zzz\Desktop\喊话对准器.lnk`）：
  - `喊话工作台/chat_align_core.py`
  - `喊话工作台/喊话对准器.pyw`
  - 测试：`喊话工作台/test_chat_align_core.py`

### 验收要求
1. 每次修改喊话对准后，必须同时运行：
   - `npm test`（内含网页版单测与 JS ↔ Python 双端一致性校验测试）
   - `python -m unittest discover -s "喊话工作台" -p "test_*.py" -v`
2. 禁止只改网页版或只改桌面端导致两端行为漂移。
