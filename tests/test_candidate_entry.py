#!/usr/bin/env python3
"""Focused release-entry policy tests; no network, GitHub token or publication."""
import copy
import json
import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "tools"))
from candidate_entry_policy import (Blocked, parse_intent, validate_intent,
                                    validate_gate, candidate_message,
                                    validate_candidate, dispatch_decision)

A, B, C, D = ("a"*40, "b"*40, "c"*40, "d"*40)
ISSUE = 322
COMMENT = 123456
OWNER = 75809108
BRANCH = "work/LBS-322"

def intent():
    return {
        "schemaVersion": 1, "authorization": "publish",
        "issue": ISSUE, "comment": COMMENT,
        "workBranch": BRANCH, "workSha": B, "treeSha": C, "mainSha": A,
        "version": "2.0.0.18", "profile": "version-only",
        "workBranchReason": "effort/risk escalation: cross-workflow recovery",
        "scopePaths": ["CHANGELOG.md", "bin/version.json", "docs/RELEASE_PROCESS.md"],
        "protectedFragmentIntent": [], "repositoryDeleteIntent": [],
        "evidence": {
            "focused": {"result": "PASS", "reference": "focused run 100"},
            "pythonRuntimeSmoke": {"result": "N/A", "reference": "No Python changes"},
            "ownership": {"result": "PASS", "reference": "reviewed owners"},
            "language": {"result": "PASS", "reference": "language check"},
            "unresolvedFindings": 0
        }
    }

def facts():
    return {
        "issue": ISSUE, "comment": COMMENT, "owner": OWNER,
        "association": "OWNER", "issueOpen": True, "issueStatus": "In progress",
        "workBranch": BRANCH, "workSha": B, "treeSha": C, "mainSha": A,
        "parentTreeSha": C, "parentCount": 1, "mergeBaseSha": A,
        "requestCount": 1, "intentCommentCount": 1, "intentCommentId": COMMENT,
        "version": "2.0.0.18", "previousVersion": "2.0.0.17",
        "profile": "version-only", "scopePaths": ["CHANGELOG.md", "bin/version.json", "docs/RELEASE_PROCESS.md"],
        "protectedFragmentIntent": [], "repositoryDeleteIntent": [],
        "trustedWorkflows": True, "candidateRef": None, "releaseRef": None,
        "tagRef": None
    }

def gate():
    return {
        "runId": 10, "runAttempt": 1, "runSha": B, "runBranch": BRANCH,
        "runStatus": "completed", "runConclusion": "success",
        "runEvent": "push", "runActor": OWNER, "runRepository": "SaschaP1980/LenovoBootSelector",
        "workflowPath": ".github/workflows/development-completion.yml",
        "gateState": "success", "gateDescription": "PASS main="+A,
        "gateTarget": "https://github.com/SaschaP1980/LenovoBootSelector/actions/runs/10",
        "summary": {
            "schemaVersion": 1, "result": "PASS", "workBranch": BRANCH,
            "workSha": B, "mainSha": A, "runId": 10, "runAttempt": 1, "failure": "",
            "linux": {"result": "success", "validatorTotals": {
                key: {"passed": 10, "expected": 10} for key in ("propagation", "release", "core", "boundary", "regression")}, "summary": {
                "result": "PASS", "mode": "development-completion", "candidateSha": B,
                "testedSha": B, "mainSha": A, "version": "2.0.0.18",
                "contractPropagation": "PASS", "protectedFragmentIntent": [],
                "repositoryDeleteIntent": []}},
            "windows": {"result": "success", "summary": {"result": "PASS", "mode": "development-completion",
                "testedSha": B, "candidateSha": B, "version": "2.0.0.18",
                "runner": {"os": "Windows"}, "powerShellVersion": "5.1.26100.33822",
                "aggregate": {"parserPassed": 164, "parserExpected": 164,
                              "functionalPassed": 3638, "functionalExpected": 3638}}}
        },
        "jobsPassed": True
    }

