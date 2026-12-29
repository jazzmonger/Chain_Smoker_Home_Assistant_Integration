"""Zeroconf discovery and unique_id helpers. Home Assistant is stubbed."""

from __future__ import annotations

import asyncio
import importlib.util
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock

ROOT = Path(__file__).resolve().parents[1]
COMPONENT = ROOT / "custom_components" / "chain_smoker"

HOST = "192.168.1.150"
HOSTNAME = "cst1pot-ce9d64.local."
UNIQUE_ID = "cst1pot-ce9d64"
CARD_NAME = "Chain Smoker (cst1pot-ce9d64)"


class AbortFlow(Exception):
    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


class _ConfigEntry:
    def __init__(
        self,
        *,
        unique_id: str,
        data: dict,
        source: str = "user",
        entry_id: str = "entry-1",
    ) -> None:
        self.unique_id = unique_id
        self.data = dict(data)
        self.source = source
        self.entry_id = entry_id
        self.domain = "chain_smoker"


class _ConfigEntries:
    def __init__(self) -> None:
        self.entries: list[_ConfigEntry] = []
        self.updates: list[tuple[_ConfigEntry, dict]] = []

    def async_entry_for_domain_unique_id(self, domain: str, unique_id: str):
        for entry in self.entries:
            if entry.domain == domain and entry.unique_id == unique_id:
                return entry
        return None

    def async_entries(self, domain: str):
        return [entry for entry in self.entries if entry.domain == domain]


class _ConfigFlow:
    def __init_subclass__(cls, domain: str | None = None, **kwargs) -> None:
        super().__init_subclass__(**kwargs)
        cls._domain = domain

    def __init__(self) -> None:
        self.hass = None
        self.context: dict = {}
        self.unique_id: str | None = None
        self.handler = "chain_smoker"

    async def async_set_unique_id(self, unique_id: str, *, raise_on_progress: bool = True):
        self.unique_id = unique_id
        return self.hass.config_entries.async_entry_for_domain_unique_id(
            "chain_smoker", unique_id
        )

    def _abort_if_unique_id_configured(self, updates=None, reload_on_update=True):
        entry = self.hass.config_entries.async_entry_for_domain_unique_id(
            "chain_smoker", self.unique_id
        )
        if entry is None:
            return
        if updates:
            data = dict(entry.data)
            data.update(updates)
            entry.data = data
            self.hass.config_entries.updates.append((entry, dict(updates)))
        raise AbortFlow("already_configured")

    def _async_current_entries(self):
        return list(self.hass.config_entries.entries)

    def async_abort(self, *, reason: str):
        raise AbortFlow(reason)

    def async_show_form(
        self,
        *,
        step_id: str,
        data_schema=None,
        errors=None,
        description_placeholders=None,
        **kwargs,
    ):
        return {
            "type": "form",
            "step_id": step_id,
            "data_schema": data_schema,
            "errors": errors or {},
            "description_placeholders": description_placeholders or {},
        }

    def async_create_entry(self, *, title: str, data: dict):
        return {
            "type": "create_entry",
            "title": title,
            "data": data,
            "unique_id": self.unique_id,
        }

    def _set_confirm_only(self) -> None:
        self.context["confirm_only"] = True


class _OptionsFlow:
    pass


class _OptionsFlowWithConfigEntry(_OptionsFlow):
    def __init__(self, config_entry) -> None:
        self.config_entry = config_entry


