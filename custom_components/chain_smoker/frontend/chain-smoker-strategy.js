/**
 * Chain Smoker Lovelace dashboard strategy.
 *
 * Loaded by the integration on every frontend page. Registers
 * ll-strategy-dashboard-chain-smoker and window.customStrategies so the
 * dashboard appears under Community dashboards (Home Assistant 2026.5+).
 */
(function () {
  "use strict";

  var STRATEGY_TYPE = "chain-smoker";
  var TAG = "ll-strategy-dashboard-chain-smoker";
  var DOMAIN = "chain_smoker";
  var DOC_URL =
    "https://github.com/jazzmonger/Chain_Smoker_Home_Assistant_Integration";

  var ROLE_KEYS = [
    "chamber_temperature",
    "firepot_temperature",
    "status_message",
    "phase",
    "auger_on_seconds",
    "auger_off_seconds",
    "wifi_ip",
    "wifi_signal",
    "recipe_status",
    "pellet_level",
    "pellet_distance",
    "meat_probe_1",
    "meat_probe_2",
    "meat_probe_3",
    "meat_probe_4",
    "smoker_set_temperature",
    "cook_mode",
    "p_select",
    "dashboard_theme",
    "system_on_off",
    "auger",
    "fan",
    "hotrod",
    "firepot_sensor",
    "lighting",
    "relighting",
    "light_failed",
    "prime_active",
    "wifi_connected",
    "ble_paired",
    "cloud_mqtt",
  ];

  function customDefined(name) {
    try {
      return typeof customElements !== "undefined" && !!customElements.get(name);
    } catch (err) {
      return false;
    }
  }

  function cardsAvailable() {
    return {
      gaugePro: customDefined("gauge-card-pro"),
      buttonCard: customDefined("button-card"),
      cardMod:
        customDefined("card-mod") ||
        (typeof window !== "undefined" && !!window.cardMod),
    };
  }

  function asList(value) {
    if (!value) {
      return [];
    }
    if (Array.isArray(value)) {
      return value;
    }
    if (typeof value === "object") {
      return Object.keys(value).map(function (key) {
        var item = value[key];
        if (item && typeof item === "object" && !item.entity_id && !item.id) {
          return Object.assign({ entity_id: key, id: key }, item);
        }
        return item;
      });
    }
    return [];
  }

  function entityDomain(entityId) {
    var id = String(entityId || "");
    var dot = id.indexOf(".");
    return dot === -1 ? "" : id.slice(0, dot);
  }

  function hexFromEntityId(entityId) {
    var match = String(entityId || "").match(
      /chain_smoker_([0-9a-f]{6})_/i
    );
    return match ? match[1].toLowerCase() : "";
  }

  function roleOf(entity) {
    var key = entity.translation_key;
    if (key && ROLE_KEYS.indexOf(key) !== -1) {
      return key;
    }
    var unique = String(entity.unique_id || "");
    var i;
    for (i = 0; i < ROLE_KEYS.length; i++) {
      if (unique.length > ROLE_KEYS[i].length + 1 && unique.slice(-(ROLE_KEYS[i].length + 1)) === "_" + ROLE_KEYS[i]) {
        return ROLE_KEYS[i];
      }
    }
    var entityId = String(entity.entity_id || "");
    var objectId = entityId.indexOf(".") === -1 ? entityId : entityId.split(".")[1];
    for (i = 0; i < ROLE_KEYS.length; i++) {
      if (
        objectId.length > ROLE_KEYS[i].length + 1 &&
        objectId.slice(-(ROLE_KEYS[i].length + 1)) === "_" + ROLE_KEYS[i]
      ) {
        return ROLE_KEYS[i];
      }
    }
    return "";
  }

  function isChainSmokerEntity(entity) {
    if (!entity || !entity.entity_id) {
      return false;
    }
    if (entity.platform === DOMAIN) {
      return true;
    }
    if (entity.platform) {
      return false;
    }
    return String(entity.entity_id).indexOf("chain_smoker_") !== -1;
  }

  function slug(text) {
    return String(text || "")
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-+|-+$/g, "")
      .slice(0, 40);
  }

  async function loadRegistries(hass) {
    var entities = asList(hass && hass.entities);
    var devices = asList(hass && hass.devices);
    var needWs =
      hass &&
      typeof hass.callWS === "function" &&
      (entities.length === 0 ||
        entities.some(function (entry) {
          return isChainSmokerEntity(entry) && !entry.unique_id;
        }));
    if (needWs) {
      try {
        var listedEntities = await hass.callWS({
          type: "config/entity_registry/list",
        });
        if (Array.isArray(listedEntities) && listedEntities.length) {
          entities = listedEntities;
        }
      } catch (err) {
        /* keep hass.entities */
      }
      try {
        var listedDevices = await hass.callWS({
          type: "config/device_registry/list",
        });
        if (Array.isArray(listedDevices) && listedDevices.length) {
          devices = listedDevices;
        }
      } catch (err) {
        /* keep hass.devices */
      }
    }
    return { entities: entities, devices: devices };
  }

  function deviceById(devices, deviceId) {
    var i;
    for (i = 0; i < devices.length; i++) {
      if (devices[i] && devices[i].id === deviceId) {
        return devices[i];
      }
    }
    return null;
  }

  function deviceName(device, fallback) {
    if (!device) {
      return fallback;
    }
    return device.name_by_user || device.name || fallback;
  }

  function matchesFilter(filter, smoker) {
    if (!filter) {
      return true;
    }
    var want = String(filter).trim().toLowerCase();
    if (!want) {
      return true;
    }
    if (smoker.deviceId && smoker.deviceId.toLowerCase() === want) {
      return true;
    }
    if (smoker.hex && smoker.hex === want) {
      return true;
    }
    if (smoker.grillId && smoker.grillId.toLowerCase() === want) {
      return true;
    }
    if (smoker.grillId && smoker.grillId.toLowerCase().slice(-6) === want) {
      return true;
    }
    return false;
  }

  function discoverSmokers(entities, devices, filter) {
    var groups = {};
    entities.forEach(function (entity) {
      if (!isChainSmokerEntity(entity)) {
        return;
      }
      if (entity.disabled_by || entity.hidden_by || entity.hidden) {
        return;
      }
      var role = roleOf(entity);
      if (!role) {
        return;
      }
      var groupId =
        entity.device_id ||
        hexFromEntityId(entity.entity_id) ||
        entity.entity_id;
      if (!groups[groupId]) {
        groups[groupId] = {
          deviceId: entity.device_id || "",
          hex: hexFromEntityId(entity.entity_id),
          grillId: "",
          name: "",
          roles: {},
        };
      }
      groups[groupId].roles[role] = entity.entity_id;
      if (!groups[groupId].hex) {
        groups[groupId].hex = hexFromEntityId(entity.entity_id);
      }
    });

    var smokers = [];
    Object.keys(groups).forEach(function (groupId) {
      var smoker = groups[groupId];
      if (!smoker.roles.chamber_temperature && !smoker.roles.cook_mode) {
        return;
      }
      var device = smoker.deviceId ? deviceById(devices, smoker.deviceId) : null;
      smoker.name = deviceName(
        device,
        smoker.hex ? "Chain Smoker " + smoker.hex.toUpperCase() : "Chain Smoker"
      );
      if (device && Array.isArray(device.identifiers)) {
        device.identifiers.forEach(function (pair) {
          if (Array.isArray(pair) && pair[0] === DOMAIN && pair[1]) {
            smoker.grillId = String(pair[1]);
            if (!smoker.hex) {
              smoker.hex = String(pair[1]).toLowerCase().slice(-6);
            }
          }
        });
      }
      if (matchesFilter(filter, smoker)) {
        smokers.push(smoker);
      }
    });

    smokers.sort(function (a, b) {
      return String(a.name).localeCompare(String(b.name));
    });
    return smokers;
  }

  function maybeMod(card, style, cards) {
    if (cards.cardMod && style) {
      card.card_mod = { style: style };
    }
    return card;
  }

  function themeEntity(smoker) {
    return smoker.roles.dashboard_theme || "";
  }

  function modernStyle(theme, css) {
    if (!theme) {
      return css;
    }
    return (
      "{% if is_state('" +
      theme +
      "','Modern') %}" +
      css +
      "{% endif %}"
    );
  }

  function visibilityClassic(theme) {
    if (!theme) {
      return undefined;
    }
    return [{ condition: "state", entity: theme, state: "Classic" }];
  }

  function visibilityModern(theme) {
    if (!theme) {
      return undefined;
    }
    return [{ condition: "state", entity: theme, state: "Modern" }];
  }

  function pushIf(list, card) {
    if (card) {
      list.push(card);
    }
  }

  function tile(entity, name, icon) {
    if (!entity) {
      return null;
    }
    var card = { type: "tile", entity: entity, name: name };
    if (icon) {
      card.icon = icon;
    }
    return card;
  }

  function modeButton(smoker, option, icon, cards) {
    var cook = smoker.roles.cook_mode;
    if (!cook) {
      return null;
    }
    var theme = themeEntity(smoker);
    var card = {
      type: "button",
      name: option,
      icon: icon,
      show_state: false,
      tap_action: {
        action: "call-service",
        service: "select.select_option",
        target: { entity_id: cook },
        data: { option: option },
      },
    };
    return maybeMod(
      card,
      modernStyle(
        theme,
        "ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; padding: 10px 0 !important; } {% if is_state('" +
          cook +
          "','" +
          option +
          "') %}ha-card { border-color: #FFD54F !important; background: rgba(255,213,79,0.10) !important; } ha-state-icon, ha-icon { color: #FFD54F !important; } span { color: #FFD54F !important; }{% else %}ha-state-icon, ha-icon { color: rgba(255,255,255,0.55) !important; } span { color: rgba(255,255,255,0.75) !important; }{% endif %} span { font-size: 13px; letter-spacing: .08em; text-transform: uppercase; font-weight: 500; }"
      ),
      cards
    );
  }

  function setpointButton(smoker, direction, cards) {
    var setpoint = smoker.roles.smoker_set_temperature;
    if (!setpoint) {
      return null;
    }
    var theme = themeEntity(smoker);
    var card = {
      type: "button",
      name: direction === "down" ? "Set −" : "Set +",
      icon: direction === "down" ? "mdi:minus" : "mdi:plus",
      show_state: false,
      tap_action: {
        action: "call-service",
        service: "chain_smoker.adjust_setpoint",
        data: { entity_id: setpoint, direction: direction },
      },
    };
    return maybeMod(
      card,
      modernStyle(
        theme,
        "ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } ha-state-icon, ha-icon { color: #FFD54F !important; } span { font-size: 12px; letter-spacing: .1em; text-transform: uppercase; color: rgba(255,255,255,0.7) !important; }"
      ),
      cards
    );
  }

  function tempReadout(entity, name, color, cards) {
    if (!entity) {
      return null;
    }
    if (cards.buttonCard) {
      return {
        type: "custom:button-card",
        entity: entity,
        name: name,
        show_icon: false,
        show_state: true,
        state_display:
          "[[[ const v=parseFloat(entity.state); return isNaN(v)?'—':v.toFixed(1)+'°F'; ]]]",
        tap_action: { action: "more-info" },
        styles: {
          card: [
            { background: "#121417" },
            { border: "1px solid rgba(255,255,255,0.07)" },
            { "border-radius": "16px" },
            { "box-shadow": "none" },
            { padding: "14px 16px" },
          ],
          name: [
            { "justify-self": "start" },
            { "font-size": "11px" },
            { "letter-spacing": ".18em" },
            { "text-transform": "uppercase" },
            { color: "rgba(255,255,255,0.55)" },
            { "font-weight": "600" },
          ],
          state: [
            { "justify-self": "start" },
            { "font-size": "24px" },
            { "font-weight": "300" },
            { color: color },
            { "padding-top": "4px" },
          ],
        },
      };
    }
    return tile(entity, name, "mdi:thermometer");
  }

  function controlCards(smoker, cards) {
    var roles = smoker.roles;
    var theme = themeEntity(smoker);
    var hex = (smoker.hex || "").toUpperCase();
    var title = smoker.name || "Chain Smoker";
    var list = [];
    var status = roles.status_message;
    var wifi = roles.wifi_connected;
    var cook = roles.cook_mode;
    var phase = roles.phase;
    var psel = roles.p_select;
    var header =
      "{% if is_state('" +
      (theme || cook || status || "sun.sun") +
      "','Modern') or " +
      (theme ? "not is_state('" + theme + "','Classic')" : "true") +
      " %}#### " +
      title.toUpperCase() +
      (hex ? " · CS-" + hex : "") +
      "\n## " +
      (status ? "{{ states('" + status + "') }}" : title) +
      "\n" +
      (wifi
        ? "{% if is_state('" +
          wifi +
          "','on') %}Online{% else %}Offline{% endif %}"
        : "") +
      (cook ? " · Mode **{{ states('" + cook + "') }}**" : "") +
      (phase ? " · Phase **{{ states('" + phase + "') }}**" : "") +
      (psel ? " · **{{ states('" + psel + "') }}**" : "") +
      "{% else %}## " +
      title +
      "\n\nCook control.{% endif %}";

    if (!theme) {
      header =
        "#### " +
        title.toUpperCase() +
        (hex ? " · CS-" + hex : "") +
        "\n## " +
        (status ? "{{ states('" + status + "') }}" : title);
    }

    pushIf(
      list,
      maybeMod(
        { type: "markdown", content: header },
        modernStyle(
          theme,
          "ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; }"
        ),
        cards
      )
    );

    if (wifi || status) {
      var statusEntities = [];
      if (wifi) {
        statusEntities.push({ entity: wifi, name: "Connected" });
      }
      if (status) {
        statusEntities.push({ entity: status, name: "Status" });
      }
      var classicStatus = {
        type: "entities",
        show_header_toggle: false,
        entities: statusEntities,
      };
      var vis = visibilityClassic(theme);
      if (vis) {
        classicStatus.visibility = vis;
      }
      list.push(classicStatus);
    }

    if (cook) {
      var classicMode = {
        type: "tile",
        entity: cook,
        name: "Cook mode",
        features: [{ type: "select-options" }],
      };
      var modeVis = visibilityClassic(theme);
      if (modeVis) {
        classicMode.visibility = modeVis;
      }
      list.push(classicMode);
      list.push({
        type: "horizontal-stack",
        cards: [
          modeButton(smoker, "Off", "mdi:power", cards),
          modeButton(smoker, "Heat", "mdi:fire", cards),
          modeButton(smoker, "Smoke", "mdi:fire", cards),
        ].filter(Boolean),
      });
    }

    if (roles.chamber_temperature) {
      if (cards.gaugePro) {
        var gauge = {
          type: "custom:gauge-card-pro",
          entity: roles.chamber_temperature,
          min: 0,
          max: 450,
          needle: false,
          round: "medium",
          segments: [
            { from: 0, color: "#26C6DA" },
            { from: 140, color: "#26A69A" },
            { from: 250, color: "#FFA726" },
            { from: 350, color: "#EF5350" },
          ],
          severity_color_mode: "gradient",
          titles: { primary: "Chamber" },
          value_texts: {
            primary: "{{ states(entity) | float(0) | round(1) }}°F",
          },
        };
        if (roles.smoker_set_temperature) {
          gauge.setpoint = {
            type: "entity",
            value: roles.smoker_set_temperature,
            color: "#FFD54F",
            label: false,
          };
          gauge.entity_id = [
            roles.chamber_temperature,
            roles.smoker_set_temperature,
          ];
        }
        list.push(
          maybeMod(
            gauge,
            modernStyle(
              theme,
              "ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; }"
            ),
            cards
          )
        );
      } else {
        list.push({
          type: "gauge",
          entity: roles.chamber_temperature,
          name: "Chamber",
          min: 0,
          max: 450,
          needle: true,
          severity: { green: 140, yellow: 250, red: 350 },
        });
      }
    }

    if (roles.smoker_set_temperature) {
      var setCards = [];
      pushIf(setCards, setpointButton(smoker, "down", cards));
      if (cards.buttonCard) {
        var modernSet = {
          type: "custom:button-card",
          entity: roles.smoker_set_temperature,
          name: "Setpoint",
          show_icon: false,
          show_state: true,
          state_display:
            "[[[ const v=parseFloat(entity.state); return isNaN(v)?'—':v.toFixed(0)+'°F'; ]]]",
          tap_action: { action: "more-info" },
          styles: {
            card: [
              { background: "#121417" },
              { border: "1px solid rgba(255,213,79,0.45)" },
              { "border-radius": "16px" },
              { "box-shadow": "none" },
              { height: "100%" },
              { padding: "8px 4px" },
            ],
            state: [
              { "font-size": "26px" },
              { "font-weight": "400" },
              { color: "#FFD54F" },
            ],
            name: [
              { "font-size": "10px" },
              { "letter-spacing": ".18em" },
              { "text-transform": "uppercase" },
              { color: "rgba(255,255,255,0.55)" },
              { "font-weight": "600" },
            ],
          },
        };
        var setVis = visibilityModern(theme);
        if (setVis) {
          modernSet.visibility = setVis;
        }
        setCards.push(modernSet);
      }
      var classicSet = tile(
        roles.smoker_set_temperature,
        "Setpoint",
        "mdi:thermometer-lines"
      );
      var classicSetVis = visibilityClassic(theme);
      if (classicSetVis) {
        classicSet.visibility = classicSetVis;
      } else if (cards.buttonCard && theme) {
        classicSet.visibility = classicSetVis;
      }
      if (!cards.buttonCard || !theme) {
        setCards.push(classicSet);
      } else {
        setCards.push(classicSet);
      }
      pushIf(setCards, setpointButton(smoker, "up", cards));
      list.push({ type: "horizontal-stack", cards: setCards.filter(Boolean) });
    }

    var outputs = [];
    pushIf(outputs, tile(roles.fan, "Fan", "mdi:fan"));
    pushIf(outputs, tile(roles.auger, "Auger", "mdi:screw-lag"));
    pushIf(outputs, tile(roles.hotrod, "Igniter", "mdi:fire"));
    if (outputs.length) {
      list.push({ type: "horizontal-stack", cards: outputs });
    }

    if (roles.system_on_off) {
      list.push(tile(roles.system_on_off, "Go", "mdi:power"));
    }

    if (psel) {
      list.push(
        maybeMod(
          {
            type: "tile",
            entity: psel,
            name: "P level",
            features: [{ type: "select-options" }],
          },
          modernStyle(
            theme,
            "ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; }"
          ),
          cards
        )
      );
    }

    if (roles.chamber_temperature || roles.smoker_set_temperature) {
      var hist = [];
      if (roles.chamber_temperature) {
        hist.push({ entity: roles.chamber_temperature, name: "Chamber" });
      }
      if (roles.smoker_set_temperature) {
        hist.push({ entity: roles.smoker_set_temperature, name: "Set" });
      }
      list.push(
        maybeMod(
          {
            type: "history-graph",
            title: "Chamber vs set",
            hours_to_show: 1,
            entities: hist,
          },
          modernStyle(
            theme,
            "ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; }"
          ),
          cards
        )
      );
    }

    return list;
  }

  function tempsCards(smoker, cards) {
    var roles = smoker.roles;
    var theme = themeEntity(smoker);
    var list = [];
    var glanceEntities = [];
    if (roles.chamber_temperature) {
      glanceEntities.push({ entity: roles.chamber_temperature, name: "Chamber" });
    }
    if (roles.smoker_set_temperature) {
      glanceEntities.push({
        entity: roles.smoker_set_temperature,
        name: "Set",
      });
    }
    if (roles.firepot_temperature) {
      glanceEntities.push({
        entity: roles.firepot_temperature,
        name: "Fire",
      });
    }
    var probe;
    for (probe = 1; probe <= 4; probe++) {
      var probeId = roles["meat_probe_" + probe];
      if (probeId) {
        glanceEntities.push({ entity: probeId, name: "Probe " + probe });
      }
    }
    if (glanceEntities.length) {
      var glance = {
        type: "glance",
        title: smoker.name,
        show_name: true,
        show_state: true,
        entities: glanceEntities,
      };
      var glanceVis = visibilityClassic(theme);
      if (glanceVis) {
        glance.visibility = glanceVis;
      }
      list.push(glance);
    }

    if (cards.buttonCard) {
      var modernTemps = [];
      pushIf(
        modernTemps,
        tempReadout(roles.chamber_temperature, "Chamber", "#F4F4F4", cards)
      );
      pushIf(
        modernTemps,
        tempReadout(roles.smoker_set_temperature, "Set", "#FFD54F", cards)
      );
      pushIf(
        modernTemps,
        tempReadout(roles.firepot_temperature, "Firepot", "#FF8A65", cards)
      );
      if (modernTemps.length) {
        var stack = { type: "horizontal-stack", cards: modernTemps };
        var modernVis = visibilityModern(theme);
        if (modernVis) {
          stack.visibility = modernVis;
        }
        list.push(stack);
      }
    }

    var cookHist = [];
    if (roles.chamber_temperature) {
      cookHist.push({ entity: roles.chamber_temperature, name: "Chamber" });
    }
    if (roles.smoker_set_temperature) {
      cookHist.push({ entity: roles.smoker_set_temperature, name: "Set" });
    }
    for (probe = 1; probe <= 4; probe++) {
      if (roles["meat_probe_" + probe]) {
        cookHist.push({
          entity: roles["meat_probe_" + probe],
          name: "Probe " + probe,
        });
      }
    }
    if (cookHist.length) {
      list.push({
        type: "history-graph",
        title: "Cook temps (2 h)",
        hours_to_show: 2,
        entities: cookHist,
      });
    }
    if (roles.firepot_temperature) {
      list.push({
        type: "history-graph",
        title: "Fire pot (2 h)",
        hours_to_show: 2,
        entities: [{ entity: roles.firepot_temperature, name: "Fire" }],
      });
    }

    var probeEntities = [];
    for (probe = 1; probe <= 4; probe++) {
      if (roles["meat_probe_" + probe]) {
        probeEntities.push({
          entity: roles["meat_probe_" + probe],
          name: "Probe " + probe,
        });
      }
    }
    if (probeEntities.length) {
      list.push({
        type: "entities",
        title: "Meat probes",
        show_header_toggle: false,
        entities: probeEntities,
      });
    } else {
      list.push({
        type: "markdown",
        content:
          "**Meat probes** — enable a probe jack on the controller and the matching sensor appears here.",
      });
    }
    return list;
  }

  function recipesCards(smoker) {
    var list = [];
    if (smoker.roles.recipe_status) {
      list.push(
        tile(smoker.roles.recipe_status, "Recipe status", "mdi:book-open-variant")
      );
    }
    list.push({
      type: "markdown",
      content:
        "Start, change, and skip a cook from the **Chain Smoker** sidebar panel. This view does not send cook commands.",
    });
    return list;
  }

  function configCards(smoker, cards) {
    var roles = smoker.roles;
    var theme = themeEntity(smoker);
    var list = [];
    if (theme) {
      list.push({
        type: "tile",
        entity: theme,
        name: "Dashboard theme",
        icon: "mdi:palette-outline",
        features: [{ type: "select-options" }],
      });
    }
    var sensors = [];
    pushIf(sensors, tile(roles.pellet_level, "Pellet sensor", "mdi:grain"));
    pushIf(
      sensors,
      tile(roles.firepot_temperature, "Firepot sensor", "mdi:fire-circle")
    );
    if (roles.firepot_sensor) {
      pushIf(sensors, tile(roles.firepot_sensor, "Fire pot sensor", "mdi:fire"));
    }
    if (sensors.length) {
      list.push({ type: "horizontal-stack", cards: sensors });
    }

    function entityRows(pairs) {
      return pairs
        .filter(function (pair) {
          return !!pair[0];
        })
        .map(function (pair) {
          var row = { entity: pair[0], name: pair[1] };
          if (pair[2]) {
            row.icon = pair[2];
          }
          return row;
        });
    }

    var sensorRows = entityRows([
      [roles.pellet_level, "Pellet level", "mdi:grain"],
      [roles.pellet_distance, "Pellet distance (hopper sensor)", "mdi:arrow-expand-vertical"],
      [roles.firepot_temperature, "Firepot temperature", "mdi:fire-circle"],
      [roles.chamber_temperature, "Chamber temperature", "mdi:thermometer"],
    ]);
    if (sensorRows.length) {
      list.push({
        type: "entities",
        title: "Sensors",
        show_header_toggle: false,
        state_color: true,
        entities: sensorRows,
      });
    }

    var cookRows = entityRows([
      [roles.p_select, "P setting (smoke level)", "mdi:tune-variant"],
      [roles.auger_on_seconds, "Auger on interval", "mdi:timer-play-outline"],
      [roles.auger_off_seconds, "Auger off interval", "mdi:timer-pause-outline"],
      [roles.phase, "Cook phase", "mdi:progress-clock"],
    ]);
    if (cookRows.length) {
      list.push({
        type: "entities",
        title: "Cook settings",
        show_header_toggle: false,
        entities: cookRows,
      });
    }

    var safetyRows = entityRows([
      [roles.lighting, "Lighting"],
      [roles.relighting, "Relighting"],
      [roles.light_failed, "Lighting failed"],
      [roles.prime_active, "Prime active"],
    ]);
    if (safetyRows.length) {
      list.push({
        type: "entities",
        title: "Ignition & safety",
        show_header_toggle: false,
        state_color: true,
        entities: safetyRows,
      });
    }

    var connRows = entityRows([
      [roles.wifi_connected, "Wi-Fi"],
      [roles.ble_paired, "Phone paired (Bluetooth)"],
      [roles.status_message, "Controller status"],
    ]);
    if (connRows.length) {
      list.push({
        type: "entities",
        title: "Connection",
        show_header_toggle: false,
        state_color: true,
        entities: connRows,
      });
    }

    var logIds = [
      roles.cook_mode,
      roles.system_on_off,
      roles.fan,
      roles.hotrod,
      roles.smoker_set_temperature,
      roles.p_select,
      roles.status_message,
      roles.phase,
      roles.lighting,
      roles.relighting,
      roles.light_failed,
      roles.prime_active,
      roles.wifi_connected,
      roles.ble_paired,
    ].filter(Boolean);
    if (logIds.length) {
      list.push({
        type: "logbook",
        title: "Grill events · 24 h · no auger on/off",
        hours_to_show: 24,
        target: { entity_id: logIds },
      });
    }
    return list;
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

  function viewsForSmoker(smoker, cards, multi) {
    var prefix = multi
      ? slug(smoker.hex || smoker.name || smoker.deviceId) + "-"
      : "";
    var label = smoker.name || "Chain Smoker";
    return [
      {
        title: multi ? label + " — Control" : "Control",
        path: prefix + "control",
        icon: "mdi:grill",
        cards: controlCards(smoker, cards),
      },
      {
        title: multi ? label + " — Temps" : "Temps",
        path: prefix + "temps",
        icon: "mdi:chart-line",
        cards: tempsCards(smoker, cards),
      },
      {
        title: multi ? label + " — Recipes" : "Recipes",
        path: prefix + "recipes",
        icon: "mdi:book-open-variant",
        cards: recipesCards(smoker),
      },
      {
        title: multi ? label + " — Config" : "Config",
        path: prefix + "config",
        icon: "mdi:cog-outline",
        cards: configCards(smoker, cards),
      },
    ];
  }

  async function generateDashboard(config, hass) {
    var options = config || {};
    var cards = cardsAvailable();
    var registries = await loadRegistries(hass || {});
    var smokers = discoverSmokers(
      registries.entities,
      registries.devices,
      options.device_id
    );
    var title = options.title || "Chain Smoker";
    if (!smokers.length) {
      return emptyDashboard(title);
    }
    var views = [];
    var multi = smokers.length > 1;
    smokers.forEach(function (smoker) {
      views = views.concat(viewsForSmoker(smoker, cards, multi));
    });
    return { title: title, views: views };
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

  if (typeof customElements !== "undefined" && !customElements.get(TAG)) {
    customElements.define(TAG, ChainSmokerDashboardStrategy);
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
        description:
          "Control, temps, recipes, and config for every Chain Smoker controller.",
        documentationURL: DOC_URL,
      });
    }
    window.ChainSmokerDashboardStrategy = ChainSmokerDashboardStrategy;
    window.generateChainSmokerDashboard = generateDashboard;
  }
})();
