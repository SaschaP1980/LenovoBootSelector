#!/usr/bin/env python3
"""LBS-322 permanent fail-closed status transport and diagnostic contract."""
import json
import os
import pathlib
import subprocess
import tempfile
import sys
import unittest
from types import SimpleNamespace
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import candidate_entry as entry

CONTEXT = "development-completion/gate"
TARGET = "https://github.com/SaschaP1980/LenovoBootSelector/actions/runs/123"
MAIN = "b" * 40
WORK = "a" * 40

def row(id, state="pending", description="Exact-SHA Development Completion is running", target=TARGET, context=CONTEXT):
    return {"id": id, "state": state, "description": description, "target_url": target, "context": context}

class StatusTests(unittest.TestCase):
    def helper(self):
        import development_completion_status as helper
        return helper

    def test_exact_status_readback(self):
        h = self.helper()
        pending = row(10)
        success = row(20, "success", "PASS main="+MAIN)
        for name, response, history, expected in (
            ("normal", success, [success,pending], 20),
            ("lost response", None, [success,pending], 20),
            ("unchanged", None, [pending], None),
            ("wrong target", None, [dict(success,target_url=TARGET+"4"),pending], None),
            ("wrong state", None, [dict(success,state="failure"),pending], None),
            ("wrong main", None, [dict(success,description="PASS main="+"c"*40),pending], None),
            ("wrong predecessor", None, [success,row(11),pending], None),
            ("old status", None, [row(10,"success","PASS main="+MAIN),pending], None),
            ("conflicting post identity", dict(success,id=21), [success,pending], None),
            ("duplicate status ID", None, [success,success,pending], None),
        ):
            with self.subTest(name=name):
                calls = []
                reads = iter([[pending]] + [history]*4)
                def read():
                    return next(reads)
                def post(payload):
                    calls.append(payload)
                    return response
                if expected is None:
                    with self.assertRaises(h.StatusError):
                        h.publish(read,post,"success","PASS main="+MAIN,TARGET,10,sleep=lambda _:None)
                else:
                    self.assertEqual(h.publish(read,post,"success","PASS main="+MAIN,TARGET,10,sleep=lambda _:None),expected)
                self.assertEqual(len(calls),1)

    def test_delayed_visibility_and_initial_pending(self):
        h = self.helper()
        p = row(10)
        s = row(20,"success","PASS main="+MAIN)
        reads = iter([[p], [p], h.StatusError("malformed"), [s,p]])
        def read():
            val=next(reads)
            if isinstance(val,Exception):
                raise val
            return val
        with patch.object(h,"DELAYS",(0,1,2,4)):
            self.assertEqual(h.publish(read,lambda _:None,"success","PASS main="+MAIN,TARGET,10,sleep=lambda _:None),20)
        reads = iter([[],[p]])
        self.assertEqual(h.publish(lambda:next(reads),lambda _:p,"pending",p["description"],TARGET,None,sleep=lambda _:None),10)

    def test_missing_pending_blocks_before_write(self):
        h = self.helper()
        for history in ([],[row(11)],[row(10,target=TARGET+"0")],[row(10,"failure")]):
            with self.subTest(history=history):
                with self.assertRaises(h.StatusError):
                    h.publish(lambda:history,lambda _:self.fail("unexpected write"),"success","PASS main="+MAIN,TARGET,10,sleep=lambda _:None)

    def test_transport_timeout_is_reconciled_without_second_post(self):
        h=self.helper()
        p=row(10)
        s=row(20,"success","PASS main="+MAIN)
        reads=iter([[p],[s,p]])
        def post(_):
            raise h.StatusError("uncertain POST")
        self.assertEqual(h.publish(lambda:next(reads),post,"success","PASS main="+MAIN,TARGET,10,sleep=lambda _:None),20)

    def test_combined_visibility_requires_exact_identity(self):
        h=self.helper()
        p=row(10)
        s=row(20,"success","PASS main="+MAIN)
        history=iter([[p],[s,p],[s,p],[s,p]])
        combined=iter([[p],[dict(s,id=21)],[s]])
        self.assertEqual(h.publish(lambda:next(history),lambda _:None,"success","PASS main="+MAIN,
                                   TARGET,10,read_combined=lambda:next(combined),sleep=lambda _:None),20)

    def test_real_cli_with_fake_gh(self):
        fake = r'''#!/usr/bin/env python3
import json, os, pathlib, sys
p=pathlib.Path(os.environ["LBS_FIXTURE_STATE"])
rows=json.loads(p.read_text())
args=sys.argv[1:]
if "--method" in args:
    payload=dict(x.split("=",1) for x in args if "=" in x and not x.startswith("repos/"))
    result=dict(payload,id=len(rows)+1)
    rows.insert(0,result)
    p.write_text(json.dumps(rows))
    if payload["state"]=="success":
        print("unexpected end of JSON input",file=sys.stderr)
        sys.exit(1)
    print(json.dumps(result))
elif args[-1].endswith("/status"):
    print(json.dumps({"sha":os.environ["GITHUB_SHA"],"statuses":rows[:1]}))
elif args[-1].endswith("/statuses?per_page=100"):
    print(json.dumps(rows))
else:
    raise SystemExit(2)
'''
        with tempfile.TemporaryDirectory() as tmp:
            root=pathlib.Path(tmp)
            gh=root/"gh"; gh.write_text(fake); gh.chmod(0o755)
            state=root/"state.json"; state.write_text("[]")
            output=root/"output.txt"
            env=dict(os.environ,PATH=tmp+os.pathsep+os.environ["PATH"],LBS_FIXTURE_STATE=str(state),
                     GITHUB_REPOSITORY="SaschaP1980/LenovoBootSelector",GITHUB_SHA=WORK,GITHUB_RUN_ID="123",
                     GITHUB_REF_NAME="work/LBS-999",GITHUB_SERVER_URL="https://github.com",GITHUB_OUTPUT=str(output))
            command=[sys.executable,"-B",str(ROOT/"tools/development_completion_status.py")]
            pending=subprocess.run(command+["--mode","pending"],env=env,capture_output=True,text=True,timeout=20)
            self.assertEqual(pending.returncode,0,pending.stdout+pending.stderr)
            self.assertEqual(output.read_text(),"pending_id=1\n")
            final=subprocess.run(command+["--mode","final","--pending-id","1","--result","PASS","--main-sha",MAIN],
                                 env=env,capture_output=True,text=True,timeout=20)
            self.assertEqual(final.returncode,0,final.stdout+final.stderr)
            self.assertIn("DEVELOPMENT_COMPLETION_STATUS_VERIFIED=success id=2",final.stdout)
            self.assertEqual([x["state"] for x in json.loads(state.read_text())],["success","pending"])

    def test_workflow_diagnostics_and_gate_order(self):
        text=(ROOT/".github/workflows/development-completion.yml").read_text()
        self.assertIn("tools/development_completion_status.py",text)
        self.assertIn("pending_id:",text)
        upload=text.split("- name: Upload exact Development Completion summary",1)[1]
        self.assertIn("if: " + chr(36) + "{{ always() }}",upload.split("- name:",1)[0])
        self.assertIn("steps.upload.conclusion",upload)
        self.assertIn("steps.summary.conclusion",upload)
        self.assertIn("steps.summary.outputs.result",upload)
        self.assertIn("needs.linux-full-worktree.outputs.pending_id",upload)

    def test_native_fixture_contract(self):
        text=(ROOT/"tests/Test-LBS200-TrayMenu.ps1").read_text(encoding="utf-8-sig")
        for marker in ("[Diagnostics.Stopwatch]::StartNew()", "HasExited", "LBS200_ACK_TIMEOUT", "LBS200_CHILD_EXIT", "LBS200_CHILD_TRACE", "Write-Lbs200Atomic", "LBS200 TRAY MENU TOTAL", "$script:checks -ne 26"):
            self.assertIn(marker,text)
        self.assertIn("function Read-Lbs200Message(", text)
        self.assertIn("Read-Lbs200Message $request", text)
        self.assertIn("$childSource.Replace('# LBS200_SHARED_READ_HELPER',$sharedRead)", text)
        self.assertIn("$code -in @(32,33)", text)
        self.assertIn("LBS322 NATIVE PROTOCOL TOTAL 6/6", text)
        self.assertIn("LBS322_LOCKED_ACK_RECOVERY=PASS", text)
        self.assertNotIn("AddSeconds(28)",text)
        self.assertNotIn("for ($i=0; $i -lt 100; $i++)",text)

    def test_failed_gate_diagnostic_precedes_artifact_read(self):
        ctx=SimpleNamespace(api=SimpleNamespace(),run={"id":123,"run_attempt":1,"status":"completed","conclusion":"failure"})
        with patch.object(entry,"summary_artifact") as artifact, patch.object(entry,"refs_and_gate_status",return_value=(None,{"state":"failure"})):
            with self.assertRaisesRegex(entry.Blocked,"Development Completion.*failure"):
                entry.gate_facts(ctx)
            artifact.assert_not_called()

if __name__=="__main__":
    unittest.main(verbosity=2)
