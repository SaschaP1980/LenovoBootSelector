#!/usr/bin/env python3
"""Offline negative and positive tests for the actual Issue status handler."""
import copy
import datetime as dt
import sys
import unittest
import os
import tempfile
import json
from unittest.mock import patch
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from issue_status import API, OWNER_ID, OWNER_LOGIN, REPOSITORY, StatusError, apply

NOW = dt.datetime(2026, 11, 29, 12, 0, tzinfo=dt.timezone.utc)
STAMP = "2026-11-29T11:59:00Z"
OWNER = {"id": OWNER_ID, "login": OWNER_LOGIN, "type": "User"}


class Fake:
    def __init__(self, status="Backlog", body="/lbs-status start"):
        self.issue = {"id": 1001, "number": 123, "repository_url": API, "state": "open",
                      "status": {"name": status}, "title": "fixture", "body": "unchanged",
                      "labels": [{"id": 2}], "assignees": [], "state_reason": None}
        self.comment = {"id": 456, "issue_url": API + "/issues/123", "body": body,
                        "user": copy.deepcopy(OWNER), "author_association": "OWNER",
                        "created_at": STAMP, "updated_at": STAMP}
        self.event = {"action": "created", "repository": {"full_name": REPOSITORY},
                      "sender": copy.deepcopy(OWNER), "issue": copy.deepcopy(self.issue),
                      "comment": copy.deepcopy(self.comment)}
        self.calls = []
        self.failure = None

    def request(self, method, path, payload=None):
        self.calls.append((method, path, payload))
        if path == "/issues/comments/456":
            assert method == "GET"
            return copy.deepcopy(self.comment)
        assert path == "/issues/123"
        if method == "PATCH":
            assert set(payload) == {"status"}
            if self.failure == "http":
                raise StatusError("GitHub API HTTP 403")
            if self.failure != "ignored":
                self.issue["status"]["name"] = payload["status"]
            result = copy.deepcopy(self.issue)
            if self.failure == "drift":
                self.issue["body"] = "concurrent edit"
            if self.failure == "readback":
                self.issue["status"]["name"] = "Backlog"
            return result
        return copy.deepcopy(self.issue)


class StatusTests(unittest.TestCase):
    def test_cli_runtime_binding(self):
        import issue_status
        f = Fake()
        with tempfile.TemporaryDirectory() as td:
            event = Path(td) / "event.json"
            event.write_text(json.dumps(f.event), encoding="utf-8")
            env = {"GITHUB_EVENT_NAME": "issue_comment", "GITHUB_REPOSITORY": REPOSITORY,
                   "GITHUB_ACTOR_ID": str(OWNER_ID), "GITHUB_RUN_ATTEMPT": "1", "GH_TOKEN": "fixture-only"}
            with patch.dict(os.environ, env, clear=True), patch.object(sys, "argv", ["issue_status.py", "--event", str(event)]), patch.object(issue_status, "GitHub", return_value=f), patch.object(issue_status.dt, "datetime", wraps=dt.datetime) as clock:
                clock.now.return_value = NOW
                self.assertEqual(issue_status.main(), 0)
                self.assertEqual(f.issue["status"]["name"], "In progress")

    def run_case(self, f, **kw):
        return apply(f.event, kw.get("repository", REPOSITORY),
                     kw.get("actor", OWNER_ID), kw.get("attempt", 1), f,
                     kw.get("now", NOW))

    def rejected(self, f, **kw):
        with self.assertRaises(StatusError):
            self.run_case(f, **kw)
        self.assertFalse(any(c[0] == "PATCH" for c in f.calls))

    def test_start(self):
        f = Fake()
        self.assertTrue(self.run_case(f)["changed"])
        self.assertEqual(f.calls, [("GET", "/issues/comments/456", None),
            ("GET", "/issues/123", None), ("PATCH", "/issues/123", {"status": "In progress"}),
            ("GET", "/issues/123", None)])

    def test_backlog(self):
        f = Fake("In progress", "/lbs-status backlog")
        self.assertEqual(self.run_case(f)["status"], "Backlog")

    def test_idempotent(self):
        f = Fake("In progress")
        self.assertFalse(self.run_case(f)["changed"])
        self.assertEqual([x[0] for x in f.calls], ["GET", "GET", "GET"])

    def test_wrong_actor(self):
        self.rejected(Fake(), actor=999)

    def test_wrong_repository(self):
        self.rejected(Fake(), repository="other/repo")

    def test_rerun(self):
        self.rejected(Fake(), attempt=2)

    def test_sender_spoof(self):
        f = Fake(); f.event["sender"]["id"] = 999; self.rejected(f)

    def test_non_owner_comment(self):
        f = Fake(); f.event["comment"]["author_association"] = "CONTRIBUTOR"; self.rejected(f)

    def test_wrong_command(self):
        for body in ("/lbs-status done", "/lbs-status start\n", "/lbs-status start; ls", ""):
            with self.subTest(body=body):
                self.rejected(Fake(body=body))

    def test_edited_event(self):
        f = Fake(); f.event["action"] = "edited"; self.rejected(f)

    def test_expired(self):
        self.rejected(Fake(), now=NOW + dt.timedelta(minutes=20))

    def test_future(self):
        self.rejected(Fake(), now=NOW - dt.timedelta(minutes=2))

    def test_pr(self):
        f = Fake(); f.event["issue"]["pull_request"] = {}; self.rejected(f)

    def test_closed_event(self):
        f = Fake(); f.event["issue"]["state"] = "closed"; self.rejected(f)

    def test_closed_live(self):
        f = Fake(); f.issue["state"] = "closed"; self.rejected(f)

    def test_changed_comment(self):
        f = Fake(); f.comment["body"] = "/lbs-status backlog"; self.rejected(f)

    def test_wrong_comment_target(self):
        f = Fake(); f.comment["issue_url"] = API + "/issues/124"; self.rejected(f)

    def test_unsupported_source(self):
        self.rejected(Fake("In review"))

    def test_no_native_status(self):
        f = Fake(); del f.issue["status"]; self.rejected(f)

    def test_api_failure_no_retry(self):
        for failure in ("http", "ignored", "readback", "drift"):
            with self.subTest(failure=failure):
                f = Fake(); f.failure = failure
                with self.assertRaises(StatusError):
                    self.run_case(f)
                self.assertEqual(sum(c[0] == "PATCH" for c in f.calls), 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
