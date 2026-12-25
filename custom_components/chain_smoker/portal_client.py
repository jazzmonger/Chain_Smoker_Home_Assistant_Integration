"""Consumer portal HTTP client (same contract as apps/cst_1pot PortalApi)."""

from __future__ import annotations

import json
import re
import logging
from dataclasses import dataclass
from typing import Any

from homeassistant.core import HomeAssistant
from homeassistant.helpers.aiohttp_client import async_get_clientsession

from .const import DEFAULT_PORTAL_URL, PORTAL_REQUEST_TIMEOUT_S

_LOGGER = logging.getLogger(__name__)


@dataclass(slots=True)
class PortalLoginResult:
    ok: bool
    email: str = ""
    portal_session: str = ""
    portal_url: str = DEFAULT_PORTAL_URL
    needs_verification: bool = False
    error: str | None = None


@dataclass(slots=True)
class PortalFetchResult:
    ok: bool
    recipes: list[dict[str, Any]]
    signed_out: bool = False
    error: str | None = None


def portal_row_from_api(item: dict[str, Any]) -> dict[str, Any]:
    """Normalize one GET /api/recipes item for the HA panel WebSocket."""
    timeline = item.get("timeline")
    if not isinstance(timeline, list):
        timeline = []
    steps = item.get("steps")
    if not isinstance(steps, list):
        steps = []
    return {
        "id": str(item.get("id") or ""),
        "name": str(item.get("name") or "Recipe"),
        "version": int(item.get("version") or 1),
        "updated_at": item.get("updated_at"),
        "timeline": timeline,
        "steps": steps,
        "origin": item.get("origin"),
        "cook_count": int(item.get("cook_count") or 0),
    }


def portal_document_for_deploy(item: dict[str, Any]) -> dict[str, Any]:
    """Schema-1 document for recipe deploy over grill MQTT."""
    rid = str(item.get("id") or "")
    name = str(item.get("name") or "Recipe")
    steps = item.get("steps")
    if not isinstance(steps, list):
        steps = []
    return {
        "schema": 1,
        "id": rid,
        "name": name,
        "version": int(item.get("version") or 1),
        "steps": steps,
    }


async def async_portal_login(
    hass: HomeAssistant,
    *,
    email: str,
    password: str,
    portal_url: str | None = None,
) -> PortalLoginResult:
    base = (portal_url or DEFAULT_PORTAL_URL).rstrip("/")
    url = f"{base}/api/login"
    body = json.dumps({"email": email.strip().lower(), "password": password})
    session = async_get_clientsession(hass)
    try:
        async with session.post(
            url,
            data=body,
            headers={"Content-Type": "application/json"},
            timeout=PORTAL_REQUEST_TIMEOUT_S,
        ) as resp:
            text = await resp.text()
            if resp.status == 401:
                return PortalLoginResult(ok=False, error="Invalid email or password")
            if resp.status != 200:
                return PortalLoginResult(
                    ok=False, error="Could not sign in to the portal"
                )
            data = json.loads(text)
    except TimeoutError:
        return PortalLoginResult(ok=False, error="Portal request timed out")
    except (json.JSONDecodeError, TypeError, ValueError):
        return PortalLoginResult(ok=False, error="Invalid portal response")
    except OSError as err:
        _LOGGER.debug("portal login unreachable: %s", err)
        return PortalLoginResult(ok=False, error="Portal is unreachable")

    if not isinstance(data, dict):
        return PortalLoginResult(ok=False, error="Invalid portal response")
    if data.get("needs_verification"):
        return PortalLoginResult(
            ok=False,
            needs_verification=True,
            error="Confirm your email on the portal, then sign in again.",
        )
    token = str(data.get("portal_session") or "").strip()
    if not token:
        return PortalLoginResult(ok=False, error="Portal did not return a session")
    out_url = str(data.get("portal_url") or base).rstrip("/")
    return PortalLoginResult(
        ok=True,
        email=str(data.get("email") or email).strip().lower(),
        portal_session=token,
        portal_url=out_url,
    )


async def async_portal_fetch_recipes(
    hass: HomeAssistant,
    *,
    portal_url: str,
    portal_session: str,
) -> PortalFetchResult:
    url = f"{portal_url.rstrip('/')}/api/recipes"
    session = async_get_clientsession(hass)
    headers = {"Authorization": f"Bearer {portal_session}"}
    try:
        async with session.get(
            url, headers=headers, timeout=PORTAL_REQUEST_TIMEOUT_S
        ) as resp:
            text = await resp.text()
            if resp.status == 401:
                return PortalFetchResult(ok=False, recipes=[], signed_out=True)
            if resp.status != 200:
                return PortalFetchResult(
                    ok=False,
                    recipes=[],
                    error="Could not load recipes from the portal",
                )
            data = json.loads(text)
    except TimeoutError:
        return PortalFetchResult(
            ok=False, recipes=[], error="Portal request timed out"
        )
    except (json.JSONDecodeError, TypeError, ValueError):
        return PortalFetchResult(
            ok=False, recipes=[], error="Invalid portal response"
        )
    except OSError as err:
        _LOGGER.debug("portal recipes unreachable: %s", err)
        return PortalFetchResult(
            ok=False, recipes=[], error="Portal is unreachable"
        )

    if not isinstance(data, dict):
        return PortalFetchResult(
            ok=False, recipes=[], error="Invalid portal response"
        )
    raw = data.get("recipes")
    if not isinstance(raw, list):
        return PortalFetchResult(
            ok=False, recipes=[], error="Invalid portal response"
        )
    rows = [
        portal_row_from_api(item)
        for item in raw
        if isinstance(item, dict) and str(item.get("id") or "").strip()
    ]
    return PortalFetchResult(ok=True, recipes=rows)

