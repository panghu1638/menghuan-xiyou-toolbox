import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import test from "node:test";
import vm from "node:vm";
import { readFile, readdir } from "node:fs/promises";
import { fileURLToPath } from "node:url";

const read = (file) => readFile(new URL(`./${file}`, import.meta.url), "utf8");

async function loadAligner() {
  const code = await read("chat-aligner.js");
  const ctx = { globalThis: {} };
  ctx.globalThis = ctx;
  vm.runInNewContext(code, ctx);
  return ctx.__chatAligner;
}

test("喊话对准页独立成页并挂上主题", async () => {
  const page = await read("chat.html");

  assert.match(page, /<link rel="stylesheet" href="\.\/styles\.css"/);
  assert.match(page, /<link rel="stylesheet" href="\.\/chat\.css"/);
  assert.match(page, /<script src="\.\/chat-aligner\.js"><\/script>/);
  assert.match(page, /aria-current="page"[^>]*>喊话对准|>喊话对准</);
  assert.doesNotMatch(page, /<style>/, "本页样式应放在 chat.css，不内联");
});

test("喊话页保留对准的关键节点", async () => {
  const page = await read("chat.html");

  for (const id of ["input", "entries", "resultText", "alignBtn", "stripEmoBtn", "previewRows", "previewTip", "quickCopyBtn", "addRowInput", "addRowBtn"]) {
    assert.match(page, new RegExp(`id="${id}"`), `缺少 #${id}`);
  }
});

test("喊话页不再含算钱模块", async () => {
  const page = await read("chat.html");
  const js = await read("chat-aligner.js");

  for (const id of ["calcTable", "calcBody", "calcTotal", "qtyZeroBtn", "calcCopyBtn"]) {
    assert.doesNotMatch(page, new RegExp(`id="${id}"`), `仍残留 #${id}`);
  }
  assert.doesNotMatch(page, /id="cx-calc-title"/, "仍残留算钱卡片");
  assert.doesNotMatch(js, /splitNamePrice|renderCalc|calcItems/, "脚本仍残留算钱逻辑");
  assert.doesNotMatch(js, /state\.(price|qty)/, "脚本仍残留算钱状态");
});

test("所有页面导航都能互跳到喊话页", async () => {
  const pages = (await readdir(new URL("./", import.meta.url))).filter((f) =>
    f.endsWith(".html"),
  );

  assert.ok(pages.includes("chat.html"));
  for (const file of pages) {
    const html = await read(file);
    assert.match(html, /href="\.\/chat\.html"/, `${file} 导航缺少喊话对准`);
  }
});

