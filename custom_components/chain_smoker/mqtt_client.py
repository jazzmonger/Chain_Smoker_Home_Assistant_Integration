"""Dedicated MQTT 3.1.1 client to the broker on the controller (LAN)."""

from __future__ import annotations

import asyncio
import json
import logging
import ssl
import threading
import time
from collections.abc import Awaitable, Callable
from typing import Any

import paho.mqtt.client as mqtt

from .const import (
    ALERT_TOPIC,
    CMD_TOPIC,
    DEFAULT_LAN_MQTT_PASSWORD,
    DEFAULT_LAN_MQTT_PORT,
    DEFAULT_LAN_MQTT_USERNAME,
    LIVE_TOPIC,
    MQTT_CLIENT_ID,
    MQTT_KEEPALIVE_S,
    MQTT_PROBE_CLIENT_ID,
    MQTT_RECONNECT_MAX_S,
    MQTT_RECONNECT_MIN_S,
    MQTT_SUPERVISOR_INTERVAL_S,
)

_LOGGER = logging.getLogger(__name__)

OnMessage = Callable[[dict[str, Any]], Awaitable[None] | None]
OnAlert = Callable[[dict[str, Any]], Awaitable[None] | None]
OnConnected = Callable[[bool], Awaitable[None] | None]

_TASK_SUPERVISOR = "chain_smoker_mqtt_supervisor"
_TASK_RECOVER = "chain_smoker_mqtt_recover"
_TASK_DELIVER = "chain_smoker_mqtt_deliver"
_TASK_NOTIFY = "chain_smoker_mqtt_notify"


def _schedule_hass_task(hass, coro) -> asyncio.Task:
    """Long-lived MQTT loops must not block HA bootstrap."""
    if hasattr(hass, "async_create_background_task"):
        return hass.async_create_background_task(coro, _TASK_SUPERVISOR)
    return hass.async_create_task(coro)


def _schedule_notify(hass, coro) -> None:
    name = _TASK_NOTIFY
    if hasattr(hass, "async_create_background_task"):
        hass.async_create_background_task(coro, name)
    else:
        hass.async_create_task(coro)


def _schedule_recover(hass, coro) -> None:
    if hasattr(hass, "async_create_background_task"):
        hass.async_create_background_task(coro, _TASK_RECOVER)
    else:
        hass.async_create_task(coro)


def _mqtt_rc(reason_code: Any) -> int:
    """Connect/disconnect reason code (paho 2.x uses ReasonCode objects)."""
    value = getattr(reason_code, "value", reason_code)
    try:
        return int(value)
    except (TypeError, ValueError):
        return -1


def _make_mqtt_client(client_id: str, *, clean_session: bool = False) -> mqtt.Client:
    """Build a Client compatible with paho 2.1+ (HA 2026.11) and older test envs."""
    try:
        from paho.mqtt.enums import CallbackAPIVersion

        return mqtt.Client(
            callback_api_version=CallbackAPIVersion.VERSION1,
            client_id=client_id,
            clean_session=clean_session,
            protocol=mqtt.MQTTv311,
        )
    except ImportError:
        return mqtt.Client(client_id=client_id, protocol=mqtt.MQTTv311)


