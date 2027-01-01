#!/usr/bin/env python3
"""Exercise the controller with synthetic inputs. No child process or socket is permitted."""
from contextlib import ExitStack
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from xml.etree.ElementTree import Element, SubElement

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import pair_avd as test
import isolated_lab as lab


def forbidden(*args, **kwargs):
    raise AssertionError("offline test attempted an external operation")


def tree(*items):
    result = Element("hierarchy")
    for item in items:
        attributes = {"package": test.PACKAGE, "enabled": "true",
                      "clickable": "false", "bounds": "[10,20][90,40]"}
        attributes.update({"text": item} if isinstance(item, str) else item)
        SubElement(result, "node", attributes)
    return result


def action(label, **properties):
    return {"content-desc": label, "clickable": "true", **properties}


class Safety(unittest.TestCase):
    def test_only_supported_synthetic_guest_images(self):
        for api in (31, 32):
            receiver, sender = lab.guests(api)
            self.assertEqual(receiver, (api, "MSP" + str(api) + "LanA", 5678))
            self.assertEqual(sender, (35, "MSP35LanB", 5680))
        with self.assertRaises(lab.Unavailable):
            lab.guests(35)

    def test_only_distinct_direct_emulator_wifi_routes(self):
        source, target = "10.0.2.16", "10.0.2.17"
        good = f"{target} dev wlan0 src {source}"
        test.validate_route(good + " uid 2000\n    cache", source, target)
        for bad in ["", "127.0.0.1", "10.0.2.2", "10.0.2.15", "10.0.2.255",
                    "10.0.3.16", "10.0.2.016", "192.168.0.45", "localhost", "::1"]:
            self.assertFalse(test.valid_guest(bad))
        for text in ["", good.replace("wlan0", "eth0"), good.replace(source, target),
                     good.replace("dev", "via 10.0.2.1 dev"), good + " dev wlan0",
                     good.replace(" dev", "\n dev"), good.replace(target, source)]:
            with self.assertRaises(test.Failure):
                test.validate_route(text, source, target)
        with self.assertRaises(test.Failure):
            test.validate_route(good, source, source)

    def test_unreserved_server_or_serial_never_runs_adb(self):
        for serial, port in [("emulator-5678", 5037), ("emulator-5554", lab.SERVER),
                             ("physical", lab.SERVER), ("127.0.0.1:5681", lab.SERVER),
                             ("emulator-5679", lab.SERVER)]:
            args = SimpleNamespace(server=port, env={}, workers=[], emulator_sdk=HERE, receiver_api=32)
            with self.assertRaisesRegex(test.Failure, "unreserved"):
                test.Guest(args, serial)

    def test_missing_workers_rejected_before_connecting(self):
        args = SimpleNamespace(server=lab.SERVER, env={}, emulator_sdk=HERE, receiver_api=32,
                               workers=[SimpleNamespace(poll=lambda: None)] * 2)
        with self.assertRaisesRegex(test.Failure, "process lost"):
            test.Guest(args, "emulator-5678")

    def test_isolated_environment_has_no_inherited_credentials_or_proxy(self):
        build = test.ROOT / "build"
        build.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=build) as folder, patch.dict(os.environ, {
                "HTTP_PROXY": "test", "ADB_VENDOR_KEYS": "test", "ANDROID_SERIAL": "test",
                "ADB_SERVER_SOCKET": "test", "JAVA_TOOL_OPTIONS": "test"}):
            root = Path(folder)
            env = lab.isolated_env(root, HERE)
            for item in ["HTTP_PROXY", "ADB_VENDOR_KEYS", "ANDROID_SERIAL", "ADB_SERVER_SOCKET",
                         "JAVA_TOOL_OPTIONS", "ANDROID_PREFS_ROOT"]:
                self.assertNotIn(item, env)
            for key in ["HOME", "CFFIXED_USER_HOME", "ANDROID_AVD_HOME", "TMPDIR",
                        "ANDROID_USER_HOME", "ANDROID_EMULATOR_HOME", "XDG_RUNTIME_DIR"]:
                self.assertIn(root, Path(env[key]).parents)
                self.assertEqual(Path(env[key]).stat().st_mode & 0o077, 0)
            for key in ["ADB_USB", "ADB_EMU", "ADB_MDNS", "ADB_MDNS_AUTO_CONNECT",
                        "ADB_LOCAL_TRANSPORT_MAX_PORT"]:
                self.assertEqual(env[key], "0")
            self.assertEqual(env["ANDROID_ADB_SERVER_ADDRESS"], "127.0.0.1")
            self.assertNotEqual(env["ANDROID_ADB_SERVER_PORT"], "5037")

    def test_preexisting_receiver_aborts_before_install_or_uninstall(self):
        guest = SimpleNamespace(unchanged=lambda: None, call=forbidden,
                                shell=lambda *args: "package:" + test.PACKAGE)
        with self.assertRaisesRegex(test.Failure, "already installed"):
            with test.installed(guest, HERE / "missing"):
                forbidden()


