import assert from "node:assert/strict";
import test from "node:test";
import vm from "node:vm";
import { readFile } from "node:fs/promises";

const STORAGE_KEY = "xyq-pet-arbitrage";
const CORRUPTED_KEY = "xyq-pet-arbitrage:corrupted-backup";
const LAST_BACKUP_KEY = "xyq-pet-arbitrage:last-backup";

const SCRIPT_FILES = [
  "calculator.js",
  "opportunity-plans.js",
  "gold-price-history.js",
  "stall-price-history.js",
  "floor-market.js",
  "equipment-prices.js",
  "pet-equipment-times.js",
  "pet-fusion-times.js",
  "spirit-stones.js",
  "festival-items.js",
  "pet-market.js",
  "craft-prices.js",
  "data-backup.js",
  "app.js",
];

const scriptSources = await Promise.all(
  SCRIPT_FILES.map(async (name) => ({
    name,
    code: await readFile(new URL(`./${name}`, import.meta.url), "utf8"),
  })),
);

function createNode(tag, doc) {
  const listeners = new Map();
  const attributes = new Map();
  const classes = new Set();
  const node = {
    tagName: tag.toUpperCase(),
    nodeType: 1,
    id: "",
    type: "",
    value: "",
    checked: false,
    hidden: false,
    disabled: false,
    readOnly: false,
    colSpan: 1,
    placeholder: "",
    inputMode: "",
    autocomplete: "",
    accept: "",
    href: "",
    download: "",
    selectionStart: 0,
    files: [],
    dataset: {},
    style: {},
    children: [],
    parentNode: null,
    _text: "",
    get className() {
      return Array.from(classes).join(" ");
    },
    set className(value) {
      classes.clear();
      String(value || "")
        .split(/\s+/)
        .filter(Boolean)
        .forEach((cls) => classes.add(cls));
    },
    classList: {
      add(...items) {
        items.forEach((cls) => classes.add(cls));
      },
      remove(...items) {
        items.forEach((cls) => classes.delete(cls));
      },
      toggle(cls, force) {
        if (force === undefined) {
          if (classes.has(cls)) classes.delete(cls);
          else classes.add(cls);
          return;
        }
        if (force) classes.add(cls);
        else classes.delete(cls);
      },
      contains(cls) {
        return classes.has(cls);
      },
    },
    get textContent() {
      if (this.children.length === 0) return this._text;
      return this.children
        .map((child) => (typeof child === "string" ? child : child.textContent))
        .join("");
    },
    set textContent(value) {
      this.children = [];
      this._text = String(value ?? "");
    },
    setAttribute(name, value) {
      attributes.set(name, String(value));
      if (name === "id") this.id = String(value);
      if (name === "class") this.className = String(value);
    },
    getAttribute(name) {
      return attributes.has(name) ? attributes.get(name) : null;
    },
    append(...items) {
      for (const item of items) {
        if (item === null || item === undefined) continue;
        if (typeof item === "string") {
          this.children.push(doc.createTextNode(item));
        } else {
          item.parentNode = this;
          this.children.push(item);
        }
      }
    },
    prepend(...items) {
      const normalized = [];
      for (const item of items) {
        if (item === null || item === undefined) continue;
        if (typeof item === "string") {
          normalized.push(doc.createTextNode(item));
        } else {
          item.parentNode = this;
          normalized.push(item);
        }
      }
      this.children.unshift(...normalized);
    },
    replaceChildren(...items) {
      this.children = [];
      this._text = "";
      this.append(...items);
    },
    remove() {
      if (!this.parentNode) return;
      this.parentNode.children = this.parentNode.children.filter((c) => c !== this);
      this.parentNode = null;
    },
    addEventListener(event, handler) {
      if (!listeners.has(event)) listeners.set(event, []);
      listeners.get(event).push(handler);
    },
    dispatchEvent(event) {
      const evt = typeof event === "string" ? { type: event } : event;
      if (!evt.target) evt.target = this;
      const inline = this[`on${evt.type}`];
      if (typeof inline === "function") inline(evt);
      for (const handler of listeners.get(evt.type) || []) {
        handler(evt);
      }
    },
    click() {
      if (this.tagName === "A" && this.download) {
        doc._downloads.push({ href: this.href, download: this.download });
      }
      if (this.tagName === "INPUT" && this.type === "file") {
        doc._clickedFileInputs.push(this);
      }
      this.dispatchEvent("click");
    },
    focus() {},
    select() {},
    setSelectionRange() {},
    querySelectorAll(selector) {
      const results = [];
      const visit = (cur) => {
        for (const child of cur.children || []) {
          if (child.nodeType !== 1) continue;
          if (matchesSelector(child, selector)) results.push(child);
          visit(child);
        }
      };
      visit(this);
      return results;
    },
    querySelector(selector) {
      return this.querySelectorAll(selector)[0] || null;
    },
  };
  return node;
}

