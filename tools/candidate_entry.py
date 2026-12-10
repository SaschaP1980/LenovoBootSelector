#!/usr/bin/env python3
"""Trusted default-branch Candidate Entry adapter. Never checks out or executes Work code."""
from __future__ import annotations

import argparse
import base64
import datetime as dt
import io
import json
import os
import re
import subprocess
import sys
import zipfile
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener
from dataclasses import dataclass
from typing import Any

from candidate_entry_policy import (
    Blocked, INTENT_PREFIX, OWNER_ID, REPOSITORY, SHA, VERSION, WORKFLOW_PATH,
    candidate_message, dispatch_decision, parse_intent, require,
    strict_json, validate_candidate, validate_gate, validate_intent,
)

from recovery_ledger import (archived_state, head_from, one_active_intent, verify_history, write_ledger)

PREFIX = "repos/" + REPOSITORY + "/"
ENTRY_BEGIN = "<!-- LBS-CANDIDATE-ENTRY-BEGIN -->"
ENTRY_END = "<!-- LBS-CANDIDATE-ENTRY-END -->"
STATE_PREFIX = "LBS_HANDOFF_STATE="
CANDIDATE_WORKFLOW = ".github/workflows/candidate-preflight.yml"
AUTHORITY_PATHS = {
    "tools/candidate_entry.py", "tools/candidate_entry_policy.py",
    "tools/release_handoff_observer.py", "tools/release_common.py", "tools/recovery_ledger.py",
    "tools/recovery_ledger_cli.py",
    "tools/development_completion_status.py",
    "tools/candidate_preflight.py", "tools/prepare_release.py",
    "tools/release_pre_activation.py", "tools/release_verification.py",
}
EXPECTED_JOBS = {
    "Linux Full-Worktree Development Completion",
    "Windows PowerShell 5.1 Development Completion / Windows PowerShell 5.1",
    "Summarize exact-SHA Development Completion",
}


class ApiError(Blocked):
    def __init__(self, method: str, status: int | None):
        self.status = status
        super().__init__(f"GitHub {method} failed (HTTP {status if status else 'unknown'})")


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def signed_download_url(value: str) -> str:
    """Allow only HTTPS GitHub Actions storage redirects; never forward API credentials."""
    try:
        parts = urlsplit(value)
        host = parts.hostname or ""
        require(parts.scheme == "https" and parts.port in (None, 443)
                and parts.username is None and parts.password is None and not parts.fragment
                and (host.endswith(".blob.core.windows.net") or host.endswith(".actions.githubusercontent.com")
                     or host.endswith(".githubusercontent.com")), "untrusted Actions storage redirect")
    except (ValueError, TypeError) as exc:
        raise Blocked("invalid Actions storage redirect") from exc
    return value


