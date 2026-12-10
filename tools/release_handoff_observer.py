#!/usr/bin/env python3
"""Read-only run reconciliation plus canonical Issue ledger update; no release writes."""
from __future__ import annotations

import argparse
import re
import sys
import time

from candidate_entry import (
    ApiError, Context, GitHub, candidate_commit, commit, compact, config,
    owner_comment, positive, read_state, save_state, sha, linux_totals, load_context,
)
from candidate_entry_policy import (
    Blocked, OWNER_ID, REPOSITORY, parse_intent, require, strict_json, validate_candidate,
)

BOT_ID = 41898282
CANDIDATE = ".github/workflows/candidate-preflight.yml"
RELEASE = ".github/workflows/release.yml"
WORKER = ".github/workflows/deploy-diagnostics-worker.yml"
CANDIDATE_CONTEXTS = {"preflight/candidate", "preflight/linux", "preflight/windows-powershell51"}
RELEASE_CONTEXTS = {
    "release/source-integrity", "release/core", "release/boundary", "release/regression",
    "release/package", "release/reproducibility", "release/history", "release/tag",
}


def run_record(run: dict) -> dict:
    require(positive(run.get("id")) and positive(run.get("run_attempt")), "invalid observed run identity")
    return {"runId": run["id"], "attempt": run["run_attempt"], "sha": sha(run.get("head_sha")),
            "status": run.get("status"), "conclusion": run.get("conclusion"),
            "event": run.get("event"), "actor": run.get("actor", {}).get("id"),
            "createdUtc": run.get("created_at"), "updatedUtc": run.get("updated_at"),
            "verification": "PENDING"}


def provenance(message: str) -> tuple[int, int] | None:
    lines = message.splitlines()
    found = {}
    for key in ("Issue", "Comment"):
        prefix = "LBS-Handoff-"+key+":"
        values = [line for line in lines if line.startswith(prefix)]
        if values:
            require(len(values) == 1 and re.fullmatch(re.escape(prefix)+r" [1-9][0-9]*", values[0]),
                    "ambiguous handoff provenance")
            found[key] = int(values[0].split(": ", 1)[1])
    if not found:
        return None
    require(set(found) == {"Issue", "Comment"}, "incomplete handoff provenance")
    return found["Issue"], found["Comment"]


def run_provenance(run: dict) -> None:
    require(run.get("head_repository", {}).get("full_name") == REPOSITORY
            and run.get("path") in (CANDIDATE, RELEASE, WORKER)
            and run.get("event") in ("push", "workflow_dispatch")
            and run.get("actor", {}).get("id") in (OWNER_ID, BOT_ID),
            "untrusted observed workflow run")


def worker_candidate(api: GitHub, main_sha: str) -> str:
    prs = [p for p in api.pages("commits/"+sha(main_sha)+"/pulls")
           if p.get("merge_commit_sha") == main_sha and p.get("base", {}).get("ref") == "main"
           and p.get("state") == "closed" and p.get("merged_at")]
    require(len(prs) == 1 and positive(prs[0].get("number")), "published main does not identify one merged PR")
    commits = api.pages(f"pulls/{prs[0]['number']}/commits")
    require(len(commits) == 2, "publication PR does not identify exact candidate and publication commits")
    return sha(commits[0].get("sha"))


