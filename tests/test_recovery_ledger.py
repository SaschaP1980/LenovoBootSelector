#!/usr/bin/env python3
"""LBS-349: exercise actual trusted ledger writer, without live API writes."""
import copy
import json
import unittest
import datetime as dt
from pathlib import Path
from unittest.mock import patch


from test_candidate_entry import A, D, intent, gate
import candidate_entry as entry
import recovery_ledger as ledger
import recovery_ledger_cli as owner


class LedgerApi:
    """An Issue/comment transport fixture. Writes are recorded, not published."""
    def __init__(self, value):
        self.active = copy.deepcopy(value)
        self.archives = {}
        self.events = []
        self.post_fault = None
        self.patch_fault = None
        self.read_fault = None
        self.drift = False
        self.command = None
        self.issue = {"number":intent()["issue"],"state":"open","status":{"name":"In progress"}}

    def get(self, endpoint):
        self.events.append(("GET", endpoint))
        if endpoint == "git/ref/heads/main":
            return {"object":{"sha":A}}
        if endpoint.startswith("git/matching-refs/"):
            return []
        if endpoint == f"issues/{self.issue['number']}":
            return copy.deepcopy(self.issue)
        comment_id = int(endpoint.split("/")[-1])
        if self.command and comment_id==self.command["id"]:
            return copy.deepcopy(self.command)
        if comment_id == self.active["id"]:
            if self.drift and self.archives:
                self.drift=False
                self.active["body"]+="\nConcurrent owner edit\n"
                self.active["updated_at"]="2026-12-09T23:28:00Z"
            return copy.deepcopy(self.active)
        if comment_id not in self.archives:
            raise entry.ApiError("GET",404)
        value=copy.deepcopy(self.archives[comment_id])
        if self.read_fault is not None:
            value=self.read_fault(value)
        return value

    def pages(self, endpoint, key=None):
        self.events.append(("LIST", endpoint))
        if endpoint.startswith("git/matching-refs/"):
            prefix="refs/"+endpoint[len("git/matching-refs/"):]
            return copy.deepcopy([x for x in getattr(self,"refs",[]) if x["ref"].startswith(prefix)])
        return copy.deepcopy([self.active, *self.archives.values(), *([self.command] if self.command else [])])

    def post(self, endpoint, body):
        self.events.append(("POST", endpoint))
        assert endpoint == f"issues/{intent()['issue']}/comments"
        if self.post_fault=="denied":
            raise entry.ApiError("POST",403)
        comment_id = 900000 + len(self.archives)
        result = dict(self.active, id=comment_id, body=body["body"],
                      user={"id": 41898282, "login": "github-actions[bot]", "type": "Bot"},
                      author_association="NONE")
        self.archives[comment_id] = result
        if self.post_fault=="lost":
            raise entry.ApiError("POST",None)
        if self.post_fault=="empty":
            return None
        return copy.deepcopy(result)

    def patch(self, endpoint, body):
        self.events.append(("PATCH", endpoint))
        assert endpoint == f"issues/comments/{self.active['id']}"
        assert len(body["body"].encode("utf-8")) <= 65536
        if self.patch_fault=="denied":
            raise entry.ApiError("PATCH",403)
        self.active["body"] = body["body"]
        self.active["updated_at"]="2026-12-09T23:28:01Z"
        if self.patch_fault=="lost":
            raise entry.ApiError("PATCH",None)
        if self.patch_fault=="drift":
            self.active["body"]+="\nConcurrent final edit\n"
        return copy.deepcopy(self.active)


