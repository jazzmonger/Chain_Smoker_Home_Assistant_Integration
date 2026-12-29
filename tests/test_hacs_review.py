"""Guards for the HACS review fixes. These do not need Home Assistant installed."""

from __future__ import annotations

import ast
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPONENT = ROOT / "custom_components" / "chain_smoker"

MUTATING_WS = {
    "ws_send_cmd",
    "ws_recipes_save",
    "ws_recipes_delete",
    "ws_recipes_sync_catalog",
    "ws_recipes_deploy",
    "ws_notify_settings_set",
    "ws_alert_ack",
    "ws_portal_recipe_save",
    "ws_portal_recipe_duplicate",
    "ws_portal_recipe_delete",
    "ws_remove_grill",
}
READ_ONLY_WS = {
    "ws_list_grills",
    "ws_subscribe_live",
    "ws_unsubscribe_live",
    "ws_recipes_list",
    "ws_alert_targets",
    "ws_notify_settings_get",
    "ws_firmware_latest",
    "ws_all_temps",
    "ws_temp_history",
    "ws_portal_status",
    "ws_integration_about",
}


def _decorator_names(node: ast.FunctionDef | ast.AsyncFunctionDef) -> list[str]:
    names: list[str] = []
    for decorator in node.decorator_list:
        target = decorator.func if isinstance(decorator, ast.Call) else decorator
        if isinstance(target, ast.Attribute):
            names.append(target.attr)
    return names


