(function () {
  const schemaVersion = 1;
  const arrayFields = [
    "materials",
    "opportunities",
    "goldPriceHistory",
    "stallPriceHistory",
    "stallPriceDrafts",
    "floorRecords",
    "petEquipmentDeliveryRecords",
    "fusionDeliveryRecords",
    "fusionComboRecords",
    "equipmentRecords",
    "eyePriceRecords",
    "yuanxiaoRecords",
    "craftPriceRecords",
    "petMarketRecords",
  ];
  const objectFields = [
    "stoneLevelOnePrices",
    "lingShiDecompose",
    "yuPoDecompose",
    "equipmentAdsorb",
    "fusionAccountLuckByCharacter",
    "fusionSystemLuckByDate",
  ];
  const numberFields = [
    "goldPriceInput",
    "goldPricePerMillion",
    "feeRate",
    "feeCap",
    "decomposeSymbolPriceWan",
    "zhenjingPriceWan",
    "craftEnhanceStonePriceWan",
  ];
  const stringFields = ["serverName", "goldPriceUnit"];

  function isPlainObject(value) {
    return Boolean(value) && typeof value === "object" && !Array.isArray(value);
  }

  function optionalNumber(value) {
    return value === undefined || value === null ||
      (typeof value === "number" && Number.isFinite(value) && value >= 0);
  }

  function optionalText(value) {
    return value === undefined || value === null || typeof value === "string";
  }

  function nestedRecordArray(fields) {
    const validateElement = recordValidator(fields);
    return function (value, path, fail) {
      if (value === undefined || value === null) return true;
      if (!Array.isArray(value)) return false;
      value.forEach(function (element, index) {
        validateElement(element, path + "[" + index + "]", fail);
      });
      return true;
    };
  }

  function recordValidator(optionalFields) {
    return function (record, path, fail) {
      if (!isPlainObject(record)) fail(path + " 必须是对象");
      Object.keys(optionalFields || {}).forEach(function (field) {
        const validator = optionalFields[field];
        const value = record[field];
        if (validator(value, path + "." + field, fail)) return;
        fail(path + "." + field + " 类型不对");
      });
    };
  }

  const priceRecordValidator = recordValidator({
    name: optionalText,
    unitPrice: optionalNumber,
  });
  const opportunityValidator = recordValidator(
    {
      skillPlan: optionalText,
      salePrice: optionalNumber,
      extraCostRmb: optionalNumber,
      recipe: nestedRecordArray({ quantity: optionalNumber }),
    },
  );
  const historyRecordValidator = recordValidator({
    date: optionalText,
    item: optionalText,
    unitPrice: optionalNumber,
  });
  const floorRecordValidator = recordValidator(
    {
      name: optionalText,
      price: optionalNumber,
      saleTimes: optionalText,
      deliveryTimes: optionalText,
    },
  );
  const equipmentRecordValidator = recordValidator({
    category: optionalText,
    damage: optionalNumber,
    stallPriceWan: optionalNumber,
    treasurePriceRmb: optionalNumber,
  });
  const eyeRecordValidator = recordValidator({
    level: optionalNumber,
    type: optionalText,
    power: optionalNumber,
    price: optionalNumber,
  });
  const craftRecordValidator = recordValidator({
    category: optionalText,
    level: optionalNumber,
    priceWan: optionalNumber,
  });
  const petRecordValidator = recordValidator(
    {
      name: optionalText,
      wildPriceWan: optionalNumber,
      skillTiers: nestedRecordArray({
        skillCount: optionalNumber,
        growth: optionalNumber,
        gameCoinPriceWan: optionalNumber,
        treasurePriceRmb: optionalNumber,
      }),
    },
  );
  const optionalBoolean = function (value) {
    return value === undefined || value === null || typeof value === "boolean";
  };
  const deliveryRecordValidator = recordValidator({
    character: optionalText,
    category: optionalText,
    damage: optionalNumber,
    attributes: optionalText,
    deliveryTime: optionalText,
    attemptDate: optionalText,
    embryoCombo: optionalText,
    result: optionalText,
    resultType: optionalText,
    skillCount: optionalNumber,
    success: optionalBoolean,
    fullSkills: optionalBoolean,
    shichen: optionalText,
  });

  const arrayFieldValidators = {
    materials: priceRecordValidator,
    opportunities: opportunityValidator,
    goldPriceHistory: historyRecordValidator,
    stallPriceHistory: historyRecordValidator,
    stallPriceDrafts: recordValidator({ item: optionalText, unitPrice: optionalNumber }),
    floorRecords: floorRecordValidator,
    petEquipmentDeliveryRecords: deliveryRecordValidator,
    fusionDeliveryRecords: deliveryRecordValidator,
    fusionComboRecords: recordValidator({
      stage: optionalText,
      main: optionalText,
      sub: optionalText,
      target: optionalText,
    }),
    equipmentRecords: equipmentRecordValidator,
    eyePriceRecords: eyeRecordValidator,
    yuanxiaoRecords: recordValidator({ name: optionalText, priceWan: optionalNumber }),
    craftPriceRecords: craftRecordValidator,
    petMarketRecords: petRecordValidator,
  };

  function validateBackup(value) {
    if (!value || typeof value !== "object" || Array.isArray(value)) {
      throw new Error("备份文件格式不对");
    }
    if (
      value.schemaVersion !== undefined &&
      value.schemaVersion !== schemaVersion
    ) {
      throw new Error("备份文件格式不对：schemaVersion 不支持");
    }

    arrayFields.forEach(function (field) {
      if (value[field] !== undefined && !Array.isArray(value[field])) {
        throw new Error(`备份文件格式不对：${field} 必须是数组`);
      }
    });
    arrayFields.forEach(function (field) {
      if (!Array.isArray(value[field])) return;
      const validateRecord = arrayFieldValidators[field];
      value[field].forEach(function (record, index) {
        const path = `${field}[${index}]`;
        validateRecord(record, path, function (message) {
          throw new Error("备份文件格式不对：" + message);
        });
      });
    });
    objectFields.forEach(function (field) {
      if (
        value[field] !== undefined &&
        (!value[field] || typeof value[field] !== "object" ||
          Array.isArray(value[field]))
      ) {
        throw new Error(`备份文件格式不对：${field} 必须是对象`);
      }
    });
    numberFields.forEach(function (field) {
      if (
        value[field] !== undefined &&
        value[field] !== null &&
        (!Number.isFinite(value[field]) || value[field] < 0)
      ) {
        throw new Error(`备份文件格式不对：${field} 必须是不小于 0 的数字`);
      }
    });
    stringFields.forEach(function (field) {
      if (value[field] !== undefined && typeof value[field] !== "string") {
        throw new Error(`备份文件格式不对：${field} 必须是文本`);
      }
    });
    if (!Array.isArray(value.opportunities)) {
      throw new Error("备份文件格式不对：opportunities 必须是数组");
    }

    const normalized = structuredClone(value);
    normalized.schemaVersion = schemaVersion;
    return normalized;
  }

  const defaultServerPort = "8010";

  function readStoredBackup(raw) {
    if (raw === null || raw === undefined) {
      return { status: "empty", data: null, error: null };
    }
    try {
      const parsed = JSON.parse(raw);
      return { status: "ok", data: validateBackup(parsed), error: null };
    } catch (error) {
      return { status: "corrupted", data: null, error };
    }
  }

  function describeOriginStorageNotice(locationLike) {
    if (!locationLike || typeof locationLike !== "object") return "";
    const protocol = String(locationLike.protocol || "");
    if (protocol === "file:") {
      return "当前通过本地文件（file://）直接打开，浏览器与 http://localhost:" +
        defaultServerPort +
        "/ 的本地数据互不共享。如果找不到旧数据，请用 npm start 后访问 http://localhost:" +
        defaultServerPort +
        "/，或点击右侧导入备份。";
    }
    if (protocol !== "http:" && protocol !== "https:") return "";
    const hostname = String(locationLike.hostname || "");
    const port = String(locationLike.port || "");
    const isLoopback = hostname === "localhost" || hostname === "127.0.0.1" ||
      hostname === "[::1]";
    if (!isLoopback) return "";
    if (hostname !== "localhost" && port === defaultServerPort) {
      return "当前地址是 " + hostname + ":" + port +
        "，浏览器会把它与 localhost:" + defaultServerPort +
        " 当作两个独立站点，本地数据不互通。如果之前在 localhost:" +
        defaultServerPort + " 填写过数据，请切换过去查看。";
    }
    if (port !== defaultServerPort) {
      const label = locationLike.host || (port ? hostname + ":" + port : hostname);
      return "当前地址（" + label + "）暂无已保存数据，与默认地址 http://localhost:" +
        defaultServerPort +
        "/ 的本地数据互不共享。如果之前在其他端口、地址或浏览器填写过，请切回原地址查看，或点击右侧导入备份。";
    }
    return "";
  }

  globalThis.XYQDataBackup = {
    schemaVersion,
    defaultServerPort,
    validateBackup,
    readStoredBackup,
    describeOriginStorageNotice,
  };
})();