function matchesSelector(node, selector) {
  if (selector.startsWith("#")) return node.id === selector.slice(1);
  if (selector.startsWith(".")) return node.classList.contains(selector.slice(1));
  return node.tagName.toLowerCase() === selector.toLowerCase();
}

function createHarness(options = {}) {
  const store = new Map(Object.entries(options.initialStorage || {}));
  const failKeys = new Set(options.failSetItemKeys || []);
  const failGetItem = Boolean(options.failGetItem);
  const downloads = [];
  const clickedFileInputs = [];
  const confirms = [];
  const alerts = [];
  const errors = [];
  const blobs = new Map();
  let blobSeq = 0;
  let reloadCount = 0;

  const doc = {
    _downloads: downloads,
    _clickedFileInputs: clickedFileInputs,
    _elementsById: new Map(),
    createElement(tag) {
      return createNode(tag, doc);
    },
    createTextNode(text) {
      return {
        nodeType: 3,
        textContent: String(text ?? ""),
        parentNode: null,
        remove() {
          if (!this.parentNode) return;
          this.parentNode.children = this.parentNode.children.filter((c) => c !== this);
        },
      };
    },
    getElementById(id) {
      if (doc._elementsById.has(id)) return doc._elementsById.get(id);
      return doc.body.querySelector(`#${id}`);
    },
    querySelector(selector) {
      return doc.body.querySelector(selector);
    },
    querySelectorAll(selector) {
      return doc.body.querySelectorAll(selector);
    },
  };
  doc.body = createNode("body", doc);
  const main = createNode("main", doc);
  doc.body.append(main);

  for (const [id, tag] of Object.entries(options.elements || {})) {
    const el = createNode(tag, doc);
    el.id = id;
    main.append(el);
    doc._elementsById.set(id, el);
  }

  const localStorage = {
    getItem(key) {
      if (failGetItem) {
        throw new Error("SecurityError");
      }
      return store.has(key) ? store.get(key) : null;
    },
    setItem(key, value) {
      if (failKeys.has(key)) {
        throw new Error("QuotaExceededError");
      }
      store.set(key, String(value));
    },
    removeItem(key) {
      store.delete(key);
    },
  };

  class FakeBlob {
    constructor(parts, opts = {}) {
      this.content = parts.map((p) => String(p)).join("");
      this.type = opts.type || "";
    }
  }

  class FakeFileReader {
    constructor() {
      this.result = null;
      this._listeners = new Map();
    }
    addEventListener(event, handler) {
      this._listeners.set(event, handler);
    }
    readAsText(file) {
      this.result = typeof file === "string" ? file : file.text;
      const handler = this._listeners.get("load");
      if (handler) handler();
    }
  }

  const confirmQueue = Array.isArray(options.confirmResponses)
    ? options.confirmResponses.slice()
    : [];
  const location = Object.assign(
    {
      protocol: "http:",
      hostname: "localhost",
      port: "8010",
      host: "localhost:8010",
      reload() {
        reloadCount += 1;
      },
    },
    options.location || {},
  );

  const ctx = {
    console: {
      log() {},
      warn() {},
      error(...args) {
        errors.push(args);
      },
    },
    document: doc,
    localStorage,
    location,
    structuredClone,
    Blob: FakeBlob,
    FileReader: FakeFileReader,
    URL: {
      createObjectURL(blob) {
        const url = `blob:test-${++blobSeq}`;
        blobs.set(url, blob.content);
        return url;
      },
      revokeObjectURL() {},
    },
    confirm(message) {
      confirms.push(message);
      if (confirmQueue.length) return confirmQueue.shift();
      return Boolean(options.confirmDefault);
    },
    alert(message) {
      alerts.push(message);
    },
    setTimeout,
    clearTimeout,
  };
  ctx.window = ctx;
  ctx.globalThis = ctx;
  vm.createContext(ctx);

  let thrown = null;
  try {
    for (const { name, code } of scriptSources) {
      vm.runInContext(code, ctx, { filename: name });
    }
  } catch (error) {
    thrown = error;
  }

  return {
    ctx,
    doc,
    main,
    store,
    downloads,
    blobs,
    clickedFileInputs,
    confirms,
    alerts,
    errors,
    thrown,
    get reloadCount() {
      return reloadCount;
    },
    getDownloadedContent(index = 0) {
      const item = downloads[index];
      return item ? blobs.get(item.href) : undefined;
    },
  };
}