class ChainSmokerMqttClient:
    """Supervised paho client: survives network-thread death and reconnects with backoff."""

    def __init__(
        self,
        hass,
        host: str,
        port: int,
        username: str,
        password: str,
        *,
        use_tls: bool = False,
        verify_tls: bool = True,
        on_message: OnMessage,
        on_alert: OnAlert | None = None,
        on_connected: OnConnected | None = None,
    ) -> None:
        self._hass = hass
        self._host = host.strip()
        self._port = port
        self._username = username
        self._password = password
        self._use_tls = use_tls
        self._verify_tls = verify_tls
        self._on_message = on_message
        self._on_alert = on_alert
        self._on_connected = on_connected
        self._client_id = MQTT_CLIENT_ID
        self._client = self._build_client()
        self._started = False
        self._session_up = False
        self._recovering = False
        self._backoff = MQTT_RECONNECT_MIN_S
        self._supervisor_task: asyncio.Task | None = None
        self._supervisor_scheduled = False
        self._send_lock = asyncio.Lock()
        self._prev_excepthook = threading.excepthook

    def _build_client(self) -> mqtt.Client:
        client = _make_mqtt_client(self._client_id, clean_session=False)
        client.username_pw_set(self._username, self._password)
        if self._use_tls:
            ctx = ssl.create_default_context()
            if not self._verify_tls:
                ctx.check_hostname = False
                ctx.verify_mode = ssl.CERT_NONE
            client.tls_set_context(ctx)
        client.on_connect = self._on_connect_cb
        client.on_disconnect = self._on_disconnect_cb
        client.on_message = self._on_message_cb
        return client

    def _paho_thread_alive(self) -> bool:
        thread = getattr(self._client, "_thread", None)
        return thread is not None and thread.is_alive()

    @property
    def worker_thread_alive(self) -> bool:
        return self._paho_thread_alive()

    @property
    def session_ok(self) -> bool:
        """True when the network thread is running and MQTT session is up."""
        if not self._session_up or not self._started:
            return False
        if not self._paho_thread_alive():
            return False
        try:
            return bool(self._client.is_connected())
        except Exception:  # noqa: BLE001
            return False

    @property
    def connected(self) -> bool:
        """Backward-compatible alias for session_ok."""
        return self.session_ok

    def _install_excepthook(self) -> None:
        prior = self._prev_excepthook
        client_id = self._client_id

        def hook(args: threading.ExceptHookArgs) -> None:
            name = args.thread.name if args.thread else ""
            if client_id in name or "paho-mqtt-client" in name:
                exc = args.exc_type.__name__ if args.exc_type else "error"
                _LOGGER.error(
                    "Uncaught exception in MQTT network thread (%s): %s",
                    name,
                    exc,
                    exc_info=(args.exc_type, args.exc_value, args.exc_traceback),
                )
                self._session_up = False
                self._hass.loop.call_soon_threadsafe(
                    lambda: _schedule_recover(
                        self._hass, self._async_recover(f"thread:{exc}")
                    )
                )
            if prior is not None:
                prior(args)

        threading.excepthook = hook

    def _restore_excepthook(self) -> None:
        threading.excepthook = self._prev_excepthook

    def _schedule_supervisor(self) -> None:
        if (
            self._supervisor_scheduled
            or self._supervisor_task is not None
            or not self._started
        ):
            return
        self._supervisor_scheduled = True
        self._supervisor_task = _schedule_hass_task(
            self._hass, self._supervisor_loop()
        )

    def start(self) -> None:
        if self._started:
            return
        self._started = True
        self._install_excepthook()
        self._connect_sync()

    def _connect_sync(self) -> None:
        self._client.connect_async(self._host, self._port, keepalive=MQTT_KEEPALIVE_S)
        self._client.loop_start()
        _LOGGER.info(
            "MQTT connect scheduled to %s:%s (client_id=%s keepalive=%ss)",
            self._host,
            self._port,
            self._client_id,
            MQTT_KEEPALIVE_S,
        )

    async def stop(self) -> None:
        self._started = False
        self._session_up = False
        if self._supervisor_task is not None:
            self._supervisor_task.cancel()
            try:
                await self._supervisor_task
            except asyncio.CancelledError:
                pass
            self._supervisor_task = None
        self._restore_excepthook()
        await self._hass.async_add_executor_job(self._teardown_sync)
        await self._notify_connected(False)

    def _teardown_sync(self) -> None:
        try:
            self._client.loop_stop()
        except Exception:  # noqa: BLE001
            pass
        try:
            self._client.disconnect()
        except Exception:  # noqa: BLE001
            pass

    async def publish_command(self, payload: dict[str, Any]) -> None:
        body = json.dumps(payload)

        def _publish() -> None:
            info = self._client.publish(CMD_TOPIC, body, qos=0, retain=False)
            info.wait_for_publish(timeout=10)

        async with self._send_lock:
            if not self.session_ok:
                raise ConnectionError("MQTT not connected")
            await self._hass.async_add_executor_job(_publish)

    async def reconfigure(
        self,
        *,
        host: str | None = None,
        port: int | None = None,
        username: str | None = None,
        password: str | None = None,
        use_tls: bool | None = None,
    ) -> None:
        if host is not None:
            self._host = host.strip()
        if port is not None:
            self._port = port
        if username is not None:
            self._username = username
        if password is not None:
            self._password = password
        if use_tls is not None:
            self._use_tls = use_tls
        await self._async_recover("reconfigure")

    async def _supervisor_loop(self) -> None:
        while self._started:
            try:
                await asyncio.sleep(MQTT_SUPERVISOR_INTERVAL_S)
            except asyncio.CancelledError:
                return
            if not self._started or self._recovering:
                continue
            if not self._paho_thread_alive():
                await self._async_recover("watchdog_thread_dead")

    async def _async_recover(self, reason: str) -> None:
        if not self._started or self._recovering:
            return
        self._recovering = True
        self._session_up = False
        try:
            _LOGGER.warning(
                "LAN MQTT recover (%s) %s:%s backoff=%ss",
                reason,
                self._host,
                self._port,
                self._backoff,
            )
            await self._notify_connected(False)
            await self._hass.async_add_executor_job(self._teardown_sync)
            await asyncio.sleep(self._backoff)
            if not self._started:
                return
            self._backoff = min(self._backoff * 2, MQTT_RECONNECT_MAX_S)
            self._supervisor_scheduled = False
            self._supervisor_task = None
            self._client = self._build_client()
            await self._hass.async_add_executor_job(self._connect_sync)
        except Exception as err:  # noqa: BLE001
            _LOGGER.error("MQTT recover failed: %s", err)
        finally:
            self._recovering = False

    async def _notify_connected(self, connected: bool) -> None:
        if self._on_connected is None:
            return
        result = self._on_connected(connected)
        if asyncio.iscoroutine(result):
            await result

    def _on_connect_cb(
        self,
        _client: mqtt.Client,
        _userdata: Any,
        _flags: dict[str, int],
        rc: Any,
    ) -> None:
        code = _mqtt_rc(rc)
        if code != 0:
            _LOGGER.warning(
                "MQTT connect rejected host=%s port=%s rc=%s",
                self._host,
                self._port,
                code,
            )
            self._session_up = False
            self._hass.loop.call_soon_threadsafe(
                lambda: _schedule_notify(
                    self._hass, self._notify_connected(False)
                )
            )
            return
        self._backoff = MQTT_RECONNECT_MIN_S
        self._session_up = True
        _LOGGER.info(
            "MQTT connected host=%s port=%s (client_id=%s)",
            self._host,
            self._port,
            self._client_id,
        )
        _client.subscribe(LIVE_TOPIC, qos=0)
        if self._on_alert is not None:
            _client.subscribe(ALERT_TOPIC, qos=0)
        self._hass.loop.call_soon_threadsafe(
            lambda: _schedule_notify(self._hass, self._notify_connected(True))
        )

    def _on_disconnect_cb(
        self,
        _client: mqtt.Client,
        _userdata: Any,
        rc: Any,
        *_args: Any,
        **_kwargs: Any,
    ) -> None:
        code = _mqtt_rc(rc)
        self._session_up = False
        if code != 0:
            _LOGGER.warning("MQTT disconnect host=%s rc=%s", self._host, code)
        else:
            _LOGGER.info("MQTT disconnected host=%s", self._host)
        self._hass.loop.call_soon_threadsafe(
            lambda: _schedule_notify(self._hass, self._notify_connected(False))
        )

    def _on_message_cb(
        self,
        _client: mqtt.Client,
        _userdata: Any,
        msg: mqtt.MQTTMessage,
    ) -> None:
        try:
            text = msg.payload.decode("utf-8")
            raw = json.loads(text)
        except (UnicodeDecodeError, json.JSONDecodeError):
            _LOGGER.debug("Ignoring non-JSON MQTT payload on %s", msg.topic)
            return
        if not isinstance(raw, dict):
            return

        topic = getattr(msg, "topic", "") or ""

        if topic == ALERT_TOPIC and self._on_alert is not None:
            handler = self._on_alert
        else:
            handler = self._on_message

        async def _deliver() -> None:
            result = handler(raw)
            if asyncio.iscoroutine(result):
                await result

        def _enqueue() -> None:
            self._schedule_supervisor()
            if hasattr(self._hass, "async_create_background_task"):
                self._hass.async_create_background_task(_deliver(), _TASK_DELIVER)
            else:
                self._hass.async_create_task(_deliver())

        self._hass.loop.call_soon_threadsafe(_enqueue)