def bounded_download(endpoint: str) -> bytes:
    require(re.fullmatch(r"actions/(?:jobs/[1-9][0-9]*/logs|artifacts/[1-9][0-9]*/zip)", endpoint) is not None,
            "unsupported Actions download")
    token = os.environ.get("GH_TOKEN", "")
    require(bool(token), "ephemeral GitHub token missing")
    limit = 16_000_000 if endpoint.endswith("/logs") else 2_000_000
    url = "https://api.github.com/"+PREFIX+endpoint
    opener = build_opener(NoRedirect())
    headers = {"Authorization": "Bearer "+token, "Accept": "application/vnd.github+json",
               "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "LBS-trusted-handoff"}
    # Only the first request authenticates to api.github.com. Signed storage URLs
    # are untrusted data and never receive the repository token.
    for _ in range(4):
        try:
            with opener.open(Request(url, headers=headers), timeout=30) as response:
                raw = response.read(limit+1)
                require(len(raw) <= limit, "Actions download exceeds evidence bound")
                return raw
        except HTTPError as exc:
            if exc.code not in (301, 302, 303, 307, 308):
                raise ApiError("GET", exc.code) from None
            url = signed_download_url(exc.headers.get("Location", ""))
            headers = {"User-Agent": "LBS-trusted-handoff"}
        except (URLError, OSError, TimeoutError) as exc:
            # Do not log signed URLs, raw provider errors or token-bearing headers.
            raise ApiError("GET", None) from None
    raise Blocked("Actions download redirect limit exceeded")


class GitHub:
    """Fixed-repository REST adapter using the workflow's ephemeral token."""
    def request(self, method: str, endpoint: str, body: dict | None = None) -> bytes:
        require(method in ("GET", "POST", "PATCH") and not endpoint.startswith("/")
                and "\n" not in endpoint and "\r" not in endpoint, "invalid API request")
        if method == "GET" and re.fullmatch(r"actions/(?:jobs/[1-9][0-9]*/logs|artifacts/[1-9][0-9]*/zip)", endpoint):
            return bounded_download(endpoint)
        command = ["gh", "api", "--method", method, PREFIX + endpoint,
                   "-H", "Accept: application/vnd.github+json",
                   "-H", "X-GitHub-Api-Version: 2022-11-28"]
        data = None
        if body is not None:
            command += ["--input", "-"]
            data = json.dumps(body, separators=(",", ":"), ensure_ascii=False).encode()
        try:
            proc = subprocess.run(command, input=data, capture_output=True, timeout=60, check=False)
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise ApiError(method, None) from exc
        if proc.returncode:
            match = re.search(rb"HTTP ([1-5][0-9]{2})", proc.stderr)
            raise ApiError(method, int(match.group(1)) if match else None)
        return proc.stdout

    def get(self, endpoint: str) -> Any:
        return strict_json(self.request("GET", endpoint).decode("utf-8"))

    def post(self, endpoint: str, body: dict) -> Any:
        raw = self.request("POST", endpoint, body)
        return strict_json(raw.decode("utf-8")) if raw.strip() else None

    def patch(self, endpoint: str, body: dict) -> Any:
        return strict_json(self.request("PATCH", endpoint, body).decode("utf-8"))

    def iter_issue_comments(self, issue: int, since: str | None = None):
        require(positive(issue), "invalid issue comment listing")
        endpoint = f"issues/{issue}/comments?per_page=100"
        if since is not None:
            require(re.fullmatch(r"[0-9T:Z-]+", since) is not None, "invalid comment listing timestamp")
            endpoint += "&since=" + since
        previous = 0
        # Bounded page size, streaming memory; reject repeated/reordered pages.
        # Unlike the general pages() helper this is not capped at 1000 comments.
        for page in range(1, 10001):
            rows = self.get(f"{endpoint}&page={page}")
            require(type(rows) is list and len(rows) <= 100, "invalid issue comment listing")
            for row in rows:
                identity = row.get("id")
                require(positive(identity) and identity > previous, "issue comment listing changed or reordered")
                previous = identity
                yield row
            if len(rows) < 100:
                return
        raise Blocked("issue comment listing exceeds traversal safety bound")

    def pages(self, endpoint: str, key: str | None = None) -> list:
        result = []
        sep = "&" if "?" in endpoint else "?"
        for page in range(1, 11):
            value = self.get(f"{endpoint}{sep}per_page=100&page={page}")
            rows = value.get(key) if key and isinstance(value, dict) else value
            require(type(rows) is list and len(rows) <= 100, "invalid paginated API response")
            result.extend(rows)
            if len(rows) < 100:
                return result
        raise Blocked("API result exceeds safe pagination bound")


def now() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def compact(value: Any) -> str:
    return json.dumps(value, separators=(",", ":"), sort_keys=True, ensure_ascii=False)


def positive(value: Any) -> bool:
    return type(value) is int and value > 0


def sha(value: Any) -> str:
    require(isinstance(value, str) and SHA.fullmatch(value) is not None, "invalid Git SHA")
    return value


def commit(api: GitHub, revision: str) -> dict:
    value = api.get("git/commits/" + sha(revision))
    require(value.get("sha") == revision, "Git commit response mismatch")
    return value


def candidate_commit(value: dict) -> dict:
    return {"sha": value.get("sha"), "tree": {"sha": value.get("tree", {}).get("sha")},
            "parents": [{"sha": p.get("sha")} for p in value.get("parents", [])],
            "message": value.get("message")}


def matching_refs(api: GitHub, prefix: str) -> dict[str, str]:
    rows = api.pages("git/matching-refs/" + prefix)
    result = {}
    for row in rows:
        name = row.get("ref")
        require(isinstance(name, str) and name.startswith("refs/" + prefix)
                and name not in result, "invalid or duplicate Git ref response")
        result[name] = sha(row.get("object", {}).get("sha"))
    return result


def exact_ref(api: GitHub, name: str) -> str | None:
    return matching_refs(api, name).get("refs/" + name)


def config(api: GitHub, revision: str) -> dict:
    value = api.get("contents/bin/version.json?ref=" + sha(revision))
    require(value.get("encoding") == "base64" and value.get("type") == "file", "version config unavailable")
    try:
        raw = base64.b64decode("".join(value["content"].splitlines()), validate=True)
        require(len(raw) <= 65536, "version config oversized")
        parsed = strict_json(raw.decode("utf-8"))
    except (ValueError, KeyError, UnicodeError) as exc:
        raise Blocked("invalid version config") from exc
    require(type(parsed) is dict and parsed.get("schemaVersion") == 2, "invalid release config schema")
    return parsed


def changes(api: GitHub, main: str, work: str) -> tuple[str, list[str], list[str]]:
    value = api.get("compare/" + sha(main) + "..." + sha(work) + "?per_page=1&page=1")
    rows = value.get("files")
    require(type(rows) is list and len(rows) < 300, "exact changed-file set unavailable or truncated")
    paths, deleted = set(), set()
    for row in rows:
        path, status = row.get("filename"), row.get("status")
        require(isinstance(path, str) and path not in paths, "invalid changed path")
        paths.add(path)
        if status == "renamed":
            old = row.get("previous_filename")
            require(isinstance(old, str) and old not in paths, "ambiguous renamed path")
            paths.add(old)
            deleted.add(old)
        elif status == "removed":
            deleted.add(path)
        else:
            require(status in ("added", "modified", "copied", "changed"), "unknown change type")
    return sha(value.get("merge_base_commit", {}).get("sha")), sorted(paths), sorted(deleted)


def initial_state() -> dict:
    return {"schemaVersion": 1, "candidateSha": None, "runId": None, "runAttempt": None,
            "dispatch": "NOT_REQUESTED", "summary": None, "observations": {}}


def entry_bounds(body: str) -> tuple[int, int]:
    require(body.count(ENTRY_BEGIN) == 1 and body.count(ENTRY_END) == 1,
            "exactly one canonical Candidate Entry block required")
    start = body.index(ENTRY_BEGIN)
    end = body.index(ENTRY_END) + len(ENTRY_END)
    require(start < end and len(re.findall(r"^Candidate-Entry: (?:PASS|BLOCKED)$", body, re.M)) == 1,
            "ambiguous Candidate Entry disposition")
    return start, end


def read_state(body: str, api=None, issue: int | None = None, comment_id: int | None = None) -> dict:
    start, end = entry_bounds(body)
    lines = [line[len(STATE_PREFIX):] for line in body[start:end].splitlines()
             if line.startswith(STATE_PREFIX)]
    require(len(lines) == 1, "exactly one durable handoff state required")
    state = strict_json(lines[0])
    head = head_from(body)
    if head is not None:
        require(api is not None and positive(issue) and positive(comment_id), "archive history requires verified API binding")
        verify_history(api, issue, comment_id, head)
    if type(state) is dict and state.get("schemaVersion") == 2:
        require(api is not None and positive(issue) and positive(comment_id), "archived state requires verified API binding")
        state = archived_state(api, issue, comment_id, body, state)
    require(type(state) is dict and set(state) == set(initial_state()) and state["schemaVersion"] == 1
            and type(state["observations"]) is dict
            and set(state["observations"]).issubset({"candidate", "release", "worker"})
            and all(type(record) is dict for record in state["observations"].values()), "invalid handoff state")
    require(state["dispatch"] in ("NOT_REQUESTED", "REQUESTING", "ACCEPTED", "FAILED", "UNKNOWN"),
            "invalid dispatch phase")
    if state["candidateSha"] is None:
        require(state == initial_state(), "unexpected state before candidate preparation")
    else:
        sha(state["candidateSha"])
        require(positive(state["runId"]) and positive(state["runAttempt"])
                and type(state["summary"]) is dict, "incomplete durable candidate binding")
    return state


@dataclass
class Context:
    api: GitHub
    intent: dict
    comment: dict
    state: dict
    run: dict
    trusted_main: str


def owner_comment(value: dict, issue: int, comment_id: int) -> None:
    require(value.get("id") == comment_id and value.get("issue_url") ==
            "https://api.github.com/" + PREFIX + f"issues/{issue}"
            and value.get("user", {}).get("id") == OWNER_ID
            and value.get("author_association") == "OWNER", "untrusted release intent comment")
    require(isinstance(value.get("body"), str) and value["body"].startswith(
        f"## LBS-{issue} — Rolling Build & Release Recovery State"), "not canonical issue ledger")


def load_context(api: GitHub, run_id: int, trusted_main: str) -> Context | None:
    require(positive(run_id), "invalid Development Completion run ID")
    run = api.get(f"actions/runs/{run_id}")
    require(run.get("id") == run_id and run.get("path") == WORKFLOW_PATH
            and run.get("head_repository", {}).get("full_name") == REPOSITORY
            and run.get("event") == "push" and run.get("actor", {}).get("id") == OWNER_ID,
            "not a trusted Development Completion push")
    branch = run.get("head_branch")
    require(isinstance(branch, str) and re.fullmatch(r"work/LBS-[1-9][0-9]*", branch),
            "invalid Development Completion Work branch")
    revision = sha(run.get("head_sha"))
    request = commit(api, revision)
    message = request.get("message", "")
    lines = [line for line in message.splitlines() if line.startswith("Release-Intent-Comment:")]
    if not lines:
        return None  # Legacy/manual Work-Path: no automatic release authorization.
    require(len(lines) == 1 and re.fullmatch(r"Release-Intent-Comment: [1-9][0-9]*", lines[0]),
            "ambiguous release intent trailer")
    issue = int(branch.rsplit("-", 1)[1])
    comment_id = int(lines[0].split(": ", 1)[1])
    comment = api.get(f"issues/comments/{comment_id}")
    owner_comment(comment, issue, comment_id)
    intent = parse_intent(comment["body"])
    require(intent.get("issue") == issue and intent.get("comment") == comment_id
            and intent.get("workSha") == revision and intent.get("workBranch") == branch,
            "intent not bound to this run and issue")
    require(isinstance(intent.get("version"), str) and len(intent["version"]) <= 48
            and VERSION.fullmatch(intent["version"]) is not None, "invalid target version in release intent")
    sha(intent.get("mainSha"))
    sha(intent.get("treeSha"))
    require(one_active_intent(api, issue, comment_id), "multiple or missing release-intent ledgers")
    return Context(api, intent, comment, read_state(comment["body"], api, issue, comment_id), run, sha(trusted_main))


def refs_and_gate_status(ctx: Context) -> tuple[str | None, dict]:
    api, i = ctx.api, ctx.intent
    require(exact_ref(api, "heads/main") == i["mainSha"] == ctx.trusted_main
            and exact_ref(api, "heads/" + i["workBranch"]) == i["workSha"],
            "main or frozen Work ref advanced")
    candidates = matching_refs(api, "heads/candidate/")
    releases = matching_refs(api, "heads/release/")
    target = "refs/heads/candidate/v" + i["version"]
    require(not releases and not exact_ref(api, "tags/v" + i["version"]), "conflicting release or tag")
    require(set(candidates).issubset({target}), "another candidate is active")
    actual = candidates.get(target)
    require(actual is None or actual == ctx.state["candidateSha"], "conflicting candidate ref")
    combined = api.get("commits/" + i["workSha"] + "/status")
    statuses = [s for s in combined.get("statuses", []) if s.get("context") == "development-completion/gate"]
    require(len(statuses) == 1, "exact Development Completion status absent")
    return actual, statuses[0]


def validate_context(ctx: Context) -> None:
    api, i, run = ctx.api, ctx.intent, ctx.run
    issue = api.get(f"issues/{i['issue']}")
    require(issue.get("number") == i["issue"] and "pull_request" not in issue, "not a release issue")
    require(any(label.get("name") == "dev-path: work-branch" for label in issue.get("labels", [])),
            "Work-Path not selected")
    request = commit(api, i["workSha"])
    parents = request.get("parents", [])
    require(len(parents) == 1, "freeze commit must have one parent")
    parent = commit(api, parents[0]["sha"])
    base, paths, deletes = changes(api, i["mainSha"], i["workSha"])
    version, previous = config(api, i["workSha"]), config(api, i["mainSha"])
    actual, _ = refs_and_gate_status(ctx)
    message = request.get("message", "").splitlines()
    facts = {
        "issue": issue["number"], "comment": ctx.comment["id"], "owner": ctx.comment["user"]["id"],
        "association": ctx.comment["author_association"], "issueOpen": issue.get("state") == "open",
        "issueStatus": (issue.get("status") or {}).get("name"), "workBranch": run["head_branch"],
        "workSha": run["head_sha"], "treeSha": request["tree"]["sha"], "mainSha": ctx.trusted_main,
        "parentTreeSha": parent["tree"]["sha"], "parentCount": len(parents), "mergeBaseSha": base,
        "requestCount": message.count("Development-Completion: requested"),
        "intentCommentCount": sum(line.startswith("Release-Intent-Comment:") for line in message),
        "intentCommentId": i["comment"], "version": version.get("version"),
        "previousVersion": previous.get("version"), "profile": version.get("releaseProfile"),
        "scopePaths": paths, "protectedFragmentIntent": version.get("protectedFragmentIntent"),
        "repositoryDeleteIntent": version.get("repositoryDeleteIntent"),
        "trustedWorkflows": not any(p.startswith(".github/workflows/") or p in AUTHORITY_PATHS for p in paths),
        "candidateRef": actual, "releaseRef": None, "tagRef": None,
    }
    require(deletes == i["repositoryDeleteIntent"], "actual deletion intent differs")
    validate_intent(i, facts)


def summary_artifact(api: GitHub, run_id: int, attempt: int) -> dict:
    name = f"development-completion-summary-{run_id}-{attempt}"
    rows = api.pages(f"actions/runs/{run_id}/artifacts", "artifacts")
    matches = [a for a in rows if a.get("name") == name and a.get("expired") is False]
    require(len(matches) == 1 and positive(matches[0].get("id")), "exact summary artifact missing or ambiguous")
    require(0 < matches[0].get("size_in_bytes", 0) <= 2_000_000, "summary artifact too large")
    raw = api.request("GET", f"actions/artifacts/{matches[0]['id']}/zip")
    require(len(raw) <= 2_000_000, "summary download too large")
    try:
        with zipfile.ZipFile(io.BytesIO(raw)) as archive:
            require(archive.namelist() == ["development-completion-summary.json"], "unexpected summary archive members")
            info = archive.infolist()[0]
            require(info.file_size <= 512_000, "summary exceeds decompression bound")
            result = strict_json(archive.read(info).decode("utf-8"))
    except (OSError, ValueError, UnicodeError, zipfile.BadZipFile) as exc:
        raise Blocked("invalid summary artifact") from exc
    require(type(result) is dict, "summary must be an object")
    return result


def linux_totals(raw: bytes) -> dict:
    """Read the fixed permanent-validator order from the trusted Linux job log."""
    require(len(raw) <= 16_000_000, "Linux job log exceeds evidence bound")
    lines = raw.decode("utf-8").splitlines()
    prefix = r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]+Z "
    propagation = [m.groups() for line in lines if (m := re.fullmatch(prefix+r"CONTRACT PROPAGATION TOTAL ([0-9]+)/([0-9]+)", line))]
    totals = [m.groups() for line in lines if (m := re.fullmatch(prefix+r"TOTAL ([0-9]+)/([0-9]+)", line))]
    require(len(propagation) == 1 and len(totals) == 4, "mandatory Linux validator totals missing or ambiguous")
    result = {}
    for key, pair in zip(("propagation", "release", "core", "boundary", "regression"), propagation+totals):
        passed, expected = map(int, pair)
        require(passed == expected and expected > 0, "mandatory Linux validator total not green")
        result[key] = {"passed": passed, "expected": expected}
    return result


