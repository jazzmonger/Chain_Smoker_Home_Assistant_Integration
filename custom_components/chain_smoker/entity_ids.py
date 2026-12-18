"""Stable Chain Smoker entity_id naming (per controller hex suffix)."""

from __future__ import annotations

import re

_HEX_SUFFIX_RE = re.compile(r"^[0-9a-f]{6}$", re.IGNORECASE)


def controller_hex_suffix(device_id: str) -> str:
    """Six hex chars from device_id (e.g. cst1pot-ce9d64 -> ce9d64)."""
    device_id = (device_id or "").strip()
    if "-" in device_id:
        tail = device_id.rsplit("-", 1)[-1].lower()
        if _HEX_SUFFIX_RE.match(tail):
            return tail
    hex_run = re.findall(r"[0-9a-f]{6}", device_id.lower())
    if hex_run:
        return hex_run[-1]
  # last resort: slug
    slug = re.sub(r"[^0-9a-f]", "", device_id.lower())
    if len(slug) >= 6:
        return slug[-6:]
    return slug or "000000"


def entity_object_id(device_id: str, entity_key: str) -> str:
    """Object id segment (without domain)."""
    suffix = controller_hex_suffix(device_id)
    return f"chain_smoker_{suffix}_{entity_key}"


def format_entity_id(domain: str, device_id: str, entity_key: str) -> str:
    """Full entity_id: domain.chain_smoker_XXXXXX_entity_key."""
    return f"{domain}.{entity_object_id(device_id, entity_key)}"


def entity_key_from_unique_id(device_id: str, unique_id: str | None) -> str | None:
    """Parse description key from unique_id {device_id}_{key}."""
    if not unique_id:
        return None
    prefix = f"{device_id}_"
    if not unique_id.startswith(prefix):
        return None
    return unique_id[len(prefix) :]


def dashboard_theme_entity_id(hex_suffix: str) -> str:
    """Select entity that stores Modern vs Classic for one controller dashboard."""
    return f"select.chain_smoker_{hex_suffix.lower()}_dashboard_theme"


def dashboard_url_path(device_id: str) -> str:
    """Per-controller Lovelace url_path (must contain a hyphen)."""
    return f"cs-{controller_hex_suffix(device_id)}"


def dashboard_sidebar_title(display_name: str) -> str:
    """Sidebar label CS-<controller name>."""
    name = (display_name or "").strip() or "Controller"
    return f"CS-{name}"


# Jeff / user dashboards — never modify or delete via this integration.
LEGACY_DASHBOARD_URL_PATHS = frozenset({"chain-smoker", "chain-smoker-technology"})