class EntryTests(unittest.TestCase):
    def assertBlocked(self, fn, *args):
        with self.assertRaises(Blocked):
            fn(*args)

    def test_exact_intent(self):
        value = intent()
        self.assertEqual(parse_intent("ledger\nLBS_RELEASE_INTENT="+json.dumps(value)+"\n"), value)
        validate_intent(value, facts())
        validate_gate(value, gate())

    def test_missing_duplicate_or_ambiguous_intent(self):
        line = "LBS_RELEASE_INTENT="+json.dumps(intent())
        for body in ("ordinary checkpoint", line+"\n"+line, "LBS_RELEASE_INTENT={\"a\":1,\"a\":2}"):
            with self.subTest(body=body[:40]):
                self.assertBlocked(parse_intent, body)

    def test_stale_or_unauthorized(self):
        for key, value in {
            "mainSha": D, "workSha": D, "treeSha": D, "parentTreeSha": D,
            "mergeBaseSha": D, "parentCount": 2, "requestCount": 0,
            "intentCommentCount": 2, "intentCommentId": COMMENT+1,
            "owner": 42, "association": "MEMBER", "issueOpen": False,
            "issueStatus": "Backlog", "trustedWorkflows": False,
            "releaseRef": D, "tagRef": D, "scopePaths": ["unapproved.txt"],
            "repositoryDeleteIntent": ["unapproved.txt"], "protectedFragmentIntent": ["unknown"]
        }.items():
            f = facts()
            f[key] = value
            with self.subTest(key=key):
                self.assertBlocked(validate_intent, intent(), f)

    def test_missing_evidence_and_unapproved_scope(self):
        for change in (
            lambda i: i.update(authorization="test"),
            lambda i: i["evidence"].pop("focused"),
            lambda i: i["evidence"]["focused"].update(result="N/A"),
            lambda i: i["evidence"].update(unresolvedFindings=1),
            lambda i: i["evidence"]["ownership"].update(reference=""),
            lambda i: i.update(workBranchReason="bad\nWork-Branch: other"),
            lambda i: i.update(version="2.0.0.17"),
            lambda i: i.update(scopePaths=["../escape"]),
            lambda i: i.update(extra=True),
        ):
            i = intent()
            change(i)
            self.assertBlocked(validate_intent, i, facts())
        i, f = intent(), facts()
        i["scopePaths"] = f["scopePaths"] = ["tools/helper.py"]
        self.assertBlocked(validate_intent, i, f)

    def test_terminal_exact_sha_gate(self):
        for key, value in {
            "runSha": D, "runStatus": "in_progress", "runConclusion": "failure",
            "runEvent": "workflow_dispatch", "runActor": 42,
            "runRepository": "other/repo", "workflowPath": "other.yml",
            "gateState": "failure", "gateDescription": "PASS main="+D,
            "gateTarget": "https://github.com/other/repo/actions/runs/10",
            "jobsPassed": False
        }.items():
            g = gate()
            g[key] = value
            with self.subTest(key=key):
                self.assertBlocked(validate_gate, intent(), g)
        for part in ("linux", "windows"):
            g = gate()
            g["summary"][part]["result"] = "failure"
            self.assertBlocked(validate_gate, intent(), g)
        g = gate()
        g["summary"]["windows"]["summary"]["testedSha"] = D
        self.assertBlocked(validate_gate, intent(), g)

    def test_candidate_exact_identity_and_provenance(self):
        i = intent()
        message = candidate_message(i, 10, 1)
        self.assertIn("Work-Branch: "+BRANCH, message)
        self.assertIn("Work-Branch-Reason: "+i["workBranchReason"], message)
        c = {"sha": D, "tree": {"sha": C}, "parents": [{"sha": A}], "message": message}
        validate_candidate(i, 10, 1, c)
        for k, v in (("tree", {"sha": B}), ("parents", [{"sha": B}]), ("message", "unrelated")):
            bad = copy.deepcopy(c)
            bad[k] = v
            self.assertBlocked(validate_candidate, i, 10, 1, bad)

    def test_github_commit_readback_canonical_message(self):
        # Real GitHub REST create/readback probe, LBS-322 v2.0.0.19:
        # a terminal LF is removed by the API. Construct the expected
        # representation independently from the production serializer.
        i = intent()
        expected = "\n".join([
            "Release candidate v2.0.0.18: LBS-322 automatic handoff", "",
            "Work-Branch: work/LBS-322",
            "Work-Branch-Reason: effort/risk escalation: cross-workflow recovery",
            "LBS-Handoff-Issue: 322", "LBS-Handoff-Comment: 123456",
            "LBS-Handoff-Run: 10", "LBS-Handoff-Attempt: 1",
            "LBS-Handoff-Work-SHA: " + B, "LBS-Handoff-Main-SHA: " + A,
        ])
        c = {"sha": D, "tree": {"sha": C}, "parents": [{"sha": A}], "message": expected}
        validate_candidate(i, 10, 1, c)
        self.assertEqual(candidate_message(i, 10, 1), expected)
        for message in (
            expected + "\n", expected + " ", expected + "\nLBS-Handoff-Issue: 327",
            expected.replace("LBS-Handoff-Run: 10", "LBS-Handoff-Run: 11"),
            expected.replace("Work-Branch: work/LBS-322", "Work-Branch: work/LBS-327"),
            expected.replace("LBS-Handoff-Comment: 123456", "LBS-Handoff-Comment: 123457"),
            expected.replace("LBS-Handoff-Work-SHA: " + B, "LBS-Handoff-Work-SHA: " + D),
            expected.replace("\n", "\r\n"), " " + expected,
        ):
            with self.subTest(message=message):
                self.assertBlocked(validate_candidate, i, 10, 1, dict(c, message=message))

    def test_dispatch_duplicate_and_uncertain(self):
        self.assertEqual(dispatch_decision("NOT_REQUESTED", []), "dispatch")
        self.assertEqual(dispatch_decision("REQUESTING", [99]), "observe")
        self.assertEqual(dispatch_decision("ACCEPTED", [99]), "observe")
        self.assertEqual(dispatch_decision("NOT_REQUESTED", [99]), "observe")
        for state in ("REQUESTING", "ACCEPTED", "FAILED", "UNKNOWN", "INVALID"):
            self.assertBlocked(dispatch_decision, state, [])
        self.assertBlocked(dispatch_decision, "ACCEPTED", [99, 100])

if __name__ == "__main__":
    unittest.main(verbosity=2)