def _install_ha_stubs() -> None:
    if getattr(sys.modules.get("homeassistant"), "_chain_smoker_stub", False):
        return

    ha = types.ModuleType("homeassistant")
    ha._chain_smoker_stub = True
    config_entries = types.ModuleType("homeassistant.config_entries")
    config_entries.ConfigFlow = _ConfigFlow
    config_entries.ConfigEntry = _ConfigEntry
    config_entries.OptionsFlow = _OptionsFlow
    config_entries.OptionsFlowWithConfigEntry = _OptionsFlowWithConfigEntry
    config_entries.SOURCE_IGNORE = "ignore"

    const = types.ModuleType("homeassistant.const")
    const.CONF_HOST = "host"

    core = types.ModuleType("homeassistant.core")

    def callback(func):
        return func

    core.callback = callback
    core.HomeAssistant = object

    data_entry_flow = types.ModuleType("homeassistant.data_entry_flow")
    data_entry_flow.FlowResult = dict
    data_entry_flow.AbortFlow = AbortFlow

    helpers = types.ModuleType("homeassistant.helpers")
    selector = types.ModuleType("homeassistant.helpers.selector")

    class TextSelectorType:
        PASSWORD = "password"

    class TextSelectorConfig:
        def __init__(self, type=None):
            self.type = type

    class TextSelector:
        def __init__(self, config=None):
            self.config = config

        def __call__(self, value):
            return value

    class SelectSelectorMode:
        DROPDOWN = "dropdown"
        LIST = "list"

    class SelectSelectorConfig:
        def __init__(self, options=None, mode=None, **kwargs):
            self.options = options
            self.mode = mode

    class SelectSelector:
        def __init__(self, config=None):
            self.config = config

        def __call__(self, value):
            return value

    selector.TextSelector = TextSelector
    selector.TextSelectorConfig = TextSelectorConfig
    selector.TextSelectorType = TextSelectorType
    selector.SelectSelector = SelectSelector
    selector.SelectSelectorConfig = SelectSelectorConfig
    selector.SelectSelectorMode = SelectSelectorMode

    service_info = types.ModuleType("homeassistant.helpers.service_info")
    zeroconf_info = types.ModuleType("homeassistant.helpers.service_info.zeroconf")

    class ZeroconfServiceInfo:
        def __init__(self, **kwargs):
            self.__dict__.update(kwargs)

    zeroconf_info.ZeroconfServiceInfo = ZeroconfServiceInfo

    components = types.ModuleType("homeassistant.components")
    zeroconf_comp = types.ModuleType("homeassistant.components.zeroconf")
    zeroconf_comp.ZeroconfServiceInfo = ZeroconfServiceInfo

    sys.modules["homeassistant"] = ha
    sys.modules["homeassistant.config_entries"] = config_entries
    sys.modules["homeassistant.const"] = const
    sys.modules["homeassistant.core"] = core
    sys.modules["homeassistant.data_entry_flow"] = data_entry_flow
    sys.modules["homeassistant.helpers"] = helpers
    sys.modules["homeassistant.helpers.selector"] = selector
    sys.modules["homeassistant.helpers.service_info"] = service_info
    sys.modules["homeassistant.helpers.service_info.zeroconf"] = zeroconf_info
    sys.modules["homeassistant.components"] = components
    sys.modules["homeassistant.components.zeroconf"] = zeroconf_comp
    ha.config_entries = config_entries
    ha.helpers = helpers
    helpers.selector = selector
    helpers.service_info = service_info


def _load_config_flow():
    _install_ha_stubs()
    package = types.ModuleType("chain_smoker")
    package.__path__ = [str(COMPONENT)]
    sys.modules["chain_smoker"] = package

    def _load(name: str, path: Path):
        spec = importlib.util.spec_from_file_location(name, path)
        assert spec is not None and spec.loader is not None
        module = importlib.util.module_from_spec(spec)
        sys.modules[name] = module
        spec.loader.exec_module(module)
        return module

    _load("chain_smoker.const", COMPONENT / "const.py")

    mqtt = types.ModuleType("chain_smoker.mqtt_client")
    mqtt.probe_device_id = AsyncMock(return_value=None)
    sys.modules["chain_smoker.mqtt_client"] = mqtt

    for stub_name in (
        "chain_smoker.portal_account_store",
        "chain_smoker.portal_client",
        "chain_smoker.portal_recipes",
    ):
        stub = types.ModuleType(stub_name)
        stub.async_get_portal_account_store = AsyncMock()
        stub.async_portal_login = AsyncMock()
        stub.async_get_portal_recipes_manager = AsyncMock()
        sys.modules[stub_name] = stub

    return _load("chain_smoker.config_flow", COMPONENT / "config_flow.py"), mqtt


FLOW_MOD, MQTT_MOD = _load_config_flow()