def gate_facts(ctx: Context) -> dict:
    api, run = ctx.api, ctx.run
    run_id, attempt = run["id"], run.get("run_attempt")
    require(positive(attempt), "invalid run attempt")
    # A known failed run is dispositive, even if its diagnostic artifact is absent.
    require(run.get("status") == "completed", "Development Completion run not terminal")
    conclusion = run.get("conclusion")
    if conclusion != "success":
        disposition = conclusion if conclusion in {"failure", "cancelled", "timed_out", "skipped", "action_required", "neutral", "stale"} else "unknown"
        raise Blocked("Development Completion terminal "+disposition)
    _, status = refs_and_gate_status(ctx)
    jobs = api.pages(f"actions/runs/{run_id}/attempts/{attempt}/jobs", "jobs")
    linux_jobs = [j for j in jobs if j.get("name") == "Linux Full-Worktree Development Completion"]
    require(len(linux_jobs) == 1 and positive(linux_jobs[0].get("id")), "exact Linux job unavailable")
    summary = summary_artifact(api, run_id, attempt)
    require(type(summary.get("linux")) is dict, "Linux summary unavailable")
    summary["linux"]["validatorTotals"] = linux_totals(api.request("GET", f"actions/jobs/{linux_jobs[0]['id']}/logs"))
    gate = {
        "runId": run_id, "runAttempt": attempt, "runSha": run.get("head_sha"),
        "runBranch": run.get("head_branch"), "runStatus": run.get("status"),
        "runConclusion": run.get("conclusion"), "runEvent": run.get("event"),
        "runActor": run.get("actor", {}).get("id"), "runRepository": run.get("head_repository", {}).get("full_name"),
        "workflowPath": run.get("path"), "gateState": status.get("state"),
        "gateDescription": status.get("description"), "gateTarget": status.get("target_url"),
        "summary": summary,
        "jobsPassed": len(jobs) == len(EXPECTED_JOBS) and {j.get("name") for j in jobs} == EXPECTED_JOBS
                      and all(j.get("status") == "completed" and j.get("conclusion") == "success" for j in jobs),
    }
    validate_gate(ctx.intent, gate)
    return gate


