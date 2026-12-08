#!/usr/bin/env python3
"""Observer correlation and fail-closed evidence tests (no GitHub mutation)."""
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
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
        for bad in (message+"\nLBS-Handoff-Issue: 323", "LBS-Handoff-Comment: 1"):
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

    def test_direct_dependent_observer_wiring(self):
        root = Path(__file__).resolve().parents[1]
        entry = (root / ".github/workflows/candidate-entry.yml").read_text()
        recovery = (root / ".github/workflows/release-handoff-observer.yml").read_text()
        self.assertIn("needs: handoff", entry)
        self.assertIn("needs.handoff.outputs.candidate_sha", entry)
        observe = entry.split("\n  observe:", 1)[1]
        self.assertIn("contents: read", observe)
        self.assertIn("actions: read", observe)
        self.assertIn("issues: write", observe)
        self.assertNotIn("contents: write", observe)
        self.assertNotIn("actions: write", observe)
        self.assertNotIn("workflow_run:", recovery)
        self.assertIn("workflow_dispatch:", recovery)

    def test_observer_output_only_for_bound_success(self):
        from candidate_entry import observer_output
        with TemporaryDirectory() as folder:
            out = Path(folder) / "output"
            for result in ("IGNORED", "PASS", "BLOCKED"):
                observer_output({"result": result, "candidateSha": D}, str(out))
            self.assertFalse(out.exists())
            observer_output({"result": "DISPATCHED", "candidateSha": D}, str(out))
            observer_output({"result": "OBSERVING", "candidateSha": D}, str(out))
            self.assertEqual(out.read_text().splitlines(), ["candidate_sha="+D]*2)
            with self.assertRaises(Blocked):
                observer_output({"result":"DISPATCHED","candidateSha":"bad\noutput=x"}, str(out))

    def test_watch_waits_for_exact_terminal_evidence_and_writes_only_changes(self):
        state = dict(initial_state(), candidateSha=D, runId=10, runAttempt=1, summary=gate()["summary"], dispatch="ACCEPTED")
        ctx = Context(None, intent(), {}, state, {}, A)
        pending = {"candidate":{"runId":99,"verification":"PENDING","status":"in_progress"}}
        complete = {key:{"runId":n,"verification":"PASS","status":"completed"}
                    for key,n in (("candidate",99),("release",100),("worker",101))}
        writes = []
        def save(c, new, result, reason):
            self.assertEqual(result,"PASS")
            writes.append(new)
            c.state = new
        with patch.object(observer,"load_candidate",return_value=ctx), \
             patch.object(observer,"reconcile",side_effect=[pending,pending,complete]), \
             patch.object(observer,"save_state",side_effect=save), \
             patch.object(observer.time,"monotonic",side_effect=[0,0,20]), \
             patch.object(observer.time,"sleep") as sleep:
            result = observer.watch(None,D,60)
        self.assertEqual(result["result"],"COMPLETED")
        self.assertEqual(result["runs"],{"candidate":99,"release":100,"worker":101})
        self.assertEqual(len(writes),2)
        self.assertEqual(sleep.call_count,2)

    def test_watch_timeout_records_unobserved_stage_without_inventing_run(self):
        ctx = Context(None,intent(),{},dict(initial_state(),candidateSha=D,runId=10,runAttempt=1,
                      summary=gate()["summary"],dispatch="ACCEPTED"),{},A)
        with patch.object(observer,"load_candidate",return_value=ctx), \
             patch.object(observer,"reconcile",return_value={}), \
             patch.object(observer,"save_state") as save, \
             patch.object(observer.time,"monotonic",side_effect=[0,60]), \
             patch.object(observer.time,"sleep") as sleep:
            result = observer.watch(None,D,60)
        self.assertEqual(result["result"],"BLOCKED")
        record = save.call_args.args[1]["observations"]["candidate"]
        self.assertEqual(record["verification"],"BLOCKED")
        self.assertEqual(record["status"],"not_observed")
        self.assertNotIn("runId",record)
        sleep.assert_not_called()

    def test_watch_no_write_or_retry_on_terminal_failure(self):
        ctx=Context(None,intent(),{},dict(initial_state(),candidateSha=D,runId=10,runAttempt=1,
                    summary=gate()["summary"],dispatch="ACCEPTED"),{},A)
        failed={"candidate":{"runId":99,"verification":"FAILED","status":"completed"}}
        with patch.object(observer,"load_candidate",return_value=ctx), \
             patch.object(observer,"reconcile",return_value=failed), \
             patch.object(observer,"save_state") as save, \
             patch.object(observer.time,"sleep") as sleep:
            self.assertEqual(observer.watch(None,D,60,check_only=True)["result"],"BLOCKED")
        save.assert_not_called()
        sleep.assert_not_called()

    def test_bound_observer_refuses_invalid_budget(self):
        for value in (0, 2401, True):
            with self.assertRaises(Blocked):
                observer.watch(None,D,value)

    def test_terminal_success_not_inferred_from_owner_dispatch(self):
        ctx = Context(None,intent(),{},dict(initial_state(),candidateSha=D),{},A)
        run={"event":"workflow_dispatch","actor":{"id":observer.OWNER_ID}}
        with self.assertRaises(Blocked):
            observer.verify_candidate(ctx,run)
        with self.assertRaises(Blocked):
            observer.verify_release(ctx,run)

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