const MARKET_ELEMENTS = {
  "server-name": "input",
  "gold-price": "input",
  "gold-price-unit": "select",
  "fee-rate": "input",
  "fee-cap": "input",
  "export-data": "button",
  "import-data": "button",
  "reset-data": "button",
};

test("空 localStorage 在默认 localhost:8010 打开不弹窗、不报错且可正常保存", () => {
  const h = createHarness({ elements: MARKET_ELEMENTS });
  assert.equal(h.thrown, null);
  assert.equal(h.confirms.length, 0);
  assert.equal(h.doc.getElementById("storage-status-banner"), null);
  assert.equal(h.store.has(STORAGE_KEY), false);

  const serverInput = h.doc.getElementById("server-name");
  serverInput.value = "喜大普奔";
  serverInput.dispatchEvent("input");
  const saved = JSON.parse(h.store.get(STORAGE_KEY));
  assert.equal(saved.serverName, "喜大普奔");
});

test("空 localStorage 在 file:// 或非 8010 端口展示可关闭的地址隔离提示且不弹窗", () => {
  for (const location of [
    { protocol: "file:", hostname: "", port: "", host: "" },
    { protocol: "http:", hostname: "127.0.0.1", port: "8010", host: "127.0.0.1:8010" },
    { protocol: "http:", hostname: "localhost", port: "8017", host: "localhost:8017" },
  ]) {
    const h = createHarness({ elements: MARKET_ELEMENTS, location });
    assert.equal(h.thrown, null);
    assert.equal(h.confirms.length, 0);
    const banner = h.doc.getElementById("storage-status-banner");
    assert.ok(banner, `应展示隔离提示: ${JSON.stringify(location)}`);
    assert.equal(banner.getAttribute("role"), "status");
    const dismiss = banner.querySelectorAll("button").find((b) => b.textContent === "知道了");
    assert.ok(dismiss);
    dismiss.click();
    assert.equal(h.doc.getElementById("storage-status-banner"), null);
  }
});

test("损坏数据点取消后保留原键、锁死写入、支持导出原始串与导入恢复", () => {
  const rawBroken = "{broken-json";
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    initialStorage: { [STORAGE_KEY]: rawBroken },
    confirmResponses: [false, true],
  });
  assert.equal(h.thrown, null);
  assert.equal(h.confirms.length, 1);
  assert.equal(h.store.get(STORAGE_KEY), rawBroken);

  const serverInput = h.doc.getElementById("server-name");
  serverInput.value = "不应该覆盖";
  serverInput.dispatchEvent("input");
  assert.equal(h.store.get(STORAGE_KEY), rawBroken);

  const banner = h.doc.getElementById("storage-status-banner");
  assert.ok(banner);
  assert.equal(banner.getAttribute("role"), "alert");
  const exportRawBtn = h.doc.getElementById("export-raw-storage");
  assert.ok(exportRawBtn);
  exportRawBtn.click();
  assert.match(h.downloads[0].download, /^xyq-raw-corrupted-/);
  assert.equal(h.getDownloadedContent(0), rawBroken);

  h.doc.getElementById("export-data").click();
  assert.match(h.downloads[1].download, /^xyq-raw-corrupted-/);
  assert.equal(h.getDownloadedContent(1), rawBroken);

  h.doc.getElementById("import-data").click();
  const fileInput = h.clickedFileInputs[0];
  assert.ok(fileInput);
  fileInput.files = [{ text: JSON.stringify({ serverName: "恢复区", opportunities: [{ id: 1 }] }) }];
  fileInput.dispatchEvent("change");
  assert.equal(h.store.get(CORRUPTED_KEY), rawBroken);
  assert.equal(JSON.parse(h.store.get(STORAGE_KEY)).serverName, "恢复区");
  assert.equal(h.reloadCount, 1);
});

test("损坏数据点确定重置前先备份到 corrupted-backup 再恢复默认", () => {
  const rawInvalid = JSON.stringify({
    opportunities: [],
    floorRecords: [{ name: "地板", price: -5 }],
  });
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    initialStorage: { [STORAGE_KEY]: rawInvalid },
    confirmResponses: [true],
  });
  assert.equal(h.thrown, null);
  assert.equal(h.store.get(CORRUPTED_KEY), rawInvalid);
  const reset = JSON.parse(h.store.get(STORAGE_KEY));
  assert.ok(Array.isArray(reset.opportunities) && reset.opportunities.length > 0);
  assert.equal(h.doc.getElementById("storage-status-banner"), null);
});