def load(api: GitHub, run_id: int) -> Context | None:
    require(positive(run_id), "invalid observation run ID")
    run = api.get(f"actions/runs/{run_id}")
    require(run.get("id") == run_id, "run ID mismatch")
    run_provenance(run)
    revision = sha(run.get("head_sha"))
    candidate_sha = worker_candidate(api, revision) if run["path"] == WORKER else revision
    value = commit(api, candidate_sha)
    binding = provenance(value.get("message", ""))
    if binding is None:
        return None  # Manual/legacy candidate or initial trusted automation bootstrap.
    issue, comment_id = binding
    comment = api.get(f"issues/comments/{comment_id}")
    owner_comment(comment, issue, comment_id)
    intent = parse_intent(comment["body"])
    state = read_state(comment["body"], api, issue, comment_id)
    require(intent.get("issue") == issue and intent.get("comment") == comment_id
            and state["candidateSha"] == candidate_sha, "observation not bound to authorized candidate")
    validate_candidate(intent, state["runId"], state["runAttempt"], candidate_commit(value))
    branch = {"path": run["path"], "head_branch": run.get("head_branch")}
    expected = {CANDIDATE: "candidate/v"+intent["version"],
                RELEASE: "release/v"+intent["version"], WORKER: "main"}[branch["path"]]
    require(branch["head_branch"] == expected, "observation branch mismatch")
    return Context(api, intent, comment, state, run, intent["mainSha"])


def load_candidate(api: GitHub, revision: str) -> Context:
    """Bind the dependent observer to the actual authorized frozen request.
    Work/main refs may already be cleaned or advanced; do not reauthorize writes.
    """
    revision = sha(revision)
    value = commit(api, revision)
    binding = provenance(value.get("message", ""))
    require(binding is not None, "observer requires automatic Candidate provenance")
    issue, comment_id = binding
    comment = api.get(f"issues/comments/{comment_id}")
    owner_comment(comment, issue, comment_id)
    intent = parse_intent(comment["body"])
    state = read_state(comment["body"], api, issue, comment_id)
    require(intent.get("authorization") == "publish"
            and intent.get("issue") == issue and intent.get("comment") == comment_id
            and state["candidateSha"] == revision and state["dispatch"] != "NOT_REQUESTED",
            "observer not bound to authorized dispatched Candidate")
    validate_candidate(intent, state["runId"], state["runAttempt"], candidate_commit(value))
    ctx = load_context(api, state["runId"], intent["mainSha"])
    require(ctx is not None and ctx.intent == intent and ctx.state == state
            and ctx.comment["body"] == comment["body"], "observer authorization changed during binding")
    run, summary = ctx.run, state["summary"]
    require(run.get("status") == "completed" and run.get("conclusion") == "success"
            and run.get("run_attempt") == state["runAttempt"]
            and summary.get("result") == "PASS" and summary.get("runId") == state["runId"]
            and summary.get("runAttempt") == state["runAttempt"]
            and summary.get("workSha") == intent["workSha"] and summary.get("mainSha") == intent["mainSha"],
            "observer Development Completion binding invalid")
    return ctx


def marker(raw: bytes, prefix: str) -> str:
    require(len(raw) <= 16_000_000, "workflow log exceeds evidence bound")
    lines = raw.decode("utf-8").splitlines()
    pattern = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]+Z "+re.escape(prefix)+r"(.+)$")
    values = [m.group(1).strip() for line in lines if (m := pattern.fullmatch(line))]
    require(len(values) == 1, "missing or ambiguous "+prefix+" evidence")
    return values[0]


def job_marker(api: GitHub, run: dict, job_name: str, prefix: str) -> str:
    jobs = api.pages(f"actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs", "jobs")
    matching = [job for job in jobs if job.get("name") == job_name]
    require(len(matching) == 1 and positive(matching[0].get("id"))
            and matching[0].get("status") == "completed" and matching[0].get("conclusion") == "success",
            "required terminal job evidence missing")
    return marker(api.request("GET", f"actions/jobs/{matching[0]['id']}/logs"), prefix)


def json_marker(api: GitHub, run: dict, job_name: str, prefix: str) -> dict:
    value = strict_json(job_marker(api, run, job_name, prefix))
    require(type(value) is dict, "machine-readable summary must be an object")
    return value


