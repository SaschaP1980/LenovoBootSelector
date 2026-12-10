#!/usr/bin/env python3
"""Read-only ledger reconstruction and strictly bound owner-comment ledger updates."""
from __future__ import annotations

import argparse
import base64
import binascii
import datetime as dt
import json
import html
import os
from pathlib import Path
import re
import sys

from candidate_entry import GitHub, initial_state, read_state, sha, matching_refs, entry_bounds
from candidate_entry_policy import Blocked, OWNER_ID, REPOSITORY, parse_intent, require, strict_json
from release_common import classify_release_level
from recovery_ledger import (
    SOFT_BYTES, HARD_BYTES, SEGMENT, SEGMENT_V2, STATE_PREFIX, HEADER_KEYS, VERSION, UTC, compact,
    comment_identity, digest, head_from, history, iter_comments, one_active_ledger,
    optional_intent_line, parse_segment, positive, raw_text, recovery_header, size,
    verify_history, write_ledger, is_technical_comment, technical_lines, wrap_technical,
)

COMMAND = "LBS_LEDGER_UPDATE_V1"
COMMAND_V2 = "<!-- LBS_LEDGER_UPDATE_V2 -->"
PROPOSAL_BYTES = 45000
SUMMARY_FIELDS = ("Checkpoint","Progress","Tests","Outstanding","Limitations","Next")
SUMMARY_FIELD_BYTES = 240
SUMMARY_BYTES = 4096
PROPOSAL_KEYS = {"schemaVersion","issue","ledger","version","sourceSha256","sourceUpdatedUtc",
                 "proposalSha256","proposalBytes"}


def readable_summary(proposed: str, meta: dict) -> str:
    # Project only explicit, bounded, owner-authored fields in the exact proposed
    # ledger. No inference of PASS, missing tests, acceptance or machine authority.
    blocks=re.findall(r"(?ms)^### Readable update\n(.*?)(?=^### |^<!-- |\Z)",proposed)
    require(len(blocks)==1,"one explicit Readable update section is required")
    rows=blocks[0].strip().splitlines()
    require(len(rows)==len(SUMMARY_FIELDS),"invalid Readable update field count")
    values={}
    for key,row in zip(SUMMARY_FIELDS,rows):
        prefix="- "+key+": "
        require(row.startswith(prefix),"invalid Readable update field or order")
        value=row[len(prefix):]
        require(bool(value) and value==value.strip() and value.isprintable()
                and size(value)<=SUMMARY_FIELD_BYTES,"invalid or oversized Readable update field")
        escaped=re.sub(r"([\\`*_{}\[\]()#+.!|~>-])",r"\\\1",value)
        values[key]=html.escape(escaped,quote=False).replace("@","&#64;")
    summary=(f"**Recovery Ledger Update - LBS-{meta['issue']}**\n\n"
             f"v{meta['version']} · Checkpoint: {values['Checkpoint']} · Proposed update\n\n"+
             "  \n".join(f"**{key}:** {values[key]}" for key in SUMMARY_FIELDS[1:]))
    require(size(summary)<=SUMMARY_BYTES,"Readable update summary exceeds safe capacity")
    return summary


def command_body(meta: dict, proposed: str) -> str:
    payload=COMMAND+"\n"+compact(meta)+"\n"+base64.b64encode(raw_text(proposed)).decode("ascii")
    return wrap_technical(COMMAND_V2,readable_summary(proposed,meta),
                          f"Technical recovery payload ({meta['proposalBytes']:,} bytes)",payload)


