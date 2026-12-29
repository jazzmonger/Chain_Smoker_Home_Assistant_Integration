"use strict";

const fs = require("fs");
const path = require("path");
const vm = require("vm");

const STRATEGY = path.resolve(
  __dirname,
  "..",
  "custom_components",
  "chain_smoker",
  "frontend",
  "chain-smoker-strategy.js"
);

function makeCustomElements(defined) {
  const registry = new Map(Object.entries(defined || {}));
  return {
    get(name) {
      return registry.get(name);
    },
    define(name, ctor) {
      if (registry.has(name)) {
        throw new Error("already defined: " + name);
      }
      registry.set(name, ctor);
    },
  };
}

function loadStrategy(definedCards) {
  const window = { customStrategies: [] };
  const customElements = makeCustomElements(definedCards);
  const context = {
    window,
    customElements,
    HTMLElement: class HTMLElement {},
    console,
  };
  context.global = context;
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(STRATEGY, "utf8"), context);
  vm.runInContext(fs.readFileSync(STRATEGY, "utf8"), context);
  return { window, customElements, context };
}

function entity(entityId, deviceId, translationKey) {
  return {
    entity_id: entityId,
    device_id: deviceId,
    platform: "chain_smoker",
    translation_key: translationKey,
    unique_id: "cst1pot-" + deviceId + "_" + translationKey,
  };
}

function smokerEntities(hex, deviceId) {
  const prefix = "chain_smoker_" + hex;
  return [
    entity("sensor." + prefix + "_chamber_temperature", deviceId, "chamber_temperature"),
    entity("sensor." + prefix + "_firepot_temperature", deviceId, "firepot_temperature"),
    entity("sensor." + prefix + "_status_message", deviceId, "status_message"),
    entity("sensor." + prefix + "_phase", deviceId, "phase"),
    entity("sensor." + prefix + "_pellet_level", deviceId, "pellet_level"),
    entity("sensor." + prefix + "_meat_probe_1", deviceId, "meat_probe_1"),
    entity("number." + prefix + "_smoker_set_temperature", deviceId, "smoker_set_temperature"),
    entity("select." + prefix + "_cook_mode", deviceId, "cook_mode"),
    entity("select." + prefix + "_p_select", deviceId, "p_select"),
    entity("select." + prefix + "_dashboard_theme", deviceId, "dashboard_theme"),
    entity("switch." + prefix + "_system_on_off", deviceId, "system_on_off"),
    entity("switch." + prefix + "_fan", deviceId, "fan"),
    entity("switch." + prefix + "_auger", deviceId, "auger"),
    entity("switch." + prefix + "_hotrod", deviceId, "hotrod"),
    entity("binary_sensor." + prefix + "_wifi_connected", deviceId, "wifi_connected"),
  ];
}

function hassFor(smokers) {
  const entities = {};
  const devices = {};
  smokers.forEach(function (smoker) {
    devices[smoker.deviceId] = {
      id: smoker.deviceId,
      name: smoker.name,
      identifiers: [["chain_smoker", "cst1pot-" + smoker.hex]],
    };
    smokerEntities(smoker.hex, smoker.deviceId).forEach(function (entry) {
      entities[entry.entity_id] = entry;
    });
  });
  return { entities, devices };
}

function collectTypes(node, out) {
  if (!node || typeof node !== "object") {
    return;
  }
  if (Array.isArray(node)) {
    node.forEach(function (item) {
      collectTypes(item, out);
    });
    return;
  }
  if (typeof node.type === "string") {
    out.push(node.type);
  }
  Object.keys(node).forEach(function (key) {
    collectTypes(node[key], out);
  });
}

function assert(condition, message) {
  if (!condition) {
    throw new Error(message);
  }
}

