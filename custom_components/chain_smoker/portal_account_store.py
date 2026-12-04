"""Online portal credentials (integration-wide, .storage). Password is never stored."""

from __future__ import annotations

from typing import Any

from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.storage import Store

from .const import DEFAULT_PORTAL_URL, DOMAIN

STORAGE_VERSION = 1
STORAGE_KEY = "chain_smoker.portal_account"


class PortalAccountStore:
    """Signed portal session shared by all Chain Smoker config entries."""

    def __init__(self, hass: HomeAssistant) -> None:
        self._hass = hass
        self._store = Store(hass, STORAGE_VERSION, STORAGE_KEY)
        self._data: dict[str, Any] | None = None

    async def async_load(self) -> None:
        loaded = await self._store.async_load()
        if not isinstance(loaded, dict):
            loaded = {
                "email": "",
                "portal_url": DEFAULT_PORTAL_URL,
                "portal_session": "",
            }
        loaded.setdefault("portal_url", DEFAULT_PORTAL_URL)
        loaded.setdefault("email", "")
        loaded.setdefault("portal_session", "")
        self._data = loaded

    @callback
    def snapshot(self) -> dict[str, Any]:
        assert self._data is not None
        session = str(self._data.get("portal_session") or "").strip()
        url = str(self._data.get("portal_url") or DEFAULT_PORTAL_URL).rstrip("/")
        return {
            "email": str(self._data.get("email") or "").strip(),
            "portal_url": url,
            "has_session": bool(session),
        }

    def get_session(self) -> tuple[str, str, str]:
        """Return (portal_url, email, portal_session)."""
        assert self._data is not None
        url = str(self._data.get("portal_url") or DEFAULT_PORTAL_URL).rstrip("/")
        email = str(self._data.get("email") or "").strip()
        session = str(self._data.get("portal_session") or "").strip()
        return url, email, session

    async def async_save_session(
        self, *, email: str, portal_url: str, portal_session: str
    ) -> None:
        assert self._data is not None
        self._data["email"] = email.strip().lower()
        self._data["portal_url"] = (portal_url or DEFAULT_PORTAL_URL).rstrip("/")
        self._data["portal_session"] = portal_session.strip()
        await self._store.async_save(self._data)
        from .portal_status import get_portal_status

        get_portal_status(self._hass).mark_ok()

    async def async_clear(self) -> None:
        assert self._data is not None
        self._data["email"] = ""
        self._data["portal_session"] = ""
        await self._store.async_save(self._data)
        from .portal_status import get_portal_status

        get_portal_status(self._hass).mark_signed_out("Signed out of the portal")


async def async_get_portal_account_store(hass: HomeAssistant) -> PortalAccountStore:
    store = hass.data.setdefault(DOMAIN, {}).get("portal_account")
    if store is None:
        store = PortalAccountStore(hass)
        await store.async_load()
        hass.data[DOMAIN]["portal_account"] = store
    return store