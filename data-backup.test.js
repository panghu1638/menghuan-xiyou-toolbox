import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import "./data-backup.js";

const backup = globalThis.XYQDataBackup;

test("行情页提供导出备份和导入恢复", async () => {
  const page = await readFile(new URL("./market.html", import.meta.url), "utf8");
  const app = await readFile(new URL("./app.js", import.meta.url), "utf8");

  assert.match(page, /id="export-data"/);
  assert.match(page, /id="import-data"/);
  assert.ok(
    page.indexOf('id="export-data"') > page.indexOf('id="craft-price-records"'),
    "导出备份等操作按钮应位于页面最底部",
  );
  assert.match(app, /bindClick\("export-data"/);
  assert.match(app, /bindClick\("import-data"/);
  assert.match(app, /XYQDataBackup\.validateBackup/);
  assert.match(app, /xyq-backup-/);
  assert.match(app, /location\.reload\(\)/);
});

test("备份校验接受旧备份并补齐当前版本", () => {
  const imported = backup.validateBackup({
    serverName: "神笔马良",
    craftEnhanceStonePriceWan: 1.2,
    opportunities: [{ id: 1 }],
  });

  assert.equal(imported.schemaVersion, backup.schemaVersion);
  assert.equal(imported.serverName, "神笔马良");
  assert.equal(imported.craftEnhanceStonePriceWan, 1.2);
});

test("备份校验允许记录缺失字段，交给迁移逻辑补齐", () => {
  const imported = backup.validateBackup({
    opportunities: [{}],
    materials: [{}],
    floorRecords: [{}],
    petMarketRecords: [{}],
  });
  assert.deepEqual(imported.opportunities, [{}]);
  assert.deepEqual(imported.materials, [{}]);
});

test("备份校验拒绝错误类型和未知版本", () => {
  assert.throws(() => backup.validateBackup(null), /备份文件格式不对/);
  assert.throws(() => backup.validateBackup([]), /备份文件格式不对/);
  assert.throws(
    () => backup.validateBackup({ opportunities: "bad" }),
    /opportunities/,
  );
  assert.throws(
    () => backup.validateBackup({ opportunities: [], materials: 1 }),
    /materials/,
  );
  assert.throws(
    () => backup.validateBackup({ opportunities: [], schemaVersion: 99 }),
    /schemaVersion/,
  );
});

test("备份校验拒绝非法数值和文本字段", () => {
  assert.throws(
    () => backup.validateBackup({ opportunities: [], feeRate: "bad" }),
    /feeRate/,
  );
  assert.throws(
    () => backup.validateBackup({ opportunities: [], serverName: 123 }),
    /serverName/,
  );
  assert.throws(
    () => backup.validateBackup({
      opportunities: [],
      craftEnhanceStonePriceWan: "bad",
    }),
    /craftEnhanceStonePriceWan/,
  );
  assert.throws(
    () => backup.validateBackup({ opportunities: [], lingShiDecompose: [] }),
    /lingShiDecompose/,
  );
});

test("备份校验拒绝数组内结构错误的记录", () => {
  assert.throws(
    () => backup.validateBackup({
      opportunities: [],
      materials: [{ name: "超级金柳露", unitPrice: "abc" }],
    }),
    /materials\[0\]/,
  );
  assert.throws(
    () => backup.validateBackup({
      opportunities: [{ id: 1, name: "谛听", recipe: [null] }],
    }),
    /opportunities\[0\]\.recipe\[0\]/,
  );
  assert.throws(
    () => backup.validateBackup({
      opportunities: [null],
    }),
    /opportunities\[0\]/,
  );
  assert.throws(
    () => backup.validateBackup({
      opportunities: [],
      floorRecords: [{ name: "地板", price: -1 }],
    }),
    /floorRecords\[0\]/,
  );
  assert.throws(
    () => backup.validateBackup({
      opportunities: [],
      petMarketRecords: [{ name: "谛听", skillTiers: [null] }],
    }),
    /petMarketRecords\[0\]\.skillTiers\[0\]/,
  );
  assert.throws(
    () => backup.validateBackup({
      opportunities: [],
      fusionDeliveryRecords: [{ character: "大号", success: "yes" }],
    }),
    /fusionDeliveryRecords\[0\]\.success/,
  );
  assert.throws(
    () => backup.validateBackup({
      opportunities: [],
      fusionComboRecords: [{ stage: "early", main: 123 }],
    }),
    /fusionComboRecords\[0\]\.main/,
  );
});

test("备份校验允许布尔字段为 null 并继续拒绝非布尔脏值", () => {
  const imported = backup.validateBackup({
    opportunities: [],
    fusionDeliveryRecords: [{ character: "大号", success: null, fullSkills: null }],
  });
  assert.equal(imported.fusionDeliveryRecords[0].success, null);
  assert.equal(imported.fusionDeliveryRecords[0].fullSkills, null);

  assert.throws(
    () => backup.validateBackup({
      opportunities: [],
      fusionDeliveryRecords: [{ character: "大号", fullSkills: 1 }],
    }),
    /fusionDeliveryRecords\[0\]\.fullSkills/,
  );
});

test("readStoredBackup 区分空存储、正常数据与损坏数据", () => {
  const emptyNull = backup.readStoredBackup(null);
  assert.equal(emptyNull.status, "empty");
  assert.equal(emptyNull.data, null);
  assert.equal(emptyNull.error, null);

  const emptyUndef = backup.readStoredBackup(undefined);
  assert.equal(emptyUndef.status, "empty");

  const emptyStr = backup.readStoredBackup("");
  assert.equal(emptyStr.status, "corrupted");
  assert.ok(emptyStr.error instanceof Error);

  const brokenJson = backup.readStoredBackup("{broken");
  assert.equal(brokenJson.status, "corrupted");

  const invalidShape = backup.readStoredBackup(
    JSON.stringify({ opportunities: [], floorRecords: [{ name: "地板", price: -1 }] }),
  );
  assert.equal(invalidShape.status, "corrupted");
  assert.match(invalidShape.error.message, /floorRecords\[0\]\.price/);

  const valid = backup.readStoredBackup(
    JSON.stringify({ serverName: "喜大普奔", opportunities: [{ id: 1 }] }),
  );
  assert.equal(valid.status, "ok");
  assert.equal(valid.data.serverName, "喜大普奔");
  assert.equal(valid.data.schemaVersion, backup.schemaVersion);
});

test("describeOriginStorageNotice 仅在 file://、非 localhost 回环或非 8010 端口提示", () => {
  assert.equal(
    backup.describeOriginStorageNotice({
      protocol: "http:",
      hostname: "localhost",
      port: "8010",
      host: "localhost:8010",
    }),
    "",
  );
  assert.equal(
    backup.describeOriginStorageNotice({
      protocol: "https:",
      hostname: "example.com",
      port: "",
      host: "example.com",
    }),
    "",
  );
  assert.match(
    backup.describeOriginStorageNotice({ protocol: "file:", hostname: "", port: "" }),
    /file:\/\//,
  );
  assert.match(
    backup.describeOriginStorageNotice({
      protocol: "http:",
      hostname: "127.0.0.1",
      port: "8010",
      host: "127.0.0.1:8010",
    }),
    /127\.0\.0\.1:8010/,
  );
  assert.match(
    backup.describeOriginStorageNotice({
      protocol: "http:",
      hostname: "localhost",
      port: "8017",
      host: "localhost:8017",
    }),
    /localhost:8017/,
  );
});