def refresh(ctx: Context) -> str | None:
    actual, status = refs_and_gate_status(ctx)
    current = ctx.api.get(f"actions/runs/{ctx.run['id']}")
    require(current.get("run_attempt") == ctx.run["run_attempt"] and current.get("status") == "completed"
            and current.get("conclusion") == "success" and current.get("head_sha") == ctx.intent["workSha"]
            and status.get("state") == "success" and status.get("description") == "PASS main="+ctx.intent["mainSha"]
            and status.get("target_url") == f"https://github.com/{REPOSITORY}/actions/runs/{ctx.run['id']}",
            "Development Completion evidence changed before mutation")
    current_comment = ctx.api.get(f"issues/comments/{ctx.intent['comment']}")
    owner_comment(current_comment, ctx.intent["issue"], ctx.intent["comment"])
    require(current_comment["body"] == ctx.comment["body"], "canonical Issue ledger changed concurrently")
    require(one_active_intent(ctx.api, ctx.intent["issue"], ctx.intent["comment"]), "release intent became ambiguous")
    issue = ctx.api.get(f"issues/{ctx.intent['issue']}")
    require(issue.get("state") == "open" and (issue.get("status") or {}).get("name") == "In progress",
            "issue authorization changed before mutation")
    return actual


def render_entry(intent: dict, state: dict, result: str, reason: str) -> str:
    lines = [ENTRY_BEGIN, "### Candidate Entry — "+result, "Candidate-Entry: "+result, "",
             f"- Frozen Work SHA: `{intent['workSha']}`",
             f"- Exact tree: `{intent['treeSha']}`", f"- Main SHA: `{intent['mainSha']}`",
             f"- Version/profile: v{intent['version']} / {intent['profile']}",
             "- Last verified update: "+now(), "- Decision: "+reason,
             "- Candidate SHA: "+str(state["candidateSha"]), "- Dispatch: "+state["dispatch"]]
    if state["summary"] is not None:
        lines += [f"- Exact Development Completion run: {state['runId']} attempt {state['runAttempt']}",
                  "- Deterministic runtime/audit/baseline, all permanent gates, propagation, intents and Windows: PASS",
                  "- Explicit focused, language, runtime-smoke and ownership evidence: validated release intent"]
        linux = (state["summary"].get("linux") or {}).get("validatorTotals") or {}
        if linux:
            lines.append("- Development Linux totals: "+", ".join(f"{key}={value.get('passed')}/{value.get('expected')}" for key,value in sorted(linux.items())))
        windows = ((state["summary"].get("windows") or {}).get("summary") or {}).get("aggregate") or {}
        if windows:
            lines.append("- Development Windows parser / functional: "+str(windows.get("parserPassed"))+"/"+str(windows.get("parserExpected"))+"; "+str(windows.get("functionalPassed"))+"/"+str(windows.get("functionalExpected")))
    for key in ("candidate", "release", "worker"):
        record = state["observations"].get(key)
        if record:
            if record.get("runId") is None:
                lines.append(f"- {key.title()}: no exact run observed; verification {record.get('verification')}")
            else:
                lines.append(f"- {key.title()} run: {record.get('runId')}, exact SHA {record.get('sha')}, "
                             f"{record.get('status')}/{record.get('conclusion')}, verification {record.get('verification')}")
            if record.get("verification") == "BLOCKED":
                lines.append("- Observation blocker: "+str(record.get("reason", "Missing evidence")))
            if key == "candidate" and record.get("verification") == "PASS":
                evidence = record.get("summary") or {}
                totals = evidence.get("linuxTotals") or {}
                if totals:
                    lines.append("- Candidate Linux totals: "+", ".join(f"{name}={value.get('passed')}/{value.get('expected')}" for name,value in sorted(totals.items())))
                aggregate = (((evidence.get("timing") or {}).get("windows") or {}).get("summary") or {}).get("aggregate") or {}
                if aggregate:
                    lines.append("- Candidate Windows parser / functional: "+str(aggregate.get("parserPassed"))+"/"+str(aggregate.get("parserExpected"))+"; "+str(aggregate.get("functionalPassed"))+"/"+str(aggregate.get("functionalExpected")))
            if key == "release" and record.get("verification") == "PASS":
                summary = record["summary"]
                lines.append(f"- Published main: `{summary['mainSha']}`; PR #{summary['prNumber']}; source tag {summary['sourceTag']}; Final Release Verification PASS")
                if summary.get("sourceCommit"):
                    lines.append("- Exact source commit: "+str(summary["sourceCommit"]))
                for package in ("release", "sourcePackage"):
                    value = summary.get(package)
                    if isinstance(value, dict):
                        lines.append(f"- {package}: {value.get('file')}; {value.get('size')} bytes; SHA-256 {value.get('sha256')}")
                branches = summary.get("branches")
                if isinstance(branches, dict):
                    lines.append("- Branch cleanup: "+", ".join(f"{key}={branches.get(key)}" for key in ("candidateDeleted","releaseDeleted","workDeleted")))
            if key == "worker" and record.get("verification") == "PASS":
                lines.append("- Independent Worker result: "+record["summary"]["result"])
    lines += ["", STATE_PREFIX+compact(state), ENTRY_END]
    return "\n".join(lines)


