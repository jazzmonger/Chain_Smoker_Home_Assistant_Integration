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

function makeCustomElements() {
  const registry = new Map();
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

function loadStrategy() {
  const window = { customStrategies: [], customCards: [] };
  const customElements = makeCustomElements();
  const context = {
    window,
    customElements,
    HTMLElement: class HTMLElement {
      attachShadow() {
        this.shadowRoot = { innerHTML: "" };
        return this.shadowRoot;
      }
    },
    console,
    fetch: async function () {
      return { ok: false, status: 404, text: async function () { return ""; } };
    },
  };
  context.global = context;
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(STRATEGY, "utf8"), context);
  vm.runInContext(fs.readFileSync(STRATEGY, "utf8"), context);
  return { window, customElements };
}

function assert(condition, message) {
  if (!condition) {
    throw new Error(message);
  }
}

function hassWithGrill() {
  return {
    entities: {
      "sensor.chain_smoker_ce9d64_chamber_temperature": {
        entity_id: "sensor.chain_smoker_ce9d64_chamber_temperature",
        platform: "chain_smoker",
      },
    },
    callWS: async function (msg) {
      if (msg.type === "chain_smoker/list_grills") {
        return {
          grills: [
            {
              entry_id: "entry-backyard",
              device_id: "cst1pot-ce9d64",
              display_name: "Back Yard",
            },
            {
              entry_id: "entry-porch",
              device_id: "cst1pot-a1b2c3",
              display_name: "Front Porch",
            },
          ],
        };
      }
      throw new Error("unexpected ws " + msg.type);
    },
  };
}

async function main() {
  const loaded = loadStrategy();
  assert(
    loaded.customElements.get("ll-strategy-dashboard-chain-smoker"),
    "strategy element should be defined"
  );
  assert(
    loaded.customElements.get("chain-smoker-app"),
    "panel card should be defined"
  );
  assert(loaded.window.customStrategies.length === 1, "register once");
  assert(loaded.window.customStrategies[0].type === "chain-smoker", "type");
  assert(
    loaded.window.customStrategies[0].description ===
      "Opens the Chain Smoker app full screen",
    "description"
  );

  const Strategy = loaded.customElements.get(
    "ll-strategy-dashboard-chain-smoker"
  );

  const empty = await Strategy.generate({}, { entities: {}, callWS: async () => ({ grills: [] }) });
  assert(empty.views.length === 1, "empty dashboard has one view");
  assert(
    String(empty.views[0].cards[0].content).indexOf("Add integration") !== -1,
    "empty dashboard explains how to add the integration"
  );
  assert(!empty.views[0].panel, "empty state is not a panel view");

  const dash = await Strategy.generate({}, hassWithGrill());
  assert(dash.views.length === 1, "one panel view");
  assert(dash.views[0].panel === true, "panel view");
  assert(dash.views[0].icon === "mdi:grill", "grill icon");
  assert(dash.views[0].cards.length === 1, "one card");
  assert(dash.views[0].cards[0].type === "custom:chain-smoker-app", "app card");
  assert(
    String(dash.views[0].cards[0].url).indexOf("/chain_smoker_panel/") === 0,
    "panel url"
  );
  const blob = JSON.stringify(dash);
  assert(blob.indexOf("custom:gauge-card-pro") === -1, "no gauge-card-pro");
  assert(blob.indexOf("custom:button-card") === -1, "no button-card");
  assert(blob.indexOf("history-graph") === -1, "no generic card layout");

  const limited = await Strategy.generate(
    { device_id: "a1b2c3" },
    hassWithGrill()
  );
  assert(
    String(limited.views[0].cards[0].url).indexOf("entry_id=entry-porch") !== -1,
    "device_id maps to entry_id"
  );

  const Card = loaded.customElements.get("chain-smoker-app");
  const card = new Card();
  card.setConfig({
    type: "custom:chain-smoker-app",
    url: "/chain_smoker_panel/ha_panel_frame.html?v=abc",
  });
  assert(
    card.shadowRoot.innerHTML.indexOf("ha_panel_frame.html") !== -1,
    "card hosts the panel iframe"
  );
  assert(
    card.shadowRoot.innerHTML.indexOf("sandbox") === -1,
    "iframe is not sandboxed so parent hass stays reachable"
  );
  assert(
    card.shadowRoot.innerHTML.indexOf('allow="fullscreen"') !== -1,
    "iframe allows fullscreen"
  );

  console.log("ok");
}

main().catch(function (err) {
  console.error(err && err.stack ? err.stack : err);
  process.exit(1);
});