class Screens(test.ReceiverUI):
    """No ADB or serialized transcript. An action requires an exact visible control."""
    def __init__(self, screens, focused=True):
        self.screens = iter(screens)
        self.taps = 0
        def tap(*words):
            if words != ("input", "tap", "50", "30"):
                forbidden()
            self.taps += 1
        super().__init__(SimpleNamespace(address="10.0.2.16", shell=tap))
        self.focused = lambda: focused

    def wait(self, condition, reason):
        screen = next(self.screens)
        test.require(condition(screen), reason)
        return screen


def comparison():
    digits = secrets.token_hex(8).upper()
    return " ".join(digits[i:i+4] for i in range(0, 16, 4))


class SyntheticPeer:
    ids = {"A": "ABA123", "B": "BAB987"}

    def __init__(self, client, allow, value):
        self.client, self.allow, self.value = client, allow, value

    def ask(self, message):
        if message == "PAIR " + self.client + " 30000":
            return "COMPARE"
        expected = ("ALLOW " if self.allow else "DECLINE ") + self.value.replace(" ", "")
        return "PROVED" if secrets.compare_digest(message, expected) else "INVALID"

    def read(self, timeout):
        return "PAIRED" if self.allow else "DECLINED"


class Decisions(unittest.TestCase):
    def test_video_requires_positive_render_telemetry(self):
        peer = object.__new__(test.Peer)
        for message in ["PONG", "DENIED", "RENDERED 60 0 77", "RENDERED 60 2001 0",
                        "RENDERED 60 9000 8", "RENDERED 144 2010 13"]:
            peer.ask = lambda *args, **kwargs: message
            with self.assertRaises(test.Failure):
                peer.video("B")

    def test_only_exact_visible_control_in_foreground_app(self):
        name = "无线配对"
        self.assertEqual(test.button(tree(action(name + "。连接同一 Wi-Fi")), name), (50, 30))
        for node in [name, action(name + "码"), action(name, enabled="false"),
                     action(name, package="system")]:
            self.assertIsNone(test.button(tree(node), name))
        for screen in [tree(action(name), action(name)),
                       tree(action(name, bounds="[0,0][0,0]"))]:
            with self.assertRaises(test.Failure):
                test.button(screen, name)
        ui = Screens([tree(action(name))], focused=False)
        with self.assertRaises(test.Failure):
            ui.choose(name)
        self.assertEqual(ui.taps, 0)

    def test_new_invitation_and_confirmation_never_reused(self):
        helper = SimpleNamespace(route_to=lambda guest: None)
        for which, allow in [("A", True), ("B", False)]:
            value = comparison()
            peer = SyntheticPeer(which, allow, value)
            title = "与 Mac · " + peer.ids[which] + " 配对"
            choice = action("一致，确认配对" if allow else "取消")
            first = [tree(action("添加电脑")), tree(action("无线配对")), tree("10.0.2.16:30000")]
            valid = tree(title, value, choice)
            ui = Screens(first + [valid, valid])
            ui.pair(helper, peer, which, allow)
            self.assertEqual(ui.taps, 3)
            for prompts in [[tree()], [tree(title + "x", value, choice)], [tree(title, choice)],
                            [tree(title, value, value, choice)], [tree(title, comparison(), choice)],
                            [valid, tree(title, comparison(), choice)], [valid, tree()]]:
                ui = Screens(first + prompts)
                with self.assertRaises(test.Failure):
                    ui.pair(helper, peer, which, allow)
                self.assertEqual(ui.taps, 2)

    def test_hosts_must_match_selection_history(self):
        a = action("连接 MacBook Air · " + SyntheticPeer.ids["A"])
        b = action("连接 Mac mini · " + SyntheticPeer.ids["B"])
        prefix = ["选择电脑", "已选择  ·  Wi-Fi"]
        Screens([tree(*prefix, a)]).hosts(SyntheticPeer, "A", False)
        Screens([tree(*prefix, b, a)]).hosts(SyntheticPeer, "B", True)
        for screen in [tree(*prefix, a, b), tree(*prefix, b), tree(*prefix, b, a, a),
                       tree(*prefix, b, a, "已选择"), tree("选择电脑", b, a)]:
            with self.assertRaises(test.Failure):
                Screens([screen]).hosts(SyntheticPeer, "B", True)

    def test_refusal_requires_live_pinned_host_before_and_after(self):
        peer = object.__new__(test.Peer)
        history = []
        def answer(message):
            history.append(message)
            return "PONG" if message == "PING B" else "DENIED"
        peer.ask = answer
        peer.selected("B")
        self.assertEqual(history, ["PING B", "PING A", "PING B"])
        for responses in [["PONG", "PONG"], ["DENIED"], ["PONG", "DENIED", "DENIED"],
                          ["PONG", "NOT_LISTENING"]]:
            pending = iter(responses)
            peer.ask = lambda message: next(pending)
            seconds = iter(range(0, 100, 10))
            with patch.object(test.time, "monotonic", lambda: next(seconds)), self.assertRaises(test.Failure):
                peer.selected("A")


if __name__ == "__main__":
    with ExitStack() as guards:
        for module, symbol in [(subprocess, "run"), (subprocess, "Popen"),
                               (socket, "socket"), (socket, "create_connection")]:
            guards.enter_context(patch.object(module, symbol, forbidden))
        unittest.main()