def parse_command(body: str) -> tuple[dict,str]:
    require(size(body)<=HARD_BYTES, "owner proposal exceeds hard comment capacity")
    lines=technical_lines(body,COMMAND,COMMAND_V2)
    meta=strict_json(lines[1])
    require(type(meta) is dict and set(meta)==PROPOSAL_KEYS and type(meta["schemaVersion"]) is int
            and meta["schemaVersion"]==1 and positive(meta["issue"]) and positive(meta["ledger"])
            and isinstance(meta["version"],str) and VERSION.fullmatch(meta["version"]) is not None
            and isinstance(meta["sourceUpdatedUtc"],str) and UTC.fullmatch(meta["sourceUpdatedUtc"]) is not None
            and all(isinstance(meta[k],str) and re.fullmatch(r"[a-f0-9]{64}",meta[k]) is not None
                    for k in ("sourceSha256","proposalSha256"))
            and positive(meta["proposalBytes"]) and meta["proposalBytes"]<=PROPOSAL_BYTES,
            "invalid owner ledger proposal metadata")
    try:
        raw=base64.b64decode(lines[2],validate=True)
        proposed=raw.decode("utf-8",errors="strict")
    except (ValueError,binascii.Error,UnicodeError) as exc:
        raise Blocked("owner ledger proposal encoding invalid") from exc
    require(len(raw)==meta["proposalBytes"] and digest(raw)==meta["proposalSha256"]
            and base64.b64encode(raw).decode("ascii")==lines[2],"owner ledger proposal integrity mismatch")
    if body.startswith(COMMAND_V2+"\n"):
        require(command_body(meta,proposed)==body,"owner proposal presentation or summary mismatch")
    return meta,proposed


def make_command(issue: int, ledger: int, version: str, current: dict, proposed: str) -> str:
    comment_identity(current,issue,ledger,active=True)
    raw=raw_text(proposed)
    require(0<len(raw)<=PROPOSAL_BYTES,"owner proposal exceeds original payload capacity")
    meta={"schemaVersion":1,"issue":issue,"ledger":ledger,"version":version,
          "sourceSha256":digest(raw_text(current["body"])),"sourceUpdatedUtc":current.get("updated_at"),
          "proposalSha256":digest(raw),"proposalBytes":len(raw)}
    body=command_body(meta,proposed)
    parse_command(body)
    return body


def validate_header(body: str, issue: int, version: str, *, manual=False) -> None:
    require(body.startswith(f"## LBS-{issue} — Rolling Build & Release Recovery State"),
            "owner proposal does not identify canonical ledger")
    header=recovery_header(body)
    header_lines=[line.rstrip() for line in header.splitlines()]
    require(f"**Issue:** LBS-{issue} / #{issue}" in header_lines
            and f"**Target version:** v{version}" in header_lines
            and any(line.startswith(f"**Work branch:** \x60work/LBS-{issue}\x60")
                    for line in header_lines),"owner proposal recovery header binding invalid")
    if manual:
        facts=re.findall(r"(?ms)^### Active recovery facts\n(.*?)(?=^### |^<!-- |\Z)",body)
        require(len(facts)==1 and 0<size(facts[0].strip())<=4000,
                "manual update requires bounded explicit Active recovery facts")
        require(size(body)<=SOFT_BYTES,"manual proposal must compact before exceeding soft capacity")


def get_intent_state(api, issue: int, ledger: int, body: str) -> tuple[dict|None,dict|None]:
    line=optional_intent_line(body)
    if line is None:
        require(not any(x.startswith(STATE_PREFIX) for x in body.splitlines()),
                "machine state without live intent")
        return None,None
    intent=parse_intent(body)
    require(intent.get("issue")==issue and intent.get("comment")==ledger
            and intent.get("workBranch")==f"work/LBS-{issue}"
            and intent.get("authorization")=="publish","owner proposal intent binding mismatch")
    return intent,read_state(body,api,issue,ledger)


def prior_intent_state_for_owner_update(api, issue: int, ledger: int, version: str,
                                        body: str, proposed: str):
    """Repair only a first-revision, never-authorized initial handoff placeholder.

    Keep normal reads strict. The old bytes still go through the shared archive
    writer; this does not establish a live intent or executable handoff state.
    """
    lines=[x for x in body.splitlines() if x.startswith(STATE_PREFIX)]
    if optional_intent_line(body) is not None or not lines:
        return get_intent_state(api,issue,ledger,body)
    validate_header(body,issue,version,manual=True)
    require(head_from(body) is None and len(lines)==1,
            "initial placeholder repair requires a unique unarchived state")
    start,end=entry_bounds(body)
    block=body[start:end].splitlines()
    require(lines[0] in block and "Candidate-Entry: BLOCKED" in block,
            "initial placeholder repair requires blocked in-block state")
    require(compact(strict_json(lines[0][len(STATE_PREFIX):]))==compact(initial_state()),
            "initial placeholder repair requires exactly empty handoff state")
    require(optional_intent_line(proposed) is None
            and not any(x.startswith(STATE_PREFIX) for x in proposed.splitlines()),
            "initial placeholder repair must remove state without introducing authority")
    # The returned comparison value is never persisted as authority. It forces
    # the existing authority-change checks, including the no-release-ref lease.
    return None,initial_state()