# Hardware revisions the 1-Pot catalog serves: 0.0.1b, 0.0.1beta_1, ...
_FIRMWARE_HW_RE = re.compile(r"^\d+\.\d+\.\d+(?:[a-z]|beta_\d+)?$", re.IGNORECASE)
_FIRMWARE_UA = "ChainSmoker-HA/2.5.9"


def normalize_firmware_hw_revision(value: str | None) -> str | None:
    """Return a catalog path segment, or None when the value is not a revision."""
    raw = (value or "").strip()
    if not raw or not _FIRMWARE_HW_RE.fullmatch(raw):
        return None
    return raw.lower()


def firmware_catalog_device_id(value: str | None) -> str:
    """Return cst1pot- plus six hex digits, or empty when the id is not that form."""
    raw = (value or "").strip().lower()
    if raw.endswith(".local"):
        raw = raw[: -len(".local")]
    if re.fullmatch(r"cst1pot-[0-9a-f]{6}", raw):
        return raw
    return ""


def firmware_latest_url(
    hw_revision: str,
    *,
    portal_url: str | None = None,
    cache_bust: bool = False,
    device_id: str | None = None,
) -> str:
    base = (portal_url or DEFAULT_PORTAL_URL).rstrip("/")
    url = f"{base}/api/firmware/{hw_revision}/latest.json"
    query: list[str] = []
    did = firmware_catalog_device_id(device_id)
    if did:
        query.append(f"device_id={did}")
    if cache_bust:
        query.append("_t=1")
    if query:
        url = f"{url}?{'&'.join(query)}"
    return url


@dataclass(slots=True)
class PortalFirmwareResult:
    ok: bool
    catalog: dict[str, Any] | None = None
    error: str | None = None
    status: int | None = None


async def async_portal_fetch_firmware_latest(
    hass: HomeAssistant,
    *,
    hw_revision: str,
    portal_url: str | None = None,
    cache_bust: bool = False,
    device_id: str | None = None,
) -> PortalFirmwareResult:
    """Public firmware catalog for one board revision. No portal login."""
    hw = normalize_firmware_hw_revision(hw_revision)
    if hw is None:
        return PortalFirmwareResult(ok=False, error="Unknown hardware revision")
    url = firmware_latest_url(
        hw, portal_url=portal_url, cache_bust=False, device_id=device_id
    )
    if cache_bust:
        # Unique query so a mid-session publish is not served from a cached body.
        import time

        sep = "&" if "?" in url else "?"
        url = f"{url}{sep}_={int(time.time() * 1000)}"
    session = async_get_clientsession(hass)
    try:
        async with session.get(
            url,
            headers={"User-Agent": _FIRMWARE_UA, "Accept": "application/json"},
            timeout=PORTAL_REQUEST_TIMEOUT_S,
        ) as resp:
            text = await resp.text()
            if resp.status == 404:
                return PortalFirmwareResult(
                    ok=False, status=404, error="No published release for this hardware"
                )
            if resp.status != 200:
                return PortalFirmwareResult(
                    ok=False,
                    status=resp.status,
                    error="Could not load the firmware catalog",
                )
            data = json.loads(text)
    except TimeoutError:
        return PortalFirmwareResult(ok=False, error="Portal request timed out")
    except (json.JSONDecodeError, TypeError, ValueError):
        return PortalFirmwareResult(ok=False, error="Invalid firmware catalog")
    except OSError as err:
        _LOGGER.debug("firmware catalog unreachable: %s", err)
        return PortalFirmwareResult(ok=False, error="Portal is unreachable")
    if not isinstance(data, dict):
        return PortalFirmwareResult(ok=False, error="Invalid firmware catalog")
    return PortalFirmwareResult(ok=True, catalog=data, status=200)


@dataclass(slots=True)
class PortalAllTempsResult:
    ok: bool
    payload: dict[str, Any] | None = None
    signed_out: bool = False
    error: str | None = None