def update_header(body: str, state: dict, result: str) -> str:
    records = state["observations"]
    if all(records.get(key, {}).get("verification") == "PASS" for key in ("candidate", "release", "worker")):
        phase, agent, action = "Verified publication and separate Worker result", "COMPLETED", "Owner acceptance and Issue closure when applicable"
    elif result == "BLOCKED" or state["dispatch"] in ("FAILED", "UNKNOWN") or any(
            record.get("verification") in ("FAILED", "BLOCKED") for record in records.values()):
        phase, agent, action = "Trusted handoff blocked", "STOPPED", "Reconcile exact refs and existing workflow evidence; no blind retry"
    elif any(record.get("status") in ("queued", "in_progress", "waiting", "pending", "requested") for record in records.values()):
        phase, agent, action = "Hosted release chain", "WAITING_FOR_GITHUB", "Inspect the exact independently running workflow recorded below"
    elif state["dispatch"] in ("REQUESTING", "ACCEPTED"):
        phase, agent, action = "Trusted Candidate Preflight dispatch", "IDLE", "Hosted observation reconciles exact run IDs; no interactive heartbeat required"
    else:
        phase, agent, action = "Trusted Candidate Entry", "ACTIVE", "Verify exact refs before Candidate exposure or dispatch"
    for key, value in (("Last heartbeat", now()), ("Agent-State", agent), ("Current phase", phase), ("Next action", action)):
        pattern = re.compile(r"^\*\*"+re.escape(key)+r":\*\* [^\r\n]*$", re.M)
        require(len(pattern.findall(body)) == 1, "canonical ledger header missing or ambiguous")
        body = pattern.sub(lambda _: f"**{key}:** {value}", body, count=1)
    return body


