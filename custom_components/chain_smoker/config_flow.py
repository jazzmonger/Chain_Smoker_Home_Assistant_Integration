"""Config flow for Chain Smoker (on-controller MQTT)."""

from __future__ import annotations

import asyncio
from dataclasses import dataclass
import logging
import re
from typing import Any

import voluptuous as vol

try:
    from homeassistant.helpers.service_info.zeroconf import ZeroconfServiceInfo
except ImportError:  # Home Assistant < 2026.x
    from homeassistant.components.zeroconf import ZeroconfServiceInfo

from homeassistant import config_entries
from homeassistant.const import CONF_HOST
from homeassistant.core import callback
from homeassistant.data_entry_flow import FlowResult
from homeassistant.helpers import selector

from .const import (
    CONF_MQTT_PASSWORD,
    CONF_MQTT_PORT,
    CONF_MQTT_USERNAME,
    CONF_PORTAL_EMAIL,
    CONF_PORTAL_PASSWORD,
    CONF_PORTAL_SIGN_OUT,
    CONF_PORTAL_URL,
    CONF_USE_TLS,
    CONF_VERIFY_TLS,
    DEFAULT_LAN_MQTT_PASSWORD,
    DEFAULT_LAN_MQTT_PORT,
    DEFAULT_LAN_MQTT_USERNAME,
    DEFAULT_PORTAL_URL,
    DOMAIN,
    ZEROCONF_SERVICE_TYPE,
)
from .portal_account_store import async_get_portal_account_store
from .portal_client import async_portal_login
from .portal_recipes import async_get_portal_recipes_manager
from .mqtt_client import probe_device_id

_LOGGER = logging.getLogger(__name__)

# LAN browse during Set up. HA only registers manifest zeroconf matchers at
# startup, so a fresh install can scan here without a restart.
LAN_SCAN_TIMEOUT_S = 4.0
LAN_RESOLVE_TIMEOUT_MS = 3000
CONF_DEVICE = "device"
MANUAL_PICK_VALUE = "manual"
MANUAL_PICK_LABEL = "Enter IP address manually"

# Split-MCU controllers: cst1pot- plus the last six hex digits of the radio MAC.
_MAC_HOSTNAME_RE = re.compile(r"^cst1pot-[0-9a-f]{6}$")
_HEX6_RE = re.compile(r"^[0-9a-f]{6}$")
_LEGACY_HOSTNAME_RE = re.compile(r"^chainsmoker1pot-[0-9a-f]{4,5}$")

_GENERIC_SMOKER_NAMES = frozenset(
    {
        "chain smoker",
        "chain smoker 1-pot",
    }
)


def _zeroconf_hostname_label(hostname: str | None) -> str:
    """First label of mDNS hostname (e.g. cst1pot-ce9d64.local.)."""
    if not hostname:
        return ""
    return hostname.strip().rstrip(".").split(".", 1)[0].lower()


def mac_hostname_unique_id(hostname: str | None) -> str:
    """Return cst1pot-xxxxxx when hostname is the MAC-based controller id."""
    label = _zeroconf_hostname_label(hostname)
    if _MAC_HOSTNAME_RE.fullmatch(label):
        return label
    return ""


def canonical_unique_id(raw: str | None) -> str:
    """Normalize a device id or hostname to the config-entry unique_id scheme.

    Manual setup stores the MQTT ``device_id`` (``cst1pot-ce9d64``). Zeroconf
    uses the same form from TXT ``id`` or the MAC hostname label.
    """
    if raw is None:
        return ""
    value = str(raw).strip().rstrip(".").lower()
    if not value:
        return ""
    if value.endswith(".local"):
        value = value[: -len(".local")]
    if "." in value and not re.fullmatch(r"(?:\d{1,3}\.){3}\d{1,3}", value):
        value = value.split(".", 1)[0]
    if _MAC_HOSTNAME_RE.fullmatch(value) or _LEGACY_HOSTNAME_RE.fullmatch(value):
        return value
    if _HEX6_RE.fullmatch(value):
        return f"cst1pot-{value}"
    if value.startswith("cst1pot-"):
        tail = value.rsplit("-", 1)[-1]
        if _HEX6_RE.fullmatch(tail):
            return f"cst1pot-{tail}"
    return value


