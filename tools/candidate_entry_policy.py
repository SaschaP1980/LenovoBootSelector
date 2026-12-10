#!/usr/bin/env python3
"""Pure, fail-closed Candidate Entry policy. No GitHub writes or subprocesses."""
from __future__ import annotations

import json
import re
from typing import Any

from release_common import classify_release_level

REPOSITORY = "SaschaP1980/LenovoBootSelector"
OWNER_ID = 75809108
WORKFLOW_PATH = ".github/workflows/development-completion.yml"
INTENT_PREFIX = "LBS_RELEASE_INTENT="
LEDGER_SOFT_BYTES = 40000
LEDGER_HARD_BYTES = 65536
SHA = re.compile(r"[0-9a-f]{40}\Z")
VERSION = re.compile(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\Z")
INTENT_KEYS = {
    "schemaVersion", "authorization", "issue", "comment", "workBranch",
    "workSha", "treeSha", "mainSha", "version", "profile", "workBranchReason",
    "scopePaths", "protectedFragmentIntent", "repositoryDeleteIntent", "evidence"
}
EVIDENCE_KEYS = {"focused", "pythonRuntimeSmoke", "ownership", "language", "unresolvedFindings"}


class Blocked(RuntimeError):
    """Publication may not proceed without fresh, unambiguous evidence."""


def require(condition: bool, reason: str) -> None:
    if not condition:
        raise Blocked(reason)


def _unique_pairs(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    value = {}
    for key, item in pairs:
        require(key not in value, "duplicate JSON key")
        value[key] = item
    return value


def strict_json(value: str) -> Any:
    try:
        return json.loads(value, object_pairs_hook=_unique_pairs,
                          parse_constant=lambda _: (_ for _ in ()).throw(Blocked("nonfinite JSON value")))
    except (ValueError, RecursionError) as exc:
        raise Blocked("invalid JSON") from exc


def parse_intent(body: str) -> dict:
    # Legacy comments may contain more UTF-8 bytes than characters. Preserve
    # read compatibility for migration; the archive writer enforces UTF-8 bytes.
    require(isinstance(body, str) and len(body) <= LEDGER_HARD_BYTES, "ledger absent or oversized")
    try:
        byte_length=len(body.encode("utf-8",errors="strict"))
    except UnicodeError as exc:
        raise Blocked("ledger has invalid Unicode") from exc
    if "<!-- LBS-LEDGER-ARCHIVE-BEGIN -->" in body:
        require(byte_length<=LEDGER_HARD_BYTES,"active archived ledger exceeds hard byte capacity")
    lines = [line[len(INTENT_PREFIX):] for line in body.splitlines() if line.startswith(INTENT_PREFIX)]
    require(len(lines) == 1 and len(lines[0]) <= 32768, "exactly one bounded release intent required")
    result = strict_json(lines[0])
    require(type(result) is dict, "release intent must be an object")
    return result


def _positive(value: Any) -> bool:
    return type(value) is int and value > 0


def _text(value: Any, limit: int = 1024, empty: bool = False) -> bool:
    return (isinstance(value, str) and len(value) <= limit and
            (empty or bool(value.strip())) and
            not any(ord(ch) < 32 or ord(ch) == 127 for ch in value))


def _sha(value: Any) -> bool:
    return isinstance(value, str) and SHA.fullmatch(value) is not None


def _version(value: Any) -> bool:
    return isinstance(value, str) and len(value) <= 48 and VERSION.fullmatch(value) is not None


def _path(value: Any) -> bool:
    return (_text(value, 512) and not value.startswith("/") and "\\" not in value and
            all(part not in ("", ".", "..", ".git") for part in value.split("/")))


def _string_list(value: Any, paths: bool = False) -> bool:
    check = _path if paths else _text
    return (type(value) is list and len(value) <= 300 and all(check(item) for item in value)
            and value == sorted(set(value)))


def _level(previous: str, current: str) -> str:
    require(_version(previous) and _version(current), "invalid version")
    try:
        return classify_release_level(previous, current)
    except RuntimeError as exc:
        raise Blocked("target version must increase") from exc


def validate_intent(intent: dict, facts: dict) -> None:
    require(type(intent) is dict and set(intent) == INTENT_KEYS, "unexpected intent fields")
    require(type(intent["schemaVersion"]) is int and intent["schemaVersion"] == 1,
            "unsupported release intent schema")
    require(intent["authorization"] == "publish", "publication not authorized")
    require(_positive(intent["issue"]) and _positive(intent["comment"]), "invalid issue or comment identity")
    require(intent["workBranch"] == f"work/LBS-{intent['issue']}", "invalid Work-Branch identity")
    require(all(_sha(intent[key]) for key in ("workSha", "mainSha", "treeSha")), "invalid SHA")
    require(_version(intent["version"]), "invalid target version")
    require(intent["profile"] in ("version-only", "patch"), "invalid release profile")
    require(_text(intent["workBranchReason"], 512, empty=True), "invalid Work-Branch-Reason")
    require(facts.get("owner") == OWNER_ID and facts.get("association") == "OWNER",
            "release intent must be repository-owner authored")
    require(facts.get("issueOpen") is True and facts.get("issueStatus") == "In progress",
            "issue is not authorized active work")
    for key in ("issue", "comment", "workBranch", "workSha", "treeSha", "mainSha",
                "version", "profile", "scopePaths", "protectedFragmentIntent", "repositoryDeleteIntent"):
        require(facts.get(key) == intent[key], f"release intent does not match current {key}")
    require(facts.get("parentCount") == 1 and facts.get("parentTreeSha") == intent["treeSha"],
            "Development Completion request is not tree-identical")
    require(facts.get("mergeBaseSha") == intent["mainSha"], "Work head not reconciled with current main")
    require(facts.get("requestCount") == 1 and facts.get("intentCommentCount") == 1
            and facts.get("intentCommentId") == intent["comment"], "invalid frozen request trailers")
    require(facts.get("trustedWorkflows") is True, "release authority changes require separate trusted bootstrap")
    require(facts.get("releaseRef") is None and facts.get("tagRef") is None,
            "conflicting release branch or tag already exists")
    level = _level(facts.get("previousVersion"), intent["version"])
    require(bool(intent["workBranchReason"].strip()) == (level in ("patch", "hotfix")),
            "Work-Branch-Reason required only for Patch/Hotfix Work-Path")
    paths = intent["scopePaths"]
    require(_string_list(paths, paths=True) and "bin/version.json" in paths and "CHANGELOG.md" in paths,
            "missing or invalid exact release scope")
    require(not any(p.startswith(".chatgpt-work/") or
                    (p.startswith("downloads/") and p.lower().endswith(".zip")) for p in paths),
            "legacy recovery artifact or historical release ZIP in candidate scope")
    require((intent["profile"] == "patch") == any(p.startswith("src/") for p in paths),
            "release profile conflicts with exact product source scope")
    require(_string_list(intent["protectedFragmentIntent"]) and
            _string_list(intent["repositoryDeleteIntent"], paths=True),
            "invalid declared release intents")
    require(set(intent["repositoryDeleteIntent"]).issubset(paths), "deleted paths not in approved scope")
    evidence = intent["evidence"]
    require(type(evidence) is dict and set(evidence) == EVIDENCE_KEYS, "missing or unknown evidence")
    require(type(evidence["unresolvedFindings"]) is int and evidence["unresolvedFindings"] == 0,
            "unresolved deterministic findings")
    for key in EVIDENCE_KEYS - {"unresolvedFindings"}:
        item = evidence[key]
        require(type(item) is dict and set(item) == {"result", "reference"} and _text(item["reference"]),
                f"invalid {key} evidence")
        require(item["result"] in ("PASS", "N/A"), f"{key} must pass or have justified N/A")
        if key in ("focused", "language"):
            require(item["result"] == "PASS", f"{key} must pass")
        if key == "pythonRuntimeSmoke" and any(p.endswith(".py") for p in paths):
            require(item["result"] == "PASS", "changed Python path requires runtime smoke")


def validate_gate(intent: dict, gate: dict) -> None:
    require(_positive(gate.get("runId")) and _positive(gate.get("runAttempt")), "invalid gate run identity")
    require(gate.get("runSha") == intent["workSha"] and gate.get("runBranch") == intent["workBranch"],
            "Development Completion run not on exact Work SHA")
    require(gate.get("runStatus") == "completed" and gate.get("runConclusion") == "success"
            and gate.get("runEvent") == "push" and gate.get("runActor") == OWNER_ID
            and gate.get("runRepository") == REPOSITORY and gate.get("workflowPath") == WORKFLOW_PATH
            and gate.get("jobsPassed") is True, "Development Completion run provenance or terminal jobs invalid")
    require(gate.get("gateState") == "success" and gate.get("gateDescription") == "PASS main="+intent["mainSha"]
            and gate.get("gateTarget") == f"https://github.com/{REPOSITORY}/actions/runs/{gate['runId']}",
            "exact Development Completion commit status missing or stale")
    summary = gate.get("summary")
    require(type(summary) is dict and summary.get("schemaVersion") == 1 and summary.get("result") == "PASS"
            and summary.get("workBranch") == intent["workBranch"] and summary.get("workSha") == intent["workSha"]
            and summary.get("mainSha") == intent["mainSha"] and summary.get("runId") == gate["runId"]
            and summary.get("runAttempt") == gate["runAttempt"] and summary.get("failure") == "",
            "aggregate summary not bound to exact successful run")
    for key in ("linux", "windows"):
        section = summary.get(key)
        require(type(section) is dict and section.get("result") == "success"
                and type(section.get("summary")) is dict, f"{key} summary missing")
        evidence = section["summary"]
        require(evidence.get("result") == "PASS" and evidence.get("mode") == "development-completion"
                and evidence.get("testedSha") == intent["workSha"]
                and evidence.get("candidateSha") == intent["workSha"]
                and evidence.get("version") == intent["version"], f"{key} evidence mismatches")
    linux = summary["linux"]["summary"]
    totals = summary["linux"].get("validatorTotals")
    require(type(totals) is dict and set(totals) == {"propagation", "release", "core", "boundary", "regression"}
            and all(type(value) is dict and _positive(value.get("expected"))
                    and value.get("passed") == value["expected"] for value in totals.values()),
            "mandatory Linux validator totals missing or not green")
    require(linux.get("mainSha") == intent["mainSha"] and linux.get("contractPropagation") == "PASS"
            and linux.get("protectedFragmentIntent") == intent["protectedFragmentIntent"]
            and linux.get("repositoryDeleteIntent") == intent["repositoryDeleteIntent"],
            "Linux exact release-intent evidence invalid")
    windows = summary["windows"]["summary"]
    totals = windows.get("aggregate")
    require(type(windows.get("runner")) is dict and windows["runner"].get("os") == "Windows"
            and isinstance(windows.get("powerShellVersion"), str)
            and re.fullmatch(r"5\.1(?:\.[0-9]+){1,2}", windows["powerShellVersion"]) is not None,
            "native Windows PowerShell 5.1 evidence missing")
    require(type(totals) is dict and all(
        _positive(totals.get(key+"Expected")) and totals.get(key+"Passed") == totals[key+"Expected"]
        for key in ("parser", "functional")), "native Windows aggregate not completely green")


def candidate_message(intent: dict, run_id: int, attempt: int) -> str:
    require(_positive(run_id) and _positive(attempt), "invalid run identity")
    lines = [f"Release candidate v{intent['version']}: LBS-{intent['issue']} automatic handoff", "",
             "Work-Branch: "+intent["workBranch"]]
    if intent["workBranchReason"]:
        lines.append("Work-Branch-Reason: "+intent["workBranchReason"])
    lines += [f"LBS-Handoff-Issue: {intent['issue']}", f"LBS-Handoff-Comment: {intent['comment']}",
              f"LBS-Handoff-Run: {run_id}", f"LBS-Handoff-Attempt: {attempt}",
              "LBS-Handoff-Work-SHA: "+intent["workSha"], "LBS-Handoff-Main-SHA: "+intent["mainSha"]]
    # GitHub REST commit creation/readback canonicalizes away the terminal LF.
    # Emit the readback representation directly; retain exact equality for
    # every line, separator, trailer and value (no strip or fuzzy comparison).
    return "\n".join(lines)


def validate_candidate(intent: dict, run_id: int, attempt: int, commit: dict) -> None:
    require(_sha(commit.get("sha")) and commit.get("tree") == {"sha": intent["treeSha"]},
            "conflicting candidate tree or identity")
    require(commit.get("parents") == [{"sha": intent["mainSha"]}], "conflicting candidate ancestry")
    require(commit.get("message") == candidate_message(intent, run_id, attempt), "conflicting candidate provenance")


def dispatch_decision(state: str, runs: list[int]) -> str:
    require(type(runs) is list and len(runs) <= 1 and all(_positive(run) for run in runs),
            "ambiguous Candidate Preflight runs")
    require(state in ("NOT_REQUESTED", "REQUESTING", "ACCEPTED", "FAILED", "UNKNOWN"),
            "invalid durable dispatch state")
    if runs:
        return "observe"
    require(state == "NOT_REQUESTED", "dispatch already attempted; reconcile exact run before retry")
    return "dispatch"