def save_state(ctx: Context, state: dict, result: str, reason: str) -> None:
    api, i = ctx.api, ctx.intent
    current = api.get(f"issues/comments/{i['comment']}")
    owner_comment(current, i["issue"], i["comment"])
    require(current["body"] == ctx.comment["body"], "canonical Issue ledger changed concurrently")
    start, end = entry_bounds(current["body"])
    body = current["body"][:start] + render_entry(i, state, result, reason) + current["body"][end:]
    body = update_header(body, state, result)
    # The automated block owns exact evidence; also reconcile the conventional
    # status fields when present rather than leave contradictory "not run" text.
    release = state["observations"].get("release", {})
    worker = state["observations"].get("worker", {})
    released = release.get("verification") == "PASS"
    work_head = "`"+i["workSha"]+"`"
    if released:
        work_head += " (published; Work branch deleted)"
    body = re.sub(r"^\*\*Current work head:\*\* [^\r\n]*$", lambda _: "**Current work head:** "+work_head, body, count=1, flags=re.M)
    if released:
        summary = release["summary"]
        release_line = f"PASS — v{i['version']} published in PR #{summary['prNumber']}; main `{summary['mainSha']}`."
        verification_line = "PASS — exact Candidate and release evidence in the canonical Candidate Entry block."
        if worker.get("verification") == "PASS":
            verification_line += " Separate Worker: "+worker["summary"]["result"]+"."
        else:
            verification_line += " Separate Worker: "+str(worker.get("verification", "PENDING"))+"."
        # Replace only the original placeholders, never historical prose.
        body = body.replace("### Release\nNot started.", "### Release\n"+release_line, 1)
        body = body.replace("### Final Release Verification\nNot run.", "### Final Release Verification\n"+verification_line, 1)
        if worker.get("verification") == "PASS":
            body = re.sub(r"(?m)^PASS — exact Candidate and release evidence in the canonical Candidate Entry block\. Separate Worker: (?:PENDING|BLOCKED|FAILED)\.$",
                          lambda _: verification_line, body, count=1)
    def verify_active(value):
        require(parse_intent(value) == i and read_state(value, api, i["issue"], i["comment"]) == state,
                "canonical ledger read-back mismatch")
    def prepatch():
        require(one_active_intent(api,i["issue"],i["comment"]),"active intent changed during archival")
    saved = write_ledger(api, i["issue"], i["comment"], i["version"], current, body, verify_active,
                         prepatch_check=prepatch)
    owner_comment(saved, i["issue"], i["comment"])
    ctx.comment, ctx.state = saved, state


