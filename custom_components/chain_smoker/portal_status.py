"""Runtime state of the saved HA portal session (never holds a token)."""

from __future__ import annotations

from datetime import datetime, timezone

from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.dispatcher import async_dispatcher_send

from .const import DOMAIN

SIGNAL_PORTAL_STATUS = "chain_smoker_portal_status"
MIN_UPDATE_S = 600


class PortalStatus:
    """Last known result of a portal call made with the saved session.

    valid is True after a successful call, False after a rejected session, and
    None until the first call. An unreachable portal keeps the last answer.
    """

    def __init__(self, hass: HomeAssistant) -> None:
        self._hass = hass
        self.valid: bool | None = None
        self.last_ok: datetime | None = None
        self.error: str | None = None

    @callback
    def _changed(self) -> None:
        async_dispatcher_send(self._hass, SIGNAL_PORTAL_STATUS)

    @callback
    def mark_ok(self) -> None:
        now = datetime.now(timezone.utc)
        if (
            self.valid is True
            and self.error is None
            and self.last_ok is not None
            and (now - self.last_ok).total_seconds() < MIN_UPDATE_S
        ):
            return  # Panel polls would flood the logbook with timestamp changes.
        self.valid = True
        self.last_ok = now
        self.error = None
        self._changed()

    @callback
    def mark_signed_out(self, error: str | None = None) -> None:
        self.valid = False
        self.error = error or "Portal session expired"
        self._changed()

    @callback
    def mark_unreachable(self, error: str | None = None) -> None:
        self.error = error or "Portal is unreachable"
        self._changed()

    @callback
    def snapshot(self) -> dict:
        """Safe for the panel and for entities: email, flags, times. No secrets."""
        account = self._hass.data.get(DOMAIN, {}).get("portal_account")
        info = account.snapshot() if account is not None else {}
        has_session = bool(info.get("has_session"))
        connected: bool | None
        if not has_session:
            connected = False
        elif self.valid is None:
            connected = None
        else:
            connected = bool(self.valid)
        return {
            "has_session": has_session,
            "connected": connected,
            "email": info.get("email") or "",
            "portal_url": info.get("portal_url") or "",
            "last_ok": self.last_ok.isoformat() if self.last_ok else None,
            "error": self.error,
        }


@callback
def get_portal_status(hass: HomeAssistant) -> PortalStatus:
    status = hass.data.setdefault(DOMAIN, {}).get("portal_status")
    if status is None:
        status = PortalStatus(hass)
        hass.data[DOMAIN]["portal_status"] = status
    return status