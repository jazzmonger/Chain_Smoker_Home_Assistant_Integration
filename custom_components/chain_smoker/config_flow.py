"""Config flow for Chain Smoker (on-controller MQTT)."""

from __future__ import annotations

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

    @staticmethod
    @callback
    def async_get_options_flow(
        config_entry: config_entries.ConfigEntry,
    ) -> config_entries.OptionsFlow:
        return ChainSmokerOptionsFlow(config_entry)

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
                await self.async_set_unique_id(device_id)
                self._abort_if_unique_id_configured()
                default_title = _discovery_display_name(
                    device_id, hostname=None, ip=host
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
        return self.async_show_form(
            step_id="user",
            data_schema=STEP_USER_SCHEMA,
            errors=errors,
        )

    async def async_step_zeroconf(
        self, discovery_info: ZeroconfServiceInfo
    ) -> FlowResult:
        if not discovery_info.type.endswith(ZEROCONF_SERVICE_TYPE):
            return self.async_abort(reason="not_cst1pot")

        host = discovery_info.host
        hostname_label = _zeroconf_hostname_label(discovery_info.hostname)
        if hostname_label:
            existing = self.hass.config_entries.async_entry_for_domain_unique_id(
                DOMAIN, hostname_label
            )
            if existing is not None:
                await self.async_set_unique_id(hostname_label)
                self._abort_if_unique_id_configured()

        props = discovery_info.properties or {}
        device_id = props.get(b"id") or props.get("id")
        if isinstance(device_id, bytes):
            device_id = device_id.decode()
        port_raw = props.get(b"mqtt_port") or props.get("mqtt_port")
        if isinstance(port_raw, bytes):
            port_raw = port_raw.decode()
        try:
            mqtt_port = int(port_raw) if port_raw is not None else DEFAULT_LAN_MQTT_PORT
        except (TypeError, ValueError):
            mqtt_port = DEFAULT_LAN_MQTT_PORT

        if not device_id:
            device_id = await probe_device_id(
                self.hass,
                host,
                mqtt_port,
                DEFAULT_LAN_MQTT_USERNAME,
                DEFAULT_LAN_MQTT_PASSWORD,
            )

        if not device_id:
            return self.async_abort(reason="cannot_connect")

        await self.async_set_unique_id(str(device_id))
        self._abort_if_unique_id_configured()

        name_raw = props.get(b"name") or props.get("name")
        if isinstance(name_raw, bytes):
            name_raw = name_raw.decode()
        if isinstance(name_raw, str):
            name_raw = name_raw.strip() or None
        else:
            name_raw = None

        display_name = _discovery_display_name(
            str(device_id),
            hostname=discovery_info.hostname,
            ip=host,
            txt_name=name_raw,
        )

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
            elif device_id != reconfigure_entry.unique_id:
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
        return self.async_show_menu(
            step_id="init",
            menu_options=["dashboard", "portal_account"],
        )

    async def async_step_dashboard(
        self, user_input: dict[str, Any] | None = None
    ) -> FlowResult:
        """Opt-in install. Never writes a dashboard that already exists."""
        errors: dict[str, str] = {}
        if user_input is not None:
            kept = {
                key: value
                for key, value in self.config_entry.options.items()
                if key != "create_dashboard"
            }
            if not user_input.get("install_dashboard"):
                return self.async_create_entry(title="", data=kept)
            from .dashboard import (
                STATUS_CREATED,
                STATUS_EXISTS,
                async_install_dashboard,
            )

            result = await async_install_dashboard(self.hass, self.config_entry)
            status = result["status"]
            placeholders = {"url_path": result["url_path"]}
            if status == STATUS_CREATED:
                return self.async_abort(
                    reason="dashboard_installed",
                    description_placeholders=placeholders,
                )
            if status == STATUS_EXISTS:
                return self.async_abort(
                    reason="dashboard_exists",
                    description_placeholders=placeholders,
                )
            errors["base"] = status
        schema = vol.Schema(
            {
                vol.Optional("install_dashboard", default=False): bool,
            }
        )
        return self.async_show_form(
            step_id="dashboard", data_schema=schema, errors=errors
        )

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
