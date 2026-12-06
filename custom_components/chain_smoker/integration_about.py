"""Installed integration version and a cached GitHub latest-release check."""

from __future__ import annotations

import json
import logging
import time
from pathlib import Path
from typing import Any

from homeassistant.core import HomeAssistant
from homeassistant.helpers.aiohttp_client import async_get_clientsession

from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

GITHUB_LATEST_URL = (
    "https://api.github.com/repos/jazzmonger/"
    "Chain_Smoker_Home_Assistant_Integration/releases/latest"
)
GITHUB_CACHE_S = 15 * 60
GITHUB_UA = "ChainSmoker-HA/2.5.20"
FALLBACK_UPDATE_PATH = "/config/integrations/integration/chain_smoker"
_CACHE_KEY = "_integration_about_github"


def read_installed_version(manifest_path: Path | None = None) -> str:
    path = manifest_path or (Path(__file__).resolve().parent / "manifest.json")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return ""
    if not isinstance(data, dict):
        return ""
    return str(data.get("version") or "").strip()


def parse_semver(value: str) -> tuple[int, int, int] | None:
    raw = value.strip()
    if raw.lower().startswith("v") and raw[1:2].isdigit():
        raw = raw[1:]
    parts: list[int] = []
    for bit in raw.split("."):
        num = ""
        for ch in bit:
            if ch.isdigit():
                num += ch
            else:
                break
        if not num:
            break
        parts.append(int(num))
        if len(parts) == 3:
            break
    if not parts:
        return None
    while len(parts) < 3:
        parts.append(0)
    return parts[0], parts[1], parts[2]


def version_is_newer(latest: str, installed: str) -> bool:
    """True when [latest] is a newer semver than [installed]."""
    a = parse_semver(latest)
    b = parse_semver(installed)
    if a is None or b is None:
        return False
    return a > b


def marketplace_update_path(config_dir: Path) -> str | None:
    """HACS/Marketplace page for this integration, if the repo is registered."""
    common_path = config_dir / ".storage" / "marketplace.common"
    repos_path = config_dir / ".storage" / "marketplace.repositories"
    try:
        common = json.loads(common_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    data = common.get("data") if isinstance(common, dict) else None
    ids = data.get("custom_repositories") if isinstance(data, dict) else None
    if not isinstance(ids, list) or not ids:
        return None
    try:
        repos_doc = json.loads(repos_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        repos_doc = {}
    repos = repos_doc.get("data") if isinstance(repos_doc, dict) else None
    if not isinstance(repos, dict):
        repos = {}
    for raw_id in ids:
        rid = str(raw_id).strip()
        if not rid:
            continue
        rec = repos.get(rid)
        if not isinstance(rec, dict):
            # Still a custom repo id; prefer this over the integrations fallback
            # only when we can confirm it is chain_smoker.
            continue
        domain = str(rec.get("domain") or "").strip()
        full = str(rec.get("full_name") or "").strip().lower()
        if domain == DOMAIN or full.endswith("/chain_smoker_home_assistant_integration"):
            return f"/marketplace/repository/{rid}"
    return None


def resolve_update_path(config_dir: Path | None) -> str:
    if config_dir is not None:
        found = marketplace_update_path(config_dir)
        if found:
            return found
    return FALLBACK_UPDATE_PATH


async def async_github_latest_tag(
    hass: HomeAssistant, *, refresh: bool = False
) -> str:
    store = hass.data.setdefault(DOMAIN, {})
    cache = store.get(_CACHE_KEY)
    now = time.monotonic()
    if (
        not refresh
        and isinstance(cache, dict)
        and now - float(cache.get("at") or 0) < GITHUB_CACHE_S
    ):
        return str(cache.get("tag") or "")
    session = async_get_clientsession(hass)
    tag = ""
    try:
        async with session.get(
            GITHUB_LATEST_URL,
            headers={
                "User-Agent": GITHUB_UA,
                "Accept": "application/vnd.github+json",
            },
            timeout=20,
        ) as resp:
            if resp.status == 200:
                data = await resp.json(content_type=None)
                if isinstance(data, dict):
                    tag = str(data.get("tag_name") or data.get("name") or "").strip()
            else:
                _LOGGER.debug("GitHub latest release status %s", resp.status)
    except Exception as err:  # noqa: BLE001
        _LOGGER.debug("GitHub latest release unreachable: %s", err)
        if isinstance(cache, dict):
            return str(cache.get("tag") or "")
        return ""
    store[_CACHE_KEY] = {"at": now, "tag": tag}
    return tag


def about_payload(
    *,
    installed: str,
    latest: str,
    update_path: str,
) -> dict[str, Any]:
    return {
        "installed": installed,
        "latest": latest,
        "update_available": version_is_newer(latest, installed),
        "update_path": update_path,
    }


async def async_integration_about(
    hass: HomeAssistant, *, refresh: bool = False
) -> dict[str, Any]:
    config_dir = Path(hass.config.config_dir)

    def _read_files() -> tuple[str, str]:
        # manifest.json and the marketplace .storage files: blocking reads.
        return read_installed_version(), resolve_update_path(config_dir)

    installed, path = await hass.async_add_executor_job(_read_files)
    latest = await async_github_latest_tag(hass, refresh=refresh)
    return about_payload(installed=installed, latest=latest, update_path=path)