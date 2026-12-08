#!/usr/bin/env python3
"""Observer correlation and fail-closed evidence tests (no GitHub mutation)."""
import unittest
from unittest.mock import patch

from test_candidate_entry import A, B, C, D, intent, gate
import release_handoff_observer as observer
from candidate_entry_policy import Blocked, candidate_message
from candidate_entry import Context, initial_state


class ObserverTests(unittest.TestCase):
    def test_exact_provenance(self):
        message = candidate_message(intent(), 10, 1)
        self.assertEqual(observer.provenance(message), (322, 123456))
        self.assertIsNone(observer.provenance("Manual release"))
        for bad in (message+"LBS-Handoff-Issue: 323\n", "LBS-Handoff-Comment: 1"):
            with self.assertRaises(Blocked):
                observer.provenance(bad)

    def test_marker_ignores_script_echo_and_blocks_duplicates(self):
        raw = b'2026-12-08T09:39:55.1Z echo "WORKER_DEPLOY_RESULT=FAKE"\n2026-12-08T09:39:55.2Z WORKER_DEPLOY_RESULT=HEALTH_ONLY_PASS fingerprint=abc\n'
        self.assertEqual(observer.marker(raw, "WORKER_DEPLOY_RESULT="),
                         "HEALTH_ONLY_PASS fingerprint=abc")
        with self.assertRaises(Blocked):
            observer.marker(raw+raw, "WORKER_DEPLOY_RESULT=")
        with self.assertRaises(Blocked):
            observer.marker(b'echo fake', "WORKER_DEPLOY_RESULT=")

    def test_worker_correlates_through_verified_publication_pr(self):
        class Api:
            def pages(self, path, *args):
                if path.startswith("commits/"):
                    return [{"number": 45, "merge_commit_sha": D, "base": {"ref": "main"},
                             "state": "closed", "merged_at": "2026-12-08T00:00:00Z"}]
                return [{"sha": B}, {"sha": C}]
        self.assertEqual(observer.worker_candidate(Api(), D), B)

    def test_no_false_completion_from_green_source_alone(self):
        self.assertEqual(observer.disposition({"candidate": {"verification": "PASS"},
                                               "release": {"verification": "PASS"}}), "WAITING")
        self.assertEqual(observer.disposition({k: {"verification": "PASS"}
                         for k in ("candidate","release","worker")}), "COMPLETED")
        self.assertEqual(observer.disposition({"release": {"verification": "PASS"},
                                               "worker": {"verification": "FAILED"}}), "BLOCKED")

    def test_success_without_summary_is_blocked(self):
        run = {"id": 99, "run_attempt": 1, "head_sha": B,
               "status": "completed", "conclusion": "success"}
        def failed():
            raise Blocked("missing summary")
        self.assertEqual(observer.inspect_run(run, failed)["verification"], "BLOCKED")
        run["conclusion"] = "failure"
        self.assertEqual(observer.inspect_run(run, lambda: self.fail("must not verify failed run"))["verification"],
                         "FAILED")

    def test_worker_must_bind_exact_main_and_bot_dispatch(self):
        ctx = Context(None, intent(), {}, initial_state(), {}, A)
        run = {"head_sha": D, "head_branch": "main", "event": "workflow_dispatch",
               "actor": {"id": observer.BOT_ID}}
        with patch.object(observer, "job_marker", return_value="HEALTH_ONLY_PASS fingerprint="+"a"*64):
            self.assertEqual(observer.verify_worker(ctx, run, D)["result"], "HEALTH_ONLY_PASS")
            with self.assertRaises(Blocked):
                observer.verify_worker(ctx, run, C)
            run["actor"]["id"] = observer.OWNER_ID
            with self.assertRaises(Blocked):
                observer.verify_worker(ctx, run, D)
        run["actor"]["id"] = observer.BOT_ID
        with patch.object(observer, "job_marker", return_value="DEPLOYED_AND_HEALTHY fingerprint="+"a"*64+" receipt=42"):
            self.assertEqual(observer.verify_worker(ctx, run, D)["receipt"], 42)


if __name__ == "__main__":
    unittest.main(verbosity=2)
