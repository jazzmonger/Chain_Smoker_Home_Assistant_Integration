"""Portal recipe cache and refresh (integration-wide)."""

from __future__ import annotations

import logging
import time
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Any

from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.event import async_track_time_interval
from homeassistant.helpers.storage import Store
from homeassistant.util import dt as dt_util

from .const import (
    DOMAIN,
    PORTAL_RECIPES_PANEL_MIN_INTERVAL_S,
    PORTAL_RECIPES_REFRESH_INTERVAL_S,
)
from .portal_account_store import async_get_portal_account_store
from .portal_status import get_portal_status
from .portal_client import async_portal_fetch_recipes, portal_document_for_deploy

_LOGGER = logging.getLogger(__name__)

STORAGE_VERSION = 1
STORAGE_KEY = "chain_smoker.portal_recipes_cache"


@dataclass(slots=True)
class PortalRecipesSnapshot:
    signed_in: bool
    has_session: bool
    recipes: list[dict[str, Any]]
    source: str
    error: str | None
    portal_unreachable: bool


class PortalRecipesManager:
    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass
        self._store = Store(hass, STORAGE_VERSION, STORAGE_KEY)
        self._cache: dict[str, Any] | None = None
        self._last_fetch_monotonic: float = 0.0
        self._unsub_interval = None

    async def async_load(self) -> None:
        loaded = await self._store.async_load()
        if not isinstance(loaded, dict):
            loaded = {"recipes": [], "fetched_at": None}
        loaded.setdefault("recipes", [])
        self._cache = loaded

    async def _save_cache(self, recipes: list[dict[str, Any]]) -> None:
        assert self._cache is not None
        self._cache["recipes"] = recipes
        self._cache["fetched_at"] = dt_util.utcnow().isoformat()
        await self._store.async_save(self._cache)

    @callback
    def snapshot(self) -> PortalRecipesSnapshot:
        account = self.hass.data.get(DOMAIN, {}).get("portal_account")
        has_session = False
        if account is not None:
            has_session = account.snapshot()["has_session"]
        recipes: list[dict[str, Any]] = []
        error = None
        unreachable = False
        if isinstance(self._cache, dict):
            raw = self._cache.get("recipes")
            if isinstance(raw, list):
                recipes = [r for r in raw if isinstance(r, dict)]
            err = self._cache.get("last_error")
            if isinstance(err, str) and err.strip():
                error = err.strip()
            unreachable = bool(self._cache.get("portal_unreachable"))
        source = "portal" if has_session and recipes else "local"
        return PortalRecipesSnapshot(
            signed_in=has_session,
            has_session=has_session,
            recipes=recipes,
            source=source,
            error=error,
            portal_unreachable=unreachable,
        )

    def get_deploy_document(self, recipe_id: str) -> dict[str, Any] | None:
        snap = self.snapshot()
        for row in snap.recipes:
            if row.get("id") == recipe_id:
                return portal_document_for_deploy(row)
        return None

    async def async_refresh(self, *, force: bool = False, panel: bool = False) -> None:
        account = await async_get_portal_account_store(self.hass)
        portal_url, _email, session = account.get_session()
        if not session:
            assert self._cache is not None
            self._cache["last_error"] = None
            self._cache["portal_unreachable"] = False
            await self._store.async_save(self._cache)
            return

        now = time.monotonic()
        min_gap = (
            PORTAL_RECIPES_PANEL_MIN_INTERVAL_S
            if panel
            else PORTAL_RECIPES_REFRESH_INTERVAL_S
        )
        if not force and self._last_fetch_monotonic and (now - self._last_fetch_monotonic) < min_gap:
            return

        result = await async_portal_fetch_recipes(
            self.hass, portal_url=portal_url, portal_session=session
        )
        self._last_fetch_monotonic = now
        assert self._cache is not None

        status = get_portal_status(self.hass)
        if result.signed_out:
            await account.async_clear()
            status.mark_signed_out()
            self._cache["recipes"] = []
            self._cache["last_error"] = "Portal session expired — sign in again."
            self._cache["portal_unreachable"] = False
            await self._store.async_save(self._cache)
            return

        if result.ok:
            status.mark_ok()
            self._cache["recipes"] = result.recipes
            self._cache["last_error"] = None
            self._cache["portal_unreachable"] = False
            await self._save_cache(result.recipes)
            from .recipes_store import async_strip_demo_recipes

            await async_strip_demo_recipes(self.hass)
            return

        if result.error == "Portal is unreachable":
            status.mark_unreachable(result.error)
        self._cache["last_error"] = result.error
        self._cache["portal_unreachable"] = result.error == "Portal is unreachable"
        await self._store.async_save(self._cache)

    async def async_refresh_for_panel(self) -> None:
        await self.async_refresh(force=True, panel=True)


async def async_get_portal_recipes_manager(hass: HomeAssistant) -> PortalRecipesManager:
    mgr = hass.data.setdefault(DOMAIN, {}).get("portal_recipes")
    if mgr is None:
        mgr = PortalRecipesManager(hass)
        await mgr.async_load()
        hass.data[DOMAIN]["portal_recipes"] = mgr
    return mgr


async def async_setup_portal_recipes(hass: HomeAssistant) -> None:
    await async_get_portal_account_store(hass)
    mgr = await async_get_portal_recipes_manager(hass)
    await mgr.async_refresh(force=True)

    @callback
    def _interval_refresh(_now: datetime) -> None:
        hass.add_job(mgr.async_refresh(force=True))

    mgr._unsub_interval = async_track_time_interval(
        hass,
        _interval_refresh,
        timedelta(seconds=PORTAL_RECIPES_REFRESH_INTERVAL_S),
        name="chain_smoker_portal_recipes",
    )