async def async_portal_fetch_all_temps(
    hass: HomeAssistant,
    *,
    portal_url: str,
    portal_session: str,
    device_id: str,
    refresh: bool = False,
) -> PortalAllTempsResult:
    """Read-only GET /meat-probes/all-temps.json for the HA panel Temps picker.

    The browser cannot call the portal (CORS, no session in the iframe), so the
    panel asks HA and HA calls the portal with the saved portal session.
    """
    if not portal_session:
        return PortalAllTempsResult(ok=False, signed_out=True, error="Portal is signed out")
    params: dict[str, str] = {}
    if device_id:
        params["device"] = device_id
    if refresh:
        params["refresh"] = "1"
    url = f"{portal_url.rstrip('/')}/meat-probes/all-temps.json"
    session = async_get_clientsession(hass)
    headers = {"Authorization": f"Bearer {portal_session}"}
    try:
        async with session.get(
            url, params=params, headers=headers, timeout=PORTAL_REQUEST_TIMEOUT_S
        ) as resp:
            if resp.status in (401, 403):
                return PortalAllTempsResult(
                    ok=False, signed_out=True, error="Portal is signed out"
                )
            if resp.status != 200:
                return PortalAllTempsResult(
                    ok=False, error="Could not load probes from the portal"
                )
            data = json.loads(await resp.text())
    except TimeoutError:
        return PortalAllTempsResult(ok=False, error="Portal request timed out")
    except (json.JSONDecodeError, TypeError, ValueError):
        return PortalAllTempsResult(ok=False, error="Invalid portal response")
    except OSError as err:
        _LOGGER.debug("portal all-temps unreachable: %s", err)
        return PortalAllTempsResult(ok=False, error="Portal is unreachable")
    if not isinstance(data, dict):
        return PortalAllTempsResult(ok=False, error="Invalid portal response")
    return PortalAllTempsResult(ok=True, payload=data)


@dataclass(slots=True)
class PortalRecipeWriteResult:
    ok: bool
    recipe: dict[str, Any] | None = None
    signed_out: bool = False
    message: str | None = None
    step: int | None = None
    field: str | None = None
    unreachable: bool = False


_RECIPE_ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")


def valid_portal_recipe_id(recipe_id: str) -> bool:
    return bool(_RECIPE_ID_RE.match(recipe_id or ""))


def _write_failure(status: int, text: str, fallback: str) -> PortalRecipeWriteResult:
    """Same reading of the portal's 4xx body as the phone app."""
    try:
        decoded = json.loads(text)
    except (json.JSONDecodeError, TypeError, ValueError):
        decoded = None
    if isinstance(decoded, dict):
        detail = decoded.get("detail")
        if isinstance(detail, str) and detail.strip():
            return PortalRecipeWriteResult(ok=False, message=detail.strip())
        if isinstance(detail, dict):
            message = str(detail.get("message") or "").strip() or fallback
            step = detail.get("step")
            field = str(detail.get("field") or "").strip() or None
            return PortalRecipeWriteResult(
                ok=False,
                message=message,
                step=step if isinstance(step, int) else None,
                field=field,
            )
    return PortalRecipeWriteResult(ok=False, message=fallback)


async def async_portal_write_recipe(
    hass: HomeAssistant,
    *,
    portal_url: str,
    portal_session: str,
    method: str,
    path: str,
    body: dict[str, Any] | None = None,
    fallback: str = "Could not save the recipe.",
) -> PortalRecipeWriteResult:
    """POST/PATCH/DELETE one recipe on the portal with the saved HA session."""
    if not portal_session:
        return PortalRecipeWriteResult(
            ok=False,
            signed_out=True,
            message="Sign in to the Online portal in the Chain Smoker integration.",
        )
    url = f"{portal_url.rstrip('/')}{path}"
    session = async_get_clientsession(hass)
    headers = {"Authorization": f"Bearer {portal_session}"}
    try:
        async with session.request(
            method,
            url,
            json=body,
            headers=headers,
            timeout=PORTAL_REQUEST_TIMEOUT_S,
        ) as resp:
            text = await resp.text()
            if resp.status == 401:
                return PortalRecipeWriteResult(
                    ok=False,
                    signed_out=True,
                    message="Portal session expired. Sign in again.",
                )
            if not 200 <= resp.status < 300:
                return _write_failure(resp.status, text, fallback)
    except TimeoutError:
        return PortalRecipeWriteResult(
            ok=False, message="Portal request timed out", unreachable=True
        )
    except OSError as err:
        _LOGGER.debug("portal recipe write unreachable: %s", err)
        return PortalRecipeWriteResult(
            ok=False, message="Portal is unreachable", unreachable=True
        )
    if method == "DELETE":
        return PortalRecipeWriteResult(ok=True)
    try:
        decoded = json.loads(text)
    except (json.JSONDecodeError, TypeError, ValueError):
        return PortalRecipeWriteResult(ok=False, message="Invalid portal response")
    if not isinstance(decoded, dict):
        return PortalRecipeWriteResult(ok=False, message="Invalid portal response")
    return PortalRecipeWriteResult(ok=True, recipe=decoded)
