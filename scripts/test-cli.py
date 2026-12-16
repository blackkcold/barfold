"""Run the built CLI against a private JSON Lines peer, never the desktop app."""
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor


ROOT = Path(__file__).resolve().parents[1]
CLI = Path(sys.argv.pop(1)).absolute()
VERSION = (ROOT / "version.txt").read_text().strip()


class CLITests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.home = Path(tempfile.mkdtemp(dir=ROOT / ".build", prefix="ctl-"))
        path = str(cls.home / "control.sock")
        if len(os.fsencode(path)) >= 100:
            raise RuntimeError("Use a shorter checkout path for the macOS Unix socket")
        cls.peer = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        cls.addClassCleanup(cls.peer.close)
        cls.peer.bind(path)
        os.chmod(path, 0o600)
        cls.peer.listen()
        cls.peer.settimeout(0.02)
        cls.worker = ThreadPoolExecutor(max_workers=1)
        cls.addClassCleanup(cls.worker.shutdown)

    def invoke(self, code, *args, replies=(), offline=False, binary=CLI):
        # Use an explicit, nonempty support directory for every child, even
        # parser errors. No command here uses the CLI's `launch` entry point.
        home = self.home / "absent" if offline else self.home
        self.requests = []
        child = self.worker.submit(
            subprocess.run, [binary, *args], cwd=self.home,
            env={"BARFOLD_SUPPORT_DIR": str(home), "LANG": "en_US.UTF-8"},
            capture_output=True, text=True, timeout=5,
        )
        while not child.done():
            try:
                connection, _ = self.peer.accept()
            except socket.timeout:
                continue
            with connection:
                connection.settimeout(1)
                with connection.makefile("rb") as stream:
                    line = stream.readline(1_048_577)
                self.assertTrue(line.endswith(b"\n"))
                req = json.loads(line)
                self.assertTrue(req["id"])
                index = len(self.requests)
                self.requests.append(req)
                if index >= len(replies):
                    # End unexpected retries promptly. The count below still
                    # rejects them even if this terminates an old polling loop.
                    reply = {"data": {"state": "none", "job": {"state": "done"}}}
                else:
                    reply = replies[index]
                if callable(reply):
                    reply = reply(req)
                if isinstance(reply, dict):
                    envelope = {"id": req["id"], "command": req["command"],
                                "ok": True, "durationMs": 1, **reply}
                    reply = json.dumps(envelope).encode() + b"\n"
                try:
                    for chunk in ([reply] if isinstance(reply, bytes) else reply):
                        connection.sendall(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    # A client enforcing its deadline may already have left.
                    pass
        process = child.result()
        self.assertEqual(process.returncode, code, (args, process.stdout[:250], process.stderr[:250]))
        self.assertEqual(len(self.requests), len(replies), args)
        if "--human" in args or args[0] in ("--version", "-v", "--help"):
            return process.stdout, process.stderr
        self.assertEqual(process.stderr, "")
        return json.loads(process.stdout)

    def test_built_version(self):
        self.assertEqual(self.invoke(0, "--version")[0].strip(), "barfold " + VERSION)

    def test_helper_version_through_symlink(self):
        # Exercise the real bundle layout without starting or replacing an app.
        contents = self.home / "BarFold.app/Contents"
        helper = contents / "Helpers/barfold"
        helper.parent.mkdir(parents=True)
        (contents / "Resources").mkdir()
        (contents / "Resources/version.txt").write_text("8.7.6\n")
        shutil.copy2(CLI, helper)
        (self.home / "barfold").symlink_to(helper)
        self.assertEqual(self.invoke(0, "-v", binary=self.home / "barfold")[0].strip(), "barfold 8.7.6")

    def test_help_without_app(self):
        self.assertIn("showMenu", self.invoke(0, "--help")[0])

    def test_usage_does_not_connect(self):
        for args in [("unknown",), ("wait", "wrong"), ("panel", "activate", "a", "--intent", "menu")]:
            with self.subTest(args=args):
                self.assertEqual(self.invoke(2, *args)["error"]["code"], "usage")

    def test_invalid_timeouts_do_not_dispatch(self):
        for value in [(), ("bad",), ("0",), ("-1",), ("nan",)]:
            with self.subTest(value=value):
                self.assertEqual(self.invoke(2, "status", "--timeout", *value)["error"]["code"], "usage")

    def test_offline(self):
        self.assertEqual(self.invoke(3, "status", "--json", offline=True)["error"]["code"], "app_unavailable")

    def test_json_and_request_mapping(self):
        for args, command in [
            (("ping",), "ping"), (("probe",), "probe"), (("collapse",), "collapse"),
            (("expand",), "expand"), (("toggle",), "toggle"), (("panel", "hold"), "panel.hold"),
            (("panel", "items"), "panel.items"), (("settings", "get"), "settings.get"),
        ]:
            with self.subTest(command=command):
                data = {"test": command, "flag": False}
                self.assertEqual(self.invoke(0, *args, "--json", replies=[{"data": data}]), data)
                self.assertEqual(self.requests[0]["command"], command)
                self.assertNotIn("arguments", self.requests[0])

    def test_human_error_uses_stderr(self):
        out, err = self.invoke(4, "collapse", "--human", replies=[failure("conflict")])
        self.assertEqual(out, "")
        self.assertIn("test refusal", err)

    def test_application_errors(self):
        for code, status in [("invalid_argument", 2), ("app_unavailable", 3),
                             ("conflict", 4), ("permission_denied", 4), ("timeout", 5)]:
            with self.subTest(code=code):
                response = self.invoke(status, "status", replies=[failure(code)])
                self.assertEqual(response["error"]["code"], code)
                self.assertFalse(response["ok"])

    def test_diagnostic_verdict(self):
        for cmd in ("doctor", "selftest"):
            for ok in (True, False):
                with self.subTest(cmd=cmd, ok=ok):
                    data = {"ok": ok, "checks": []}
                    self.assertEqual(self.invoke(0 if ok else 4, cmd, replies=[{"data": data}]), data)

    def test_missing_diagnostic_verdict_is_not_a_pass(self):
        self.invoke(4, "doctor", replies=[{"data": {"checks": []}}])

    def test_invalid_json_is_not_an_offline_app(self):
        self.invoke(4, "status", replies=[b"not JSON\n"])

    def test_mismatched_envelope_is_rejected(self):
        for mismatch in [{"id": "wrong"}, {"command": "toggle"}]:
            with self.subTest(mismatch=mismatch):
                self.invoke(4, "status", replies=[{"data": {"collapsed": True}, **mismatch}])

    def test_wait_requires_state_and_settled_layout(self):
        pending = {"collapsed": True, "layoutSettled": False}
        wrong = {"collapsed": False, "layoutSettled": True}
        ready = {"collapsed": True, "layoutSettled": True}
        result = self.invoke(0, "wait", "collapsed", "--timeout", "1500",
                             replies=[{"data": data} for data in (pending, wrong, ready)])
        self.assertEqual(result, ready)
        self.assertEqual([r["command"] for r in self.requests], ["status"] * 3)

    def test_wait_does_not_accept_late_success(self):
        result = self.invoke(5, "wait", "expanded", "--timeout", "300", replies=[
            {"data": {"collapsed": True, "layoutSettled": True}},
            delayed({"data": {"collapsed": False, "layoutSettled": True}}),
        ])
        self.assertEqual(result["error"]["code"], "timeout")

    def test_explicit_socket_timeout(self):
        result = self.invoke(5, "status", "--timeout", "100", replies=[delayed({"data": {}})])
        self.assertEqual(result["error"]["code"], "timeout")

    def test_slow_partial_reply_cannot_extend_timeout(self):
        def fragments(req):
            data = json.dumps({"id": req["id"], "command": "status", "ok": True, "data": {}}).encode()
            yield data[:1]
            time.sleep(0.12)
            yield data[1:]
            time.sleep(0.12)
            yield b"\n"

        self.invoke(5, "status", "--timeout", "180", replies=[fragments])

    def test_unterminated_response_is_not_a_complete_json_line(self):
        def incomplete(req):
            return json.dumps({"id": req["id"], "command": "status", "ok": True, "data": {}}).encode()

        self.invoke(4, "status", replies=[incomplete])

    def test_fragmented_json_line(self):
        def fragments(req):
            data = json.dumps({"id": req["id"], "command": "status", "ok": True,
                               "data": {"collapsed": True}}).encode()
            return [data[:20], data[20:], b"\n"]

        self.assertTrue(self.invoke(0, "status", replies=[fragments])["collapsed"])

    def test_buffered_reply_survives_peer_close(self):
        # Larger than a receive buffer: macOS may already have closed the
        # peer by the time the client needs the rest of the response.
        data = {"text": "a" * 32_768}
        self.assertEqual(self.invoke(0, "status", replies=[{"data": data}]), data)

    def test_oversized_json_line_is_rejected(self):
        self.invoke(4, "status", replies=[{"data": {"text": "x" * 1_048_576}}])

    def test_malformed_panel_action_query_does_not_fetch_the_latest_action(self):
        for args in [("--id",), ("--id", ""), ("--other", "id")]:
            with self.subTest(args=args):
                self.invoke(2, "panel", "action", *args)

    def test_panel_action_scoped_query(self):
        result = self.invoke(0, "panel", "action", "--id", "req-a", replies=[{"data": {"state": "none"}}])
        self.assertEqual(result["state"], "none")
        self.assertEqual(self.requests[0]["arguments"], {"id": "req-a"})

    def test_panel_menu_uses_one_activation_and_polls_the_same_id(self):
        def record(req):
            return action_record(req["arguments"]["id"], outcome("sent"))

        result = self.invoke(0, *MENU, replies=[activation, record])
        self.assertEqual(result["action"], "AXShowMenu")
        start, poll = self.requests
        self.assertEqual(start["command"], "panel.activate")
        self.assertEqual(start["arguments"], {"item": "icon-a", "intent": "showMenu"})
        self.assertEqual(poll["command"], "panel.action")
        self.assertEqual(poll["arguments"], {"id": start["id"]})

    def test_panel_refusal_never_retries(self):
        result = self.invoke(4, *MENU, replies=[failure("showMenuUnsupported")])
        self.assertEqual(result["error"]["code"], "showMenuUnsupported")

    def test_panel_send_outcomes(self):
        for send, status in [("notSent", 4), ("maybeSent", 0)]:
            with self.subTest(send=send):
                def done(req):
                    return action_record(req["arguments"]["id"], outcome(send))

                self.assertEqual(self.invoke(status, *MENU, replies=[activation, done])["send"], send)

    def test_missing_or_foreign_action_is_not_success(self):
        for wrong_id, result in [(False, None), (True, outcome("sent")), (False, {"refused": False})]:
            with self.subTest(wrong_id=wrong_id, result=result):
                def done(req):
                    return action_record("other" if wrong_id else req["arguments"]["id"], result)

                self.invoke(4, *MENU, replies=[activation, done])

    def test_panel_poll_errors_are_not_timeouts(self):
        result = self.invoke(4, *MENU, replies=[activation, failure("conflict")])
        self.assertEqual(result["error"]["code"], "conflict")

    def test_panel_explicit_budget_includes_polling(self):
        def late(req):
            return delayed(action_record(req["arguments"]["id"], outcome("sent")))(req)

        self.invoke(5, *MENU, "--timeout", "200", replies=[activation, late])

    def test_panel_mismatched_activation_ack_is_rejected(self):
        self.invoke(4, *MENU, replies=[{"data": {"id": "other", "started": True,
                                                "itemID": "icon-a", "intent": "showMenu"}}])

    def test_panel_lost_action_record_is_not_a_timeout(self):
        self.invoke(4, *MENU, replies=[activation, {"data": {"state": "none"}}])

    def test_panel_action_rejects_another_item_or_intent(self):
        for changed in [{"itemID": "different-icon"}, {"intent": "press"}]:
            with self.subTest(changed=changed):
                def done(req):
                    report = action_record(req["arguments"]["id"], outcome("sent"))
                    report["data"].update(changed)
                    return report

                self.invoke(4, *MENU, replies=[activation, done])

    def test_panel_action_running_then_refused(self):
        def running(req):
            report = action_record(req["arguments"]["id"], None)
            report["data"]["state"] = "running"
            return report

        def refused(req):
            return action_record(req["arguments"]["id"], {
                "refused": True, "code": "showMenuUnsupported", "message": "no action",
            })

        result = self.invoke(4, *MENU, replies=[activation, running, refused])
        self.assertTrue(result["refused"])
        self.assertEqual([r["command"] for r in self.requests], ["panel.activate", "panel.action", "panel.action"])

    def test_undo_job_error_is_not_ignored(self):
        start = {"data": {"started": True, "job": {"id": "job-a", "state": "running"}}}
        result = self.invoke(4, "items", "undo", replies=[start, failure("conflict")])
        self.assertEqual(result["error"]["code"], "conflict")

    def test_foreign_job_is_not_success(self):
        start = {"data": {"started": True, "job": {"id": "job-a", "state": "running"}}}
        self.invoke(4, "items", "undo", replies=[
            start, {"data": {"job": {"id": "job-b", "state": "done"}}},
        ])

    def test_job_poll_respects_short_explicit_budget(self):
        self.invoke(5, "items", "undo", "--timeout", "120",
                    replies=[{"data": {"started": True, "job": {"id": "job-a", "state": "running"}}}])

    def test_move_job_is_only_requested_once(self):
        start = {"data": {"started": True, "job": {"id": "job-a", "state": "running"}}}
        done = {"data": {"job": {"id": "job-a", "state": "done", "completed": 1, "planned": 1}}}
        result = self.invoke(0, "items", "move", "icon-a", "--group", "hidden", replies=[start, done])
        self.assertEqual(result["completed"], 1)
        self.assertEqual([r["command"] for r in self.requests], ["items.move", "items.job"])
        self.assertEqual(self.requests[1]["arguments"], {"id": "job-a"})


MENU = ("panel", "activate", "icon-a", "--intent", "showMenu")


def activation(req):
    return {"data": {"id": req["id"], "started": True, "itemID": "icon-a", "intent": "showMenu"}}


def action_record(request_id, result):
    return {"data": {"id": request_id, "state": "done", "itemID": "icon-a", "intent": "showMenu",
                     "elapsedMs": 1, "surfaceHold": True, "result": result}}


def outcome(send):
    return {"refused": False, "intent": "showMenu", "transport": "axAction",
            "action": "AXShowMenu", "send": send, "surfaceHold": send != "notSent"}


def failure(code):
    return {"ok": False, "error": {"code": code, "message": "test refusal"}}


def delayed(reply):
    def respond(_):
        time.sleep(0.26)
        return reply
    return respond


if __name__ == "__main__":
    unittest.main(verbosity=2)