def unique_id_aliases(unique_id: str | None) -> set[str]:
    """All unique_id strings that identify the same controller."""
    aliases: set[str] = set()
    raw = (unique_id or "").strip()
    if raw:
        aliases.add(raw)
        aliases.add(raw.lower())
    canonical = canonical_unique_id(unique_id)
    if canonical:
        aliases.add(canonical)
        if _MAC_HOSTNAME_RE.fullmatch(canonical):
            hex6 = canonical.split("-", 1)[1]
            aliases.add(hex6)
            aliases.add(hex6.upper())
            aliases.add(f"cst1pot-{hex6.upper()}")
            # Older firmware used chainsmoker1pot- plus five MAC hex digits.
            aliases.add(f"chainsmoker1pot-{hex6[-5:]}")
        elif _LEGACY_HOSTNAME_RE.fullmatch(canonical):
            hex_part = canonical.rsplit("-", 1)[-1]
            aliases.add(hex_part)
            if len(hex_part) == 5:
                # Cannot invent the missing sixth nibble; keep the legacy id.
                pass
    return {alias for alias in aliases if alias}


def unique_ids_match(left: str | None, right: str | None) -> bool:
    """True when two ids refer to the same controller."""
    if not left or not right:
        return False
    if canonical_unique_id(left) and canonical_unique_id(left) == canonical_unique_id(
        right
    ):
        return True
    return bool(unique_id_aliases(left) & unique_id_aliases(right))


def _txt_property(props: dict[Any, Any] | None, key: str) -> str | None:
    """Read a zeroconf TXT value stored as str or bytes."""
    if not props:
        return None
    raw = props.get(key)
    if raw is None:
        raw = props.get(key.encode())
    if isinstance(raw, bytes):
        raw = raw.decode(errors="replace")
    if raw is None:
        return None
    text = str(raw).strip()
    return text or None


def _discovery_display_name(
    device_id: str,
    *,
    hostname: str | None,
    ip: str | None,
    txt_name: str | None = None,
) -> str:
    """User-visible discovery name: LAN hostname plus IP when known."""
    host_label = _zeroconf_hostname_label(hostname)
    did = (device_id or "").strip().lower()
    label = host_label or did
    if txt_name and txt_name.strip().lower() not in _GENERIC_SMOKER_NAMES:
        candidate = txt_name.strip()
        if candidate.lower().startswith(("cst1pot-", "chainsmoker1pot-")):
            label = candidate.lower()
    ip_str = (ip or "").strip()
    if ip_str and label and ip_str != label:
        return f"{label} ({ip_str})"
    return label or ip_str or did


def zeroconf_card_name(
    *,
    hostname: str | None,
    device_id: str | None = None,
) -> str:
    """Discovery card title that distinguishes controllers on the LAN."""
    label = (
        mac_hostname_unique_id(hostname)
        or _zeroconf_hostname_label(hostname)
        or canonical_unique_id(device_id)
        or (device_id or "").strip()
    )
    if label:
        return f"Chain Smoker ({label})"
    return "Chain Smoker"


def lan_picker_label(
    *,
    hostname: str | None,
    unique_id: str | None,
    host: str | None,
) -> str:
    """Picker row: Chain Smoker (cst1pot-xxxxxx) — 192.168.x.x."""
    name = zeroconf_card_name(hostname=hostname, device_id=unique_id)
    ip_str = (host or "").strip()
    if ip_str:
        return f"{name} — {ip_str}"
    return name


def _mqtt_port_from_discovery(
    *,
    txt_port: str | None,
    srv_port: int | None,
) -> int:
    """MQTT port from TXT mqtt_port, then SRV, then 1883."""
    if txt_port is not None:
        try:
            return int(txt_port)
        except (TypeError, ValueError):
            pass
    if srv_port:
        try:
            port = int(srv_port)
        except (TypeError, ValueError):
            port = 0
        if port > 0:
            return port
    return DEFAULT_LAN_MQTT_PORT


def _preferred_host(addresses: list[str]) -> str:
    """Prefer an IPv4 address from a zeroconf resolve."""
    cleaned = [addr.strip() for addr in addresses if addr and str(addr).strip()]
    ipv4 = [addr for addr in cleaned if ":" not in addr]
    if ipv4:
        return ipv4[0]
    return cleaned[0] if cleaned else ""