def fixture(length=60315):
    i = intent()
    state = dict(entry.initial_state(), candidateSha=D, runId=10, runAttempt=1,
                 summary=gate()["summary"], dispatch="ACCEPTED")
    header = f"""## LBS-{i['issue']} — Rolling Build & Release Recovery State

**Last heartbeat:** 2026-12-09T23:27:54Z
**Agent-State:** WAITING_FOR_GITHUB
**Issue:** LBS-{i['issue']} / #{i['issue']}
**Base main:** `{i['mainSha']}`
**Work branch:** `{i['workBranch']}`
**Current work head:** `{i['workSha']}`
**Last product checkpoint:** `{i['workSha']}`
**Target version:** v{i['version']}
**Release profile:** `{i['profile']}`
**Release level:** Hotfix
**Current phase:** Hosted release chain
**Next action:** Inspect exact independently running workflow

### Chat origin

- Originating Work-Chat-ID: `LBS322CHAT112233445566`

### Readable update

- Checkpoint: 2
- Progress: Focused native qualification completed.
- Tests: 39/39 focused checks passed.
- Outstanding: Full hosted qualification.
- Limitations: No physical acceptance claimed.
- Next: Inspect exact independently running workflow.

### Release

Not started.

### Final Release Verification

Not run.

"""
    tail = "\n" + entry.render_entry(i, state, "PASS", "Exact qualified state") + "\nLBS_RELEASE_INTENT=" + json.dumps(i) + "\n"
    section = "### Historical checkpoints\n\n"
    # Same observed capacity as archived LBS-310 legacy ledger; synthetic history
    # avoids importing live authorization markers or actual Issue state.
    records = "".join(f"Historical attempt {n:04}: failed gate and original UTC evidence retained.\n" for n in range(1200))
    remaining = length - len(header) - len(section) - len(tail)
    assert 0 < remaining <= len(records)
    body = header + section + records[:remaining] + tail
    assert len(body) == length
    comment = {"id": i["comment"], "issue_url": f"https://api.github.com/{entry.PREFIX}issues/{i['issue']}",
               "user": {"id": entry.OWNER_ID, "login": "SaschaP1980"}, "author_association": "OWNER",
               "updated_at": "2026-12-09T23:27:54Z", "body": body}
    api = LedgerApi(comment)
    ctx = entry.Context(api, i, comment, state, {"id": 10, "run_attempt": 1}, A)
    return ctx


def terminal_state(ctx):
    state = copy.deepcopy(ctx.state)
    state["observations"] = {
        "candidate": {"runId": 20, "sha": D, "status": "completed", "conclusion": "success",
                      "verification": "PASS", "summary": {"fixtureTotals": {f"contract-{i:04}": i for i in range(500)}}},
        "release": {"runId": 21, "sha": D, "status": "completed", "conclusion": "success",
                    "verification": "PASS", "summary": {"mainSha": A, "prNumber": 33,
                    "sourceTag": "v"+ctx.intent["version"], "result": "PASS"}},
        "worker": {"runId": 22, "sha": A, "status": "completed", "conclusion": "success",
                   "verification": "PASS", "summary": {"result": "HEALTH_ONLY_PASS"}},
    }
    return state


