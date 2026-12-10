# Release process

## Release-line freeze — final V1 release (owner decision, 2026-12-04)

**Lenovo Boot Selector v1.10.9.1 is the final published release of the entire V1 (1.x) release line.** No further V1 Minor, Patch or Hotfix release is authorized unless the owner explicitly reverses this decision. Further product release development targets the V2 line; this does not reserve a specific V2 version or authorize a Candidate, Release or incomplete Epic publication.

The frozen V1 release was already published on 2026-11-30 at 06:05:39 UTC through [PR #299](https://github.com/SaschaP1980/LenovoBootSelector/pull/299). Its immutable publication commit is `058c2a03b280118a66b3fe263e46d09a001d42d8`, annotated tag [v1.10.9.1](https://github.com/SaschaP1980/LenovoBootSelector/tree/v1.10.9.1) resolves to source commit `fa74d240bc5038c51dd58a5cdfbade9646747d43`, and the retained release [ZIP](../downloads/LenovoBootMenuTray-v1.10.9.1.zip) is 264778 bytes with SHA-256 `f3a5c894853c8305752ce7c7afa1d55f5f81b7d79f223ffc007fee7088e4f535`, as recorded in the existing publication manifests. Do not rebuild, replace, retag or republish it to mark this milestone. Keep the existing live update pointer until a later authorized release passes all canonical publication gates.

[Epic #286](https://github.com/SaschaP1980/LenovoBootSelector/issues/286) continues on its existing Work-Path as a V2.0.0.0 candidate, with all remaining scope approval, qualification and physical acceptance requirements intact. Intermediate owner test packages are not public releases.

From v0.5.10.0 onward the canonical release model is **1 build = 1 release branch = 1 pull request = 1 merge**.

From **v1.1.8.0 (LBS-8)**, the single publication merge uses **Squash Merge**: one verified release PR produces exactly **one** canonical new commit on `main`. Prior published commits and tags are not rewritten. The PR retains its original constituent commits and discussion; only the resulting permanent `main` history is squashed. The canonical squash title is `Publish Lenovo Boot Selector vX.Y.Z.W (#PR)`.

### Bounded post-deployment health retry (LBS-125, v1.1.2.0+)

Only the actual Wrangler deployment path retries the complete read-only post-deployment Worker health contract. Max five attempts, 8-second per-request timeout, 2/4/6/8-second delays, 70-second overall deadline. An HTTP 200 response with a previous valid fingerprint may recover; invalid service identity, malformed health fields or changed upload configuration remain fail-closed. The existing one production deployment receipt changes to success only on verified health; otherwise its existing failure handler marks it failed. No additional deployment, credentials or state mutation occurs during health retries. The health-only route and canonical main/release integrity gates are unchanged. The new verifier is included in the tracked deployment fingerprint.

### Conditional post-release Cloudflare Worker verification (LBS-108 / LBS-123, v1.1.1.0+)

Every successfully verified source release still dispatches the trusted Worker job from canonical `main` with exact released SHA, version, tag and ZIP hashes. The Worker job now reads the **most recent production deployment receipt** from the GitHub Deployments API and compares its deterministic Worker/configuration/upload-contract fingerprint against both the released source and the live Worker health response.

- `HEALTH_ONLY_PASS`: previous production receipt is successful and internally valid, live service identity/fingerprint/upload setting match that receipt, and released Worker fingerprint is identical. Only a read-only health check; **no Worker deployment or Cloudflare deployment secrets**.
- `DEPLOYED_AND_HEALTHY`: first bootstrap, previously failed/incomplete deployment, or genuinely changed Worker fingerprint. Execute Node tests and ZIP/API compatibility contracts, Wrangler dry-run, existing credential checks, a GitHub pending deployment receipt, Wrangler deploy, post-health/fingerprint/upload-setting checks and a successful GitHub deployment receipt.
- `BLOCKED`: missing/malformed successful receipt, unhealthy live Worker, unexpected previously successful receipt/live fingerprint mismatch or upload-setting change. Such a state is never silently called unchanged. Manual break-glass remains a deliberately authorized full deployment.
- A content fingerprint includes Worker source, deployment workflow, Wrangler configuration, Worker tests and the pinned Windows diagnostics upload contract; product-only version/menu/UEFI changes are excluded. The generated source fingerprint is stamped only in the trusted deployment checkout and exposed without secrets via `GET /health`.
- GitHub production receipts and the public health fingerprint attest to this tracked build and the exposed upload setting; they cannot prove arbitrary provider-side configuration changes that are invisible to `/health`. Such changes need separate Cloudflare-authenticated reconciliation. No general provider-secret reads on health-only runs.

The independent Worker job must conclude successfully even when no redeployment was required. Product Release Verification and separate Worker outcome are never conflated. The Release Orchestrator never invokes an untrusted branch or relaxes its Candidate/Release gates.

### Historical only: earlier unconditional Cloudflare Worker deployment (LBS-108, v0.11.1.2–v1.1.0.1)

**Historical behavior during the specified older releases (superseded by the current conditional deployment model):** A verified Release Orchestrator completion on GitHub triggers a separate production Worker workflow using GitHub's native `workflow_dispatch` (not an implicit `main` push). The release job dispatches only after final post-merge release verification reports PASS. It hands over immutable `main` SHA and version, while the deployment job re-verifies tag, `downloads/latest.json` ZIP SHA and size, runs Node/Wrangler prechecks, uses the existing GitHub Secrets, and checks the public Worker health status after deployment. Production deployment is not considered successful without the separate GitHub deployment job success, even if the source Release succeeded.

The dispatch step's failure is an explicit Release Orchestrator failure; a deployment failure stays visible in the separate workflow without silently rolling back the published source. The existing `workflow_dispatch` manual path remains break-glass recovery only. **Historic KV retention migration, secret rotation, archive deletion and upload enable/disable changes are never implicit parts of this automated Worker deployment**; those require separate owner authorization. This keeps the initial new workflow bootstrap capable of deploying a previously released Worker without recurring owner clicks.


Operational companion for ChatGPT/release supervision: [`GITHUB_HOWTO.md`](GITHUB_HOWTO.md). The cross-system CI/CD, incident and Cloudflare operations overview is [`DEVOPS_OPERATIONS.md`](DEVOPS_OPERATIONS.md), which does **not** redefine this authoritative source-release process.

## LBS-30 single-file historical test archival (v1.1.3.0)

One narrow exception to the ordinary release no-deletion policy permits removing the obsolete `tests/validate_lbs23_localization.py` active issue-specific validator. The original file must be archived unchanged under `tests-history/localization-v0.8.0.0.py`, and the workflow verifies its `origin/main` Git blob exactly matches the archived blob. The deletion set must consist of exactly that one path, declared in `repositoryDeleteIntent`; every other deletion remains fail-closed. The original 74 LBS-13 archives remain immutable. Native behavior ownership and selected Release startup-composition checks replace historical literal-only assertions. Candidate 3/3 and Release 8/8 gates, hosted Windows PowerShell 5.1, Contract Propagation, preactivation and ZIP reproducibility remain unchanged.

## Documentation-only scope

Scope classification precedes release-level and work-branch selection.

A repository change is documentation-only when its complete diff is limited to Markdown/process documentation and it changes no product source, tests, workflows, validators, build/release tooling, machine-consumed release inputs, or package contents.

Such a change is **not a product release**:

- no product version or release profile is assigned;
- no `work/LBS-*`, Candidate, or Release branch is created;
- `bin/version.json` and release `CHANGELOG.md` remain unchanged;
- an Issue-backed documentation-only change needs no `dev-path:*` label;
- use one atomic documentation commit directly on freshly verified `main` and close the Issue after that main SHA is verified.

A process document discussing Work-Branch/Candidate/Release behavior remains documentation-only unless the executable contracts themselves are changed.

**Hard rule: no executable source/code change → no Work-Branch.** In this release-process rule, executable source/code includes product source, tests, workflows, validators, build/release tooling, scripts, and other machine-enforced repository artifacts. Markdown/documentation and Issue metadata alone can never justify `work/LBS-*`, a Candidate, or a product release.

## Canonical inputs

- `bin/version.json` is the only authoritative release-version source. Schema v2 intentionally contains no `publishedUtc`.
- `releaseProfile` selects regression strictness. Active values are only `version-only` and `patch`.
- Product runtime receives the version only through the `@APP_VERSION@` token during deterministic runtime generation.
- `tools/prepare_release.py` owns generated release metadata and packages. For schema v2, publication time must be supplied explicitly with `--published-utc`.
- Canonical `publishedUtc` is owned by GitHub: the Release Orchestrator captures one UTC timestamp only after the hosted runner is executing the publication job and reuses that exact value for both deterministic rebuilds. Local preparation timestamps are provisional and are never committed as canonical publication metadata.
- `version-only`: use when product code under `src/**` is unchanged. Regression requires product-source byte identity to the previous canonical source basis, apart from the injected runtime version.
- `patch`: use when product code under `src/**` changes functionally.
- The former `release-architecture` profile was removed in v0.6.6.0. Its only special behavior covered the already completed migration from a hard-coded AppVersion to the `@APP_VERSION@` template token. Historical validators remain in `tests-history/`; there is no active selectable migration profile.

## Issue prerequisite by version level

Before implementation/release preparation:

- **MAJOR / MINOR / PATCH:** relevant GitHub Issue(s) are mandatory before implementation starts. Do not create the release candidate or release branch for issue-less Major/Minor/Patch product work.
- **HOTFIX:** an Issue is optional for a narrow defect correction. A direct Hotfix may be implemented and released without first creating an Issue when no existing Issue covers it.
- If a Hotfix corrects a direct regression/incomplete implementation of an already completed Issue, reopen that original Issue, document the confirmed failure/root cause and Hotfix plan, reassess priority, and keep it open through successful Hotfix publication. Add the final Hotfix version/PR result, then close it again as `completed` only after any required post-publication acceptance is recorded.

For Issue-backed releases, the Issue is part of the audit trail: important implementation findings belong in comments, and closure occurs only after successful publication/post-release verification and any required owner acceptance.

**Mandatory publication-before-owner-acceptance rule (all release levels):** Once the required automated development, Candidate and release gates are satisfied, publish and make the implementing version available through the normal update channel without waiting for owner-machine acceptance or asking for another release authorization. The owner must be able to update before testing the actual application on their Windows machine. Pending native owner-machine, physical hardware/UEFI or visual acceptance is a post-publication Issue-closure requirement, not a Candidate-entry, publication or update-availability gate. This applies equally to corrective Hotfixes after failed acceptance of an earlier version. Mandatory automated native Windows PowerShell 5.1 tests and other technical release gates remain unchanged; their failures must be corrected and their results must not be misrepresented. Record the published version and technical verification independently, leave the Issue open for required owner acceptance, and close it only after that acceptance is recorded.

## Release level and work-branch policy

Release level is derived from the first changed component of the four-part numeric version relative to the currently published version:

- component 1 → **Major**;
- component 2 → **Minor**;
- component 3 → **Patch**;
- component 4 → **Hotfix**.

For executable/product release work, Work-branch policy is intentionally asymmetric:

- **Major / Minor:** `work/LBS-<github-issue-number>` is mandatory. The numeric component is the backing GitHub Issue number; `LBS` is the Lenovo Boot Selector project prefix.
- **Patch / Hotfix:** default to **no work branch** and the shortest safe atomic implementation path.
- Before Patch/Hotfix implementation, perform a brief development-path decision. Work-Path is an exception only when effort/risk makes the change substantial/interruption-prone **or** the user explicitly authorizes a process-validation/benchmark exercise of the complete Work-Path.
- A Patch/Hotfix Work-Path exception must be recorded durably before implementation and the Candidate must contain exactly one `Work-Branch-Reason: <reason>` trailer that distinguishes effort/risk escalation from process-validation/benchmark intent.
- Do not escalate a small Patch/Hotfix merely to reuse the Major/Minor process outside an explicit process-validation/benchmark exercise.
- Work-Path recovery state is maintained in the Issue's single bounded active rolling recovery comment and verified linked archive history, and is never release content. New Work-Path tasks do not create timer heartbeat commits. If a legacy `.chatgpt-work/LBS-<github-issue-number>.md` exists, absorb its relevant state into the rolling comment and remove the file **before the final release-ready Work tree is frozen and qualified by Development Completion**; the cleaned work-branch tree becomes the exact release-ready tree.

## Test-first bug/regression preparation

For every confirmed product bug or regression, use **failing test first, not failing candidate first**.

Before implementing the fix:

1. add a focused permanent regression test that specifies the corrected behavior;
2. execute it against the current unfixed canonical basis and confirm RED for the expected defect-specific reason;
3. record the RED evidence in the active Issue when Issue-backed, or in equivalent durable release history for an Issue-less Hotfix.

Then implement the smallest fix, rerun the same regression test and require GREEN. Complete applicable broader prechecks before Candidate creation.

For executable tooling changes, define the focused validation path **with the implementation plan**. When Python validators/release tools/workflow helpers change, prefer a real non-destructive CLI or existing focused consumer; add a self-test only when necessary, keep it with the implementation it validates, and execute it immediately when runnable. Do not defer creation of required smoke infrastructure to final Development Completion preparation.

For a normal branchless Patch/Hotfix, RED evidence does **not** require a durable RED commit. Run the focused regression against the unfixed canonical basis, record the failure durably, then prepare the complete fix as one atomic candidate state. Avoid a chain of intermediate commits unless the work has been deliberately escalated to the work-branch model.

Do not run the entire repository/native test matrix before every intermediate commit. Before Candidate exposure, require:
- the defect-specific RED→GREEN regression;
- directly relevant syntax/parser/encoding checks for changed source types;
- relevant deterministic-generation checks when generated artifacts are affected;
- any additional focused test that protects a distinct risk introduced by the change.
- the **read-only English Markdown/changelog readiness check** on the intended Candidate tree: `python3 -B tools/pre_candidate_language_check.py --root .`. Require `PRE_CANDIDATE_LANGUAGE_RESULT=PASS` before exposing `candidate/v*`, including for version-only Hotfixes. Candidate and release tooling independently repeat the check; do not substitute that later enforcement for the pre-exposure check.

The Candidate branch is **release-ready**, not a RED-test vehicle. Do not intentionally publish a known-failing Candidate or run Candidate Preflight merely to prove the pre-fix failure. Candidate Preflight is the mandatory integration/release-entry gate for a state that is already expected to pass. Unexpected Candidate failures continue to use the existing same-branch fast-forward correction path.

## Work-Path Development Completion before Candidate

A Work-Path release must complete **Development Completion** and an explicit **Candidate Entry** decision before exposing `candidate/v<version>`.

The detailed normative contract lives in `docs/DEVELOPMENT_GUIDELINES.md`. This release document defines the release-entry consequence:

- mandatory Candidate-entry evidence must be produced on the exact final Work-Branch SHA;
- unavailable mandatory evidence means `BLOCKED`, not PASS and not `N/A`;
- `N/A` is allowed only for a genuinely non-applicable check with a recorded reason;
- Candidate Preflight must not be used as the first runner for missing mandatory Development Completion evidence.

The aggregate Development Completion summary is uploaded before terminal status publication, including failed qualification when the summary is available. The final status transport requires independent exact-history and combined-status readback with no blind POST replay. A known terminal failure is not promoted by a diagnostic artifact, and missing or uncertain evidence never authorizes a Candidate.

Mandatory Candidate-entry coverage includes:

- current `main` reconciliation and frozen Work SHA;
- deterministic runtime, catch-audit and architecture-baseline checks;
- exact `protectedFragmentIntent` and `repositoryDeleteIntent` derived from the exact final reconciled diff;
- Release/Core/Boundary/Regression;
- relevant focused/native tests and applicable parser/encoding checks;
- changed Python validator/release-tool/workflow-helper runtime-binding smoke before the first hosted Development Completion request when applicable; syntax/compile/import-only evidence is insufficient;
- Contract Propagation Sweep when a test/validator/workflow contract changed;
- Ownership/Change-Impact Matrix when responsibility ownership moved;
- hosted Windows PowerShell 5.1 evidence on the exact final Work SHA;
- zero unresolved deterministic findings.

Any later executable/source/workflow/test/repository-path change, any Work-Branch head movement, or a later `main` reconciliation invalidates affected Candidate-entry evidence. Recompute/re-run it before Candidate exposure.

The active Issue rolling recovery comment (with prior revisions retained by the archive-first writer) must contain exactly one canonical `Candidate-Entry: PASS|BLOCKED` block for the exact SHA; update that block in place as evidence changes. Candidate creation is permitted only when every mandatory applicable item is PASS and every genuine `N/A` has a reason.

The reusable hosted/full-worktree Development Completion automation is `.github/workflows/development-completion.yml`.

For normal authorized Work-Path releases, LBS-322 uses the trusted default-branch Candidate Entry and release observer described in [Development Guidelines](DEVELOPMENT_GUIDELINES.md#trusted-automatic-candidate-entry-lbs-322). Explicit owner-authored exact-tree release intent and the final request trailer are mandatory for automation. A green Development Completion run alone never authorizes publication. Candidate creation happens only after the trusted handoff records and reads back the single PASS block; existing Candidate and release gates are unchanged. The normal observer runs directly as a dependent job of Trusted Candidate Entry after the exact Candidate handoff, rather than relying on downstream completion events; its bounded read-only observation and Issue-write permissions are separate from release authority. Changes to trusted release authority use the existing manual exact-gate bootstrap path without an automatic release-intent trailer.

For the repository-supported Work-Path flow, freeze the final tree by creating one tree-identical Work-Branch request commit containing exactly one `Development-Completion: requested` trailer. Require its workflow to finish PASS and publish `development-completion/gate=success` for that exact Work SHA and current Main SHA. Any subsequent Work-Branch or relevant Main change makes the evidence stale and requires another request run.

Candidate Preflight remains the authoritative release-entry gate and reruns the mandatory Linux/Windows checks. It also fails closed when a declared Work-Branch lacks the exact successful Development Completion evidence. Development Completion is defense-in-depth development qualification, not publication authorization.

## Local release preparation

1. Verify the version-level Issue prerequisite above.
2. Change `bin/version.json`.
3. Add the corresponding `CHANGELOG.md` section for **every** published version. This is mandatory even for a version-only Hotfix, a pure version bump, or a release-performance measurement.
4. Set `protectedFragmentIntent` to exactly the protected fragments intentionally changed by this version; normally `[]`.
5. Set `repositoryDeleteIntent` to exactly the repository paths intentionally deleted by this version; normally `[]`.
6. For a bug/regression, complete the focused RED→GREEN proof described above and run applicable broader prechecks.
7. For a normal Patch/Hotfix without a work branch, assemble the complete intended change as one atomic candidate tree/commit rather than persisting file-by-file implementation commits.
8. When a Work-Path branch is used, absorb/remove any legacy `.chatgpt-work/LBS-<github-issue-number>.md` **before** freezing the final Work tree; verify the cleaned tree contains only intended release content, re-read/reconcile current `main`, then run Development Completion and require the rolling Issue ledger to record `Candidate-Entry: PASS` for that exact cleaned Work SHA. Any mandatory BLOCKED/FAIL/stale item prohibits Candidate creation. After PASS, do not mutate the Work tree; any mutation invalidates the exact-SHA evidence and requires a new Development Completion decision.
9. Prepare one exact **release-ready** candidate commit based on current `main`. For a Work-Path release, this must be a clean current-`main`-parent commit whose tree exactly equals the frozen, cleaned Work tree qualified by Development Completion; temporary worklog/checkpoint history must not become Candidate ancestry.
10. The candidate-only commit range must contain exactly one unique `Work-Branch:` trailer:
   - Major/Minor: `Work-Branch: work/LBS-<github-issue-number>` is mandatory;
   - Patch/Hotfix normal path: `Work-Branch: none`;
   - Patch/Hotfix exception: `Work-Branch: work/LBS-<github-issue-number>` plus exactly one `Work-Branch-Reason: <reason>` from the documented Work-Path exception decision.
   Same-candidate correction commits may omit these trailers, but must not introduce conflicting values. When a work branch is declared, its current tree must exactly match the Candidate tree.
11. Push that commit only as `candidate/v<version>`. Do **not** manually create `release/v<version>`.

### Version-only minimum diff

For a release whose only intended product change is the version number, the minimum valid release diff is still:

- `bin/version.json`
- the matching minimal `CHANGELOG.md` section

`tools/prepare_release.py` validates the changelog/version pairing. A candidate without the matching changelog entry must fail before promotion to `release/v<version>`.

This rule was empirically confirmed by the v0.6.7.1 release-cycle measurement.

## Mandatory candidate preflight

`.github/workflows/candidate-preflight.yml` is the release-entry gate for a Candidate that is already expected to be GREEN. It is not the normal mechanism for obtaining pre-fix RED evidence. From v0.6.9.0 onward it runs two mandatory candidate paths in parallel on the exact same SHA:

- **Linux Candidate Preflight** on `ubuntu-latest`, which runs `tools/candidate_preflight.py` against the immediately previous canonical source tag and performs deterministic preparation, two reproducibility builds, Release/Core/Boundary/Regression, protected-fragment intent, repository-delete intent and historical-ZIP checks. It writes `preflight/linux`.
- **Windows PowerShell 5.1 Gate** through `.github/workflows/windows-powershell51.yml` on an ephemeral GitHub-hosted `windows-2025` runner. It verifies Windows PowerShell 5.1, deterministically regenerates/checks the candidate runtime, runs `tests/Test-WindowsPowerShell51.ps1`, emits `WINDOWS_POWERSHELL51_SUMMARY=<json>`, and writes `preflight/windows-powershell51`.

A separate promotion job depends on both jobs. It verifies that both latest statuses are successful on the exact candidate SHA, that the candidate branch still points to that SHA, and that current `main` remains an ancestor. Only then does it write `preflight/candidate=success`, create `release/v<version>` at the same SHA, explicitly dispatch `release.yml`, and delete the candidate branch.

The promotion job emits `CANDIDATE_TIMING_SUMMARY=<json>` with Linux/Windows queue and duration data, Windows setup/runtime-preparation/test timings, total candidate-gate elapsed time, and the critical-path owner.

The explicit `workflow_dispatch` is mandatory because a `GITHUB_TOKEN` branch push does not recursively trigger another workflow. If dispatch fails, promotion marks `preflight/candidate` failed and rolls the new release branch back.

`release.yml` refuses a release SHA unless `preflight/candidate`, `preflight/linux`, and `preflight/windows-powershell51` are all successful and current `main` remains an ancestor. GitHub then reruns the authoritative publication gates.

An unexpected Candidate failure must be classified in the Issue rolling ledger as `Development Guideline miss`, `Tooling gap`, `Genuinely Candidate-only`, or `External infrastructure failure`, with the corrective/follow-up action recorded. This classification does not weaken the same-branch fail-closed correction path.


The Windows workflow also supports manual `workflow_dispatch` benchmark/retest runs. Those runs are Windows contract-suite evidence only; they are not physical Lenovo firmware/UEFI E2E.

The hosted Windows Candidate execution policy is **always mandatory** for Major, Minor, Patch, and Hotfix releases.

The v0.6.9.0 production benchmark measured the Windows job at about 25.0 seconds total (12.7 seconds setup, 1.3 seconds runtime preparation, 10.9 seconds tests), with 46/46 parser and 174/174 functional checks. Linux Candidate Preflight completed in about 4 seconds. The Windows path extended the candidate critical path by about 27.8 seconds, while the complete candidate-to-release cycle finished in about 90 seconds. This remains well within the project's 2–3 minute orchestration target, so the Windows gate is retained for every version level. Timing remains machine-readable through `CANDIDATE_TIMING_SUMMARY` for ongoing observation.

## GitHub publication

`candidate-preflight.yml` runs first on `candidate/**` and is the only normal path that promotes a candidate SHA to `release/v<version>`.

`release.yml` runs on `release/**`. Once a hosted runner is actually executing the job, it first verifies all three candidate statuses (`preflight/candidate`, `preflight/linux`, `preflight/windows-powershell51`) plus current-main ancestry, captures the canonical `publishedUtc`, then deterministically recreates all generated release files from the canonical inputs plus that single GitHub-owned timestamp. It verifies a second in-run rebuild byte-for-byte, derives a ZIP-free source commit without creating a source branch, adds exactly one new historical release ZIP to the same release branch and opens exactly one pull request.

The single permanent `release.yml` workflow runs the full release/core/boundary/regression gates itself before PR creation, writes the successful gate states directly onto the final PR-head commit, and creates the annotated ZIP-free source tag only after successful PR creation.

Before the PR may merge, the pre-activation contract requires `tools/release_pre_activation.py` to emit `RELEASE_PREACTIVATION_SUMMARY=PASS`. The helper fails closed unless current `main` is still the exact captured Base Main, public `origin/main:downloads/latest.json` still advertises the previous version, the open/unmerged PR head is exact, the staged `latest.json` and versioned ZIP match the new release build, all 3/3 Candidate and 8/8 release statuses are GREEN, and the source tag/source tree are exact. Therefore the existing PR merge is the **single atomic public activation switch** for the mutable update pointer. There is no second activation PR or direct push to `main`.

Only after pre-activation PASS does the workflow perform exactly one `gh pr merge --squash` with the canonical version/PR title and delete the release branch. The annotated `vX.Y.Z.W` tag is created **before** merge on the separately verified ZIP-free source commit, not on the final squashed `main` commit. This difference in tag SHA versus `main` SHA is intentional and must not be "fixed" by moving the tag. A separate `pull_request` workflow is intentionally not used: pull requests created with the repository `GITHUB_TOKEN` do not recursively start another workflow.

The additional Diagnostics Worker CI is restricted to matching `work/LBS-*` **push** events. It intentionally has no `pull_request` event: release and other PRs do not run these extra tests. The independent Linux/Windows Candidate gates, Release Orchestrator validators, and pre-deployment Node/Wrangler tests remain mandatory. This LBS-110 decision removes the approval-gated zero-job failure on automatically created release PRs without requiring a new GitHub App or skipping a release gate.

After the merge, the Release Orchestrator also owns **work-branch cleanup**. If the Candidate declared `Work-Branch: work/LBS-<github-issue-number>`, the workflow re-reads that branch immediately before deletion and deletes it only when its current tree still exactly equals the released Candidate tree. If the branch advanced or diverged, cleanup fails closed and the branch is preserved; the workflow never force-deletes active development state. `Work-Branch: none` means no work-branch deletion is expected.

After cleanup, the same workflow runs `tools/release_verification.py`. The final verifier requires the exact pre-activation PASS JSON as input, then checks PR/merge state, exactly one publication PR, 8/8 release statuses, all 3/3 candidate statuses, source tag/source tree, the now-live `downloads/latest.json`, published release ZIP hash/size, candidate/release/work-branch cleanup and the completed reproducibility marker. For LBS-8, post-merge verification also fails closed unless the PR squash SHA is the **exact current `main` HEAD**, has **one parent equal to the captured pre-activation `main` SHA**, has the canonical version/PR subject, and has the **same tree as the verified final release PR head**. The annotated source tag must still resolve to the independently verified ZIP-free source commit. The proof is recorded under `mergeStrategy` in the final summary. It emits one machine-readable `RELEASE_VERIFICATION_SUMMARY=<json>` line and a human-readable GitHub Job Summary. A final PASS therefore proves both **gated activation** and **post-activation consistency**.

There is no version-specific workflow, separate PR-verification workflow, Base64 patch transport, helper source branch, separate required post-merge finalizer, or per-version validator copy.

## Historical ZIP invariant

Existing `downloads/*.zip` files are immutable. A release may add exactly one new ZIP. Existing ZIPs may not be modified, deleted, or temporarily removed/re-added.

## Performance targets

GitHub validation depth is not reduced for performance.

- Linux Candidate Preflight and the Windows PowerShell 5.1 gate run in parallel; promotion waits for both.
- Candidate timing is emitted as `CANDIDATE_TIMING_SUMMARY=<json>`, including queue/duration data and critical-path ownership.
- Hosted Candidate Preflight + Release Orchestrator remain governed by their existing safety gates.
- Once implementation is ready, a small conflict-free connector-supervised patch should target roughly **2–3 minutes interactive orchestration time**, excluding external runner queues/incidents.
- Achieve this by batched initial reads, one atomic candidate commit, non-aggressive run observation and the aggregated `RELEASE_VERIFICATION_SUMMARY`; never by skipping gates or verification.
- If the structured summary is unavailable or not `PASS`, fall back to the full direct post-release verification.

## Runner queue policy

Interactive release supervision waits at most 60 seconds for a GitHub-hosted runner assignment. If the job is still `queued` with no runner after that window, the condition is reported as external GitHub queue delay. The workflow is not cancelled, retried or duplicated; GitHub continues autonomously. A later `Github Status` check verifies the terminal state.


## Repository/runtime layout

Product runtime source is modular under `src/**`, with `src/App/LenovoBootSelector.template.ps1` providing the ordered runtime include registry. The deterministic build produces the single-file runtime under `bin/`; `bin/version.json` is the authoritative release-version source and the remaining `bin/` files are release/package inputs or generated runtime assets. The downloadable Release ZIP intentionally remains a flat 10-file package. Its externally visible ZIP/runtime/launcher/task-script filenames intentionally retain the pre-v0.9 `LenovoBootMenuTray` / `LenovoBootMenu` compatibility identifiers so pre-v0.9 updaters can install current releases directly. The canonical source-template name is `src/App/LenovoBootSelector.template.ps1`; see `docs/IDENTIFIER_COMPATIBILITY.md` for the A/B/C/D naming contract. Architecture baselines live under `docs/architecture/`; catch audits live under `audits/`. The canonical generated files are `docs/architecture/ARCHITECTURE_BASELINE.json` and `audits/CATCH_AUDIT.json`; historical versioned snapshots remain alongside them.

## Documentation language

English is the canonical language for repository and durable GitHub documentation.

- All tracked `*.md` files, including `README.md`, `CHANGELOG.md`, `docs/**`, `tests/**`, `tests-history/**`, and `downloads/README.md`, use English prose.
- New Markdown documentation must be written in English.
- Durable GitHub Issue/PR/release/process documentation uses English.
- Stable technical literals and exact UI strings may remain unchanged when intentionally quoted.
- Interactive chat with the user is outside this repository-language contract and may remain in German with English technical terminology.

The permanent release validation includes a practical Markdown-language guard so that accidental reintroduction of German prose fails before publication.

## Operational guide maintenance and GitHub-only continuity

`docs/GITHUB_HOWTO.md` is a mandatory living operational artifact. New durable findings about GitHub integration/release behavior and intentional changes to that integration must be documented there when established.

GitHub is the sole durable continuity mechanism for release work. A future engineering session must not require a previous chat, handover document/ZIP, model memory, or local artifact to reconstruct release state or operating rules. Any durable release-process finding established during a session must be written to the appropriate repository document, Issue/comment, workflow, test, or source contract before future work depends on it.