def _service_addresses(info: Any) -> list[str]:
    """Read resolved addresses without blocking the event loop."""
    parsed = getattr(info, "parsed_addresses", None)
    if callable(parsed):
        try:
            return [str(addr) for addr in parsed()]
        except TypeError:
            pass
    raw = getattr(info, "addresses", None) or []
    out: list[str] = []
    for item in raw:
        if isinstance(item, bytes):
            if len(item) == 4:
                out.append(".".join(str(part) for part in item))
            continue
        text = str(item).strip()
        if text:
            out.append(text)
    return out


@dataclass(frozen=True)
class LanController:
    """One `_cst1pot._tcp.local.` service resolved on the LAN."""

    host: str
    hostname: str
    port: int
    txt_id: str | None = None
    txt_name: str | None = None


@dataclass(frozen=True)
class ResolvedLanController:
    """A scanned controller with the config-entry unique_id scheme applied."""

    unique_id: str
    host: str
    hostname: str
    port: int
    txt_name: str | None = None

    @property
    def picker_label(self) -> str:
        return lan_picker_label(
            hostname=self.hostname, unique_id=self.unique_id, host=self.host
        )

    @property
    def entry_title(self) -> str:
        return zeroconf_card_name(hostname=self.hostname, device_id=self.unique_id)


def _controller_from_service_info(info: Any) -> LanController | None:
    """Turn a resolved AsyncServiceInfo into host, port, hostname, and TXT."""
    host = _preferred_host(_service_addresses(info))
    if not host:
        return None
    hostname = str(getattr(info, "server", None) or "").strip().rstrip(".")
    props = getattr(info, "properties", None) or {}
    srv_port = getattr(info, "port", None)
    try:
        srv_port_int = int(srv_port) if srv_port is not None else None
    except (TypeError, ValueError):
        srv_port_int = None
    return LanController(
        host=host,
        hostname=hostname,
        port=_mqtt_port_from_discovery(
            txt_port=_txt_property(props, "mqtt_port"),
            srv_port=srv_port_int,
        ),
        txt_id=_txt_property(props, "id"),
        txt_name=_txt_property(props, "name"),
    )


async def async_scan_lan_controllers(
    hass: Any,
    *,
    timeout: float = LAN_SCAN_TIMEOUT_S,
) -> list[LanController]:
    """Browse `_cst1pot._tcp.local.` on Home Assistant's shared zeroconf.

    Does not create a second Zeroconf instance and does not close the shared
    one. Uses AsyncServiceBrowser and AsyncServiceInfo.async_request so the
    event loop is not blocked.
    """
    from homeassistant.components.zeroconf import async_get_async_instance
    from zeroconf import ServiceStateChange
    from zeroconf.asyncio import AsyncServiceBrowser, AsyncServiceInfo

    aiozc = await async_get_async_instance(hass)
    zc = getattr(aiozc, "zeroconf", aiozc)
    found_names: set[str] = set()

    def _on_service_state_change(
        zeroconf: Any,
        service_type: str,
        name: str,
        state_change: Any,
    ) -> None:
        if state_change is ServiceStateChange.Removed:
            return
        if name:
            found_names.add(name)

    browser = AsyncServiceBrowser(
        zc,
        ZEROCONF_SERVICE_TYPE,
        handlers=[_on_service_state_change],
    )
    try:
        await asyncio.sleep(timeout)
        names = sorted(found_names)
    finally:
        await browser.async_cancel()

    async def _resolve(name: str) -> LanController | None:
        info = AsyncServiceInfo(ZEROCONF_SERVICE_TYPE, name)
        try:
            resolved = await info.async_request(zc, LAN_RESOLVE_TIMEOUT_MS)
        except Exception:  # noqa: BLE001
            _LOGGER.debug("Could not resolve %s", name, exc_info=True)
            return None
        if not resolved:
            return None
        return _controller_from_service_info(info)

    resolved = await asyncio.gather(*(_resolve(name) for name in names))
    controllers: list[LanController] = []
    seen_hosts: set[str] = set()
    for item in resolved:
        if item is None:
            continue
        key = f"{item.hostname}|{item.host}"
        if key in seen_hosts:
            continue
        seen_hosts.add(key)
        controllers.append(item)
    controllers.sort(key=lambda item: (item.hostname.lower(), item.host))
    return controllers