def preflight_runs(ctx: Context, candidate_sha: str) -> list[int]:
    branch = "candidate/v" + ctx.intent["version"]
    rows = ctx.api.pages(f"actions/runs?head_sha={sha(candidate_sha)}", "workflow_runs")
    matches = [r for r in rows if r.get("head_sha") == candidate_sha and r.get("head_branch") == branch
               and r.get("path") == CANDIDATE_WORKFLOW and r.get("event") in ("push", "workflow_dispatch")]
    return [r.get("id") for r in matches]


def publish(ctx: Context, gate: dict) -> dict:
    api, i = ctx.api, ctx.intent
    run_id, attempt = gate["runId"], gate["runAttempt"]
    validate_gate(i, gate)
    actual = refresh(ctx)
    state = dict(ctx.state)
    if state["candidateSha"] is None:
        require(actual is None, "unexpected candidate ref before ledger PASS")
        created = api.post("git/commits", {"message": candidate_message(i, run_id, attempt),
                                          "tree": i["treeSha"], "parents": [i["mainSha"]]})
        candidate_sha = sha(created.get("sha"))
        validate_candidate(i, run_id, attempt, candidate_commit(commit(api, candidate_sha)))
        state.update(candidateSha=candidate_sha, runId=run_id, runAttempt=attempt, summary=gate["summary"])
        save_state(ctx, state, "PASS", "Exact qualified tree and release intent verified before ref exposure.")
    else:
        candidate_sha = state["candidateSha"]
        require(state["runId"] == run_id and state["runAttempt"] == attempt
                and state["summary"] == gate["summary"], "existing Candidate Entry belongs to different evidence")
        validate_candidate(i, run_id, attempt, candidate_commit(commit(api, candidate_sha)))
    actual = refresh(ctx)
    branch = "candidate/v" + i["version"]
    if actual is None:
        require(ctx.state["dispatch"] == "NOT_REQUESTED", "candidate ref missing after dispatch; reconcile existing release")
        try:
            api.post("git/refs", {"ref": "refs/heads/" + branch, "sha": candidate_sha})
        except ApiError:
            require(exact_ref(api, "heads/" + branch) == candidate_sha, "candidate ref creation not confirmed")
    require(refresh(ctx) == candidate_sha, "exact candidate ref not exposed")
    runs = preflight_runs(ctx, candidate_sha)
    decision = dispatch_decision(ctx.state["dispatch"], runs)
    if decision == "observe":
        return {"result": "OBSERVING", "candidateSha": candidate_sha, "candidateRunId": runs[0]}
    state = dict(ctx.state, dispatch="REQUESTING")
    save_state(ctx, state, "PASS", "Candidate ref verified; one explicit dispatch is authorized.")
    require(refresh(ctx) == candidate_sha, "candidate ref advanced before dispatch")
    require(not preflight_runs(ctx, candidate_sha), "Candidate Preflight already exists; reconcile instead of dispatch")
    try:
        api.post("actions/workflows/candidate-preflight.yml/dispatches",
                 {"ref": branch, "inputs": {"candidate_sha": candidate_sha}})
    except ApiError as exc:
        phase = "FAILED" if exc.status in (400, 401, 403, 404, 422) else "UNKNOWN"
        save_state(ctx, dict(ctx.state, dispatch=phase), "PASS",
                   "Dispatch not confirmed; inspect existing exact run before any manual recovery.")
        raise
    save_state(ctx, dict(ctx.state, dispatch="ACCEPTED"), "PASS",
               "Candidate Preflight dispatch accepted; existing gates own promotion and publication.")
    return {"result": "DISPATCHED", "candidateSha": candidate_sha}


