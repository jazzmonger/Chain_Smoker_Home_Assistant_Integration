# Chain Smoker™ Pellet Grill Controller Integration

<img width="1154" height="617" alt="image" src="https://github.com/user-attachments/assets/f0dd0de6-21be-41d6-af9e-4ea39f21e880" />



Local Home Assistant integration for a Chain Smoker 1-Pot controller. It talks to the MQTT broker on the controller (port 1883). 

Control:

<img width="1057" height="784" alt="image" src="https://github.com/user-attachments/assets/f940022e-af81-488f-8f73-c0bb21f27e7e" />


Temps:

<img width="816" height="743" alt="image" src="https://github.com/user-attachments/assets/32583fb6-3bb9-49ac-bfb0-92122300f56d" />


Recipes:

<img width="1046" height="799" alt="image" src="https://github.com/user-attachments/assets/9e53e26c-498f-4750-b5c8-3085a7ec5383" />


Home Assistant 2026.11 or newer.

## iPhone app

iPhone: (https://testflight.apple.com/join/NmAUu4u1)

<img width="297" height="634" alt="image" src="https://github.com/user-attachments/assets/1d3cd94a-1f3e-440d-bd80-49407de80414" />

## Android app - Google Play

[Download [Chain Smoker for Android](Apps/Chain-Smoker.apk)](https://play.google.com/store/apps/details?id=com.chainsmoker.cst1pot) and install it.

## Mac app

Download [Chain Smoker Controller for Mac](Apps/Chain%20Smoker%20Controller.zip), unzip it, and open the app.

<img width="331" height="517" alt="image" src="https://github.com/user-attachments/assets/27d29ed9-16d7-4ee7-ade4-eba83b7e4bd6" />

<!-- ha-marketplace:exclude-start -->

## Install

[Add this repository in the Marketplace](https://my.home-assistant.io/redirect/marketplace_repository/?owner=jazzmonger&repository=Chain_Smoker_Home_Assistant_Integration&category=integration) (Home Assistant 2026.11 or newer, category Integration), then install **Chain Smoker**.

Home Assistant before 2026.11, with HACS installed: [add this repository in HACS](https://my.home-assistant.io/redirect/hacs_repository/?owner=jazzmonger&repository=Chain_Smoker_Home_Assistant_Integration&category=integration).

Restart Home Assistant after the first install and after each update. The Marketplace shows a repair with a restart button when an update needs one.

<!-- ha-marketplace:exclude-end -->

After it is installed: **Settings → Devices & services → Add integration → Chain Smoker**.

### Manual copy

Download `chain_smoker.zip` from the latest GitHub release. Extract it so these files sit directly in the integration folder:

```text
/config/custom_components/chain_smoker/manifest.json
/config/custom_components/chain_smoker/__init__.py
```

Restart Home Assistant, then add the integration.

## Adding your controller

After a restart, a powered-on controller on the same network appears under **Settings → Devices & services → Discovered**. Confirm the card to add it.

To add a controller without restarting, press **Set up** on Chain Smoker. Home Assistant scans the LAN and lists controllers such as `Chain Smoker (cst1pot-xxxxxx) — 192.168.x.x`. Pick one; you do not need to type an IP.

If discovery is blocked (VLANs, mDNS filtering), choose **Enter IP address manually** and enter the hostname (`cst1pot-xxxxxx.local`) or IP.

## Setup

- **Host:** LAN hostname (for example `chainsmoker1pot-a1b2c.local`) or IPv4.
- **MQTT port:** 1883. Plain TCP. Leave TLS off.
- **Username / password:** `chainsmoker` / `smokestuff`.

The config flow connects, reads the retained `cst/live` snapshot, and uses `device_id` as the unique id (`cst1pot-` plus the last six hex digits of the radio MAC).

Controllers advertise `_cst1pot._tcp`. Discovery uses TXT `id` when present, otherwise the MAC hostname (`cst1pot-ce9d64.local`). Cook control still uses MQTT on port 1883.

Each controller gets its own entity ids:

```text
sensor.chain_smoker_<hex>_chamber_temperature
number.chain_smoker_<hex>_smoker_set_temperature
select.chain_smoker_<hex>_cook_mode
select.chain_smoker_<hex>_p_select
switch.chain_smoker_<hex>_system_on_off
```

`<hex>` is the last 6 characters of `device_id` (for example `cst1pot-ce9d64` → `ce9d64`).

## What you get

- Chamber and firepot temperature, setpoint, cook mode, P-level, and Go.
- Fan, auger, and hotrod state, plus lighting, relight, prime, and connection sensors.
- A **Chain Smoker** sidebar panel (the cook UI) when at least one controller is configured. Commands go through Home Assistant's WebSocket, including over Nabu Casa, without opening port 1883 to the browser. An administrator can delete a controller from the **Choose controller** screen.
- An optional Lovelace dashboard. On Home Assistant 2026.5 or newer, add it in one click from **Community dashboards**. That dashboard opens the same Chain Smoker app as the sidebar panel, full screen. The sidebar panel is added automatically when at least one controller is configured. The integration does not create or edit dashboards. Dashboards you already added stay as they are.

Start, change, and skip a cook from the sidebar panel or from the entities.

## Dashboard

The integration registers a custom dashboard strategy. It does not create or edit dashboards. The **Chain Smoker** sidebar panel is registered automatically when at least one controller is configured.

### One click (Home Assistant 2026.5 or newer)

1. Restart Home Assistant after installing or updating Chain Smoker, then reload the frontend.
2. Open **Settings → Dashboards → Add dashboard**.
3. Under **Community dashboards**, choose **Chain Smoker**.
4. Confirm the title and URL, then create the dashboard.

The dashboard opens the Chain Smoker app full screen. It is the same Flutter panel as the sidebar: live cook data, controls, and the dial use the signed-in Home Assistant session.

You can also point a dashboard at the strategy in YAML:

```yaml
strategy:
  type: custom:chain-smoker
```

Optional strategy options:

| Option | Meaning |
|--------|---------|
| `title` | Dashboard title. Default `Chain Smoker`. |
| `device_id` | Open one controller. Accepts the config `entry_id`, the controller `device_id` (for example `cst1pot-ce9d64`), or the 6-character hex suffix. |

```yaml
strategy:
  type: custom:chain-smoker
  device_id: ce9d64
```

If no Chain Smoker controllers exist, the strategy returns one view that explains how to add the integration.

<details>
<summary>Legacy card dashboard</summary>

The older Lovelace card layout is still available as YAML for Home Assistant before 2026.5, or if you want a card dashboard instead of the app.

This layout uses three optional custom cards:

- [Gauge Card Pro](https://github.com/benjamin-dcs/gauge-card-pro) (`custom:gauge-card-pro`)
- [button-card](https://github.com/custom-cards/button-card) (`custom:button-card`)
- [card-mod](https://github.com/thomasloven/lovelace-card-mod) (`card-mod`)

Install those from HACS or the Marketplace if you want that styling, then reload the frontend.

1. Open **Settings → Dashboards → Add dashboard → New dashboard from scratch**.
2. Give it a title such as `CS-Back Yard2` and a URL that contains a hyphen, for example `cs-ce9d64`.
3. Open the new dashboard, open the three-dot menu, choose **Edit dashboard**, then **Raw configuration editor**.
4. Replace the editor contents with the YAML below and save.

The sample uses controller hex `ce9d64` and the display name `Jeff's Traeger`. Substitute your own values before you save:

- Replace every `ce9d64` with the last 6 characters of this controller's `device_id` (the same `<hex>` as the entity ids above).
- Replace `Jeff's Traeger`, `Jeff’s Traeger`, and `JEFF’S TRAEGER` with this controller's display name.
- Replace `CS-CE9D64` with `CS-` plus that hex in uppercase.

If an entity id in the YAML does not exist on this controller, remove that card or point it at the matching entity. `select.chain_smoker_<hex>_dashboard_theme` switches the Modern and Classic styles. Setpoint ± calls `chain_smoker.adjust_setpoint`.

```yaml
views:
- title: Jeff’s Traeger — Control
  path: control
  icon: mdi:grill
  cards:
  - type: markdown
    content: |-
      {% if is_state('select.chain_smoker_ce9d64_dashboard_theme','Modern') %}#### <font color='#FFD54F'>JEFF’S TRAEGER · CS-CE9D64</font>
      ## {{ states('sensor.chain_smoker_ce9d64_status_message') }}
      {% if is_state('binary_sensor.chain_smoker_ce9d64_wifi_connected','on') %}<font color='#7BD88F'>●</font> Online{% else %}<font color='#EF5350'>●</font> Offline{% endif %} &nbsp;·&nbsp; Mode **{{ states('select.chain_smoker_ce9d64_cook_mode') }}** &nbsp;·&nbsp; Phase **{{ states('sensor.chain_smoker_ce9d64_phase') }}** &nbsp;·&nbsp; **{{ states('select.chain_smoker_ce9d64_p_select') }}**{% else %}## Jeff’s Traeger

      Cook control (phone **Control** tab layout).{% endif %}
    card_mod:
      style:
        .: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; background: linear-gradient(135deg,#17191d 0%,#0f1012 100%) !important; border-color: rgba(255,213,79,0.22) !important; padding: 4px 6px; }{% endif %}'
        ha-markdown$: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}h4 { margin: 2px 0 6px; font-size: 11px; letter-spacing: .2em; text-transform: uppercase; color: #FFD54F; font-weight: 600; } h2 { margin: 0 0 10px; font-size: 22px; font-weight: 400; line-height: 1.25; color: #F2F2F2; } p { margin: 0; font-size: 13px; color: rgba(255,255,255,0.62); } strong { color: #E8E8E8; font-weight: 600; }{% endif %}'
  - type: entities
    show_header_toggle: false
    entities:
    - entity: binary_sensor.chain_smoker_ce9d64_wifi_connected
      name: Connected
    - entity: sensor.chain_smoker_ce9d64_status_message
      name: Status
    visibility:
    - condition: state
      entity: select.chain_smoker_ce9d64_dashboard_theme
      state: Classic
  - type: tile
    entity: select.chain_smoker_ce9d64_cook_mode
    name: Cook mode
    features:
    - type: select-options
    visibility:
    - condition: state
      entity: select.chain_smoker_ce9d64_dashboard_theme
      state: Classic
  - type: horizontal-stack
    cards:
    - type: button
      name: 'Off'
      icon: mdi:power
      show_state: false
      tap_action:
        action: call-service
        service: select.select_option
        target:
          entity_id: select.chain_smoker_ce9d64_cook_mode
        data:
          option: 'Off'
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; padding: 10px 0 !important; } {% if is_state(''select.chain_smoker_ce9d64_cook_mode'',''Off'') %}ha-card { border-color: #FFD54F !important; background: rgba(255,213,79,0.10) !important; } ha-state-icon, ha-icon { color: #FFD54F !important; } span { color: #FFD54F !important; }{% else %}ha-state-icon, ha-icon { color: rgba(255,255,255,0.55) !important; } span { color: rgba(255,255,255,0.75) !important; }{% endif %} span { font-size: 13px; letter-spacing: .08em; text-transform: uppercase; font-weight: 500; }{% endif %}'
    - type: button
      name: Heat
      icon: mdi:fire
      show_state: false
      tap_action:
        action: call-service
        service: select.select_option
        target:
          entity_id: select.chain_smoker_ce9d64_cook_mode
        data:
          option: Heat
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; padding: 10px 0 !important; } {% if is_state(''select.chain_smoker_ce9d64_cook_mode'',''Heat'') %}ha-card { border-color: #FFD54F !important; background: rgba(255,213,79,0.10) !important; } ha-state-icon, ha-icon { color: #FFD54F !important; } span { color: #FFD54F !important; }{% else %}ha-state-icon, ha-icon { color: rgba(255,255,255,0.55) !important; } span { color: rgba(255,255,255,0.75) !important; }{% endif %} span { font-size: 13px; letter-spacing: .08em; text-transform: uppercase; font-weight: 500; }{% endif %}'
    - type: button
      name: Smoke
      icon: mdi:fire
      show_state: false
      tap_action:
        action: call-service
        service: select.select_option
        target:
          entity_id: select.chain_smoker_ce9d64_cook_mode
        data:
          option: Smoke
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; padding: 10px 0 !important; } {% if is_state(''select.chain_smoker_ce9d64_cook_mode'',''Smoke'') %}ha-card { border-color: #FFD54F !important; background: rgba(255,213,79,0.10) !important; } ha-state-icon, ha-icon { color: #FFD54F !important; } span { color: #FFD54F !important; }{% else %}ha-state-icon, ha-icon { color: rgba(255,255,255,0.55) !important; } span { color: rgba(255,255,255,0.75) !important; }{% endif %} span { font-size: 13px; letter-spacing: .08em; text-transform: uppercase; font-weight: 500; }{% endif %}'
  - type: custom:gauge-card-pro
    entity: sensor.chain_smoker_ce9d64_chamber_temperature
    min: 0
    max: 450
    needle: false
    round: medium
    segments:
    - from: 0
      color: '#26C6DA'
    - from: 140
      color: '#26A69A'
    - from: 250
      color: '#FFA726'
    - from: 350
      color: '#EF5350'
    severity_color_mode: gradient
    setpoint:
      type: entity
      value: number.chain_smoker_ce9d64_smoker_set_temperature
      color: '#FFD54F'
      label: false
    titles:
      primary: Chamber
    value_texts:
      primary: '{{ states(entity) | float(0) | round(1) }}°F'
    entity_id:
    - sensor.chain_smoker_ce9d64_chamber_temperature
    - number.chain_smoker_ce9d64_smoker_set_temperature
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } {% endif %}'
  - type: horizontal-stack
    cards:
    - type: button
      name: Set −
      icon: mdi:minus
      show_state: false
      tap_action:
        action: call-service
        service: chain_smoker.adjust_setpoint
        data:
          entity_id: number.chain_smoker_ce9d64_smoker_set_temperature
          direction: down
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } ha-state-icon, ha-icon { color: #FFD54F !important; } span { font-size: 12px; letter-spacing: .1em; text-transform: uppercase; color: rgba(255,255,255,0.7) !important; }{% endif %}'
    - type: custom:button-card
      entity: number.chain_smoker_ce9d64_smoker_set_temperature
      name: Setpoint
      show_icon: false
      show_state: true
      visibility:
      - condition: state
        entity: select.chain_smoker_ce9d64_dashboard_theme
        state: Modern
      state_display: '[[[ const v=parseFloat(entity.state); return isNaN(v)?''—'':v.toFixed(0)+''°F''; ]]]'
      tap_action:
        action: more-info
      styles:
        card:
        - background: '#121417'
        - border: 1px solid rgba(255,213,79,0.45)
        - border-radius: 16px
        - box-shadow: none
        - height: 100%
        - padding: 8px 4px
        grid:
        - grid-template-areas: '"s" "n"'
        - grid-template-columns: 1fr
        state:
        - font-size: 26px
        - font-weight: '400'
        - color: '#FFD54F'
        name:
        - font-size: 10px
        - letter-spacing: .18em
        - text-transform: uppercase
        - color: rgba(255,255,255,0.55)
        - font-weight: '600'
    - type: tile
      entity: number.chain_smoker_ce9d64_smoker_set_temperature
      name: Setpoint
      icon: mdi:thermometer-lines
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; border-color: rgba(255,213,79,0.35) !important; --tile-color: #FFD54F !important; } .secondary, ha-tile-info { } {% endif %}'
      visibility:
      - condition: state
        entity: select.chain_smoker_ce9d64_dashboard_theme
        state: Classic
    - type: button
      name: Set +
      icon: mdi:plus
      show_state: false
      tap_action:
        action: call-service
        service: chain_smoker.adjust_setpoint
        data:
          entity_id: number.chain_smoker_ce9d64_smoker_set_temperature
          direction: up
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } ha-state-icon, ha-icon { color: #FFD54F !important; } span { font-size: 12px; letter-spacing: .1em; text-transform: uppercase; color: rgba(255,255,255,0.7) !important; }{% endif %}'
  - type: horizontal-stack
    cards:
    - type: tile
      entity: switch.chain_smoker_ce9d64_fan
      name: Fan
      icon: mdi:fan
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } {% if is_state(''switch.chain_smoker_ce9d64_fan'',''on'') %}ha-card { --tile-color: #FFD54F !important; border-color: rgba(255,213,79,0.45) !important; }{% endif %} .primary, .name { letter-spacing: .02em; }{% endif %}'
    - type: tile
      entity: switch.chain_smoker_ce9d64_auger
      name: Auger
      icon: mdi:screw-lag
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } {% if is_state(''switch.chain_smoker_ce9d64_auger'',''on'') %}ha-card { --tile-color: #FFD54F !important; border-color: rgba(255,213,79,0.45) !important; }{% endif %} .primary, .name { letter-spacing: .02em; }{% endif %}'
    - type: tile
      entity: switch.chain_smoker_ce9d64_hotrod
      name: Igniter
      icon: mdi:fire
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } {% if is_state(''switch.chain_smoker_ce9d64_hotrod'',''on'') %}ha-card { --tile-color: #FFD54F !important; border-color: rgba(255,213,79,0.45) !important; }{% endif %} .primary, .name { letter-spacing: .02em; }{% endif %}'
  - type: tile
    entity: select.chain_smoker_ce9d64_p_select
    name: P level
    features:
    - type: select-options
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } {% endif %}'
  - type: history-graph
    title: Chamber vs set
    hours_to_show: 1
    entities:
    - entity: sensor.chain_smoker_ce9d64_chamber_temperature
      name: Chamber
    - entity: number.chain_smoker_ce9d64_smoker_set_temperature
      name: Set
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } .card-header, h1 { font-size: 13px !important; letter-spacing: .14em; text-transform: uppercase; color: rgba(255,255,255,0.7) !important; font-weight: 600 !important; }{% endif %}'
- title: Jeff’s Traeger — Temps
  path: temps
  icon: mdi:chart-line
  cards:
  - type: glance
    title: Jeff’s Traeger
    show_name: true
    show_state: true
    entities:
    - entity: sensor.chain_smoker_ce9d64_chamber_temperature
      name: Chamber
    - entity: number.chain_smoker_ce9d64_smoker_set_temperature
      name: Set
    - entity: sensor.chain_smoker_ce9d64_firepot_temperature
      name: Fire
    visibility:
    - condition: state
      entity: select.chain_smoker_ce9d64_dashboard_theme
      state: Classic
  - type: horizontal-stack
    visibility:
    - condition: state
      entity: select.chain_smoker_ce9d64_dashboard_theme
      state: Modern
    cards:
    - type: custom:button-card
      entity: sensor.chain_smoker_ce9d64_chamber_temperature
      name: Chamber
      show_icon: false
      show_state: true
      state_display: '[[[ const v=parseFloat(entity.state); return isNaN(v)?''—'':v.toFixed(1)+''°F''; ]]]'
      tap_action:
        action: more-info
      styles:
        card:
        - background: '#121417'
        - border: 1px solid rgba(255,255,255,0.07)
        - border-radius: 16px
        - box-shadow: none
        - padding: 14px 16px
        grid:
        - grid-template-areas: '"n" "s"'
        - grid-template-columns: 1fr
        - grid-template-rows: min-content min-content
        name:
        - justify-self: start
        - font-size: 11px
        - letter-spacing: .18em
        - text-transform: uppercase
        - color: rgba(255,255,255,0.55)
        - font-weight: '600'
        state:
        - justify-self: start
        - font-size: 24px
        - font-weight: '300'
        - color: '#F4F4F4'
        - padding-top: 4px
    - type: custom:button-card
      entity: number.chain_smoker_ce9d64_smoker_set_temperature
      name: Set
      show_icon: false
      show_state: true
      state_display: '[[[ const v=parseFloat(entity.state); return isNaN(v)?''—'':v.toFixed(0)+''°F''; ]]]'
      tap_action:
        action: more-info
      styles:
        card:
        - background: '#121417'
        - border: 1px solid rgba(255,255,255,0.07)
        - border-radius: 16px
        - box-shadow: none
        - padding: 14px 16px
        grid:
        - grid-template-areas: '"n" "s"'
        - grid-template-columns: 1fr
        - grid-template-rows: min-content min-content
        name:
        - justify-self: start
        - font-size: 11px
        - letter-spacing: .18em
        - text-transform: uppercase
        - color: rgba(255,255,255,0.55)
        - font-weight: '600'
        state:
        - justify-self: start
        - font-size: 24px
        - font-weight: '300'
        - color: '#FFD54F'
        - padding-top: 4px
    - type: custom:button-card
      entity: sensor.chain_smoker_ce9d64_firepot_temperature
      name: Firepot
      show_icon: false
      show_state: true
      state_display: '[[[ const v=parseFloat(entity.state); return isNaN(v)?''—'':v.toFixed(1)+''°F''; ]]]'
      tap_action:
        action: more-info
      styles:
        card:
        - background: '#121417'
        - border: 1px solid rgba(255,255,255,0.07)
        - border-radius: 16px
        - box-shadow: none
        - padding: 14px 16px
        grid:
        - grid-template-areas: '"n" "s"'
        - grid-template-columns: 1fr
        - grid-template-rows: min-content min-content
        name:
        - justify-self: start
        - font-size: 11px
        - letter-spacing: .18em
        - text-transform: uppercase
        - color: rgba(255,255,255,0.55)
        - font-weight: '600'
        state:
        - justify-self: start
        - font-size: 24px
        - font-weight: '300'
        - color: '#FF8A65'
        - padding-top: 4px
  - type: history-graph
    title: Cook temps (2 h)
    hours_to_show: 2
    entities:
    - entity: sensor.chain_smoker_ce9d64_chamber_temperature
      name: Chamber
    - entity: number.chain_smoker_ce9d64_smoker_set_temperature
      name: Set
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } .card-header, h1 { font-size: 13px !important; letter-spacing: .14em; text-transform: uppercase; color: rgba(255,255,255,0.7) !important; font-weight: 600 !important; }{% endif %}'
  - type: history-graph
    title: Fire pot (2 h)
    hours_to_show: 2
    entities:
    - entity: sensor.chain_smoker_ce9d64_firepot_temperature
      name: Fire
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } .card-header, h1 { font-size: 13px !important; letter-spacing: .14em; text-transform: uppercase; color: rgba(255,255,255,0.7) !important; font-weight: 600 !important; }{% endif %}'
  - type: markdown
    content: '**Meat probes** — not on the LAN MQTT live snapshot yet. When probe entities exist for this grill, they appear here.'
    card_mod:
      style:
        .: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; }{% endif %}'
        ha-markdown$: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}p { color: rgba(255,255,255,0.6); font-size: 13px; } strong { color: #FFD54F; font-weight: 600; }{% endif %}'
- title: Jeff’s Traeger — Recipes
  path: recipes
  icon: mdi:book-open-variant
  cards:
  - type: markdown
    content: |-
      {% if is_state('select.chain_smoker_ce9d64_dashboard_theme','Modern') %}#### <font color='#FFD54F'>BRISKET</font>

      3 steps. Smoke at 225 F (P4) for 2.0 hours.

      #### <font color='#FFD54F'>CHICKEN THIGHS</font>

      2 steps. Smoke at 225 F (P2) for 2.0 hours.

      Start a recipe from the phone. This page is the same list. It does not send cook commands.{% else %}## Brisket

      3 steps. Smoke at 225 F (P4) for 2.0 hours.

      ## Chicken thighs

      2 steps. Smoke at 225 F (P2) for 2.0 hours.

      Start a recipe from the phone. This page is the same list. It does not send cook commands.{% endif %}
    card_mod:
      style:
        .: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; padding: 6px 8px; }{% endif %}'
        ha-markdown$: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}h2 { font-size: 13px; letter-spacing: .16em; text-transform: uppercase; color: #FFD54F; font-weight: 600; margin: 18px 0 6px; padding-top: 14px; border-top: 1px solid rgba(255,255,255,0.07); } h2:first-child { border-top: none; padding-top: 0; margin-top: 4px; } p { color: rgba(255,255,255,0.78); font-size: 15px; line-height: 1.5; } p:last-child { color: rgba(255,255,255,0.45); font-size: 12px; }{% endif %}'
- title: Jeff’s Traeger — Config
  path: config
  icon: mdi:cog-outline
  cards:
  - type: tile
    entity: select.chain_smoker_ce9d64_dashboard_theme
    name: Dashboard theme
    icon: mdi:palette-outline
    features:
    - type: select-options
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; border-color: rgba(255,213,79,0.35) !important; --tile-color: #FFD54F !important; }{% endif %}'
  - type: horizontal-stack
    cards:
    - type: tile
      entity: sensor.chain_smoker_ce9d64_pellet_level
      name: Pellet sensor
      icon: mdi:grain
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } {% endif %}'
    - type: tile
      entity: sensor.chain_smoker_ce9d64_firepot_temperature
      name: Firepot sensor
      icon: mdi:fire-circle
      card_mod:
        style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } {% endif %}'
  - type: entities
    title: Sensors
    show_header_toggle: false
    state_color: true
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } .card-header { font-size: 12px !important; letter-spacing: .16em; text-transform: uppercase; color: rgba(255,213,79,0.9) !important; font-weight: 600 !important; padding-bottom: 4px !important; } .card-content { padding-top: 0 !important; }{% endif %}'
    entities:
    - entity: sensor.chain_smoker_ce9d64_pellet_level
      name: Pellet level
      icon: mdi:grain
    - entity: sensor.chain_smoker_ce9d64_pellet_distance
      name: Pellet distance (hopper sensor)
      icon: mdi:arrow-expand-vertical
    - entity: sensor.chain_smoker_ce9d64_firepot_temperature
      name: Firepot temperature
      icon: mdi:fire-circle
    - entity: sensor.chain_smoker_ce9d64_chamber_temperature
      name: Chamber temperature
      icon: mdi:thermometer
  - type: entities
    title: Cook settings
    show_header_toggle: false
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } .card-header { font-size: 12px !important; letter-spacing: .16em; text-transform: uppercase; color: rgba(255,213,79,0.9) !important; font-weight: 600 !important; padding-bottom: 4px !important; } .card-content { padding-top: 0 !important; }{% endif %}'
    entities:
    - entity: select.chain_smoker_ce9d64_p_select
      name: P setting (smoke level)
      icon: mdi:tune-variant
    - entity: sensor.chain_smoker_ce9d64_auger_on_seconds
      name: Auger on interval
      icon: mdi:timer-play-outline
    - entity: sensor.chain_smoker_ce9d64_auger_off_seconds
      name: Auger off interval
      icon: mdi:timer-pause-outline
    - entity: sensor.chain_smoker_ce9d64_phase
      name: Cook phase
      icon: mdi:progress-clock
  - type: entities
    title: Ignition & safety
    show_header_toggle: false
    state_color: true
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } .card-header { font-size: 12px !important; letter-spacing: .16em; text-transform: uppercase; color: rgba(255,213,79,0.9) !important; font-weight: 600 !important; padding-bottom: 4px !important; } .card-content { padding-top: 0 !important; }{% endif %}'
    entities:
    - entity: binary_sensor.chain_smoker_ce9d64_lighting
      name: Lighting
    - entity: binary_sensor.chain_smoker_ce9d64_relighting
      name: Relighting
    - entity: binary_sensor.chain_smoker_ce9d64_light_failed
      name: Lighting failed
    - entity: binary_sensor.chain_smoker_ce9d64_prime_active
      name: Prime active
  - type: entities
    title: Connection
    show_header_toggle: false
    state_color: true
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } .card-header { font-size: 12px !important; letter-spacing: .16em; text-transform: uppercase; color: rgba(255,213,79,0.9) !important; font-weight: 600 !important; padding-bottom: 4px !important; } .card-content { padding-top: 0 !important; }{% endif %}'
    entities:
    - entity: binary_sensor.chain_smoker_ce9d64_wifi_connected
      name: Wi-Fi
    - entity: binary_sensor.chain_smoker_ce9d64_ble_paired
      name: Phone paired (Bluetooth)
    - entity: sensor.chain_smoker_ce9d64_status_message
      name: Controller status
  - type: logbook
    title: Grill events · 24 h · no auger on/off
    hours_to_show: 24
    target:
      entity_id:
      - select.chain_smoker_ce9d64_cook_mode
      - switch.chain_smoker_ce9d64_system_on_off
      - switch.chain_smoker_ce9d64_fan
      - switch.chain_smoker_ce9d64_hotrod
      - number.chain_smoker_ce9d64_smoker_set_temperature
      - select.chain_smoker_ce9d64_p_select
      - sensor.chain_smoker_ce9d64_status_message
      - sensor.chain_smoker_ce9d64_phase
      - binary_sensor.chain_smoker_ce9d64_lighting
      - binary_sensor.chain_smoker_ce9d64_relighting
      - binary_sensor.chain_smoker_ce9d64_light_failed
      - binary_sensor.chain_smoker_ce9d64_prime_active
      - binary_sensor.chain_smoker_ce9d64_wifi_connected
      - binary_sensor.chain_smoker_ce9d64_ble_paired
    card_mod:
      style: '{% if is_state(''select.chain_smoker_ce9d64_dashboard_theme'',''Modern'') %}ha-card { background: #121417 !important; border: 1px solid rgba(255,255,255,0.07) !important; border-radius: 16px !important; box-shadow: none !important; } .card-header { font-size: 12px !important; letter-spacing: .16em; text-transform: uppercase; color: rgba(255,213,79,0.9) !important; font-weight: 600 !important; padding-bottom: 4px !important; }{% endif %}'
```

</details>

## Topics

- `cst/live` — controller to Home Assistant, retained snapshot.
- `cst/cmd` — Home Assistant to the controller. JSON, at most 1280 bytes.

Typical command keys: `go`, `cook_mode` (`Heat` / `Smoke`), `setpoint_f`, `p_level` (`P0`–`P4`, `Adaptive`), `manual_auger`, `manual_hotrod`, `fan_on`, `prime_s`, `prime_active`.

## Support

Issues: https://github.com/jazzmonger/Chain_Smoker_Home_Assistant_Integration/issues