STEP_USER_SCHEMA = vol.Schema(
    {
        vol.Required(CONF_HOST): str,
        vol.Optional(CONF_MQTT_PORT, default=DEFAULT_LAN_MQTT_PORT): vol.Coerce(int),
        vol.Optional(CONF_MQTT_USERNAME, default=DEFAULT_LAN_MQTT_USERNAME): str,
        vol.Optional(CONF_MQTT_PASSWORD, default=DEFAULT_LAN_MQTT_PASSWORD): selector.TextSelector(
            selector.TextSelectorConfig(type=selector.TextSelectorType.PASSWORD)
        ),
        vol.Optional(CONF_USE_TLS, default=False): bool,
        vol.Optional(CONF_VERIFY_TLS, default=True): bool,
    }
)


class ChainSmokerConfigFlow(config_entries.ConfigFlow, domain=DOMAIN):
    """Handle a config flow for Chain Smoker."""

    VERSION = 2

    def __init__(self) -> None:
        self._host: str | None = None
        self._port: int = DEFAULT_LAN_MQTT_PORT
        self._name: str | None = None
        self._username: str = DEFAULT_LAN_MQTT_USERNAME
        self._password: str = DEFAULT_LAN_MQTT_PASSWORD
        self._use_tls: bool = False
        self._verify_tls: bool = True
        self._scan_attempted: bool = False
        self._discovered: dict[str, ResolvedLanController] = {}

    def _entry_for_unique_id(self, unique_id: str):
        """Find a configured or ignored entry matching unique_id or an alias."""
        lookup = getattr(
            self.hass.config_entries, "async_entry_for_domain_unique_id", None
        )
        if callable(lookup):
            for alias in unique_id_aliases(unique_id):
                entry = lookup(DOMAIN, alias)
                if entry is not None:
                    return entry
        current = getattr(self, "_async_current_entries", None)
        entries = current() if callable(current) else []
        for entry in entries:
            if unique_ids_match(getattr(entry, "unique_id", None), unique_id):
                return entry
        return None

    async def _async_bind_unique_id(
        self,
        unique_id: str,
        *,
        updates: dict[str, Any] | None = None,
    ) -> None:
        """Set unique_id, matching existing entries that used another id form."""
        matched = unique_id
        existing = self._entry_for_unique_id(unique_id)
        if existing is not None and existing.unique_id:
            matched = existing.unique_id
        await self.async_set_unique_id(matched)
        if updates is not None:
            self._abort_if_unique_id_configured(updates=updates)
        else:
            self._abort_if_unique_id_configured()

    @staticmethod
    @callback
    def async_get_options_flow(
        config_entry: config_entries.ConfigEntry,
    ) -> config_entries.OptionsFlow:
        return ChainSmokerOptionsFlow(config_entry)

    async def _async_unique_id_from_lan(self, controller: LanController) -> str:
        """Same unique_id scheme as zeroconf: TXT id, MAC hostname, then probe."""
        unique_id = canonical_unique_id(controller.txt_id) if controller.txt_id else ""
        mac_id = mac_hostname_unique_id(controller.hostname)
        hostname_label = _zeroconf_hostname_label(controller.hostname)
        if not unique_id and mac_id:
            unique_id = mac_id
        if not unique_id:
            probed = await probe_device_id(
                self.hass,
                controller.host,
                controller.port,
                DEFAULT_LAN_MQTT_USERNAME,
                DEFAULT_LAN_MQTT_PASSWORD,
            )
            unique_id = canonical_unique_id(probed) if probed else ""
            if not unique_id and hostname_label:
                unique_id = canonical_unique_id(hostname_label) or hostname_label
        return unique_id

    async def _async_unconfigured_controllers(
        self, found: list[LanController]
    ) -> list[ResolvedLanController]:
        """Drop controllers that already have a config entry, including aliases."""
        available: list[ResolvedLanController] = []
        seen: list[str] = []
        for controller in found:
            unique_id = await self._async_unique_id_from_lan(controller)
            if not unique_id:
                continue
            if any(unique_ids_match(unique_id, existing) for existing in seen):
                continue
            if self._entry_for_unique_id(unique_id) is not None:
                continue
            seen.append(unique_id)
            available.append(
                ResolvedLanController(
                    unique_id=unique_id,
                    host=controller.host,
                    hostname=controller.hostname,
                    port=controller.port,
                    txt_name=controller.txt_name,
                )
            )
        available.sort(key=lambda item: item.picker_label.lower())
        return available

    def _manual_user_form(self, errors: dict[str, str] | None = None) -> FlowResult:
        return self.async_show_form(
            step_id="user",
            data_schema=STEP_USER_SCHEMA,
            errors=errors or {},
        )

    async def async_step_user(
        self, user_input: dict[str, Any] | None = None
    ) -> FlowResult:
        errors: dict[str, str] = {}
        if user_input is not None:
            host = user_input[CONF_HOST].strip()
            port = int(user_input.get(CONF_MQTT_PORT, DEFAULT_LAN_MQTT_PORT))
            username = user_input.get(CONF_MQTT_USERNAME, DEFAULT_LAN_MQTT_USERNAME)
            password = user_input.get(CONF_MQTT_PASSWORD, DEFAULT_LAN_MQTT_PASSWORD)
            use_tls = bool(user_input.get(CONF_USE_TLS, False))
            verify_tls = bool(user_input.get(CONF_VERIFY_TLS, True))
            device_id = await probe_device_id(
                self.hass,
                host,
                port,
                username,
                password,
                use_tls=use_tls,
                verify_tls=verify_tls,
            )
            if device_id is None:
                errors["base"] = "cannot_connect"
            else:
                unique_id = canonical_unique_id(device_id) or str(device_id).strip()
                await self._async_bind_unique_id(unique_id)
                default_title = _discovery_display_name(
                    unique_id, hostname=None, ip=host
                )
                return self.async_create_entry(
                    title=user_input.get("name") or default_title,
                    data={
                        CONF_HOST: host,
                        CONF_MQTT_PORT: port,
                        CONF_MQTT_USERNAME: username,
                        CONF_MQTT_PASSWORD: password,
                        CONF_USE_TLS: use_tls,
                        CONF_VERIFY_TLS: verify_tls,
                    },
                )
            return self._manual_user_form(errors)

        if not self._scan_attempted:
            self._scan_attempted = True
            try:
                found = await async_scan_lan_controllers(self.hass)
            except Exception:  # noqa: BLE001
                _LOGGER.debug(
                    "LAN scan for Chain Smoker controllers failed",
                    exc_info=True,
                )
                found = []
            available = await self._async_unconfigured_controllers(found)
            if available:
                self._discovered = {item.unique_id: item for item in available}
                return await self.async_step_pick_device()
        return self._manual_user_form(errors)

    async def async_step_pick_device(
        self, user_input: dict[str, Any] | None = None
    ) -> FlowResult:
        """Let the user confirm a scanned controller or enter a host manually."""
        if not self._discovered:
            return await self.async_step_user()

        errors: dict[str, str] = {}
        if user_input is not None:
            choice = str(user_input.get(CONF_DEVICE) or "").strip()
            if choice == MANUAL_PICK_VALUE:
                self._discovered = {}
                return await self.async_step_user()
            selected = self._discovered.get(choice)
            if selected is None:
                for item in self._discovered.values():
                    if unique_ids_match(item.unique_id, choice):
                        selected = item
                        break
            if selected is None:
                errors["base"] = "invalid_device"
            else:
                await self._async_bind_unique_id(selected.unique_id)
                return self.async_create_entry(
                    title=selected.entry_title,
                    data={
                        CONF_HOST: selected.host,
                        CONF_MQTT_PORT: selected.port,
                        CONF_MQTT_USERNAME: DEFAULT_LAN_MQTT_USERNAME,
                        CONF_MQTT_PASSWORD: DEFAULT_LAN_MQTT_PASSWORD,
                        CONF_USE_TLS: False,
                        CONF_VERIFY_TLS: True,
                    },
                )

        options = [
            {"value": item.unique_id, "label": item.picker_label}
            for item in self._discovered.values()
        ]
        options.append({"value": MANUAL_PICK_VALUE, "label": MANUAL_PICK_LABEL})
        return self.async_show_form(
            step_id="pick_device",
            data_schema=vol.Schema(
                {
                    vol.Required(CONF_DEVICE): selector.SelectSelector(
                        selector.SelectSelectorConfig(
                            options=options,
                            mode=selector.SelectSelectorMode.DROPDOWN,
                        )
                    )
                }
            ),
            errors=errors,
        )

    async def async_step_zeroconf(
        self, discovery_info: ZeroconfServiceInfo
    ) -> FlowResult:
        if not discovery_info.type.endswith(ZEROCONF_SERVICE_TYPE):
            return self.async_abort(reason="not_cst1pot")

        host = discovery_info.host
        hostname = discovery_info.hostname
        hostname_label = _zeroconf_hostname_label(hostname)
        mac_id = mac_hostname_unique_id(hostname)
        props = discovery_info.properties or {}
        txt_id = _txt_property(props, "id")
        port_raw = _txt_property(props, "mqtt_port")
        try:
            mqtt_port = int(port_raw) if port_raw is not None else DEFAULT_LAN_MQTT_PORT
        except (TypeError, ValueError):
            mqtt_port = DEFAULT_LAN_MQTT_PORT

        unique_id = canonical_unique_id(txt_id) if txt_id else ""
        if not unique_id and mac_id:
            unique_id = mac_id
        if not unique_id:
            probed = await probe_device_id(
                self.hass,
                host,
                mqtt_port,
                DEFAULT_LAN_MQTT_USERNAME,
                DEFAULT_LAN_MQTT_PASSWORD,
            )
            unique_id = canonical_unique_id(probed) if probed else ""
            if not unique_id and hostname_label:
                unique_id = canonical_unique_id(hostname_label) or hostname_label
                _LOGGER.warning(
                    "Zeroconf MQTT probe failed for %s (hostname %s); "
                    "using hostname as unique_id",
                    host,
                    hostname_label,
                )
            elif not unique_id:
                _LOGGER.warning(
                    "Zeroconf discovery aborted for %s: TXT has no id, "
                    "hostname %r is not a MAC id, and MQTT probe failed",
                    host,
                    hostname or "",
                )
                return self.async_abort(reason="cannot_connect")

        await self._async_bind_unique_id(
            unique_id,
            updates={CONF_HOST: host, CONF_MQTT_PORT: mqtt_port},
        )

        display_name = zeroconf_card_name(hostname=hostname, device_id=unique_id)

        self._host = host
        self._port = mqtt_port
        self._name = display_name
        self._username = DEFAULT_LAN_MQTT_USERNAME
        self._password = DEFAULT_LAN_MQTT_PASSWORD
        self._use_tls = False
        self._verify_tls = True
        self.context["title_placeholders"] = {"name": display_name}
        self._set_confirm_only()
        return await self.async_step_zeroconf_confirm()

    async def async_step_zeroconf_confirm(
        self, user_input: dict[str, Any] | None = None
    ) -> FlowResult:
        if user_input is not None:
            assert self._host is not None
            return self.async_create_entry(
                title=self._name or self._host,
                data={
                    CONF_HOST: self._host,
                    CONF_MQTT_PORT: self._port,
                    CONF_MQTT_USERNAME: self._username,
                    CONF_MQTT_PASSWORD: self._password,
                    CONF_USE_TLS: self._use_tls,
                    CONF_VERIFY_TLS: self._verify_tls,
                },
            )
        placeholders = self.context.get("title_placeholders") or {}
        return self.async_show_form(
            step_id="zeroconf_confirm",
            description_placeholders=placeholders,
        )

    async def async_step_reconfigure(
        self, user_input: dict[str, Any] | None = None
    ) -> FlowResult:
        errors: dict[str, str] = {}
        reconfigure_entry = self._get_reconfigure_entry()

        if user_input is not None:
            host = user_input[CONF_HOST].strip()
            port = int(user_input.get(CONF_MQTT_PORT, DEFAULT_LAN_MQTT_PORT))
            username = user_input.get(CONF_MQTT_USERNAME, DEFAULT_LAN_MQTT_USERNAME)
            password = user_input.get(CONF_MQTT_PASSWORD, DEFAULT_LAN_MQTT_PASSWORD)
            use_tls = bool(user_input.get(CONF_USE_TLS, False))
            verify_tls = bool(user_input.get(CONF_VERIFY_TLS, True))
            device_id = await probe_device_id(
                self.hass,
                host,
                port,
                username,
                password,
                use_tls=use_tls,
                verify_tls=verify_tls,
            )
            if device_id is None:
                errors["base"] = "cannot_connect"
            elif not unique_ids_match(device_id, reconfigure_entry.unique_id):
                errors["base"] = "wrong_device"
            else:
                return self.async_update_reload_and_abort(
                    reconfigure_entry,
                    data={
                        CONF_HOST: host,
                        CONF_MQTT_PORT: port,
                        CONF_MQTT_USERNAME: username,
                        CONF_MQTT_PASSWORD: password,
                        CONF_USE_TLS: use_tls,
                        CONF_VERIFY_TLS: verify_tls,
                    },
                )

        return self.async_show_form(
            step_id="reconfigure",
            data_schema=vol.Schema(
                {
                    vol.Required(
                        CONF_HOST, default=reconfigure_entry.data.get(CONF_HOST, "")
                    ): str,
                    vol.Optional(
                        CONF_MQTT_PORT,
                        default=reconfigure_entry.data.get(
                            CONF_MQTT_PORT, DEFAULT_LAN_MQTT_PORT
                        ),
                    ): vol.Coerce(int),
                    vol.Optional(
                        CONF_MQTT_USERNAME,
                        default=reconfigure_entry.data.get(
                            CONF_MQTT_USERNAME, DEFAULT_LAN_MQTT_USERNAME
                        ),
                    ): str,
                    vol.Optional(
                        CONF_MQTT_PASSWORD,
                        default=reconfigure_entry.data.get(
                            CONF_MQTT_PASSWORD, DEFAULT_LAN_MQTT_PASSWORD
                        ),
                    ): selector.TextSelector(
                        selector.TextSelectorConfig(
                            type=selector.TextSelectorType.PASSWORD
                        )
                    ),
                    vol.Optional(
                        CONF_USE_TLS,
                        default=reconfigure_entry.data.get(CONF_USE_TLS, False),
                    ): bool,
                    vol.Optional(
                        CONF_VERIFY_TLS,
                        default=reconfigure_entry.data.get(CONF_VERIFY_TLS, True),
                    ): bool,
                }
            ),
            errors=errors,
        )