def exact_run(api: GitHub, revision: str, path: str, branch: str) -> dict | None:
    rows = api.pages("actions/runs?head_sha="+sha(revision), "workflow_runs")
    matches = [r for r in rows if r.get("head_sha") == revision and r.get("path") == path
               and r.get("head_branch") == branch and r.get("event") in ("push", "workflow_dispatch")]
    require(len(matches) <= 1, "multiple exact workflow runs; manual reconciliation required")
    if not matches:
        return None
    run_provenance(matches[0])
    return matches[0]


def verify_candidate(ctx: Context, run: dict) -> dict:
    api, i, revision = ctx.api, ctx.intent, ctx.state["candidateSha"]
    require(run.get("event") == "workflow_dispatch" and run.get("actor", {}).get("id") == BOT_ID,
            "Candidate run is not the automatic dispatch")
    linux = json_marker(api, run, "Linux Candidate Preflight", "CANDIDATE_PREFLIGHT_SUMMARY=")
    timing = json_marker(api, run, "Promote exact candidate", "CANDIDATE_TIMING_SUMMARY=")
    require(linux.get("result") == "PASS" and linux.get("mode") == "candidate"
            and linux.get("candidateSha") == revision and linux.get("testedSha") == revision
            and linux.get("mainSha") == i["mainSha"] and linux.get("version") == i["version"]
            and linux.get("contractPropagation") == "PASS"
            and linux.get("protectedFragmentIntent") == i["protectedFragmentIntent"]
            and linux.get("repositoryDeleteIntent") == i["repositoryDeleteIntent"],
            "Candidate Linux summary mismatches")
    require(timing.get("candidateSha") == revision and timing.get("policy") == "always",
            "Candidate promotion summary mismatches")
    windows = (timing.get("windows") or {}).get("summary") or {}
    totals = windows.get("aggregate") or {}
    require(windows.get("result") == "PASS" and windows.get("mode") == "required-candidate-gate"
            and windows.get("testedSha") == revision and windows.get("candidateSha") == revision
            and windows.get("version") == i["version"]
            and (windows.get("runner") or {}).get("os") == "Windows"
            and isinstance(windows.get("powerShellVersion"), str)
            and windows["powerShellVersion"].startswith("5.1.")
            and all(positive(totals.get(k+"Expected")) and totals.get(k+"Passed") == totals[k+"Expected"]
                    for k in ("parser", "functional")), "Candidate Windows summary mismatches")
    statuses = api.get("commits/"+revision+"/status").get("statuses", [])
    actual = [s for s in statuses if s.get("context") in CANDIDATE_CONTEXTS]
    require(len(actual) == 3 and {s.get("context") for s in actual} == CANDIDATE_CONTEXTS
            and all(s.get("state") == "success" for s in actual), "Candidate 3/3 contexts not green")
    jobs = api.pages(f"actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs", "jobs")
    matches = [j for j in jobs if j.get("name") == "Linux Candidate Preflight"]
    require(len(matches) == 1 and positive(matches[0].get("id")), "exact Candidate Linux job unavailable")
    totals = linux_totals(api.request("GET", f"actions/jobs/{matches[0]['id']}/logs"))
    return {"linux": linux, "linuxTotals": totals, "timing": timing}