def terminal(state: dict) -> bool:
    observations=state["observations"]
    return (state["candidateSha"] is None or
            all(observations.get(k,{}).get("verification")=="PASS" for k in ("candidate","release","worker")))


def normalize_proposal(api, issue: int, ledger: int, version: str, old: str, proposed: str):
    require(head_from(proposed)==head_from(old),"owner proposal changed verified archive head")
    old_intent,old_state=prior_intent_state_for_owner_update(api,issue,ledger,version,old,proposed)
    new_intent,new_state=get_intent_state(api,issue,ledger,proposed)
    validate_header(proposed,issue,version,manual=new_intent is None)
    if new_intent is not None:
        require(new_intent.get("version")==version,"owner proposal version differs from live intent")
    if optional_intent_line(old)!=optional_intent_line(proposed) or old_state!=new_state:
        require(new_state is None or new_state==initial_state(),
                "owner proposal cannot manufacture machine-owned release evidence")
        require(not matching_refs(api,"heads/candidate/") and not matching_refs(api,"heads/release/"),
                "owner proposal cannot replace live release authority during publication")
        if old_state is not None and old_state["candidateSha"] is not None:
            require(terminal(old_state),"old dispatched release is not terminal; reconcile before new intent")
            try:
                classify_release_level(old_intent["version"],version)
            except RuntimeError as exc:
                raise Blocked("new release intent must increase the published version") from exc
    if new_state is not None:
        # The existing archived state reference is bound to the old head. Hydrate
        # exact machine state before advancing history; do not let an old archive
        # become new authorization.
        lines=[line for line in proposed.splitlines() if line.startswith(STATE_PREFIX)]
        require(len(lines)==1,"owner proposal machine state ambiguous")
        proposed=proposed.replace(lines[0],STATE_PREFIX+compact(new_state),1)
    return proposed,new_intent,new_state