def observer_output(result: dict, output_path: str | None) -> None:
    """Expose only the validated exact Candidate identity to the dependent job."""
    if output_path and result.get("result") in ("DISPATCHED", "OBSERVING"):
        revision = sha(result.get("candidateSha"))
        with open(output_path, "a", encoding="utf-8") as handle:
            handle.write("candidate_sha="+revision+"\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run-id", type=int, required=True)
    parser.add_argument("--trusted-main", required=True)
    parser.add_argument("--check-only", action="store_true", help="read-only validation; never create a candidate")
    args = parser.parse_args()
    ctx = None
    try:
        ctx = load_context(GitHub(), args.run_id, args.trusted_main)
        if ctx is None:
            result = {"result": "IGNORED", "reason": "No release intent trailer"}
        else:
            validate_context(ctx)
            gate = gate_facts(ctx)
            result = {"result": "PASS", "workSha": ctx.intent["workSha"]} if args.check_only else publish(ctx, gate)
        if not args.check_only:
            observer_output(result, os.environ.get("GITHUB_OUTPUT"))
        print("LBS_HANDOFF_RESULT="+compact(result))
        return 0
    except (Blocked, KeyError, TypeError, ValueError, UnicodeError) as exc:
        # Never put raw API bodies or arbitrary untrusted strings in the ledger.
        reason = str(exc) if isinstance(exc, Blocked) else "Malformed or incomplete GitHub evidence"
        if ctx is not None and not args.check_only and ctx.state["candidateSha"] is None:
            try:
                save_state(ctx, ctx.state, "BLOCKED", reason)
            except Blocked:
                pass  # The failed workflow is authoritative if the ledger cannot be safely updated.
        print("LBS_HANDOFF_RESULT="+compact({"result": "BLOCKED", "reason": reason}), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