async def probe_device_id(
    hass,
    host: str,
    port: int,
    username: str,
    password: str,
    *,
    use_tls: bool = False,
    verify_tls: bool = True,
    timeout: float = 8.0,
) -> str | None:
    """Subscribe to cst/live once and return device_id from first JSON snapshot."""

    outcome: dict[str, str | None] = {"device_id": None}

    def on_connect(
        client: mqtt.Client,
        _userdata: Any,
        _flags: dict[str, int],
        rc: Any,
        *_args: Any,
        **_kwargs: Any,
    ) -> None:
        if _mqtt_rc(rc) != 0:
            return
        client.subscribe(LIVE_TOPIC, qos=0)

    def on_message(
        _client: mqtt.Client,
        _userdata: Any,
        msg: mqtt.MQTTMessage,
    ) -> None:
        if outcome["device_id"] is not None:
            return
        try:
            data = json.loads(msg.payload.decode("utf-8"))
            if isinstance(data, dict):
                did = data.get("device_id")
                if did:
                    outcome["device_id"] = str(did)
        except (UnicodeDecodeError, json.JSONDecodeError, TypeError):
            pass

    client = _make_mqtt_client(MQTT_PROBE_CLIENT_ID, clean_session=True)
    client.username_pw_set(username, password)
    if use_tls:
        ctx = ssl.create_default_context()
        if not verify_tls:
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE
        client.tls_set_context(ctx)
    client.on_connect = on_connect
    client.on_message = on_message

    def run_probe() -> None:
        # Read on this thread the whole time, then disconnect after one snapshot.
        # loop_start() left the socket unread and the broker counted every live
        # publish as a drop.
        try:
            client.connect(host.strip(), port, keepalive=MQTT_KEEPALIVE_S)
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline and outcome["device_id"] is None:
                client.loop(timeout=0.2)
        except OSError as err:
            _LOGGER.debug("MQTT probe connect failed: %s", err)
        finally:
            try:
                client.disconnect()
                client.loop(timeout=0.1)
            except Exception:  # noqa: BLE001
                pass

    await hass.async_add_executor_job(run_probe)
    return outcome["device_id"]