class HacsReviewTests(unittest.TestCase):
    def test_marketplace_storage_is_gone(self) -> None:
        about = (COMPONENT / "integration_about.py").read_text(encoding="utf-8")
        self.assertNotIn("marketplace", about)
        self.assertNotIn(".storage", about)
        self.assertIn(
            "https://github.com/jazzmonger/Chain_Smoker_Home_Assistant_Integration",
            about,
        )
        self.assertIn("https://api.github.com/repos/jazzmonger/", about)

    def test_private_helpers_removed(self) -> None:
        self.assertFalse((COMPONENT / "dashboard_assets.py").exists())
        self.assertFalse((COMPONENT / "lovelace_compat.py").exists())
        self.assertFalse((ROOT / "brand" / "icon.png").exists())
        self.assertFalse((COMPONENT / "icon.png").exists())
        self.assertTrue((COMPONENT / "brand" / "icon.png").exists())
        blob = "\n".join(
            path.read_text(encoding="utf-8") for path in COMPONENT.glob("*.py")
        )
        for forbidden in (
            "_async_process_config",
            "DashboardsCollection",
            "LovelaceStorage",
            "InputSelectStorageCollection",
            "async_schedule_dashboard",
            "async_ensure_recipes_view",
            "DEFAULT_CREATE_DASHBOARD = True",
            "async_install_dashboard",
            "install_dashboard",
            "_AdminUser",
            "async_block_till_done",
            "lovelace/dashboards/create",
            "lovelace/config/save",
            "lovelace/dashboards/list",
            "lovelace/config",
        ):
            self.assertNotIn(forbidden, blob, forbidden)
        frontend_py = (COMPONENT / "frontend.py").read_text(encoding="utf-8")
        self.assertNotIn("lovelace/", frontend_py)
        self.assertNotIn("async_block_till_done", frontend_py)
        strategy_js = (
            COMPONENT / "frontend" / "chain-smoker-strategy.js"
        ).read_text(encoding="utf-8")
        self.assertNotIn("lovelace/dashboards/create", strategy_js)
        self.assertNotIn("lovelace/config/save", strategy_js)
        self.assertFalse((COMPONENT / "dashboard.py").exists())
        self.assertFalse((COMPONENT / "dashboard_template.py").exists())

    def test_password_selectors_and_zeroconf_default(self) -> None:
        flow = (COMPONENT / "config_flow.py").read_text(encoding="utf-8")
        self.assertEqual(flow.count("TextSelectorType.PASSWORD"), 3)
        self.assertIn("DEFAULT_LAN_MQTT_PASSWORD", flow)
        self.assertIn("self._password = DEFAULT_LAN_MQTT_PASSWORD", flow)

    def test_portal_entity_hides_email(self) -> None:
        source = (COMPONENT / "portal_entities.py").read_text(encoding="utf-8")
        self.assertNotIn('snap["email"]', source)
        self.assertNotIn('"account"', source)
        self.assertIn("signed_in", source)
        self.assertIn("signed_out", source)

    def test_panel_file_checks_use_executor(self) -> None:
        source = (COMPONENT / "panel.py").read_text(encoding="utf-8")
        self.assertEqual(source.count(".is_file()"), 1)
        self.assertEqual(source.count("_path_is_file"), 3)
        self.assertIn("return Path(path).is_file()", source)

    def test_websocket_admin_on_commands_only(self) -> None:
        tree = ast.parse((COMPONENT / "ws_api.py").read_text(encoding="utf-8"))
        found: dict[str, list[str]] = {}
        for child in ast.walk(tree):
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef)) and (
                child.name in MUTATING_WS or child.name in READ_ONLY_WS
            ):
                found[child.name] = _decorator_names(child)
        self.assertEqual(set(found), MUTATING_WS | READ_ONLY_WS)
        for name in MUTATING_WS:
            self.assertIn("require_admin", found[name], name)
        for name in READ_ONLY_WS:
            self.assertNotIn("require_admin", found[name], name)

    def test_dashboard_yaml_uses_public_service_and_select(self) -> None:
        views = json.loads(
            (COMPONENT / "lovelace_reference_views.json").read_text(encoding="utf-8")
        )
        blob = json.dumps(views)
        self.assertNotIn("input_select", blob)
        self.assertNotIn("script.chain_smoker_adjust_setpoint", blob)
        self.assertEqual(blob.count("chain_smoker.adjust_setpoint"), 2)
        self.assertIn("select.chain_smoker_ce9d64_dashboard_theme", blob)
        self.assertIn("custom:gauge-card-pro", blob)
        self.assertIn("custom:button-card", blob)
        self.assertIn("card_mod", blob)
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("```yaml", readme)
        self.assertIn("custom:gauge-card-pro", readme)
        self.assertIn("custom:button-card", readme)
        self.assertIn("card-mod", readme)
        self.assertIn("https://github.com/benjamin-dcs/gauge-card-pro", readme)
        self.assertIn("https://github.com/custom-cards/button-card", readme)
        self.assertIn("https://github.com/thomasloven/lovelace-card-mod", readme)
        self.assertIn("Raw configuration editor", readme)
        self.assertIn("ce9d64", readme)
        self.assertIn("chain_smoker.adjust_setpoint", readme)
        self.assertNotIn("chain_smoker.install_dashboard", readme)
        self.assertIn("Community dashboards", readme)
        self.assertIn("custom:chain-smoker", readme)
        self.assertIn("Settings → Dashboards → Add dashboard", readme)
        self.assertIn("Legacy card dashboard", readme)
        self.assertIn("full screen", readme)
        component_readme = (COMPONENT / "README.md").read_text(encoding="utf-8")
        self.assertNotIn("install_dashboard", component_readme)
        self.assertIn("custom:gauge-card-pro", component_readme)
        self.assertIn("Community dashboards", component_readme)
        self.assertIn("custom:chain-smoker", component_readme)
        self.assertIn("full-screen", component_readme)

    def test_manifest_and_release_metadata(self) -> None:
        manifest = json.loads((COMPONENT / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["version"], "2.5.40")
        self.assertNotIn("dependencies", manifest)
        self.assertIn("frontend", manifest["after_dependencies"])
        self.assertIn("http", manifest["after_dependencies"])
        self.assertIn("zeroconf", manifest["after_dependencies"])
        self.assertNotIn("script", manifest["after_dependencies"])
        self.assertNotIn("input_select", manifest["after_dependencies"])
        hacs = json.loads((ROOT / "hacs.json").read_text(encoding="utf-8"))
        self.assertTrue(hacs["zip_release"])
        self.assertEqual(hacs["filename"], "chain_smoker.zip")
        self.assertFalse(hacs["content_in_root"])
        workflows = sorted(path.name for path in (ROOT / ".github" / "workflows").iterdir())
        self.assertEqual(workflows, ["hassfest.yaml", "release.yaml", "validate.yaml"])
        validate = (ROOT / ".github" / "workflows" / "validate.yaml").read_text(encoding="utf-8")
        self.assertNotIn("ignore:", validate)
        release = (ROOT / ".github" / "workflows" / "release.yaml").read_text(encoding="utf-8")
        self.assertIn('flutter-version: "3.50.3"', release)
        self.assertIn("channel: stable", release)
        self.assertIn("apps/cst_1pot/scripts/build-ha-panel-web.sh", release)
        self.assertNotIn("pub upgrade", release)
        self.assertNotIn("--wasm", release)
        self.assertIn("chain_smoker.zip", release)
        self.assertIn('"*.*.*"', release)
        panel_script = (ROOT / "apps" / "cst_1pot" / "scripts" / "build-ha-panel-web.sh").read_text(
            encoding="utf-8"
        )
        self.assertIn('--base-href "/chain_smoker_panel/"', panel_script)
        self.assertIn("--no-web-resources-cdn", panel_script)
        self.assertIn("useLocalCanvasKit", panel_script)
        self.assertIn("canvaskit/canvaskit.wasm", panel_script)
        self.assertIn("lib/ha_panel_main.dart", panel_script)
        self.assertIn("esphome_link_ha_panel.dart", panel_script)
        self.assertIn("build_id.txt", panel_script)
        fonts = ROOT / "apps" / "cst_1pot" / "fonts"
        self.assertTrue((fonts / "Roboto-Regular.ttf").is_file())
        self.assertTrue((fonts / "Roboto-Medium.ttf").is_file())
        self.assertTrue((fonts / "Roboto-Bold.ttf").is_file())
        license_text = (fonts / "LICENSE.txt").read_text(encoding="utf-8")
        self.assertIn("Apache License", license_text)
        pubspec = (ROOT / "apps" / "cst_1pot" / "pubspec.yaml").read_text(encoding="utf-8")
        self.assertIn("family: Roboto", pubspec)
        self.assertIn("fonts/Roboto-Regular.ttf", pubspec)
        panel_py = (COMPONENT / "panel.py").read_text(encoding="utf-8")
        self.assertIn('mimetypes.add_type("application/wasm", ".wasm")', panel_py)
        self.assertIn("PANEL_STATIC_URL", panel_py)
        self.assertTrue(
            (ROOT / "apps" / "cst_1pot" / "scripts" / "build-ha-panel-web.sh").stat().st_mode
            & 0o111
        )

    def test_services_are_described(self) -> None:
        strings = json.loads((COMPONENT / "strings.json").read_text(encoding="utf-8"))
        english = json.loads(
            (COMPONENT / "translations" / "en.json").read_text(encoding="utf-8")
        )
        self.assertEqual(strings, english)
        self.assertIn("signed_in", strings["entity"]["sensor"]["portal_account"]["state"])
        self.assertIn("dashboard_theme", strings["entity"]["select"])
        self.assertNotIn("install_dashboard", strings["services"])
        self.assertIn("adjust_setpoint", strings["services"])
        self.assertNotIn("dashboard", strings.get("options", {}).get("step", {}))
        services = (COMPONENT / "services.yaml").read_text(encoding="utf-8")
        self.assertIn("adjust_setpoint:", services)
        self.assertNotIn("install_dashboard:", services)
        flow = (COMPONENT / "config_flow.py").read_text(encoding="utf-8")
        self.assertNotIn("async_step_dashboard", flow)
        self.assertNotIn("install_dashboard", flow)


if __name__ == "__main__":
    unittest.main()