async function main() {
  const loaded = loadStrategy({});
  assert(
    loaded.customElements.get("ll-strategy-dashboard-chain-smoker"),
    "strategy element should be defined"
  );
  assert(loaded.window.customStrategies.length === 1, "register once");
  assert(loaded.window.customStrategies[0].type === "chain-smoker", "type");
  assert(
    loaded.window.customStrategies[0].strategyType === "dashboard",
    "strategyType"
  );
  assert(loaded.window.customStrategies[0].name === "Chain Smoker", "name");

  const Strategy = loaded.customElements.get(
    "ll-strategy-dashboard-chain-smoker"
  );
  const empty = await Strategy.generate({}, { entities: {}, devices: {} });
  assert(empty.views.length === 1, "empty dashboard has one view");
  assert(
    String(empty.views[0].cards[0].content).indexOf("Add integration") !== -1,
    "empty dashboard explains how to add the integration"
  );

  const one = await Strategy.generate(
    {},
    hassFor([{ hex: "ce9d64", deviceId: "dev-a", name: "Back Yard" }])
  );
  assert(one.views.length === 4, "one smoker -> 4 views, got " + one.views.length);
  const oneBlob = JSON.stringify(one);
  assert(oneBlob.indexOf("sensor.chain_smoker_ce9d64_chamber_temperature") !== -1);
  assert(oneBlob.indexOf("number.chain_smoker_ce9d64_smoker_set_temperature") !== -1);
  assert(oneBlob.indexOf("sensor.chain_smoker_ce9d64_pellet_level") !== -1);
  assert(oneBlob.indexOf("sensor.chain_smoker_ce9d64_firepot_temperature") !== -1);
  assert(oneBlob.indexOf("sensor.chain_smoker_ce9d64_meat_probe_1") !== -1);
  const fallbackTypes = [];
  collectTypes(one, fallbackTypes);
  assert(fallbackTypes.indexOf("gauge") !== -1, "fallback uses built-in gauge");
  assert(
    fallbackTypes.indexOf("custom:gauge-card-pro") === -1,
    "fallback must not use gauge-card-pro"
  );
  assert(
    fallbackTypes.indexOf("custom:button-card") === -1,
    "fallback must not use button-card"
  );
  assert(oneBlob.indexOf("card_mod") === -1, "fallback must omit card_mod");

  const two = await Strategy.generate(
    {},
    hassFor([
      { hex: "ce9d64", deviceId: "dev-a", name: "Back Yard" },
      { hex: "a1b2c3", deviceId: "dev-b", name: "Front Porch" },
    ])
  );
  assert(two.views.length === 8, "two smokers -> 8 views, got " + two.views.length);
  const twoBlob = JSON.stringify(two);
  assert(twoBlob.indexOf("ce9d64") !== -1);
  assert(twoBlob.indexOf("a1b2c3") !== -1);

  const limited = await Strategy.generate(
    { device_id: "a1b2c3" },
    hassFor([
      { hex: "ce9d64", deviceId: "dev-a", name: "Back Yard" },
      { hex: "a1b2c3", deviceId: "dev-b", name: "Front Porch" },
    ])
  );
  assert(limited.views.length === 4, "device_id filter keeps one smoker");
  const limitedBlob = JSON.stringify(limited);
  assert(limitedBlob.indexOf("a1b2c3") !== -1);
  assert(limitedBlob.indexOf("ce9d64") === -1);

  const custom = loadStrategy({
    "gauge-card-pro": function Gauge() {},
    "button-card": function Button() {},
    "card-mod": function CardMod() {},
  });
  const CustomStrategy = custom.customElements.get(
    "ll-strategy-dashboard-chain-smoker"
  );
  const enhanced = await CustomStrategy.generate(
    {},
    hassFor([{ hex: "ce9d64", deviceId: "dev-a", name: "Back Yard" }])
  );
  const enhancedTypes = [];
  collectTypes(enhanced, enhancedTypes);
  assert(
    enhancedTypes.indexOf("custom:gauge-card-pro") !== -1,
    "uses gauge-card-pro when loaded"
  );
  assert(
    enhancedTypes.indexOf("custom:button-card") !== -1,
    "uses button-card when loaded"
  );
  assert(JSON.stringify(enhanced).indexOf("card_mod") !== -1, "uses card-mod");

  console.log("ok");
}

main().catch(function (err) {
  console.error(err && err.stack ? err.stack : err);
  process.exit(1);
});