class RecoveryLedgerTests(unittest.TestCase):
    def test_near_limit_terminal_observation_preserves_history_and_completes(self):
        ctx = fixture()
        original = ctx.comment["body"]
        state = terminal_state(ctx)
        self.assertEqual(entry.parse_intent(original), ctx.intent)
        self.assertEqual(entry.read_state(original), ctx.state)
        # RED on the unchanged save_state capacity guard; no Candidate needed.
        entry.save_state(ctx, state, "PASS", "Autonomous release observation: COMPLETED")
        self.assertEqual(ctx.state, state)
        self.assertEqual(entry.parse_intent(ctx.comment["body"]), ctx.intent)
        self.assertIn("**Agent-State:** COMPLETED", ctx.comment["body"])
        self.assertLess(len(ctx.comment["body"].encode("utf-8")), 60315)
        self.assertTrue(ctx.api.archives, "history must be archived, never discarded")
        events = [event[0] for event in ctx.api.events]
        self.assertLess(events.index("POST"), events.index("PATCH"))
        self.assertEqual(ctx.api.active["id"], ctx.intent["comment"])


    def save(self, ctx, state=None):
        with patch.object(entry,"now",return_value="2026-12-09T23:28:01Z"), patch.object(ledger.time,"sleep"):
            entry.save_state(ctx,state or terminal_state(ctx),"PASS","Autonomous release observation: COMPLETED")

    def test_exact_prior_and_render_reconstruct(self):
        ctx=fixture()
        original=ctx.comment["body"]
        self.save(ctx)
        ref=ledger.head_from(ctx.comment["body"])
        records=list(ledger.history(ctx.api,ctx.intent["issue"],ctx.intent["comment"],ref))
        self.assertEqual([x[2]["kind"] for x in records],["render","prior"])
        self.assertEqual(records[-1][1],original)
        self.assertEqual(records[-1][2]["sha256"],ledger.digest(original.encode("utf-8")))
        self.assertEqual(entry.read_state(ctx.comment["body"],ctx.api,ctx.intent["issue"],ctx.intent["comment"]),ctx.state)
        self.assertTrue(ledger.one_active_intent(ctx.api,ctx.intent["issue"],ctx.intent["comment"]))
        for row in ctx.api.archives.values():
            self.assertLessEqual(ledger.size(row["body"]),ledger.HARD_BYTES)
            self.assertNotIn("\nLBS_RELEASE_INTENT=",row["body"])
            self.assertNotIn("\nLBS_HANDOFF_STATE=",row["body"])
        audit=owner.audit(ctx.api,ctx.intent["issue"],ctx.intent["comment"],emit=lambda _:None)
        self.assertEqual(audit["revisions"],2)
        self.assertEqual(audit["orphanSegments"],0)

    def test_captured_sanitized_310_shape(self):
        shape=json.loads((Path(__file__).parent/"fixtures/lbs349_310_shape.json").read_text())
        self.assertEqual(shape["originalCharacters"],60315)
        self.assertEqual(sum(x["characters"] for x in shape["sectionLengths"]),60315)
        ctx=fixture()
        old=ctx.comment["body"]
        # Captured historical headings and their size distribution, with only
        # synthetic evidence and the fixture's own valid live binding.
        start=old.index("### Historical checkpoints")
        end=old.index(entry.ENTRY_BEGIN)
        budget=end-start
        records=[]
        for item in shape["sectionLengths"]:
            heading=item["heading"]
            if heading=="header" or heading.startswith("### Candidate Entry") or heading[4:] in ledger.SECTIONS:
                continue
            records.append(heading+"\n"+("h"*min(item["characters"],800))+"\n")
        history_text="".join(records)
        self.assertLess(len(history_text),budget)
        replacement=history_text+("z"*(budget-len(history_text)-1))+"\n"
        ctx.comment["body"]=old[:start]+replacement+old[end:]
        ctx.api.active=copy.deepcopy(ctx.comment)
        self.assertEqual(len(ctx.comment["body"]),60315)
        exact=ctx.comment["body"]
        self.save(ctx)
        records=list(ledger.history(ctx.api,ctx.intent["issue"],ctx.intent["comment"],ledger.head_from(ctx.comment["body"])))
        self.assertEqual(records[-1][1],exact)

    def test_unicode_and_capacity_boundaries(self):
        for limit in (ledger.SOFT_BYTES,ledger.HARD_BYTES):
            self.assertEqual(ledger.size("x"*(limit-1)),limit-1)
            self.assertEqual(ledger.size("x"*limit),limit)
            self.assertEqual(ledger.size("x"*(limit+1)),limit+1)
        self.assertEqual(ledger.size("é😀"),6)
        with self.assertRaises(entry.Blocked):
            ledger.size("\ud800")
        for n in (10000,39000,40000,40001,65535,65536):
            with self.subTest(length=n):
                ctx=fixture(n)
                exact=ctx.comment["body"].replace("Historical attempt","😀istorical attempt")
                ctx.comment["body"]=exact
                ctx.api.active=copy.deepcopy(ctx.comment)
                self.save(ctx)
                self.assertLessEqual(ledger.size(ctx.comment["body"]),ledger.HARD_BYTES)
                revisions=list(ledger.history(ctx.api,ctx.intent["issue"],ctx.intent["comment"],ledger.head_from(ctx.comment["body"])))
                self.assertEqual(revisions[-1][1],exact)

    def test_large_single_summary_archived_with_exact_state(self):
        ctx=fixture(10000)
        state=terminal_state(ctx)
        state["observations"]["candidate"]["summary"]["large"]="ä😀"*30000
        self.save(ctx,state)
        self.assertLessEqual(ledger.size(ctx.comment["body"]),ledger.SOFT_BYTES)
        self.assertEqual(entry.read_state(ctx.comment["body"],ctx.api,ctx.intent["issue"],ctx.intent["comment"]),state)
        self.assertGreater(len(ctx.api.archives),6)

    def test_small_legacy_and_many_revisions_bounded_index(self):
        ctx=fixture(6000)
        first=ctx.comment["body"]
        prior=[]
        for n in range(24):
            prior.append(ctx.comment["body"])
            state=copy.deepcopy(ctx.state)
            state["observations"]={"candidate":{"runId":20,"sha":D,"status":"in_progress","verification":"PENDING","revision":n}}
            self.save(ctx,state)
            self.assertEqual(ctx.comment["body"].count(ledger.HEAD_PREFIX),1)
            self.assertLess(ledger.size(ctx.comment["body"]),ledger.SOFT_BYTES)
        records=list(ledger.history(ctx.api,ctx.intent["issue"],ctx.intent["comment"],ledger.head_from(ctx.comment["body"])))
        self.assertEqual([value for _,value,meta in records if meta["kind"]=="prior"],list(reversed(prior)))
        self.assertEqual(records[-1][1],first)

    def test_lost_or_empty_archive_post_response_reconciled_without_replay(self):
        for fault in ("lost","empty"):
            with self.subTest(fault=fault):
                ctx=fixture()
                ctx.api.post_fault=fault
                self.save(ctx)
                posts=[x for x in ctx.api.events if x[0]=="POST"]
                self.assertEqual(len(posts),len(ctx.api.archives))

    def test_denied_archive_post_preserves_active(self):
        ctx=fixture()
        exact=ctx.api.active["body"]
        ctx.api.post_fault="denied"
        with self.assertRaises(entry.Blocked):
            self.save(ctx)
        self.assertEqual(ctx.api.active["body"],exact)
        self.assertFalse(any(x[0]=="PATCH" for x in ctx.api.events))

    def test_archive_independent_readback_corruption_author_and_issue(self):
        faults=[lambda x:dict(x,body=x["body"]+"!"),
                lambda x:dict(x,user={"id":123,"login":"other","type":"User"}),
                lambda x:dict(x,issue_url=x["issue_url"]+"9")]
        for fault in faults:
            with self.subTest(fault=fault):
                ctx=fixture()
                exact=ctx.api.active["body"]
                ctx.api.read_fault=fault
                with self.assertRaises(entry.Blocked):
                    self.save(ctx)
                self.assertEqual(ctx.api.active["body"],exact)
                self.assertFalse(any(x[0]=="PATCH" for x in ctx.api.events))

    def test_lost_patch_response_exact_readback(self):
        ctx=fixture()
        ctx.api.patch_fault="lost"
        self.save(ctx)
        self.assertEqual(ctx.api.active["body"],ctx.comment["body"])
        self.assertEqual(len([x for x in ctx.api.events if x[0]=="PATCH"]),1)

    def test_patch_denied_retry_reuses_exact_archives(self):
        ctx=fixture()
        old=ctx.comment["body"]
        ctx.api.patch_fault="denied"
        with self.assertRaises(entry.Blocked):
            self.save(ctx)
        self.assertEqual(ctx.api.active["body"],old)
        ids=set(ctx.api.archives)
        result=owner.audit(ctx.api,ctx.intent["issue"],ctx.intent["comment"],emit=lambda _:None)
        self.assertEqual(result["orphanSegments"],len(ids))
        ctx.api.patch_fault=None
        self.save(ctx)
        self.assertEqual(set(ctx.api.archives),ids)
        self.assertEqual(owner.audit(ctx.api,ctx.intent["issue"],ctx.intent["comment"],emit=lambda _:None)["orphanSegments"],0)

    def test_concurrent_drift_blocks_before_patch(self):
        ctx=fixture()
        old=ctx.comment["body"]
        ctx.api.drift=True
        with self.assertRaises(entry.Blocked):
            self.save(ctx)
        self.assertEqual(ctx.api.active["body"],old+"\nConcurrent owner edit\n")
        self.assertFalse(any(x[0]=="PATCH" for x in ctx.api.events))

    def test_final_readback_drift_does_not_claim_success(self):
        ctx=fixture()
        old=ctx.comment["body"]
        ctx.api.patch_fault="drift"
        with self.assertRaises(entry.Blocked):
            self.save(ctx)
        self.assertEqual(ctx.comment["body"],old)
        self.assertIn("Concurrent final edit",ctx.api.active["body"])
        self.assertTrue(ctx.api.archives)

    def test_missing_corrupt_ancestor_blocks_reader_and_writer(self):
        for fault in ("missing","corrupt"):
            with self.subTest(fault=fault):
                ctx=fixture()
                self.save(ctx)
                ancestor=min(ctx.api.archives)
                if fault=="missing":
                    del ctx.api.archives[ancestor]
                else:
                    ctx.api.archives[ancestor]["body"]+="!"
                with self.assertRaises(entry.Blocked):
                    entry.read_state(ctx.comment["body"],ctx.api,ctx.intent["issue"],ctx.intent["comment"])
                count=len([x for x in ctx.api.events if x[0]=="PATCH"])
                with self.assertRaises(entry.Blocked):
                    self.save(ctx)
                self.assertEqual(len([x for x in ctx.api.events if x[0]=="PATCH"]),count)

    def test_duplicate_archive_segment_and_active_intent_fail_closed(self):
        ctx=fixture()
        ctx.api.patch_fault="denied"
        with self.assertRaises(entry.Blocked):
            self.save(ctx)
        first=ctx.api.archives[min(ctx.api.archives)]
        ctx.api.archives[999999]=dict(first,id=999999)
        ctx.api.patch_fault=None
        with self.assertRaises(entry.Blocked):
            self.save(ctx)
        ctx=fixture()
        ctx.api.archives[999999]=dict(ctx.api.active,id=999999)
        with self.assertRaises(entry.Blocked):
            ledger.one_active_intent(ctx.api,ctx.intent["issue"],ctx.intent["comment"])

    def test_invalid_archive_head_and_state_reference(self):
        ctx=fixture()
        self.save(ctx)
        body=ctx.comment["body"]
        with self.assertRaises(entry.Blocked):
            entry.read_state(body)
        with self.assertRaises(entry.Blocked):
            entry.read_state(body+"\n"+ledger.HEAD_PREFIX+"{}",ctx.api,ctx.intent["issue"],ctx.intent["comment"])
        state_line=next(x for x in body.splitlines() if x.startswith(ledger.STATE_PREFIX))
        env=json.loads(state_line[len(ledger.STATE_PREFIX):])
        env["archive"]["id"]+=1
        tampered=body.replace(state_line,ledger.STATE_PREFIX+ledger.compact(env))
        with self.assertRaises(entry.Blocked):
            entry.read_state(tampered,ctx.api,ctx.intent["issue"],ctx.intent["comment"])

    def test_manual_owner_command_provenance_and_exact_lease(self):
        ctx=fixture(6000)
        # A manual, nonpublication ledger has no automatic intent or state.
        body=ctx.comment["body"]
        body=body[:body.index(entry.ENTRY_BEGIN)]
        body+="\n### Active recovery facts\n\nCurrent scope and evidence; unresolved: none.\n"
        ctx.api.active["body"]=body
        ctx.comment=copy.deepcopy(ctx.api.active)
        proposed=body.replace("Inspect exact independently running workflow","Prepare focused owner validation")
        command=owner.make_command(ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],ctx.comment,proposed)
        ctx.api.command=dict(ctx.api.active,id=800001,body=command,created_at="2026-12-09T23:28:00Z",updated_at="2026-12-09T23:28:00Z")
        event={"action":"created","repository":{"full_name":entry.REPOSITORY},
               "issue":{"number":ctx.intent["issue"]},"comment":copy.deepcopy(ctx.api.command)}
        env={"GITHUB_REPOSITORY":entry.REPOSITORY,"GITHUB_EVENT_NAME":"issue_comment",
             "GITHUB_ACTOR_ID":str(entry.OWNER_ID),"GITHUB_RUN_ATTEMPT":"1","GITHUB_SHA":A}
        stamp=dt.datetime(2026,12,9,23,28,1,tzinfo=dt.timezone.utc)
        for key,bad in (("GITHUB_ACTOR_ID","123"),("GITHUB_RUN_ATTEMPT","2"),("GITHUB_SHA",D)):
            with self.subTest(key=key):
                with self.assertRaises(entry.Blocked):
                    owner.owner_event(ctx.api,event,dict(env,**{key:bad}),now=stamp)
        result=owner.owner_event(ctx.api,event,env,now=stamp)
        self.assertEqual(result["result"],"PASS")
        self.assertIn("Prepare focused owner validation",ctx.api.active["body"])
        self.assertEqual(owner.audit(ctx.api,ctx.intent["issue"],ctx.intent["comment"],emit=lambda _:None)["revisions"],1)
        count=len(ctx.api.archives)
        with self.assertRaises(entry.Blocked):
            owner.owner_event(ctx.api,event,env,now=stamp)
        self.assertEqual(len(ctx.api.archives),count)

    def initial_repair_fixture(self):
        ctx=fixture(6000)
        manual=ctx.comment["body"][:ctx.comment["body"].index(entry.ENTRY_BEGIN)]
        manual+="\n### Active recovery facts\n\nInitial nonpublication checkpoint.\n"
        # Reproduce the exact LBS-304 structural defect without live authority.
        block=(entry.ENTRY_BEGIN+"\n### Candidate Entry — BLOCKED\nCandidate-Entry: BLOCKED\n\n"
               "Awaiting exact authorized Development Completion.\n"+
               ledger.STATE_PREFIX+json.dumps(entry.initial_state(),separators=(",",":"))+"\n"+entry.ENTRY_END)
        original=manual+block+"\n"
        ctx.api.active["body"]=original
        ctx.comment=copy.deepcopy(ctx.api.active)
        proposed=manual+"### Candidate Entry — BLOCKED\n\nCandidate-Entry: BLOCKED\n\nNo release intent.\n"
        stamp=dt.datetime(2026,12,9,23,28,1,tzinfo=dt.timezone.utc)
        env={"GITHUB_REPOSITORY":entry.REPOSITORY,"GITHUB_EVENT_NAME":"issue_comment",
             "GITHUB_ACTOR_ID":str(entry.OWNER_ID),"GITHUB_RUN_ATTEMPT":"1","GITHUB_SHA":A}
        return ctx,original,proposed,env,stamp

    def send_initial_repair(self,ctx,proposed,env,stamp):
        command=owner.make_command(ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],
                                   ctx.api.active,proposed)
        ctx.api.command=dict(ctx.api.active,id=800001,body=command,created_at="2026-12-09T23:28:00Z",
                             updated_at="2026-12-09T23:28:00Z")
        event={"action":"created","repository":{"full_name":entry.REPOSITORY},
               "issue":{"number":ctx.intent["issue"]},"comment":copy.deepcopy(ctx.api.command)}
        return owner.owner_event(ctx.api,event,env,now=stamp)

    def test_repair_initial_state_without_intent_archives_exact_prior(self):
        ctx,original,proposed,env,stamp=self.initial_repair_fixture()
        with self.assertRaises(entry.Blocked):
            owner.get_intent_state(ctx.api,ctx.intent["issue"],ctx.intent["comment"],original)
        result=self.send_initial_repair(ctx,proposed,env,stamp)
        self.assertEqual(result["result"],"PASS")
        self.assertEqual(ctx.api.active["id"],ctx.intent["comment"])
        self.assertEqual(owner.get_intent_state(ctx.api,ctx.intent["issue"],ctx.intent["comment"],
                                                ctx.api.active["body"]),(None,None))
        self.assertNotIn(ledger.STATE_PREFIX,ctx.api.active["body"])
        self.assertNotIn("LBS_RELEASE_INTENT=",ctx.api.active["body"])
        records=list(ledger.history(ctx.api,ctx.intent["issue"],ctx.intent["comment"],
                                    ledger.head_from(ctx.api.active["body"])))
        self.assertEqual(len(records),1)
        self.assertEqual(records[0][1],original)
        self.assertEqual(records[0][2]["sha256"],ledger.digest(ledger.raw_text(original)))
        events=[event[0] for event in ctx.api.events]
        self.assertLess(events.index("POST"),events.index("PATCH"))
        self.assertEqual(owner.audit(ctx.api,ctx.intent["issue"],ctx.intent["comment"],emit=lambda _:None)["orphanSegments"],0)

    def test_repair_rejects_noninitial_duplicate_authority_and_live_refs(self):
        for kind in ("dispatched","bool-schema","duplicate","outside-block","pass-disposition","new-intent","new-state","live-ref","release-ref"):
            with self.subTest(kind=kind):
                ctx,original,proposed,env,stamp=self.initial_repair_fixture()
                line=next(x for x in original.splitlines() if x.startswith(ledger.STATE_PREFIX))
                if kind=="dispatched":
                    original=original.replace(line,ledger.STATE_PREFIX+ledger.compact(dict(entry.initial_state(),candidateSha=D)))
                elif kind=="bool-schema":
                    original=original.replace(line,ledger.STATE_PREFIX+ledger.compact(dict(entry.initial_state(),schemaVersion=True)))
                elif kind=="duplicate":
                    original=original.replace(line,line+"\n"+line)
                elif kind=="outside-block":
                    original=original.replace(line+"\n","")+line+"\n"
                elif kind=="pass-disposition":
                    original=original.replace("Candidate-Entry: BLOCKED","Candidate-Entry: PASS")
                elif kind=="new-intent":
                    proposed=proposed+"\nLBS_RELEASE_INTENT="+json.dumps(ctx.intent)+"\n"
                elif kind=="new-state":
                    proposed=proposed+"\n"+line+"\n"
                elif kind=="live-ref":
                    ctx.api.refs=[{"ref":"refs/heads/candidate/v"+ctx.intent["version"],"object":{"sha":D}}]
                elif kind=="release-ref":
                    ctx.api.refs=[{"ref":"refs/heads/release/v"+ctx.intent["version"],"object":{"sha":D}}]
                ctx.api.active["body"]=original
                with self.assertRaises(entry.Blocked):
                    self.send_initial_repair(ctx,proposed,env,stamp)
                self.assertEqual(ctx.api.active["body"],original)
                self.assertFalse(any(x[0] in ("POST","PATCH") for x in ctx.api.events))

    def test_owner_proposal_cannot_fabricate_machine_evidence(self):
        ctx=fixture(6000)
        body=ctx.comment["body"]
        fabricated=copy.deepcopy(ctx.state)
        fabricated["observations"]={"release":{"verification":"PASS"}}
        line=next(x for x in body.splitlines() if x.startswith(ledger.STATE_PREFIX))
        proposed=body.replace(line,ledger.STATE_PREFIX+ledger.compact(fabricated))
        with self.assertRaises(entry.Blocked):
            owner.normalize_proposal(ctx.api,ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],body,proposed)

    def test_owner_proposal_integrity_and_bound(self):
        ctx=fixture(6000)
        command=owner.make_command(ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],ctx.comment,ctx.comment["body"])
        for bad in (command+"!",command.replace("LBS_LEDGER_UPDATE_V1","LBS_LEDGER_UPDATE_V2",1),
                    command.replace('"proposalBytes":','"unexpectedBytes":',1)):
            with self.assertRaises(entry.Blocked):
                owner.parse_command(bad)
        with self.assertRaises(entry.Blocked):
            owner.make_command(ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],ctx.comment,"x"*45001)


    def test_owner_proposal_stale_author_and_closed_issue(self):
        ctx=fixture(6000)
        body=ctx.comment["body"][:ctx.comment["body"].index(entry.ENTRY_BEGIN)]+"\n### Active recovery facts\n\nCurrent scope and evidence; unresolved: none.\n"
        ctx.api.active["body"]=body
        ctx.comment=copy.deepcopy(ctx.api.active)
        proposed=body.replace("Inspect exact independently running workflow","Prepare focused owner validation")
        command=owner.make_command(ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],ctx.comment,proposed)
        ctx.api.command=dict(ctx.api.active,id=800001,body=command,created_at="2026-12-09T23:28:00Z",updated_at="2026-12-09T23:28:00Z")
        event={"action":"created","repository":{"full_name":entry.REPOSITORY},
               "issue":{"number":ctx.intent["issue"]},"comment":copy.deepcopy(ctx.api.command)}
        env={"GITHUB_REPOSITORY":entry.REPOSITORY,"GITHUB_EVENT_NAME":"issue_comment",
             "GITHUB_ACTOR_ID":str(entry.OWNER_ID),"GITHUB_RUN_ATTEMPT":"1","GITHUB_SHA":A}
        stamp=dt.datetime(2026,12,9,23,28,1,tzinfo=dt.timezone.utc)
        with self.assertRaises(entry.Blocked):
            owner.owner_event(ctx.api,event,env,now=stamp+dt.timedelta(minutes=16))
        original=ctx.api.command["updated_at"]
        ctx.api.command["updated_at"]="2026-12-09T23:28:01Z"
        with self.assertRaises(entry.Blocked):
            owner.owner_event(ctx.api,event,env,now=stamp)
        ctx.api.command["updated_at"]=original
        ctx.api.issue["state"]="closed"
        with self.assertRaises(entry.Blocked):
            owner.owner_event(ctx.api,event,env,now=stamp)
        self.assertFalse(any(x[0] in ("POST","PATCH") for x in ctx.api.events))

    def test_readable_proposal_exact_projection_and_legacy_compatibility(self):
        ctx=fixture(6000)
        proposed=ctx.comment["body"]
        command=owner.make_command(ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],ctx.comment,proposed)
        meta,decoded=owner.parse_command(command)
        self.assertEqual(decoded,proposed)
        self.assertTrue(command.startswith(owner.COMMAND_V2+"\n"))
        self.assertIn("<details>\n<summary>Technical recovery payload",command)
        self.assertIn("39/39 focused checks passed",command.split("<details>",1)[0])
        self.assertNotIn(meta["proposalSha256"],command.split("<details>",1)[0])
        self.assertIn("Proposed update",command)
        old="\n".join(ledger.technical_lines(command,owner.COMMAND,owner.COMMAND_V2))
        self.assertEqual(owner.parse_command(old),(meta,proposed))
        for bad in (command.replace("39/39","40/40",1),
                    command.replace("<details>","<details open>",1),
                    command.replace("</details>","</details>\nExtra",1),
                    command.replace("Proposed update","Verified update",1),
                    command.replace("<summary>","<summary>Injected ",1)):
            with self.assertRaises(entry.Blocked):
                owner.parse_command(bad)

    def test_readable_proposal_maximum_capacity_and_unicode(self):
        ctx=fixture(6000)
        proposed=ctx.comment["body"].replace("Focused native qualification completed.",
                   "Unicode ä😀 <details> [link](https://example.invalid) @owner")
        unpadded=proposed
        proposed+="x"*(owner.PROPOSAL_BYTES-ledger.size(proposed))
        self.assertEqual(ledger.size(proposed),45000)
        command=owner.make_command(ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],ctx.comment,proposed)
        self.assertLessEqual(ledger.size(command),ledger.HARD_BYTES)
        self.assertEqual(owner.parse_command(command)[1],proposed)
        self.assertNotIn("<details>",command.split("\n\n<details>",1)[0])
        self.assertIn("&lt;details",command)
        self.assertIn("&#64;owner",command)
        # Reject malformed fields independently of the payload-capacity guard.
        for bad in (unpadded.replace("- Tests:","- Invalid:",1),
                    unpadded.replace("### Readable update","### Missing update",1),
                    unpadded.replace("39/39 focused checks passed.","x"*241,1),
                    unpadded.replace("39/39 focused checks passed.","\u202ePASS",1),
                    unpadded+"\n### Readable update\n\n- Checkpoint: duplicate\n"):
            with self.assertRaises(entry.Blocked):
                owner.make_command(ctx.intent["issue"],ctx.intent["comment"],ctx.intent["version"],ctx.comment,bad)

    def test_mixed_legacy_new_history_and_old_orphan_reuse(self):
        ctx=fixture()
        original=ctx.comment["body"]
        with patch.object(ledger,"segment_body",ledger.legacy_segment_body):
            self.save(ctx)
        old_bodies={k:v["body"] for k,v in ctx.api.archives.items()}
        prior=ctx.comment["body"]
        self.save(ctx)
        self.assertTrue(all(ctx.api.archives[k]["body"]==v for k,v in old_bodies.items()))
        self.assertTrue(any(v["body"].startswith(ledger.SEGMENT_V2+"\n") for v in ctx.api.archives.values()))
        records=list(ledger.history(ctx.api,ctx.intent["issue"],ctx.intent["comment"],ledger.head_from(ctx.comment["body"])))
        self.assertEqual(records[-1][1],original)
        self.assertIn(prior,[v for _,v,_ in records])
        self.assertEqual(owner.audit(ctx.api,ctx.intent["issue"],ctx.intent["comment"],emit=lambda _:None)["orphanSegments"],0)
        ctx=fixture()
        ctx.api.patch_fault="denied"
        with patch.object(ledger,"segment_body",ledger.legacy_segment_body):
            with self.assertRaises(entry.Blocked):
                self.save(ctx)
        old_bodies={k:v["body"] for k,v in ctx.api.archives.items()}
        ctx.api.patch_fault=None
        self.save(ctx)
        self.assertEqual({k:v["body"] for k,v in ctx.api.archives.items()},old_bodies)

    def test_new_archive_exact_envelope_and_cross_format_duplicate(self):
        ctx=fixture()
        ctx.api.patch_fault="denied"
        with self.assertRaises(entry.Blocked):
            self.save(ctx)
        first=ctx.api.archives[min(ctx.api.archives)]
        body=first["body"]
        self.assertTrue(body.startswith(ledger.SEGMENT_V2+"\n"))
        self.assertIn("<details>\n<summary>Archived recovery data",body)
        lines=ledger.technical_lines(body,ledger.SEGMENT,ledger.SEGMENT_V2)
        meta=json.loads(lines[1])
        ref={"id":first["id"],"sequence":meta["sequence"],"part":meta["part"],
             "sha256":ledger.digest(ledger.raw_text(body))}
        _,chunk=ledger.parse_segment(body,ctx.intent["issue"],ctx.intent["comment"],ref)
        self.assertEqual(len(chunk),28000)
        self.assertLessEqual(ledger.size(body),ledger.HARD_BYTES)
        bad=body.replace("Archived recovery data","Unexpected data",1)
        with self.assertRaises(entry.Blocked):
            ledger.parse_segment(bad,ctx.intent["issue"],ctx.intent["comment"],
                                 dict(ref,sha256=ledger.digest(ledger.raw_text(bad))))
        ctx.api.archives[999999]=dict(first,id=999999,body=ledger.legacy_segment_body(meta,chunk))
        ctx.api.patch_fault=None
        event_count=len(ctx.api.events)
        with self.assertRaises(entry.Blocked):
            self.save(ctx)
        self.assertFalse(any(x[0]=="PATCH" for x in ctx.api.events[event_count:]))


if __name__ == "__main__":
    unittest.main(verbosity=2)