def owner_event(api, event: dict, env: dict, *, now=None) -> dict:
    require(env.get("GITHUB_REPOSITORY")==REPOSITORY and env.get("GITHUB_EVENT_NAME")=="issue_comment"
            and env.get("GITHUB_ACTOR_ID")==str(OWNER_ID) and env.get("GITHUB_RUN_ATTEMPT")=="1"
            and event.get("action")=="created" and (event.get("repository") or {}).get("full_name")==REPOSITORY,
            "untrusted owner ledger command event")
    issue=event.get("issue") or {}
    event_comment=event.get("comment") or {}
    issue_number,command_id=issue.get("number"),event_comment.get("id")
    require(positive(issue_number) and positive(command_id) and "pull_request" not in issue,
            "owner ledger command must belong to an Issue")
    current_main=sha((api.get("git/ref/heads/main").get("object") or {}).get("sha"))
    require(current_main==sha(env.get("GITHUB_SHA")),"trusted main changed before owner update")
    command=api.get(f"issues/comments/{command_id}")
    comment_identity(command,issue_number,command_id)
    require((command.get("user") or {}).get("id")==OWNER_ID and command.get("author_association")=="OWNER"
            and command.get("body")==event_comment.get("body")
            and command.get("created_at")==command.get("updated_at")==event_comment.get("created_at"),
            "owner ledger command edited, changed or unauthorized")
    try:
        created=dt.datetime.fromisoformat(command["created_at"].replace("Z","+00:00"))
        age=((now or dt.datetime.now(dt.timezone.utc))-created).total_seconds()
    except (TypeError,ValueError,KeyError) as exc:
        raise Blocked("owner ledger command timestamp invalid") from exc
    require(0<=age<=900,"owner ledger command is stale")
    meta,proposed=parse_command(command["body"])
    require(meta["issue"]==issue_number and meta["ledger"]!=command_id,"owner ledger command binding invalid")
    ledger=meta["ledger"]
    current_issue=api.get(f"issues/{issue_number}")
    require(current_issue.get("number")==issue_number and current_issue.get("state")=="open"
            and "pull_request" not in current_issue and (current_issue.get("status") or {}).get("name")=="In progress",
            "owner ledger command requires open In progress Issue")
    current=api.get(f"issues/comments/{ledger}")
    comment_identity(current,issue_number,ledger,active=True)
    require(digest(raw_text(current["body"]))==meta["sourceSha256"]
            and current.get("updated_at")==meta["sourceUpdatedUtc"],"owner proposal base ledger changed; reconcile")
    require(one_active_ledger(api,issue_number,ledger,False),"canonical active ledger absent")
    prepared,expected_intent,expected_state=normalize_proposal(
        api,issue_number,ledger,meta["version"],current["body"],proposed)

    def verify(value):
        validate_header(value,issue_number,meta["version"],manual=expected_intent is None)
        intent,state=get_intent_state(api,issue_number,ledger,value)
        require(intent==expected_intent and state==expected_state,"owner ledger state readback mismatch")

    # Exact current main and Issue authorization are still required at mutation
    # entry. Hosted writers share one concurrency group; manual simultaneous
    # GitHub edits are prohibited because REST PATCH has no compare-and-swap.
    old_intent,old_state=prior_intent_state_for_owner_update(
        api,issue_number,ledger,meta["version"],current["body"],prepared)
    changing_authority=(old_intent!=expected_intent or old_state!=expected_state
                        or optional_intent_line(current["body"])!=optional_intent_line(prepared))
    def prepatch():
        require(sha((api.get("git/ref/heads/main").get("object") or {}).get("sha"))==current_main,
                "trusted main changed during owner update")
        actual_issue=api.get(f"issues/{issue_number}")
        require(actual_issue.get("state")=="open" and (actual_issue.get("status") or {}).get("name")=="In progress",
                "Issue authorization changed during owner update")
        actual_command=api.get(f"issues/comments/{command_id}")
        comment_identity(actual_command,issue_number,command_id)
        require(actual_command.get("body")==command["body"] and actual_command.get("updated_at")==command["updated_at"]
                and (actual_command.get("user") or {}).get("id")==OWNER_ID
                and actual_command.get("author_association")=="OWNER","owner command changed during update")
        require(one_active_ledger(api,issue_number,ledger,False),"active ledger identity changed during update")
        if changing_authority:
            require(not matching_refs(api,"heads/candidate/") and not matching_refs(api,"heads/release/"),
                    "release refs appeared during owner authority update")
    prepatch()
    saved=write_ledger(api,issue_number,ledger,meta["version"],current,prepared,verify,
                       owner_update=True,prepatch_check=prepatch)
    require(one_active_ledger(api,issue_number,ledger,expected_intent is not None),
            "active ledger identity changed after owner update")
    return {"result":"PASS","issue":issue_number,"ledger":ledger,"command":command_id,
            "bodySha256":digest(raw_text(saved["body"])),"bodyBytes":size(saved["body"]),
            "archiveHead":head_from(saved["body"])}