def _discovery(**overrides):
    info = {
        "type": "_cst1pot._tcp.local.",
        "host": HOST,
        "hostname": HOSTNAME,
        "name": "Chain Smoker",
        "port": 1883,
        "properties": {
            "name": "Chain Smoker",
            "mqtt_port": "1883",
            "split_mcu": "1",
        },
    }
    info.update(overrides)
    return sys.modules["homeassistant.helpers.service_info.zeroconf"].ZeroconfServiceInfo(
        **info
    )


def _make_flow(entries: list[_ConfigEntry] | None = None):
    flow = FLOW_MOD.ChainSmokerConfigFlow()
    hass = MagicMock()
    hass.config_entries = _ConfigEntries()
    if entries:
        hass.config_entries.entries.extend(entries)
    flow.hass = hass
    flow.context = {}
    return flow


def _run(coro):
    return asyncio.run(coro)


class UniqueIdHelperTests(unittest.TestCase):
    def test_mac_hostname_strips_local_and_lowercases(self) -> None:
        self.assertEqual(
            FLOW_MOD.mac_hostname_unique_id("CST1POT-CE9D64.local."),
            UNIQUE_ID,
        )
        self.assertEqual(FLOW_MOD.canonical_unique_id("CE9D64"), UNIQUE_ID)
        self.assertTrue(FLOW_MOD.unique_ids_match(UNIQUE_ID, "ce9d64"))
        self.assertTrue(
            FLOW_MOD.unique_ids_match(UNIQUE_ID, "chainsmoker1pot-e9d64")
        )

    def test_card_name_uses_mac_hostname(self) -> None:
        self.assertEqual(
            FLOW_MOD.zeroconf_card_name(hostname=HOSTNAME, device_id=UNIQUE_ID),
            CARD_NAME,
        )