test("喊话页样式沿用浅色主题", async () => {
  const css = await read("chat.css");

  assert.doesNotMatch(css, /#000(?:000)?\b|#111(?:111)?\b|rgba?\(\s*0\s*,\s*0\s*,\s*0/);
  assert.match(css, /var\(--font-display\)/);
  assert.match(css, /var\(--green\)/);
});

test("对准逻辑仍是单文件脚本，宽度表可改", async () => {
  const js = await read("chat-aligner.js");

  assert.match(js, /var W = \{ cn:14, digit:6\.5, dash:6/);
  assert.match(js, /cap: 97, emojiW: 22/);
  assert.match(js, /function alignLine\(/);
});

test("游戏内已对准喊话粘贴后按真实 6 行拆开且不乱补符号", async () => {
  const api = await loadAligner();
  const sample =
    "#Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W 收神兜兜==#32免打武器灵饰";

  const groups = Array.from(
    api.splitGroups(sample),
  ).flatMap((g) =>
    api.lineWidth(g) > api.state.cap * 1.5 ? Array.from(api.autoSplit(g)) : [g],
  );

  assert.deepEqual(groups, [
    "#Y收4级家具=25w",
    "未开图纸==也来",
    "收大丸子=74W=",
    "收神兽诞=148W",
    "收神兜兜==#32",
    "免打武器灵饰",
  ]);

  const aligned = Array.from(api.alignGroups(groups, false));

  // 前 5 条已稳稳在下一条首字前换行，末条不补，均保持原样且原始宽度准确
  assert.deepEqual(
    aligned.map((r) => r.status),
    ["safe", "safe", "safe", "safe", "safe", "end"],
  );
  assert.deepEqual(
    aligned.map((r) => r.text),
    groups,
  );
  assert.equal(aligned[4].orig, 90);

  // 成品拼回去后按 97px 模拟折行，正好 6 行且与原条逐行对应，再粘回也可无损往返
  const joined = aligned.map((r) => r.text).join("");
  const preview = api.chunkTokens(api.tokenize(joined), api.state.cap);
  assert.equal(preview.length, 6);
  assert.deepEqual(Array.from(api.autoSplit(joined)), groups);
});

test("行尾表情仅在下一条数字开头时补防粘连分隔符", async () => {
  const api = await loadAligner();
  api.state.style = "mix";

  const beforeCn = api.alignLine("收神兜兜==#32", false, "免打武器灵饰");
  assert.equal(beforeCn.text, "收神兜兜==#32");
  assert.equal(beforeCn.orig, 90);
  assert.equal(beforeCn.status, "safe");

  const beforeDigit = api.alignLine("收神兜兜==#32", false, "140灵饰=380W");
  assert.equal(beforeDigit.text, "收神兜兜==#32=");
  assert.equal(beforeDigit.orig, 90);
  assert.equal(beforeDigit.status, "padded");
});

test("未满行标记为需补齐而非已对齐，并补到不串行", async () => {
  const api = await loadAligner();
  api.state.style = "mix";

  const needPad = api.alignLine("小丸子==14.5W", false, "140灵饰=380W");
  assert.equal(needPad.status, "padded");
  assert.equal(needPad.orig, 90.5);
  assert.equal(needPad.text, "小丸子==14.5W=");
  assert.equal(needPad.width, 96.5);

  const thin = api.alignLine("148W", false, "收神兜兜");
  assert.equal(thin.status, "padded");
  assert.equal(thin.orig, 30.5);
  assert.ok(thin.width > 90);
});

test("未对齐长段与示例段按条目拆开，不切价格也不留孤立表情", async () => {
  const api = await loadAligner();

  const unaligned = "小丸子=14.5W-大丸子=74W-神兽诞=148W-收神兜兜=500W";
  assert.deepEqual(Array.from(api.autoSplit(unaligned)), [
    "小丸子=14.5W-",
    "大丸子=74W-",
    "神兽诞=148W-",
    "收神兜兜=500W",
  ]);

  const demoRaw =
    "#Y10W收死亡幽灵4级老家具20W-图纸也来#32#32-收60灵饰=55W-80灵饰--85W--120灵饰--250W140灵饰--380W垃圾玉魄100W-#32#32#32#32#32#32-小丸子=14.5W-大丸子73W#32#32神兽诞145W=-=";
  const demo = demoRaw.replace(/(?:#\d+[ ]*){2,}/g, "#32");
  assert.deepEqual(Array.from(api.autoSplit(demo)), [
    "#Y10W收死亡幽灵",
    "4级老家具20W-",
    "图纸也来#32-",
    "收60灵饰=55W-",
    "80灵饰--85W--",
    "120灵饰--250W",
    "140灵饰--380W",
    "垃圾玉魄100W-",
    "小丸子=14.5W-",
    "大丸子73W#32",
    "神兽诞145W=-=",
  ]);
});

test("超宽短句自动按语义拆成两行、沿用整段符号并一次产出可复制成品", async () => {
  const api = await loadAligner();
  assert.equal(api.state.style, "space");
  api.state.style = "mix";
  const sample =
    " #Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W 收神兜兜==#32 狗托幸运丸买多可退 免打武器灵饰 ";

  const groups = Array.from(api.splitInputText(sample));
  assert.deepEqual(groups, [
    "#Y收4级家具=25w",
    "未开图纸==也来",
    "收大丸子=74W=",
    "收神兽诞=148W",
    "收神兜兜==#32",
    "狗托幸运丸",
    "买多可退",
    "免打武器灵饰",
  ]);

  const aligned = Array.from(api.alignGroups(groups, false));
  assert.equal(aligned.some((r) => r.status === "over"), false);
  assert.equal(aligned[5].text, "狗托幸运丸#32");
  assert.equal(aligned[6].text, "买多可退==#32");
  assert.equal(aligned[7].text, "免打武器灵饰");

  // 成品拼回去后按 97px 模拟折行，正好 8 行且不串行
  const joined = aligned.map((r) => r.text).join("");
  const preview = api.chunkTokens(api.tokenize(joined), api.state.cap);
  assert.equal(preview.length, 8);
  assert.deepEqual(Array.from(api.splitInputText(joined)), aligned.map((r) => r.text));
});

test("智能拆行保留常见词组与价格边界", async () => {
  const api = await loadAligner();
  assert.deepEqual(Array.from(api.smartSplitOverline("狗托幸运丸买多可退")), [
    "狗托幸运丸",
    "买多可退",
  ]);
  assert.deepEqual(Array.from(api.smartSplitOverline("120灵饰250W140灵饰380W")), [
    "120灵饰250W",
    "140灵饰380W",
  ]);
  assert.deepEqual(Array.from(api.smartSplitOverline("免费打造强化武器灵饰一条龙")), [
    "免费打造强化",
    "武器灵饰",
    "一条龙",
  ]);
});

test("仍超宽的行不误删原文里的等号与表情，且全角/半角空格都能拆开", async () => {
  const api = await loadAligner();

  const longRaw = "#Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W";
  const over = api.alignLine(longRaw, false, "收神兜兜==#32");
  assert.equal(over.status, "over");
  assert.equal(over.text, longRaw);

  const spaced = "狗托幸运丸　买多可退 免打武器灵饰";
  assert.deepEqual(Array.from(api.splitInputText(spaced)), [
    "狗托幸运丸",
    "买多可退",
    "免打武器灵饰",
  ]);
});

test("网页版与桌面端核心引擎结果完全一致", async () => {
  const api = await loadAligner();
  const cases = [
    "#Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W 收神兜兜==#32免打武器灵饰",
    " #Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W 收神兜兜==#32 狗托幸运丸买多可退 免打武器灵饰 ",
    "小丸子=14.5W-大丸子=74W-神兽诞=148W-收神兜兜=500W",
    "收神兜兜==#32 140灵饰=380W",
    "狗托幸运丸　买多可退 免打武器灵饰",
  ];

  const jsResults = cases.map((sample) => {
    const groups = Array.from(api.splitInputText(sample));
    const aligned = Array.from(api.alignGroups(groups, false));
    const result = aligned.map((r) => r.text).join("");
    const preview = api.chunkTokens(api.tokenize(result), api.state.cap);
    const stripped = api.stripEmojisAndSymbols(sample);
    return {
      groups,
      texts: aligned.map((r) => r.text),
      statuses: aligned.map((r) => r.status),
      result,
      previewCount: preview.length,
      strippedText: stripped.text,
      strippedEmo: stripped.emojiCount,
      strippedSym: stripped.symCount,
    };
  });

  const pyDir = fileURLToPath(new URL("./喊话工作台", import.meta.url));
  const pyScript = `
import json, sys
sys.path.insert(0, sys.argv[1])
from chat_align_core import AlignConfig, split_input_text, align_groups, verify_preview, strip_emojis_and_symbols
cases = json.loads(sys.argv[2])
cfg = AlignConfig()
out = []
for sample in cases:
    groups, _ = split_input_text(sample, cfg)
    aligned = align_groups(groups, cfg, False)
    result = "".join(r.text for r in aligned)
    rows, _ = verify_preview(aligned, result, cfg)
    st_text, st_emo, st_sym = strip_emojis_and_symbols(sample, cfg)
    out.append({
        "groups": groups,
        "texts": [r.text for r in aligned],
        "statuses": [r.status for r in aligned],
        "result": result,
        "previewCount": len(rows),
        "strippedText": st_text,
        "strippedEmo": st_emo,
        "strippedSym": st_sym,
    })
print(json.dumps(out, ensure_ascii=False))
`;

  const pyCandidates = process.platform === "win32"
    ? ["python", "python3"]
    : ["python3", "python"];
  let stdout;
  for (const bin of pyCandidates) {
    try {
      stdout = execFileSync(bin, ["-X", "utf8", "-c", pyScript, pyDir, JSON.stringify(cases)], {
        encoding: "utf8",
      });
      break;
    } catch (error) {
      if (error && error.code === "ENOENT" && bin !== pyCandidates[pyCandidates.length - 1]) {
        continue;
      }
      throw error;
    }
  }
  const pyResults = JSON.parse(stdout);
  assert.deepEqual(pyResults, jsResults);
});

test("一键删表情和符号保留颜色码、小数点与逐行分段", async () => {
  const api = await loadAligner();
  const sample =
    "#Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W 收神兜兜==#32免打武器灵饰";
  const res = api.stripEmojisAndSymbols(sample);

  assert.equal(res.emojiCount, 1);
  assert.equal(res.symCount, 8);
  assert.equal(
    res.text,
    [
      "#Y收4级家具25w",
      "未开图纸也来",
      "收大丸子74W",
      "收神兽诞148W",
      "收神兜兜",
      "免打武器灵饰",
    ].join("\n"),
  );

  const dec = api.stripEmojisAndSymbols("#c008000小丸子==14.5W-#32");
  assert.equal(dec.text, "#c008000小丸子14.5W");
});

test("默认空格填充模式把空格放行尾不拆词且地板短句按语义拆开", async () => {
  const api = await loadAligner();
  assert.equal(api.state.style, "space");
  assert.deepEqual(Array.from(api.smartSplitOverline("豪宅绝美地板现货齐全")), [
    "豪宅绝美地板",
    "现货齐全",
  ]);

  const lines = [
    "#Y收4级家具25w",
    "未开图纸也来",
    "收大丸子74W",
    "收神兽诞148W",
    "高价收神兜兜",
    "豪宅绝美地板",
    "货齐全超划算",
    "铺上档次翻倍",
    "狗托丸子可退",
    "免打武器灵饰",
  ];
  const aligned = Array.from(api.alignGroups(lines, false));
  assert.equal(aligned[0].text, "#Y收4级家具25w ");
  assert.equal(aligned[2].text, "收大丸子74W  ");
  assert.equal(aligned[4].text, "高价收神兜兜 ");
  assert.equal(aligned[9].text, "免打武器灵饰");
  const joined = aligned.map((r) => r.text).join("");
  assert.deepEqual(Array.from(api.splitInputText(joined)), lines);
});