def audit(api, issue: int, ledger: int, *, emit=print) -> dict:
    current=api.get(f"issues/comments/{ledger}")
    comment_identity(current,issue,ledger,active=True)
    require(one_active_ledger(api,issue,ledger,optional_intent_line(current["body"]) is not None),
            "canonical active ledger identity mismatch")
    reachable=set()
    revisions=0
    def mark(ref):
        require(ref["id"] not in reachable,"archive segment reused in chain")
        reachable.add(ref["id"])
    for _,_,_ in history(api,issue,ledger,head_from(current["body"]),mark):
        revisions+=1
    orphan_count=0
    for row in iter_comments(api,issue):
        body=row.get("body","")
        if not isinstance(body,str) or not is_technical_comment(body,SEGMENT,SEGMENT_V2):
            continue
        comment_id=row.get("id")
        if comment_id in reachable:
            continue
        comment_identity(row,issue,comment_id)
        lines=technical_lines(body,SEGMENT,SEGMENT_V2)
        meta=strict_json(lines[1])
        ref={"id":comment_id,"sha256":digest(raw_text(body)),
             "sequence":meta.get("sequence"),"part":meta.get("part")}
        from recovery_ledger import pointer
        parse_segment(body,issue,ledger,pointer(ref))
        orphan_count+=1
        emit("LBS_LEDGER_ORPHAN="+compact({"id":comment_id,"sequence":meta["sequence"],
             "part":meta["part"],"kind":meta["kind"],"sourceSha256":meta["sourceSha256"]}))
    return {"result":"PASS","issue":issue,"ledger":ledger,"activeBytes":size(current["body"]),
            "revisions":revisions,"linkedSegments":len(reachable),"orphanSegments":orphan_count,
            "archiveHead":head_from(current["body"])}


def main() -> int:
    parser=argparse.ArgumentParser(description=__doc__)
    mode=parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check-size",type=Path)
    mode.add_argument("--audit",action="store_true")
    mode.add_argument("--reconstruct",type=int,metavar="SEQUENCE")
    mode.add_argument("--make-proposal",type=Path)
    mode.add_argument("--owner-update-event",type=Path)
    parser.add_argument("--issue",type=int)
    parser.add_argument("--ledger",type=int)
    parser.add_argument("--version")
    parser.add_argument("--output",type=Path)
    args=parser.parse_args()
    try:
        if args.check_size is not None:
            body=args.check_size.read_bytes().decode("utf-8",errors="strict")
            n=size(body)
            result={"result":"PASS" if n<=HARD_BYTES else "BLOCKED","bytes":n,
                    "characters":len(body),"softExceeded":n>SOFT_BYTES,
                    "softBytes":SOFT_BYTES,"hardBytes":HARD_BYTES}
            print("LBS_LEDGER_SIZE="+compact(result))
            return 0 if n<=HARD_BYTES else 1
        api=GitHub()
        if args.owner_update_event is not None:
            result=owner_event(api,strict_json(args.owner_update_event.read_text(encoding="utf-8")),dict(os.environ))
            print("LBS_LEDGER_OWNER_UPDATE="+compact(result))
            return 0
        require(positive(args.issue) and positive(args.ledger),"Issue and ledger IDs required")
        if args.audit:
            print("LBS_LEDGER_AUDIT="+compact(audit(api,args.issue,args.ledger)))
        elif args.reconstruct is not None:
            require(positive(args.reconstruct) and args.output is not None,"exact sequence and output file required")
            current=api.get(f"issues/comments/{args.ledger}")
            comment_identity(current,args.issue,args.ledger,active=True)
            selected=None
            for ref,body,meta in history(api,args.issue,args.ledger,head_from(current["body"])):
                if ref["sequence"]==args.reconstruct:
                    selected=body
            require(selected is not None,"archive sequence not found")
            with args.output.open("xb") as handle:
                handle.write(raw_text(selected))
            print("LBS_LEDGER_RECONSTRUCTION="+compact({"result":"PASS","sequence":args.reconstruct,
                  "bytes":size(selected),"sha256":digest(raw_text(selected))}))
        else:
            require(args.version is not None,"proposal version required")
            current=api.get(f"issues/comments/{args.ledger}")
            print(make_command(args.issue,args.ledger,args.version,current,
                               args.make_proposal.read_bytes().decode("utf-8",errors="strict")))
        return 0
    except (Blocked,KeyError,TypeError,ValueError,UnicodeError,OSError) as exc:
        reason=str(exc) if isinstance(exc,Blocked) else "Malformed or unavailable ledger evidence"
        print("LBS_LEDGER_RESULT="+compact({"result":"BLOCKED","reason":reason}),file=sys.stderr)
        return 1


if __name__=="__main__":
    raise SystemExit(main())
