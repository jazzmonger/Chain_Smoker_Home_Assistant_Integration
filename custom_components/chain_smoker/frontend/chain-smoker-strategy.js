/**
 * Chain Smoker Lovelace dashboard strategy.
 *
 * One-click Community dashboard that hosts the same Flutter panel as the
 * sidebar app. The custom card keeps a same-origin iframe (no sandbox) so
 * the panel can read parent hass / hassTokens the same way the sidebar does.
 */
(function () {
  "use strict";

  var STRATEGY_TYPE = "chain-smoker";
  var STRATEGY_TAG = "ll-strategy-dashboard-chain-smoker";
  var CARD_TAG = "chain-smoker-app";
  var DOMAIN = "chain_smoker";
  var PANEL_BASE = "/chain_smoker_panel";
  var DOC_URL =
    "https://github.com/jazzmonger/Chain_Smoker_Home_Assistant_Integration";

  function asList(value) {
    if (!value) {
      return [];
    }
    if (Array.isArray(value)) {
      return value;
    }
    if (typeof value === "object") {
      return Object.keys(value).map(function (key) {
        return value[key];
      });
    }
    return [];
  }

  function hasChainSmokerEntity(hass) {
    var entities = asList(hass && hass.entities);
    var i;
    for (i = 0; i < entities.length; i++) {
      var entity = entities[i];
      if (!entity) {
        continue;
      }
      if (entity.platform === DOMAIN) {
        return true;
      }
      if (
        !entity.platform &&
        String(entity.entity_id || "").indexOf("chain_smoker_") !== -1
      ) {
        return true;
      }
    }
    return false;
  }

  function grillMatches(grill, filter) {
    if (!filter) {
      return true;
    }
    var want = String(filter).trim().toLowerCase();
    if (!want) {
      return true;
    }
    var entryId = String(grill.entry_id || "").toLowerCase();
    var deviceId = String(grill.device_id || "").toLowerCase();
    if (entryId === want || deviceId === want) {
      return true;
    }
    if (deviceId.slice(-6) === want) {
      return true;
    }
    return false;
  }

  async function listGrills(hass) {
    if (!hass || typeof hass.callWS !== "function") {
      return [];
    }
    try {
      var result = await hass.callWS({ type: "chain_smoker/list_grills" });
      if (result && Array.isArray(result.grills)) {
        return result.grills;
      }
      if (Array.isArray(result)) {
        return result;
      }
    } catch (err) {
      return [];
    }
    return [];
  }

  async function panelBuildId() {
    if (typeof fetch !== "function") {
      return "";
    }
    try {
      var resp = await fetch(PANEL_BASE + "/build_id.txt", { cache: "no-store" });
      if (!resp || !resp.ok) {
        return "";
      }
      return String(await resp.text()).trim();
    } catch (err) {
      return "";
    }
  }

  async function panelFrameExists() {
    if (typeof fetch !== "function") {
      return true;
    }
    try {
      var resp = await fetch(PANEL_BASE + "/ha_panel_frame.html", {
        method: "HEAD",
        cache: "no-store",
      });
      if (resp && resp.ok) {
        return true;
      }
      if (resp && resp.status === 405) {
        return true;
      }
    } catch (err) {
      return true;
    }
    return false;
  }

  function panelUrl(frameName, buildId, entryId) {
    var params = [];
    if (buildId) {
      params.push("v=" + encodeURIComponent(buildId));
    }
    if (entryId) {
      params.push("entry_id=" + encodeURIComponent(entryId));
    }
    return PANEL_BASE + "/" + frameName + (params.length ? "?" + params.join("&") : "");
  }

  function emptyDashboard(title) {
    return {
      title: title || "Chain Smoker",
      views: [
        {
          title: "Chain Smoker",
          path: "setup",
          icon: "mdi:grill",
          cards: [
            {
              type: "markdown",
              content:
                "# Chain Smoker\n\nNo Chain Smoker controllers were found.\n\n1. Install the **Chain Smoker** integration.\n2. Open **Settings → Devices & services → Add integration → Chain Smoker**.\n3. Enter the controller host, then reload this dashboard.\n\nDocs: [Chain Smoker README](" +
                DOC_URL +
                ")",
            },
          ],
        },
      ],
    };
  }

  async function generateDashboard(config, hass) {
    var options = config || {};
    var title = options.title || "Chain Smoker";
    var grills = await listGrills(hass || {});
    if (!grills.length && !hasChainSmokerEntity(hass || {})) {
      return emptyDashboard(title);
    }

    var entryId = "";
    var filter = options.device_id || options.entry_id || "";
    if (filter && grills.length) {
      var i;
      for (i = 0; i < grills.length; i++) {
        if (grillMatches(grills[i], filter)) {
          entryId = grills[i].entry_id || "";
          break;
        }
      }
    } else if (grills.length === 1) {
      entryId = grills[0].entry_id || "";
    }

    var buildId = await panelBuildId();
    var frameName = (await panelFrameExists())
      ? "ha_panel_frame.html"
      : "index.html";
    var url = panelUrl(frameName, buildId, entryId);

    return {
      title: title,
      views: [
        {
          title: "Chain Smoker",
          path: "app",
          icon: "mdi:grill",
          panel: true,
          cards: [
            {
              type: "custom:" + CARD_TAG,
              url: url,
              entry_id: entryId || undefined,
            },
          ],
        },
      ],
    };
  }

  class ChainSmokerAppCard extends HTMLElement {
    constructor() {
      super();
      this._config = null;
      this._hass = null;
      this.attachShadow({ mode: "open" });
    }

    setConfig(config) {
      if (!config || !config.url) {
        throw new Error("Chain Smoker app card needs a panel URL");
      }
      this._config = config;
      this._render();
    }

    set hass(hass) {
      this._hass = hass;
    }

    get hass() {
      return this._hass;
    }

    connectedCallback() {
      this._render();
    }

    getCardSize() {
      return 12;
    }

    _render() {
      if (!this._config || !this.shadowRoot) {
        return;
      }
      var url = this._config.url;
      this.shadowRoot.innerHTML =
        "<style>" +
        ":host{display:block;width:100%;height:100%;min-height:calc(100vh - var(--header-height, 56px));background:#000;}" +
        "iframe{display:block;width:100%;height:100%;min-height:calc(100vh - var(--header-height, 56px));border:0;background:#000;}" +
        "</style>" +
        '<iframe title="Chain Smoker" src="' +
        String(url).replace(/"/g, "&quot;") +
        '" allow="fullscreen" allowfullscreen></iframe>';
    }
  }

  class ChainSmokerDashboardStrategy extends HTMLElement {
    static registryDependencies = ["entities", "devices"];
    static noEditor = true;

    static getCreateSuggestions() {
      return { title: "Chain Smoker", icon: "mdi:grill" };
    }

    static async generate(config, hass) {
      return generateDashboard(config, hass);
    }
  }

  if (typeof customElements !== "undefined") {
    if (!customElements.get(CARD_TAG)) {
      customElements.define(CARD_TAG, ChainSmokerAppCard);
    }
    if (!customElements.get(STRATEGY_TAG)) {
      customElements.define(STRATEGY_TAG, ChainSmokerDashboardStrategy);
    }
  }

  if (typeof window !== "undefined") {
    window.customStrategies = window.customStrategies || [];
    var already = window.customStrategies.some(function (entry) {
      return (
        entry &&
        entry.type === STRATEGY_TYPE &&
        entry.strategyType === "dashboard"
      );
    });
    if (!already) {
      window.customStrategies.push({
        type: STRATEGY_TYPE,
        strategyType: "dashboard",
        name: "Chain Smoker",
        description: "Opens the Chain Smoker app full screen",
        documentationURL: DOC_URL,
      });
    }
    window.customCards = window.customCards || [];
    if (
      !window.customCards.some(function (card) {
        return card && card.type === CARD_TAG;
      })
    ) {
      window.customCards.push({
        type: CARD_TAG,
        name: "Chain Smoker app",
        description: "Full-screen Chain Smoker panel",
      });
    }
    window.ChainSmokerDashboardStrategy = ChainSmokerDashboardStrategy;
    window.generateChainSmokerDashboard = generateDashboard;
  }
})();