class ChainSmokerOptionsFlow(config_entries.OptionsFlowWithConfigEntry):
    """Integration options."""

    async def async_step_init(
        self, user_input: dict[str, Any] | None = None
    ) -> FlowResult:
        return await self.async_step_portal_account(user_input)

    async def async_step_portal_account(
        self, user_input: dict[str, Any] | None = None
    ) -> FlowResult:
        errors: dict[str, str] = {}
        account = await async_get_portal_account_store(self.hass)
        snap = account.snapshot()

        if user_input is not None:
            if user_input.get(CONF_PORTAL_SIGN_OUT):
                await account.async_clear()
                mgr = await async_get_portal_recipes_manager(self.hass)
                await mgr.async_refresh(force=True)
                return self.async_create_entry(
                    title="", data=dict(self.config_entry.options)
                )
            email = str(user_input.get(CONF_PORTAL_EMAIL) or "").strip()
            password = str(user_input.get(CONF_PORTAL_PASSWORD) or "")
            portal_url = str(
                user_input.get(CONF_PORTAL_URL) or DEFAULT_PORTAL_URL
            ).strip()
            if not email or not password:
                errors["base"] = "missing_credentials"
            else:
                login = await async_portal_login(
                    self.hass,
                    email=email,
                    password=password,
                    portal_url=portal_url,
                )
                if not login.ok:
                    if login.needs_verification:
                        errors["base"] = "needs_verification"
                    elif login.error and "Invalid" in login.error:
                        errors["base"] = "invalid_auth"
                    elif login.error and "unreachable" in login.error.lower():
                        errors["base"] = "cannot_reach"
                    else:
                        errors["base"] = "portal_error"
                else:
                    await account.async_save_session(
                        email=login.email or email,
                        portal_url=login.portal_url or portal_url,
                        portal_session=login.portal_session,
                    )
                    mgr = await async_get_portal_recipes_manager(self.hass)
                    await mgr.async_refresh(force=True)
                    return self.async_create_entry(
                        title="", data=dict(self.config_entry.options)
                    )

        description = {
            "signed_in": "yes" if snap["has_session"] else "no",
            "email": snap["email"] or "—",
        }
        schema = vol.Schema(
            {
                vol.Required(CONF_PORTAL_EMAIL, default=snap["email"] or ""): str,
                vol.Required(CONF_PORTAL_PASSWORD, default=""): selector.TextSelector(
                    selector.TextSelectorConfig(type=selector.TextSelectorType.PASSWORD)
                ),
                vol.Optional(
                    CONF_PORTAL_URL,
                    default=snap.get("portal_url") or DEFAULT_PORTAL_URL,
                ): str,
                vol.Optional(CONF_PORTAL_SIGN_OUT, default=False): bool,
            }
        )
        return self.async_show_form(
            step_id="portal_account",
            data_schema=schema,
            errors=errors,
            description_placeholders=description,
        )