def verify_release(ctx: Context, run: dict) -> dict:
    api, i, revision = ctx.api, ctx.intent, ctx.state["candidateSha"]
    require(run.get("event") == "workflow_dispatch" and run.get("actor", {}).get("id") == BOT_ID,
            "Release run is not the automatic dispatch")
    summary = json_marker(api, run, "release", "RELEASE_VERIFICATION_SUMMARY=")
    require(summary.get("schemaVersion") == 1 and summary.get("result") == "PASS"
            and summary.get("candidateSha") == revision and summary.get("version") == i["version"]
            and summary.get("sourceTag") == "v"+i["version"]
            and all(summary.get(k) is True for k in (
                "candidatePreflight", "latestConsistent", "releaseZipConsistent", "reproducible",
                "historicalZipIntegrity", "preActivationVerified")),
            "Release verification not bound to candidate or not PASS")
    for field, contexts in (("candidateGates", CANDIDATE_CONTEXTS), ("releaseStatuses", RELEASE_CONTEXTS)):
        value = summary.get(field) or {}
        require(value.get("expected") == len(contexts) and value.get("success") == len(contexts)
                and set(value.get("contexts") or []) == contexts, "Release gate count or contexts invalid")
    branches = summary.get("branches") or {}
    require(branches.get("workBranch") == i["workBranch"]
            and all(branches.get(k) is True for k in ("candidateDeleted", "releaseDeleted", "workDeleted")),
            "Release branch cleanup incomplete")
    main_sha = sha(summary.get("mainSha"))
    require(summary.get("mergeCommitSha") == main_sha
            and (summary.get("mergeStrategy") or {}).get("parentSha") == i["mainSha"]
            and (summary.get("mergeStrategy") or {}).get("treeIdenticalToVerifiedPrHead") is True
            and positive(summary.get("prNumber")), "Release merge evidence invalid")
    pr = api.get(f"pulls/{summary['prNumber']}")
    require(pr.get("merged") is True and pr.get("merge_commit_sha") == main_sha
            and pr.get("base", {}).get("ref") == "main"
            and config(api, main_sha).get("version") == i["version"],
            "independent publication read-back mismatches")
    sha(summary.get("sourceCommit"))
    require((summary.get("sourceTree") or {}).get("zipFree") is True
            and (summary.get("sourceTree") or {}).get("cacheFree") is True, "source tree verification incomplete")
    return summary


def verify_worker(ctx: Context, run: dict, main_sha: str) -> dict:
    require(run.get("head_sha") == main_sha and run.get("head_branch") == "main"
            and run.get("event") == "workflow_dispatch" and run.get("actor", {}).get("id") == BOT_ID,
            "Worker run not bound to automatic publication handoff")
    value = job_marker(ctx.api, run, "deploy", "WORKER_DEPLOY_RESULT=")
    match = re.fullmatch(r"(HEALTH_ONLY_PASS|DEPLOYED_AND_HEALTHY) fingerprint=([0-9a-f]{64})(?: receipt=([1-9][0-9]*))?", value)
    require(match is not None and (match.group(1) == "DEPLOYED_AND_HEALTHY") == bool(match.group(3)),
            "Worker health/deployment evidence missing")
    return {"result": match.group(1), "fingerprint": match.group(2), "mainSha": main_sha,
            "receipt": int(match.group(3)) if match.group(3) else None}


def inspect_run(run: dict, verify) -> dict:
    record = run_record(run)
    if run.get("status") != "completed":
        return record
    if run.get("conclusion") != "success":
        record["verification"] = "FAILED"
        return record
    try:
        record["summary"] = verify()
        record["verification"] = "PASS"
    except (Blocked, KeyError, TypeError, ValueError, UnicodeError) as exc:
        record["verification"] = "BLOCKED"
        record["reason"] = str(exc) if isinstance(exc, Blocked) else "Malformed or incomplete run evidence"
    return record


def reconcile(ctx: Context) -> dict:
    api, i, state = ctx.api, ctx.intent, ctx.state
    revision = state["candidateSha"]
    observations = dict(state["observations"])
    for key, path, branch, verify in (
        ("candidate", CANDIDATE, "candidate/v"+i["version"], verify_candidate),
        ("release", RELEASE, "release/v"+i["version"], verify_release),
    ):
        run = exact_run(api, revision, path, branch)
        if run is not None:
            observations[key] = inspect_run(run, lambda: verify(ctx, run))
        elif key in observations:
            observations[key] = dict(observations[key], verification="BLOCKED", reason="Previously observed exact run absent")
    release = observations.get("release", {})
    if release.get("verification") == "PASS":
        main_sha = release["summary"]["mainSha"]
        run = exact_run(api, main_sha, WORKER, "main")
        if run is not None:
            observations["worker"] = inspect_run(run, lambda: verify_worker(ctx, run, main_sha))
        elif "worker" in observations:
            observations["worker"] = dict(observations["worker"], verification="BLOCKED", reason="Previously observed exact Worker run absent")
        if ctx.run.get("path") == WORKER:
            require(ctx.run.get("head_sha") == main_sha, "Worker event not bound to verified release")
    return observations