test("corrupted-backup 写入失败时拒绝覆盖原始数据并进入只读保护", () => {
  const rawBroken = "{still-here";
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    initialStorage: { [STORAGE_KEY]: rawBroken },
    confirmResponses: [true],
    failSetItemKeys: [CORRUPTED_KEY],
  });
  assert.equal(h.store.get(STORAGE_KEY), rawBroken);
  assert.ok(h.alerts.some((msg) => msg.includes(CORRUPTED_KEY)));
  assert.ok(h.doc.getElementById("storage-status-banner"));
});

test("炼妖页当前范围无记录但存在历史记录时提示条数并支持一键查看全部", () => {
  const saved = {
    schemaVersion: 1,
    opportunities: [{ id: 1, name: "持国巡守", salePrice: 0, extraCostRmb: 0, recipe: [] }],
    petEquipmentCharacters: ["无敌狗托"],
    fusionStatsRange: "day",
    fusionDeliveryRecords: [
      {
        character: "无敌狗托",
        attemptDate: "2020-01-01",
        embryoCombo: "3心猿+5泪妖",
        result: "3心猿",
        success: null,
        fullSkills: null,
        deliveryTime: "10.10",
        shichen: "子时",
      },
      {
        character: "无敌狗托",
        attemptDate: "2020-01-02",
        embryoCombo: "4持国+5泪妖",
        result: "4持国",
        success: false,
        fullSkills: false,
        deliveryTime: "11.10",
        shichen: "丑时",
      },
    ],
  };
  const h = createHarness({
    initialStorage: { [STORAGE_KEY]: JSON.stringify(saved) },
    elements: {
      "fusion-stats-range": "select",
      "fusion-time-records": "tbody",
      "fusion-time-stats": "tbody",
      "fusion-account-luck-summary": "select",
      "fusion-system-luck-summary": "select",
    },
  });
  assert.equal(h.thrown, null);
  assert.equal(h.confirms.length, 0);
  const tbody = h.doc.getElementById("fusion-time-records");
  assert.match(tbody.textContent, /2 条历史记录/);
  const showAll = tbody.querySelectorAll("button").find((b) => b.textContent === "查看全部");
  assert.ok(showAll);
  showAll.click();
  assert.equal(h.doc.getElementById("fusion-stats-range").value, "all");
  assert.equal(JSON.parse(h.store.get(STORAGE_KEY)).fusionStatsRange, "all");
  assert.equal(tbody.children.length, 2);
});

test("只读保护横幅点「备份并恢复默认」会先备份原串、移除横幅并恢复保存", () => {
  const rawBroken = "{readonly-raw";
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    initialStorage: { [STORAGE_KEY]: rawBroken },
    confirmResponses: [false, true],
  });
  const banner = h.doc.getElementById("storage-status-banner");
  const resetBtn = banner.querySelectorAll("button").find((b) => b.textContent === "备份并恢复默认");
  assert.ok(resetBtn);
  resetBtn.click();
  assert.equal(h.store.get(CORRUPTED_KEY), rawBroken);
  assert.equal(h.doc.getElementById("storage-status-banner"), null);

  const serverInput = h.doc.getElementById("server-name");
  serverInput.value = "新服";
  serverInput.dispatchEvent("input");
  assert.equal(JSON.parse(h.store.get(STORAGE_KEY)).serverName, "新服");
});

test("炼妖页总记录为空时不显示历史隐藏提示与查看全部按钮", () => {
  const h = createHarness({
    elements: {
      "fusion-stats-range": "select",
      "fusion-time-records": "tbody",
      "fusion-time-stats": "tbody",
      "fusion-account-luck-summary": "select",
      "fusion-system-luck-summary": "select",
    },
  });
  const tbody = h.doc.getElementById("fusion-time-records");
  assert.equal(tbody.textContent, "当前范围内还没有炼妖记录。");
  assert.equal(tbody.querySelectorAll("button").length, 0);
});

test("numberFromInput 强制非负，输入负数或小数点后刷新仍可正常加载", () => {
  const h = createHarness({ elements: MARKET_ELEMENTS });
  const feeRate = h.doc.getElementById("fee-rate");
  feeRate.value = "-1";
  feeRate.dispatchEvent("input");
  feeRate.value = ".";
  feeRate.dispatchEvent("input");
  const saved = JSON.parse(h.store.get(STORAGE_KEY));
  assert.ok(Number.isFinite(saved.feeRate) && saved.feeRate >= 0);

  const appSource = scriptSources.find((s) => s.name === "app.js").code;
  assert.match(
    appSource,
    /function numberFromInput\(input, fallback\) \{\s*var value = Number\(normalizeDecimalText\(input\.value\)\);\s*return Number\.isFinite\(value\) && value >= 0 \? value : fallback;\s*\}/,
  );
  const reloaded = h.ctx.XYQDataBackup.readStoredBackup(h.store.get(STORAGE_KEY));
  assert.equal(reloaded.status, "ok");
});

