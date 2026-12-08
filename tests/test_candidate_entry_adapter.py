#!/usr/bin/env python3
"""Candidate handoff transport boundary and mutation-order fixtures."""
import copy
import io
import json
import unittest
import zipfile
from urllib.error import HTTPError
from email.message import Message
from unittest.mock import patch

from test_candidate_entry import A, B, C, D, intent, gate
import candidate_entry as entry
from candidate_entry_policy import Blocked, candidate_message


class FakeApi:
    def __init__(self):
        self.events = []
        self.ref = None
        self.runs = []
        self.fail_dispatch = None
        self.created_commit = None

    def post(self, endpoint, body):
        self.events.append((endpoint, copy.deepcopy(body)))
        if endpoint == "git/commits":
            # Reproduce the actual REST readback observed in the live test.
            self.created_commit = {"sha": D, "tree": {"sha": body["tree"]},
                                   "parents": [{"sha": p} for p in body["parents"]],
                                   "message": body["message"].removesuffix("\n")}
            return {"sha": D}
        if endpoint == "git/refs":
            self.ref = body["sha"]
            return {"ref": body["ref"]}
        if endpoint.endswith("/dispatches") and self.fail_dispatch is not None:
            raise entry.ApiError("POST", self.fail_dispatch)
        return None


class AdapterTests(unittest.TestCase):
    def execute(self, api, state=None, stale_after=None):
        i, g = intent(), gate()
        ctx = entry.Context(api, i, {}, state or entry.initial_state(), {"id": 10, "run_attempt": 1}, A)
        calls = 0

        def refresh(c):
            nonlocal calls
            calls += 1
            if stale_after is not None and calls >= stale_after:
                raise Blocked("main or Work advanced")
            return api.ref

        def save(c, new, result, reason):
            self.assertEqual(result, "PASS")
            api.events.append(("ledger", copy.deepcopy(new)))
            c.state = copy.deepcopy(new)

        with patch.object(entry, "refresh", side_effect=refresh), \
             patch.object(entry, "save_state", side_effect=save), \
             patch.object(entry, "commit", side_effect=lambda *a: copy.deepcopy(api.created_commit)), \
             patch.object(entry, "preflight_runs", side_effect=lambda *a: list(api.runs)):
            try:
                result = entry.publish(ctx, g)
            except Blocked as exc:
                result = exc
        return ctx, result

    def test_exact_mutation_order(self):
        api = FakeApi()
        ctx, result = self.execute(api)
        self.assertEqual(result["result"], "DISPATCHED")
        self.assertEqual(ctx.state["dispatch"], "ACCEPTED")
        self.assertEqual([x[0] for x in api.events], [
            "git/commits", "ledger", "git/refs", "ledger",
            "actions/workflows/candidate-preflight.yml/dispatches", "ledger"])
        self.assertEqual(api.events[0][1]["message"], api.created_commit["message"])
        self.assertFalse(api.created_commit["message"].endswith("\n"))
        self.assertEqual(api.events[1][1]["candidateSha"], D)
        self.assertEqual(api.events[3][1]["dispatch"], "REQUESTING")
        self.assertEqual(api.events[4][1]["inputs"], {"candidate_sha": D})

    def test_repeated_event_observes_existing_run(self):
        api = FakeApi()
        ctx, _ = self.execute(api)
        api.runs = [99]
        api.events.clear()
        _, result = self.execute(api, ctx.state)
        self.assertEqual(result["candidateRunId"], 99)
        self.assertEqual(api.events, [])

    def test_failed_dispatch_never_blindly_retried(self):
        api = FakeApi()
        api.fail_dispatch = 403
        ctx, result = self.execute(api)
        self.assertIsInstance(result, Blocked)
        self.assertEqual(ctx.state["dispatch"], "FAILED")
        api.events.clear()
        _, result = self.execute(api, ctx.state)
        self.assertIsInstance(result, Blocked)
        self.assertEqual(api.events, [])

    def test_advanced_refs_block_before_exposure(self):
        api = FakeApi()
        ctx, result = self.execute(api, stale_after=2)
        self.assertIsInstance(result, Blocked)
        self.assertIsNone(api.ref)
        self.assertEqual([x[0] for x in api.events], ["git/commits", "ledger"])

    def test_stale_after_exposure_blocks_dispatch(self):
        api = FakeApi()
        ctx, result = self.execute(api, stale_after=4)
        self.assertIsInstance(result, Blocked)
        self.assertEqual(ctx.state["dispatch"], "REQUESTING")
        self.assertFalse(any(x[0].endswith("/dispatches") for x in api.events))

    def test_ledger_roundtrip_and_duplicate_marker(self):
        i = intent()
        body = "LBS_RELEASE_INTENT="+json.dumps(i)+"\n"+entry.render_entry(i, entry.initial_state(), "BLOCKED", "waiting")
        self.assertEqual(entry.read_state(body), entry.initial_state())
        with self.assertRaises(Blocked):
            entry.read_state(body+"\n"+body)

    def test_exact_linux_totals_and_header(self):
        prefix = "2026-12-08T09:25:52.1Z "
        raw = ("\n".join(prefix+line for line in ("CONTRACT PROPAGATION TOTAL 170/170",
            "TOTAL 470/470", "TOTAL 290/290", "TOTAL 261/261", "TOTAL 99/99"))).encode()
        self.assertEqual(entry.linux_totals(raw)["release"], {"passed":470, "expected":470})
        with self.assertRaises(Blocked):
            entry.linux_totals(raw.replace(b"470/470", b"469/470"))
        body = "**Last heartbeat:** old\n**Agent-State:** ACTIVE\n**Current phase:** old\n**Next action:** old"
        state = entry.initial_state()
        state["dispatch"] = "ACCEPTED"
        self.assertIn("**Agent-State:** IDLE", entry.update_header(body, state, "PASS"))
        state["observations"] = {key: {"verification":"PASS"} for key in ("candidate","release","worker")}
        self.assertIn("**Agent-State:** COMPLETED", entry.update_header(body, state, "PASS"))

    def test_signed_download_never_forwards_token(self):
        class Response(io.BytesIO):
            pass
        class Opener:
            def __init__(self):
                self.calls = []
            def open(self, request, timeout):
                self.calls.append(request)
                if len(self.calls) == 1:
                    headers = Message()
                    headers["Location"] = "https://test.blob.core.windows.net/log?signed=1"
                    raise HTTPError(request.full_url, 302, "redirect", headers, None)
                return Response(b"evidence")
        opener = Opener()
        with patch.dict("os.environ", {"GH_TOKEN":"fixture-token"}), patch.object(entry, "build_opener", return_value=opener):
            self.assertEqual(entry.bounded_download("actions/jobs/10/logs"), b"evidence")
        self.assertEqual(opener.calls[0].get_header("Authorization"), "Bearer fixture-token")
        self.assertIsNone(opener.calls[1].get_header("Authorization"))
        for bad in ("http://test.blob.core.windows.net/a", "https://example.com/log",
                    "https://user@test.blob.core.windows.net/log", "https://test.blob.core.windows.net:80/log"):
            with self.assertRaises(Blocked):
                entry.signed_download_url(bad)

    def test_artifact_exact_name_and_members(self):
        class ArtifactApi:
            def __init__(self, path):
                self.path = path
            def pages(self, *args):
                return [{"name":"development-completion-summary-10-1", "expired":False, "id":9, "size_in_bytes":400}]
            def request(self, *args):
                output = io.BytesIO()
                with zipfile.ZipFile(output, "w") as archive:
                    archive.writestr(self.path, '{"result":"PASS"}')
                return output.getvalue()
        self.assertEqual(entry.summary_artifact(ArtifactApi("development-completion-summary.json"), 10, 1),
                         {"result": "PASS"})
        with self.assertRaises(Blocked):
            entry.summary_artifact(ArtifactApi("../unexpected.json"), 10, 1)

if __name__ == "__main__":
    unittest.main(verbosity=2)