def disposition(observations: dict) -> str:
    if any(v.get("verification") in ("BLOCKED", "FAILED") for v in observations.values()):
        return "BLOCKED"
    if all(observations.get(k, {}).get("verification") == "PASS" for k in ("candidate", "release", "worker")):
        return "COMPLETED"
    return "WAITING"


def observation_result(ctx: Context, observations: dict, phase: str, check_only: bool) -> dict:
    state = dict(ctx.state, observations=observations)
    candidate = observations.get("candidate", {})
    if candidate.get("event") == "workflow_dispatch" and candidate.get("actor") == BOT_ID:
        state["dispatch"] = "ACCEPTED"
    if not check_only and state != ctx.state:
        save_state(ctx, state, "PASS", "Autonomous release observation: "+phase)
    return {"result": phase, "candidateSha": state["candidateSha"],
            "runs": {k: v.get("runId") for k, v in observations.items() if v.get("runId") is not None}}


def watch(api: GitHub, revision: str, wait_seconds: int, check_only: bool = False) -> dict:
    """Bounded reconciliation; no publication side effects, no recursive event."""
    require(type(wait_seconds) is int and 1 <= wait_seconds <= 2400, "invalid observation time bound")
    deadline = time.monotonic() + wait_seconds
    binding = None
    while True:
        ctx = load_candidate(api, revision)
        immutable = (ctx.intent, ctx.state["candidateSha"], ctx.state["runId"], ctx.state["runAttempt"])
        require(binding is None or binding == immutable, "observation binding changed")
        binding = immutable
        observations = reconcile(ctx)
        phase = disposition(observations)
        if phase != "WAITING":
            return observation_result(ctx, observations, phase, check_only)
        remaining = deadline-time.monotonic()
        if remaining <= 0:
            key = next(k for k in ("candidate","release","worker")
                       if observations.get(k, {}).get("verification") != "PASS")
            record = dict(observations.get(key, {"status": "not_observed"}))
            record.update(verification="BLOCKED", reason="Bounded observation expired; reconcile exact existing runs")
            observations[key] = record
            return observation_result(ctx, observations, "BLOCKED", check_only)
        observation_result(ctx, observations, phase, check_only)
        time.sleep(min(20, remaining))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    identity = parser.add_mutually_exclusive_group(required=True)
    identity.add_argument("--run-id", type=int)
    identity.add_argument("--candidate-sha")
    parser.add_argument("--wait-seconds", type=int, default=2400)
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()
    try:
        if args.candidate_sha is not None:
            result = watch(GitHub(), args.candidate_sha, args.wait_seconds, args.check_only)
            print("LBS_HANDOFF_OBSERVATION="+compact(result))
            return 0 if result["result"] == "COMPLETED" else 1
        ctx = load(GitHub(), args.run_id)
        if ctx is None:
            result = {"result": "IGNORED", "reason": "No automated candidate provenance"}
        else:
            observations = reconcile(ctx)
            phase = disposition(observations)
            result = observation_result(ctx, observations, phase, args.check_only)
        print("LBS_HANDOFF_OBSERVATION="+compact(result))
        return 1 if result["result"] == "BLOCKED" else 0
    except (Blocked, KeyError, TypeError, ValueError, UnicodeError) as exc:
        reason = str(exc) if isinstance(exc, Blocked) else "Malformed or incomplete GitHub evidence"
        print("LBS_HANDOFF_OBSERVATION="+compact({"result": "BLOCKED", "reason": reason}), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