class ZeroconfDiscoveryTests(unittest.TestCase):
    def setUp(self) -> None:
        MQTT_MOD.probe_device_id.reset_mock()
        MQTT_MOD.probe_device_id.return_value = None
        MQTT_MOD.probe_device_id.side_effect = None

    def test_txt_id_shows_confirm_without_probe(self) -> None:
        flow = _make_flow()
        info = _discovery(
            properties={
                b"id": b"cst1pot-ce9d64",
                b"name": b"Chain Smoker",
                b"mqtt_port": b"1883",
            }
        )
        result = _run(flow.async_step_zeroconf(info))
        self.assertEqual(result["type"], "form")
        self.assertEqual(result["step_id"], "zeroconf_confirm")
        self.assertEqual(result["description_placeholders"]["name"], CARD_NAME)
        self.assertEqual(flow.unique_id, UNIQUE_ID)
        MQTT_MOD.probe_device_id.assert_not_called()

    def test_missing_txt_id_uses_mac_hostname(self) -> None:
        flow = _make_flow()
        result = _run(flow.async_step_zeroconf(_discovery()))
        self.assertEqual(result["type"], "form")
        self.assertEqual(result["step_id"], "zeroconf_confirm")
        self.assertEqual(flow.unique_id, UNIQUE_ID)
        self.assertEqual(flow.context["title_placeholders"]["name"], CARD_NAME)
        MQTT_MOD.probe_device_id.assert_not_called()

    def test_conflict_instance_name_does_not_hide_hostname(self) -> None:
        flow = _make_flow()
        result = _run(
            flow.async_step_zeroconf(_discovery(name="Chain Smoker-2"))
        )
        self.assertEqual(result["type"], "form")
        self.assertEqual(flow.unique_id, UNIQUE_ID)
        self.assertEqual(result["description_placeholders"]["name"], CARD_NAME)
        MQTT_MOD.probe_device_id.assert_not_called()

    def test_probe_failure_without_mac_hostname_uses_hostname_label(self) -> None:
        flow = _make_flow()
        MQTT_MOD.probe_device_id.return_value = None
        info = _discovery(hostname="kitchen-smoker.local.")
        with self.assertLogs(FLOW_MOD._LOGGER, level="WARNING") as captured:
            result = _run(flow.async_step_zeroconf(info))
        self.assertEqual(result["type"], "form")
        self.assertEqual(flow.unique_id, "kitchen-smoker")
        self.assertTrue(
            any("MQTT probe failed" in line for line in captured.output)
        )

    def test_probe_failure_without_usable_id_logs_and_aborts(self) -> None:
        flow = _make_flow()
        MQTT_MOD.probe_device_id.return_value = None
        info = _discovery(hostname="")
        with self.assertLogs(FLOW_MOD._LOGGER, level="WARNING") as captured:
            with self.assertRaises(AbortFlow) as raised:
                _run(flow.async_step_zeroconf(info))
        self.assertEqual(raised.exception.reason, "cannot_connect")
        self.assertTrue(
            any("MQTT probe failed" in line for line in captured.output)
        )

    def test_existing_entry_updates_host_and_aborts(self) -> None:
        entry = _ConfigEntry(
            unique_id=UNIQUE_ID,
            data={"host": "192.168.1.10", "mqtt_port": 1883},
        )
        flow = _make_flow([entry])
        with self.assertRaises(AbortFlow) as raised:
            _run(flow.async_step_zeroconf(_discovery(host="192.168.1.151")))
        self.assertEqual(raised.exception.reason, "already_configured")
        self.assertEqual(entry.data["host"], "192.168.1.151")
        self.assertEqual(entry.data["mqtt_port"], 1883)

    def test_existing_legacy_unique_id_matches_mac_hostname(self) -> None:
        entry = _ConfigEntry(
            unique_id="ce9d64",
            data={"host": "192.168.1.10", "mqtt_port": 1883},
        )
        flow = _make_flow([entry])
        with self.assertRaises(AbortFlow) as raised:
            _run(flow.async_step_zeroconf(_discovery()))
        self.assertEqual(raised.exception.reason, "already_configured")
        self.assertEqual(flow.unique_id, "ce9d64")
        self.assertEqual(entry.data["host"], HOST)

    def test_removed_entry_allows_rediscovery(self) -> None:
        flow = _make_flow()
        result = _run(flow.async_step_zeroconf(_discovery()))
        self.assertEqual(result["step_id"], "zeroconf_confirm")

    def test_ignored_entry_does_not_create_duplicate_but_removed_ignore_rediscovers(
        self,
    ) -> None:
        ignored = _ConfigEntry(
            unique_id=UNIQUE_ID,
            data={},
            source="ignore",
        )
        flow = _make_flow([ignored])
        with self.assertRaises(AbortFlow) as raised:
            _run(flow.async_step_zeroconf(_discovery()))
        self.assertEqual(raised.exception.reason, "already_configured")

        flow = _make_flow()
        result = _run(flow.async_step_zeroconf(_discovery()))
        self.assertEqual(result["type"], "form")

    def test_confirm_creates_entry_with_default_lan_credentials(self) -> None:
        flow = _make_flow()
        _run(flow.async_step_zeroconf(_discovery(name="Chain Smoker-2")))
        result = _run(flow.async_step_zeroconf_confirm({}))
        self.assertEqual(result["type"], "create_entry")
        self.assertEqual(result["title"], CARD_NAME)
        self.assertEqual(result["data"]["host"], HOST)
        self.assertEqual(result["data"]["mqtt_port"], 1883)
        self.assertEqual(result["data"]["mqtt_username"], "chainsmoker")
        self.assertEqual(result["data"]["mqtt_password"], "smokestuff")
        self.assertFalse(result["data"]["use_tls"])
        self.assertEqual(result["unique_id"], UNIQUE_ID)

    def test_manual_setup_normalizes_probe_id(self) -> None:
        flow = _make_flow()
        MQTT_MOD.probe_device_id.return_value = "CST1POT-CE9D64"
        result = _run(
            flow.async_step_user(
                {
                    "host": HOST,
                    "mqtt_port": 1883,
                    "mqtt_username": "chainsmoker",
                    "mqtt_password": "smokestuff",
                }
            )
        )
        self.assertEqual(result["type"], "create_entry")
        self.assertEqual(result["unique_id"], UNIQUE_ID)
        self.assertEqual(result["title"], f"{UNIQUE_ID} ({HOST})")


if __name__ == "__main__":
    unittest.main()