test("导入写入主存储失败时保持只读锁定，不让后续编辑覆盖原始数据", () => {
  const rawBroken = "{keep-me";
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    initialStorage: { [STORAGE_KEY]: rawBroken },
    confirmResponses: [false, true],
    failSetItemKeys: [STORAGE_KEY],
  });
  h.doc.getElementById("import-data").click();
  const fileInput = h.clickedFileInputs[0];
  fileInput.files = [{ text: JSON.stringify({ serverName: "新服", opportunities: [{ id: 1 }] }) }];
  fileInput.dispatchEvent("change");

  assert.equal(h.reloadCount, 0);
  assert.equal(h.store.get(CORRUPTED_KEY), rawBroken);
  assert.equal(h.store.get(STORAGE_KEY), rawBroken);
  assert.ok(h.alerts.some((msg) => msg.includes("QuotaExceededError")));

  // 即使后续配额恢复（模拟不再抛错），仍应处于只读保护，普通编辑不能覆盖
  const serverInput = h.doc.getElementById("server-name");
  serverInput.value = "误编辑";
  const origSetItem = h.ctx.localStorage.setItem;
  let called = false;
  h.ctx.localStorage.setItem = function (k, v) {
    called = true;
    return origSetItem.call(this, k, v);
  };
  serverInput.dispatchEvent("input");
  assert.equal(called, false);
  assert.equal(h.store.get(STORAGE_KEY), rawBroken);
});

test("localStorage.getItem 抛 SecurityError 时不崩溃并进入只读恢复横幅", () => {
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    failGetItem: true,
    confirmResponses: [false],
  });
  assert.equal(h.thrown, null);
  assert.equal(h.confirms.length, 1);
  const banner = h.doc.getElementById("storage-status-banner");
  assert.ok(banner);
  assert.equal(banner.getAttribute("role"), "alert");
  assert.match(banner.textContent, /SecurityError/);
});

test("启动确认重置时备份成功但写回默认数据失败，退回只读保护且不崩溃", () => {
  const rawBroken = "{keep-on-quota";
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    initialStorage: { [STORAGE_KEY]: rawBroken },
    confirmResponses: [true],
    failSetItemKeys: [STORAGE_KEY],
  });
  assert.equal(h.thrown, null);
  assert.equal(h.store.get(CORRUPTED_KEY), rawBroken);
  assert.equal(h.store.get(STORAGE_KEY), rawBroken);
  assert.ok(h.doc.getElementById("storage-status-banner"));
  assert.ok(h.alerts.some((msg) => msg.includes("写入默认数据失败")));
});

test("正常状态点击恢复默认会先在 last-backup 保存上一份快照", () => {
  const initial = JSON.stringify({
    schemaVersion: 1,
    serverName: "喜大普奔",
    opportunities: [{ id: 1, name: "持国巡守", salePrice: 142, extraCostRmb: 0, recipe: [] }],
  });
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    initialStorage: { [STORAGE_KEY]: initial },
    confirmResponses: [true],
  });
  const beforeReset = h.store.get(STORAGE_KEY);
  h.doc.getElementById("reset-data").click();
  assert.equal(h.store.get(LAST_BACKUP_KEY), beforeReset);
  assert.equal(JSON.parse(h.store.get(STORAGE_KEY)).serverName, "");
});

test("正常恢复默认时 last-backup 写入失败会二次确认，取消则保留原数据", () => {
  const initial = JSON.stringify({
    schemaVersion: 1,
    serverName: "喜大普奔",
    opportunities: [{ id: 1, name: "持国巡守", salePrice: 142, extraCostRmb: 0, recipe: [] }],
  });
  const h = createHarness({
    elements: MARKET_ELEMENTS,
    initialStorage: { [STORAGE_KEY]: initial },
    failSetItemKeys: [LAST_BACKUP_KEY],
    confirmResponses: [true, false, true, true],
  });
  const beforeReset = h.store.get(STORAGE_KEY);
  h.doc.getElementById("reset-data").click();
  assert.equal(h.store.get(STORAGE_KEY), beforeReset);

  h.doc.getElementById("reset-data").click();
  assert.equal(JSON.parse(h.store.get(STORAGE_KEY)).serverName, "");
});
