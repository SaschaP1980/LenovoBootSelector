#!/usr/bin/env python3
from pathlib import Path
import argparse,json,re,subprocess,sys
ROOT_DEFAULT=Path(__file__).resolve().parents[1]

def txt(p): return Path(p).read_text(encoding='utf-8-sig')
class S:
    def __init__(self): self.rows=[]
    def c(self,n,v,d=''): self.rows.append((n,bool(v),d))
    def has(self,n,t,x): self.c(n,x in t)
    def no(self,n,t,x): self.c(n,x not in t)
    def eq(self,n,a,b): self.c(n,a==b,f'{a!r}!={b!r}' if a!=b else '')
    def done(self):
        for n,o,d in self.rows: print(('PASS  ' if o else 'FAIL  ')+n+(f' [{d}]' if d and not o else ''))
        p=sum(o for _,o,_ in self.rows); print(f'\nTOTAL {p}/{len(self.rows)}'); return 0 if p==len(self.rows) else 1

def fn(src,name):
    m=re.search(rf'(?m)^function\s+{re.escape(name)}\b',src)
    if not m:return ''
    n=re.search(r'(?m)^function\s+[A-Za-z0-9_-]+\b',src[m.end():])
    e=m.end()+n.start() if n else len(src)
    return src[m.start():e]

def validate_lbs37_contract(s:S,pre_activation:str,release_verification:str,release_workflow:str):
    s.has('LBS-37 pre-activation helper emits machine-readable summary',pre_activation,'RELEASE_PREACTIVATION_SUMMARY=')
    s.has('LBS-37 pre-activation helper requires public pointer to remain previous version',pre_activation,'public latest version changed before activation')
    s.has('LBS-37 pre-activation helper validates staged latest metadata',pre_activation,'staged downloads/latest.json mismatch')
    s.has('LBS-37 pre-activation helper validates staged release ZIP',pre_activation,'staged release ZIP does not match build summary')
    s.has('LBS-37 pre-activation helper requires open unmerged PR',pre_activation,'publication PR is already merged before activation gate')
    s.has('LBS-37 final verifier requires pre-activation evidence',release_verification,'--pre-activation-json')
    s.has('LBS-37 final summary exposes pre-activation verification',release_verification,"'preActivationVerified':True")
    s.has('LBS-37 release workflow captures exact base main SHA',release_workflow,'BASE_MAIN_SHA=$(git rev-parse origin/main)')
    s.has('LBS-37 release workflow runs pre-activation verifier',release_workflow,'tools/release_pre_activation.py')
    s.has('LBS-37 pre-activation receives previous public version',release_workflow,'--previous-version "$PREVIOUS_VERSION"')
    s.has('LBS-37 pre-activation binds exact base main',release_workflow,'--base-main-sha "$BASE_MAIN_SHA"')
    s.has('LBS-37 final verification consumes pre-activation evidence',release_workflow,'--pre-activation-json /tmp/lbs-release/release-pre-activation.json')
    pre_activation_index=release_workflow.index('python3 -B tools/release_pre_activation.py')
    merge_index=release_workflow.index('gh pr merge')
    final_verification_index=release_workflow.index('python3 -B tools/release_verification.py')
    s.c('LBS-37 activation ordering is pre-activation PASS then merge then final verification',
        pre_activation_index < merge_index < final_verification_index)
    s.eq('LBS-37 public pointer activation uses exactly one PR merge',release_workflow.count('gh pr merge'),1)
    s.no('LBS-37 release workflow has no direct main push activation',release_workflow,'refs/heads/main')

def self_test_lbs37()->int:
    s=S()
    pre_activation='RELEASE_PREACTIVATION_SUMMARY= public latest version changed before activation staged downloads/latest.json mismatch staged release ZIP does not match build summary publication PR is already merged before activation gate'
    release_verification="--pre-activation-json 'preActivationVerified':True"
    release_workflow='BASE_MAIN_SHA=$(git rev-parse origin/main) python3 -B tools/release_pre_activation.py --previous-version "$PREVIOUS_VERSION" --base-main-sha "$BASE_MAIN_SHA" --pre-activation-json /tmp/lbs-release/release-pre-activation.json gh pr merge python3 -B tools/release_verification.py'
    validate_lbs37_contract(s,pre_activation,release_verification,release_workflow)
    rc=s.done()
    if rc==0: print('PASS LBS-37 release validator smoke')
    return rc

def main():
    ap=argparse.ArgumentParser(); ap.add_argument('--root',type=Path,default=ROOT_DEFAULT); ap.add_argument('--self-test-lbs37',action='store_true'); a=ap.parse_args()
    if a.self_test_lbs37: return self_test_lbs37()
    root=a.root.resolve(); s=S()
    status_test=root/'tests/test_issue_status.py'
    status_cp=subprocess.run([sys.executable,'-B',str(status_test)],capture_output=True,text=True) if status_test.is_file() else None
    s.c('LBS-293 restricted native Issue status handler tests pass',status_cp is not None and status_cp.returncode==0,
        (status_cp.stderr if status_cp and status_cp.returncode else ''))
    status_workflow=root/'.github/workflows/issue-status.yml'
    sw=txt(status_workflow) if status_workflow.is_file() else ''
    s.c('LBS-293 status workflow only accepts owner-created Issue comments with minimal scoped permissions',
        all(marker in sw for marker in ('issue_comment:', 'types: [created]', 'permissions: {}',
            "github.repository == 'SaschaP1980/LenovoBootSelector'", "github.actor_id == '75809108'",
            "github.event.comment.author_association == 'OWNER'", '!github.event.issue.pull_request',
            "github.event.comment.body == '/lbs-status start'", "github.event.comment.body == '/lbs-status backlog'",
            'contents: read', 'issues: write', 'persist-credentials: false', 'tools/issue_status.py --event "$GITHUB_EVENT_PATH"'))
        and sw.count('issues: write')==1 and 'contents: write' not in sw
        and 'pull_request_target:' not in sw and 'workflow_dispatch:' not in sw)
    markdown_gate=root/'tools/validate_markdown_language.py'
    s.c('LBS-18 Markdown language validator exists',markdown_gate.is_file())
    markdown_cp=subprocess.run([sys.executable,'-B',str(markdown_gate),'--root',str(root)],capture_output=True,text=True) if markdown_gate.is_file() else None
    s.eq('LBS-18 repository Markdown language gate passes',markdown_cp.returncode if markdown_cp else 1,0)
    # Reproduce v1.1.6.1's first-Candidate language failure before future
    # Candidate exposure, and keep the new read-only, fail-closed command tested.
    pre_candidate_language=root/'tools/pre_candidate_language_check.py'
    s.c('Hotfix pre-Candidate language guard exists',pre_candidate_language.is_file())
    language_selftest=subprocess.run(
        [sys.executable,'-B',str(pre_candidate_language),'--self-test'],
        capture_output=True,text=True) if pre_candidate_language.is_file() else None
    s.eq('Hotfix pre-Candidate language guard detects German and malformed releases',
         language_selftest.returncode if language_selftest else 1,0)
    language_current=subprocess.run(
        [sys.executable,'-B',str(pre_candidate_language),'--root',str(root)],
        capture_output=True,text=True) if pre_candidate_language.is_file() else None
    s.eq('Hotfix current release candidate is English and version-matched',
         language_current.returncode if language_current else 1,0)
    initial_prompt=txt(root/'docs/INITIAL_PROMPT.md') if (root/'docs/INITIAL_PROMPT.md').is_file() else ''
    github_howto=txt(root/'docs/GITHUB_HOWTO.md') if (root/'docs/GITHUB_HOWTO.md').is_file() else ''
    release_process=txt(root/'docs/RELEASE_PROCESS.md') if (root/'docs/RELEASE_PROCESS.md').is_file() else ''
    s.has('LBS-18 initial prompt declares English repository language',initial_prompt,'English is the canonical language for **all repository and durable GitHub documentation**.')
    s.has('LBS-18 GitHub how-to declares English repository language',github_howto,'English is the canonical language for repository and durable GitHub documentation.')
    s.has('LBS-18 release process declares English repository language',release_process,'English is the canonical language for repository and durable GitHub documentation.')
    prepare_release=txt(root/'tools/prepare_release.py')
    s.has('LBS-18 prepare_release uses English README version marker',prepare_release,'**Current development version:**')
    s.no('LBS-18 prepare_release no longer depends on German README version marker',prepare_release,'Aktueller Entwicklungsstand')
    vp=root/'bin/version.json'; s.c('Canonical bin/version.json exists',vp.is_file())
    meta={}
    if vp.is_file():
        try: meta=json.loads(vp.read_text(encoding='utf-8'))
        except Exception: meta={}
    version=str(meta.get('version','')); profile=str(meta.get('releaseProfile','')); schema=meta.get('schemaVersion')
    s.c('Canonical version schema is v2',schema==2,schema)
    s.c('Canonical version input excludes publishedUtc','publishedUtc' not in meta)
    s.c('Canonical version is four numeric components',bool(re.fullmatch(r'\d+\.\d+\.\d+\.\d+',version)),version)
    s.c('Release profile declared',profile in {'version-only','patch'},profile)
    protected_intent=meta.get('protectedFragmentIntent')
    delete_intent=meta.get('repositoryDeleteIntent')
    s.c('LBS-15 protectedFragmentIntent is explicit list',isinstance(protected_intent,list))
    s.c('LBS-15 protectedFragmentIntent has unique strings',isinstance(protected_intent,list) and len(protected_intent)==len(set(protected_intent)) and all(isinstance(x,str) and x for x in protected_intent))
    s.c('LBS-15 repositoryDeleteIntent is explicit list',isinstance(delete_intent,list))
    s.c('LBS-15 repositoryDeleteIntent has unique strings',isinstance(delete_intent,list) and len(delete_intent)==len(set(delete_intent)) and all(isinstance(x,str) and x for x in delete_intent))
    runtime_names=['BUILD_INTEGRITY.txt','icon-preview.png','Install-LenovoBootMenuTasks.ps1','LenovoBootMenuTray.ico','LenovoBootMenuTray.ps1','Start-LenovoBootMenuTray.cmd','Start-LenovoBootMenuTray.vbs','Uninstall-LenovoBootMenuTasks.cmd','Uninstall-LenovoBootMenuTasks.ps1','version.json']
    for name in runtime_names:
        s.c(f'LBS-2 runtime/project file moved to bin: {name}',(root/'bin'/name).is_file())
        s.c(f'LBS-2 obsolete root path removed: {name}',not (root/name).exists())
    s.c('README remains repository-root file',(root/'README.md').is_file())
    s.c('CHANGELOG remains repository-root file',(root/'CHANGELOG.md').is_file())
    readme=txt(root/'README.md') if (root/'README.md').is_file() else ''
    changelog=txt(root/'CHANGELOG.md') if (root/'CHANGELOG.md').is_file() else ''
    localization_doc=txt(root/'docs/LOCALIZATION.md') if (root/'docs/LOCALIZATION.md').is_file() else ''
    # LBS-30: native LocalizationRuntime/Core own migration behavior.
    # Retain distinct startup-composition invariants in permanent Release.
    s.c('LBS-30 one-off localization validator is historical',
        not (root/'tests/validate_lbs23_localization.py').exists() and
        (root/'tests-history/localization-v0.8.0.0.py').is_file())
    language_ui=txt(root/'src/UI/LanguagePresentation.ps1')
    app_template=txt(root/'src/App/LenovoBootSelector.template.ps1')
    s.has('LBS-23 migration confirmation still invokes its choice dialog',
          language_ui,'Show-LocaleMigrationDialog')
    s.has('LBS-23 startup resolves pending locale before showing UI',
          app_template,'[void](Resolve-PendingLocalePreference)')
    s.c('LBS-23 entry preferences load before startup recovery module',
        0 <= app_template.find('# @include src/Core/EntryPreferences.ps1') <
        app_template.find('# @include src/UI/StartupRecoveryDialog.ps1'))
    s.has('README current development version matches canonical version',readme,f'**Current development version:** v{version}')
    s.has('CHANGELOG contains canonical version section',changelog,f'## v{version} ')
    s.c('LBS-17 localization architecture document exists',(root/'docs/LOCALIZATION.md').is_file())
    s.has('LBS-17 README documents English default locale',readme,'English (`en-US`) UI by default')
    s.has('LBS-17 README documents selectable German locale',readme,'German (`de-DE`)')
    s.has('LBS-17 README links localization architecture',readme,'[docs/LOCALIZATION.md](docs/LOCALIZATION.md)')
    s.has('LBS-17 localization docs declare English default and fallback',localization_doc,'`en-US` — canonical default and fallback')
    s.has('LBS-23 localization docs define English pre-localization migration',localization_doc,'Pre-localization settings without an explicit locale migrate to `en-US`.')
    s.has('LBS-17 localization docs prohibit distributed language branches',localization_doc,'Do not add `if ($Language -eq ...)`')
    s.has('LBS-17 localization docs retain safety boundary',localization_doc,'tray process unelevated')
    s.c('Git control file remains at repository root',(root/'.gitignore').is_file())
    s.c('LBS-1 canonical architecture baseline moved to docs/architecture',(root/'docs/architecture/ARCHITECTURE_BASELINE.json').is_file())
    s.c('LBS-1 canonical catch audit moved to audits',(root/'audits/CATCH_AUDIT.json').is_file())
    s.c('LBS-1 root has no architecture baseline JSONs',not any(root.glob('ARCHITECTURE_BASELINE*.json')))
    s.c('LBS-1 root has no catch audit JSONs',not any(root.glob('CATCH_AUDIT*.json')))
    s.c('LBS-1 historical architecture baselines retained',len(list((root/'docs/architecture').glob('ARCHITECTURE_BASELINE_v*.json'))) >= 1)
    s.c('LBS-1 historical catch audits retained',len(list((root/'audits').glob('CATCH_AUDIT_v*.json'))) >= 1)
    s.c('LBS-13 active tests README exists',(root/'tests/README.md').is_file())
    s.c('LBS-13 historical tests README exists',(root/'tests-history/README.md').is_file())
    s.c('LBS-13 no versioned validators remain in active tests',not any((root/'tests').glob('validate_v*.py')))
    historical_validators=sorted((root/'tests-history').glob('*.py')) if (root/'tests-history').is_dir() else []
    historical_pattern=re.compile(r'^(release|core|boundary|regression|localization)-v\d+\.\d+\.\d+(?:\.\d+)?\.py$')
    s.c('Archived validators use category and readable version',bool(historical_validators) and all(historical_pattern.fullmatch(x.name) for x in historical_validators),[x.name for x in historical_validators if not historical_pattern.fullmatch(x.name)])
    historical_categories={x.name.split('-v',1)[0] for x in historical_validators}
    s.eq('LBS-13 original four categories plus LBS-30 localization',historical_categories,{'release','core','boundary','regression','localization'})
    original_history=[p for p in historical_validators if p.name!='localization-v0.8.0.0.py']
    s.eq('LBS-13 original historical validator count preserved',len(original_history),74)
    s.eq('LBS-30 exactly one archived localization validator added',len(historical_validators),75)
    # Native harness count contracts: protect against silent assertion-count drift.
    update_test=txt(root/'tests/Test-UpdateCore.ps1')
    update_controller_test=txt(root/'tests/Test-UpdateController.ps1') if (root/'tests/Test-UpdateController.ps1').is_file() else ''
    update_assertion_calls=0
    for line in update_test.splitlines():
        if re.match(r'\s*function\s+Assert-(?:True|Equal)\b',line,re.I):
            continue
        update_assertion_calls += len(re.findall(r'(?:^|;\s*)Assert-(?:True|Equal)\b',line))
    s.eq('Update native test has exact 113 assertion call sites',update_assertion_calls,113)
    s.has('Update native test self-audits source via PowerShell AST',update_test,'[System.Management.Automation.Language.Parser]::ParseFile')
    s.has('Update native test derives command names from AST',update_test,'$node.GetCommandName()')
    s.has('Update native test compares executed and source assertion counts',update_test,'if ($checks -ne $sourceAssertionCount)')
    s.has('Update native test keeps explicit source coverage guard 113',update_test,'if ($sourceAssertionCount -ne 113) { throw "Unexpected update assertion source count $sourceAssertionCount" }')
    s.has('Update native test keeps explicit runtime coverage output 113',update_test,'Write-Host "UPDATE TOTAL $checks/113"')
    s.c('LBS-26 native update controller test exists',bool(update_controller_test))
    s.has('LBS-277 update controller suite keeps fixed total 72',update_controller_test,'Write-Host "UPDATE CONTROLLER TOTAL $script:checks/72"')
    s.has('Update native test keeps explicit runtime coverage guard 113',update_test,'if ($checks -ne 113) { throw "Unexpected update test count $checks" }')
    localization_native=txt(root/'tests/Test-LocalizationRuntime.ps1') if (root/'tests/Test-LocalizationRuntime.ps1').is_file() else ''
    windows_wrapper=txt(root/'tests/Test-WindowsPowerShell51.ps1')
    s.has('LBS-26 native aggregate runner invokes update controller suite',windows_wrapper,'Test-UpdateController.ps1')
    s.c('LBS-17 native localization test exists',bool(localization_native))
    s.has('LBS-111 native localization test keeps fixed total 41',localization_native,'Write-Host "LOCALIZATION TOTAL $checks/84"')
    s.has('LBS-23 native localization test fails closed on count drift',localization_native,'if ($checks -ne 84) { throw "Expected 84 localization checks, got $checks" }')
    s.has('LBS-17 native localization test covers persisted language selection',localization_native,"Set-ActiveLocale -Locale 'de-DE' -Persist")
    s.has('LBS-23 native localization test covers English legacy migration',localization_native,'Pre-localization schema migrates to en-US')
    s.has('LBS-17 native aggregate runner invokes localization suite',windows_wrapper,"Test-LocalizationRuntime.ps1")
    storage_infra_path=root/'tests/Test-StorageInfrastructure.ps1'
    s.c('LBS-31 native storage infrastructure test exists',storage_infra_path.is_file())
    storage_infra=txt(storage_infra_path) if storage_infra_path.is_file() else ''
    s.has('LBS-31 storage infrastructure suite keeps fixed total 17',storage_infra,'Write-Host "STORAGE INFRA TOTAL $checks/17"')
    s.has('LBS-31 native aggregate runner invokes storage infrastructure suite',windows_wrapper,"Test-StorageInfrastructure.ps1")
    ui_presentation_path=root/'tests/Test-UIPresentation.ps1'
    s.c('LBS-29 native UI presentation test exists',ui_presentation_path.is_file())
    ui_presentation=txt(ui_presentation_path) if ui_presentation_path.is_file() else ''
    s.has('LBS-132 UI presentation suite keeps fixed total 49',ui_presentation,'Write-Host "UI PRESENTATION TOTAL $script:checks/49"')
    s.has('LBS-29 native aggregate runner invokes UI presentation suite',windows_wrapper,"Test-UIPresentation.ps1")
    mutex_test=txt(root/'tests/Test-SingleInstanceMutex.ps1')
    activation_test=txt(root/'tests/Test-InstanceActivation.ps1')
    s.has('Mutex native test keeps explicit total output',mutex_test,'Write-Host "MUTEX TOTAL $checks/4"')
    s.has('Mutex native test fails closed on count drift',mutex_test,'if ($checks -ne 4) { throw "Unexpected mutex test count $checks" }')
    s.has('LBS-140 activation test fixed count',activation_test,'if ($checks -ne 21) { throw "Unexpected instance activation test count $checks" }')
    s.has('LBS-140 native integration is executable from the Windows aggregate',txt(root/'tests/Test-WindowsPowerShell51.ps1'),"& (Join-Path $root 'tests\\Test-InstanceActivation.ps1')")
    s.has('LBS-140 activation channel is loaded prior to startup mutex',app_template,'# @include src/Infrastructure/InstanceActivation.ps1')
    s.has('LBS-140 duplicate invokes activation channel',app_template,'if (Send-LbsActivationRequest) { exit 0 }')
    s.has('LBS-140 popup has idempotent activation function',txt(root/'src/UI/Popup.ps1'),'function Show-OrActivatePopup')
    s.has('LBS-140 listener registered before tray startup',app_template,'Start-LbsActivationListener -Signal $activationEvent')
    s.has('LBS-140 listener cleaned before release of mutex',app_template,'Stop-LbsActivationListener -Listener $activationListener')
    identifier_doc_path=root/'docs/IDENTIFIER_COMPATIBILITY.md'
    identifier_test_path=root/'tests/Test-IdentifierCompatibility.ps1'
    s.c('LBS-19 identifier compatibility document exists',identifier_doc_path.is_file())
    identifier_doc=txt(identifier_doc_path) if identifier_doc_path.is_file() else ''
    s.has('LBS-19 inventory documents safe rename category',identifier_doc,'## A — Safe rename')
    s.has('LBS-19 inventory documents migration category',identifier_doc,'## B — Migration required')
    s.has('LBS-19 inventory documents retained compatibility category',identifier_doc,'## C — Stable compatibility identifiers')
    s.has('LBS-19 inventory documents historical category',identifier_doc,'## D — Historical record')
    s.has('LBS-19 inventory documents valid firmware Boot Menu terminology',identifier_doc,'actual Lenovo/firmware boot menu')
    s.c('LBS-19 native identifier compatibility test exists',identifier_test_path.is_file())
    identifier_test=txt(identifier_test_path) if identifier_test_path.is_file() else ''
    s.has('LBS-19 native identifier test keeps fixed total 29',identifier_test,'Write-Host "IDENTIFIER TOTAL $checks/29"')
    s.has('LBS-19 native aggregate runner invokes identifier suite',windows_wrapper,"Test-IdentifierCompatibility.ps1")
    taskbroker_migration_path=root/'tests/Test-TaskBrokerMigration.ps1'
    s.c('LBS-33 native TaskBroker migration test exists',taskbroker_migration_path.is_file())
    taskbroker_migration=txt(taskbroker_migration_path) if taskbroker_migration_path.is_file() else ''
    s.has('LBS-3 migration suite keeps fixed total 45',taskbroker_migration,'Write-Host "TASKBROKER MIGRATION TOTAL $checks/45"')
    selection_ui = txt(root/'tests/Test-BootNextSelectionUi.ps1')
    s.has('LBS-219 confirmed selection and cold-start suite keeps fixed total 72',selection_ui,'Write-Host "BOOTNEXT SELECTION UI TOTAL $checks/72"')
    s.has('LBS-143 patch selection suite runs in native Windows aggregate',windows_wrapper,"& (Join-Path $root 'tests\\Test-BootNextSelectionUi.ps1')")
    boot_writer_priority = txt(root/'tests/Test-BootWriterPriority.ps1')
    s.has('LBS-143 writer native suite keeps fixed total 24',boot_writer_priority,'Write-Host "BOOT WRITER PRIORITY TOTAL $checks/24"')
    s.has('LBS-143 writer suite is executed in hosted Windows aggregate',windows_wrapper,"& (Join-Path $root 'tests\\Test-BootWriterPriority.ps1')")
    boot_writer_system = txt(root/'tests/Test-BootWriterScheduledTasks.ps1')
    s.has('LBS-143 native SYSTEM suite keeps fixed total 9',boot_writer_system,'Write-Host "BOOT WRITER SCHEDULED TOTAL $checks/9"')
    s.has('LBS-143 SYSTEM suite executes from the Windows aggregate',windows_wrapper,"& (Join-Path $root 'tests\\Test-BootWriterScheduledTasks.ps1')")
    installer_trigger_source=txt(root/'bin/Install-LenovoBootMenuTasks.ps1')
    s.has('LBS-34 installer has authoritative XML trigger verifier',installer_trigger_source,'function Test-CanonicalTaskTriggerXml')
    s.has('LBS-34 canonical verification reads registered task XML',installer_trigger_source,'Test-CanonicalTaskTriggerXml -TaskXml ([string]$task.Xml)')
    s.no('LBS-34 canonical verification does not trust CIM Triggers projection',installer_trigger_source,'$definition.Triggers')


    new_template_path=root/'src/App/LenovoBootSelector.template.ps1'
    old_template_path=root/'src/App/LenovoBootMenuTray.template.ps1'
    s.c('LBS-19 canonical app template uses LenovoBootSelector name',new_template_path.is_file())
    s.c('LBS-19 obsolete app template path is removed',not old_template_path.exists())
    identifier_template=txt(new_template_path) if new_template_path.is_file() else (txt(old_template_path) if old_template_path.is_file() else '')
    popup_source=txt(root/'src/UI/Popup.ps1')
    autostart_source=txt(root/'src/Infrastructure/Autostart.ps1')
    uninstall_source=txt(root/'bin/Uninstall-LenovoBootMenuTasks.ps1')
    common_source=txt(root/'tools/release_common.py')
    taskbroker_source=txt(root/'src/Infrastructure/TaskBroker.ps1')
    installer_source=txt(root/'bin/Install-LenovoBootMenuTasks.ps1')
    s.has('LBS-33 canonical ProgramData root is used',identifier_template,"Join-Path $env:ProgramData 'Lenovo Boot Selector\\TaskBroker'")
    s.has('LBS-33 legacy ProgramData root remains detection-only migration input',identifier_template,"LegacyTaskBrokerStateDir = Join-Path $env:ProgramData 'Lenovo Boot Menu\\TaskBroker'")
    s.has('LBS-33 runtime metadata contract is fixed-task-v2',taskbroker_source,"boundaryContract -ne 'fixed-task-v2'")
    s.no('LBS-33 runtime resolver no longer returns legacy TaskBroker names',taskbroker_source,"return 'LenovoBootMenu-RefreshManager'")
    s.has('LBS-19 internal console class uses canonical name',identifier_template,'LenovoBootSelectorConsoleWindow')
    s.no('LBS-19 legacy internal console class removed',identifier_template,'LenovoBootMenuConsoleWindow')
    s.has('LBS-19 popup internal name uses canonical name',popup_source,"$form.Name = 'LenovoBootSelectorPopup'")
    s.no('LBS-19 legacy popup internal name removed',popup_source,"$form.Name = 'LenovoBootMenuPopup'")
    s.has('LBS-19 canonical HKCU Run value is Lenovo Boot Selector',identifier_template,"$script:AutostartRunValueName = 'Lenovo Boot Selector'")
    s.has('LBS-19 legacy HKCU Run value remains explicit migration input',identifier_template,"$script:LegacyAutostartRunValueName = 'Lenovo Boot Menu Tray'")
    s.has('LBS-19 autostart migration reads legacy registration',autostart_source,'LegacyAutostartRunValueName')
    s.has('LBS-19 release ZIP keeps pre-migration compatibility name',common_source,"return f'LenovoBootMenuTray-v{version}.zip'")
    s.has('LBS-33 canonical TaskBroker fixed name is used',taskbroker_source,"return 'LenovoBootSelector-RefreshManager'")
    s.has('LBS-19 cross-version singleton mutex remains stable',identifier_template,"'Local\LenovoBootMenuTray'")
    s.has('LBS-19 installer workspace uses canonical internal prefix',installer_source,'LenovoBootSelectorTaskInstall-')
    s.no('LBS-19 legacy installer workspace prefix removed',installer_source,'LenovoBootMenuTaskInstall-')
    s.no('LBS-19 uninstall output no longer presents legacy app name',uninstall_source,"Write-Host ('Lenovo Boot Menu:")
    s.has('LBS-19 uninstall output presents canonical product name',uninstall_source,"Write-Host ('Lenovo Boot Selector:")
    tray=txt(root/'bin/LenovoBootMenuTray.ps1') if (root/'bin/LenovoBootMenuTray.ps1').is_file() else ''
    template=txt(root/'src/App/LenovoBootSelector.template.ps1')
    expected=f"$script:AppVersion = '{version}'"
    s.has('Generated runtime uses canonical version',tray,expected)
    s.eq('Generated runtime version declaration exactly once',tray.count(expected),1)
    s.eq('Template has exactly one version injection token',template.count('@APP_VERSION@'),1)
    s.no('Template no longer hard-codes concrete AppVersion',template,"$script:AppVersion = '0.5.")
    for rel in ['tools/build_packages.py','tools/build_transition.py','tools/build_catch_audit.py']:
        t=txt(root/rel)
        s.no(f'{rel} has no hard-coded VERSION constant',t,"VERSION='")
        s.has(f'{rel} uses release_common version source',t,'release_common')
    s.c('Persistent prepare_release tool exists',(root/'tools/prepare_release.py').is_file())
    s.c('LBS-15 candidate preflight tool exists',(root/'tools/candidate_preflight.py').is_file())
    s.c('LBS-15 protected fragment helper exists',(root/'tools/protected_fragments.py').is_file())
    verification_path=root/'tools/release_verification.py'
    pre_activation_path=root/'tools/release_pre_activation.py'
    s.c('LBS-16 release verification helper exists',verification_path.is_file())
    s.c('LBS-37 release pre-activation helper exists',pre_activation_path.is_file())
    prepare=txt(root/'tools/prepare_release.py') if (root/'tools/prepare_release.py').is_file() else ''
    common=txt(root/'tools/release_common.py') if (root/'tools/release_common.py').is_file() else ''
    candidate_preflight=txt(root/'tools/candidate_preflight.py') if (root/'tools/candidate_preflight.py').is_file() else ''
    s.has('Hotfix candidate preflight repeats language gate before packages',
          candidate_preflight,'tools/pre_candidate_language_check.py')
    s.has('Hotfix prepare-release blocks non-English changelog before mutation',
          prepare,'tools/pre_candidate_language_check.py')
    s.has('Hotfix process requires pre-Candidate language PASS',
          github_howto,'python3 -B tools/pre_candidate_language_check.py --root .')
    release_verification=txt(verification_path) if verification_path.is_file() else ''
    pre_activation=txt(pre_activation_path) if pre_activation_path.is_file() else ''
    runtime_builder=txt(root/'tools/build_runtime.py')
    s.has('Prepare tool accepts explicit publication timestamp',prepare,"ap.add_argument('--published-utc')")
    s.has('Prepare tool rejects missing schema-v2 publication timestamp',prepare,'publishedUtc must be supplied explicitly for schemaVersion 2')
    s.has('Release config keeps legacy schema 1 readable',common,"schema not in {1,2}")
    s.has('Release config forbids publishedUtc in schema 2',common,'schemaVersion 2 must not contain publishedUtc')
    s.has('LBS-10 active release profiles are exactly version-only and patch',common,"VALID_PROFILES = {'version-only','patch'}")
    s.has('Release common owns four-part level classification',common,'def classify_release_level(previous_version: str, version: str) -> str:')
    level_cp=subprocess.run(
        [sys.executable,'-c',
         'import sys;sys.path.insert(0,sys.argv[1]);from release_common import classify_release_level as c;print("|".join([c("0.8.0.1","1.0.0.0"),c("0.8.0.1","0.9.0.0"),c("0.8.0.1","0.8.1.0"),c("0.8.0.1","0.8.0.2")]))',
         str(root/'tools')],
        capture_output=True,text=True
    )
    s.eq('Four-part release levels classify major/minor/patch/hotfix',level_cp.stdout.strip() if level_cp.returncode==0 else '', 'major|minor|patch|hotfix')
    s.no('LBS-10 historical architecture profile is not active in release config',common,"'release-architecture'")
    s.has('LBS-15 release config validates protected intent',common,'protectedFragmentIntent must be an array of non-empty strings')
    s.has('LBS-15 release config validates delete intent',common,'repositoryDeleteIntent must be an array of non-empty strings')
    s.has('LBS-15 preflight runs release validator',candidate_preflight,'tests/validate_release.py')
    s.has('LBS-15 preflight runs core validator with basis',candidate_preflight,"'--basis-root',str(basis)")
    s.has('LBS-15 preflight runs boundary validator',candidate_preflight,'tests/validate_boundary.py')
    s.has('LBS-15 preflight runs regression validator',candidate_preflight,'tests/validate_regression.py')
    s.has('LBS-15 preflight checks protected intent exact delta',candidate_preflight,'protectedFragmentIntent mismatch')
    s.has('LBS-15 preflight checks repository delete intent exact delta',candidate_preflight,'repositoryDeleteIntent mismatch')
    s.has('LBS-15 preflight rejects historical ZIP changes',candidate_preflight,'candidate must not modify historical release ZIPs')
    s.has('LBS-16 candidate preflight emits machine-readable summary',candidate_preflight,'CANDIDATE_PREFLIGHT_SUMMARY=')
    s.has('LBS-16 release verification emits machine-readable summary',release_verification,'RELEASE_VERIFICATION_SUMMARY=')
    s.has('LBS-16 release verification owns exact eight contexts',release_verification,"'release/tag'")
    s.has('LBS-16 release verification checks candidate cleanup',release_verification,"candidateDeleted")
    s.has('LBS-16 release verification checks release cleanup',release_verification,"releaseDeleted")
    s.has('Work-branch cleanup is part of release verification',release_verification,"workDeleted")
    s.has('Release verification validates work-branch names',release_verification,'validate_work_branch')
    s.has('LBS-16 release verification checks latest metadata',release_verification,"downloads/latest.json")
    s.has('LBS-16 release verification checks source tree ZIP freedom',release_verification,"source tree contains ZIP file")
    s.has('LBS-16 release verification checks source tree cache freedom',release_verification,"source tree contains Python cache artifact")
    s.has('LBS-16 release verification writes GitHub job summary',release_verification,'GITHUB_STEP_SUMMARY')
    if pre_activation_path.is_file():
        cp=subprocess.run([sys.executable,str(pre_activation_path),'--self-test'],capture_output=True,text=True)
        s.eq('LBS-37 release pre-activation helper self-test passes',cp.returncode,0)
        s.has('LBS-37 pre-activation self-test confirms pass',cp.stdout,'PASS release pre-activation helper self-test')
    if verification_path.is_file():
        cp=subprocess.run([sys.executable,str(verification_path),'--self-test'],capture_output=True,text=True)
        s.eq('LBS-16 release verification helper self-test passes',cp.returncode,0)
        s.has('LBS-16 helper self-test confirms pass',cp.stdout,'PASS release verification helper self-test')
    s.no('LBS-15 runtime builder has no static INCLUDES registry',runtime_builder,'INCLUDES = [')
    s.has('LBS-15 runtime builder derives includes from template',runtime_builder,'def template_include_paths')
    s.has('LBS-15 runtime builder rejects duplicate includes',runtime_builder,'duplicate runtime include marker')
    s.has('LBS-15 runtime builder rejects missing include files',runtime_builder,'runtime include file missing')
    s.c('Canonical catch audit exists under audits/',(root/'audits/CATCH_AUDIT.json').is_file())
    s.c('Canonical architecture baseline exists under docs/architecture/',(root/'docs/architecture/ARCHITECTURE_BASELINE.json').is_file())
    s.c('Persistent release workflow exists',(root/'.github/workflows/release.yml').is_file())
    s.c('LBS-15 persistent candidate preflight workflow exists',(root/'.github/workflows/candidate-preflight.yml').is_file())
    s.c('LBS-20 Windows PowerShell 5.1 workflow exists',(root/'.github/workflows/windows-powershell51.yml').is_file())
    development_completion_path=root/'.github/workflows/development-completion.yml'
    contract_propagation_path=root/'tools/validate_test_contracts.py'
    s.c('LBS-40 Development Completion workflow exists',development_completion_path.is_file())
    s.c('LBS-40 contract propagation validator exists',contract_propagation_path.is_file())
    development_completion=txt(development_completion_path) if development_completion_path.is_file() else ''
    contract_propagation=txt(contract_propagation_path) if contract_propagation_path.is_file() else ''
    candidate_workflow_text=txt(root/'.github/workflows/candidate-preflight.yml') if (root/'.github/workflows/candidate-preflight.yml').is_file() else ''
    windows_workflow_text=txt(root/'.github/workflows/windows-powershell51.yml') if (root/'.github/workflows/windows-powershell51.yml').is_file() else ''
    s.has('LBS-40 Development Completion targets Work-Branch family',development_completion,"'work/LBS-*'")
    s.has('LBS-40 Development Completion requires explicit request trailer',development_completion,'Development-Completion: requested')
    s.has('LBS-40 Development Completion reuses candidate preflight tool',development_completion,'tools/candidate_preflight.py')
    s.has('LBS-40 Development Completion reuses hosted Windows workflow',development_completion,'windows-powershell51.yml')
    s.has('LBS-40 Development Completion emits machine-readable summary',development_completion,'DEVELOPMENT_COMPLETION_SUMMARY=')
    status_helper=root/'tools/development_completion_status.py'
    s.c('LBS-40 Development Completion publishes exact-SHA status',
        'tools/development_completion_status.py' in development_completion and status_helper.is_file()
        and 'development-completion/gate' in txt(status_helper))
    s.has('LBS-40 propagation validator scans permanent validator literals',contract_propagation,'permanent_validator_literals')
    s.has('LBS-40 Candidate preflight runs propagation validator',candidate_preflight,'tools/validate_test_contracts.py')
    s.has('LBS-40 Windows reusable workflow exposes caller mode',windows_workflow_text,'mode:')
    s.has('LBS-40 Windows workflow supports Development Completion mode',windows_workflow_text,'development-completion')
    s.has('LBS-40 Candidate workflow requires Development Completion status',candidate_workflow_text,'development-completion/gate')
    s.has('LBS-40 Candidate workflow rejects Work-Branch stale against main',candidate_workflow_text,'Development Completion is stale against current main')
    s.c('No redundant PR verification workflow exists',not (root/'.github/workflows/release-pr.yml').exists())
    if (root/'.github/workflows/candidate-preflight.yml').is_file():
        cw=txt(root/'.github/workflows/candidate-preflight.yml')
        s.has('LBS-15 candidate workflow targets candidate branch family',cw,'candidate/**')
        s.has('LBS-15 candidate workflow runs exact preflight tool',cw,'tools/candidate_preflight.py')
        s.has('LBS-15 candidate workflow writes preflight status',cw,"context='preflight/candidate'")
        s.has('LBS-15 candidate workflow creates release ref only after preflight',cw,'refs/heads/$EXPECTED_RELEASE')
        s.has('LBS-15 candidate workflow has actions write for explicit handoff',cw,'actions: write')
        s.has('LBS-15 candidate workflow explicitly dispatches release workflow',cw,'actions/workflows/release.yml/dispatches')
        s.has('LBS-15 candidate workflow rolls back release ref if dispatch fails',cw,'git push origin --delete "$EXPECTED_RELEASE"')
        s.has('LBS-15 candidate workflow removes candidate branch after promotion',cw,'git push origin --delete "$GITHUB_REF_NAME"')
        s.has('LBS-20 candidate workflow has parallel Linux job',cw,'linux-preflight:')
        s.has('LBS-20 candidate workflow calls Windows reusable workflow',cw,'uses: ./.github/workflows/windows-powershell51.yml')
        s.has('LBS-20 promotion waits for Linux and Windows',cw,'- windows-powershell51')
        s.has('LBS-20 aggregate preflight requires exact Linux status',cw,'preflight/linux')
        s.has('LBS-20 aggregate preflight requires exact Windows status',cw,'preflight/windows-powershell51')
        s.has('LBS-20 candidate workflow emits timing summary',cw,'CANDIDATE_TIMING_SUMMARY=')
        s.has('LBS-20 candidate workflow records always policy for benchmark release',cw,"'policy':'always'")
        s.has('Candidate workflow requires work-branch provenance',cw,'Work-Branch:')
        s.has('Candidate workflow validates safe work-branch namespace',cw,'^work/LBS-[0-9]+$')
        s.has('Candidate workflow requires exact work/candidate tree equality',cw,'Declared work branch tree does not match exact candidate tree')
        s.has('Candidate workflow derives release level',cw,'classify_release_level')
        s.has('Major/minor candidate requires work branch',cw,'releases require a durable work/LBS-* branch.')
        s.has('Patch/hotfix candidate supports branchless normal path',cw,'patch|hotfix)')
        s.has('Patch/hotfix work-branch exception requires reason',cw,'work-branch exception requires exactly one Work-Branch-Reason trailer.')
        s.has('Candidate reads Work-Branch-Reason trailer',cw,'Work-Branch-Reason:')
    if (root/'.github/workflows/release.yml').is_file():
        w=txt(root/'.github/workflows/release.yml')
        s.has('Release workflow targets one release branch family',w,'release/**')
        s.has('LBS-15 release workflow supports explicit dispatch',w,'workflow_dispatch:')
        s.has('Release workflow captures GitHub publication timestamp',w,"PUBLISHED_UTC=$(date -u +'%Y-%m-%dT%H:%M:%SZ')")
        s.eq('Release workflow has exactly two deterministic prepare-release rebuilds',w.count('python3 -B tools/prepare_release.py --root . --output-dir'),2)
        s.eq('Release workflow passes publication timestamp to both prepare-release rebuilds',w.count('tools/prepare_release.py --root . --output-dir /tmp/lbs-release --published-utc "$PUBLISHED_UTC"') + w.count('tools/prepare_release.py --root . --output-dir /tmp/lbs-release-check --published-utc "$PUBLISHED_UTC"'),2)
        s.has('Release workflow uses Python no-bytecode mode',w,'python3 -B tools/prepare_release.py')
        s.has('Release workflow disables child-process bytecode writes',w,"PYTHONDONTWRITEBYTECODE: '1'")
        s.has('Release workflow can create PRs',w,'pull-requests: write')
        s.has('Release workflow creates exactly one PR',w,'gh pr create')
        s.has('Release workflow writes final-head gate statuses',w,'statuses/$FINAL_SHA')
        s.has('Release workflow runs permanent release validator',w,'tests/validate_release.py')
        s.has('Release workflow runs permanent core validator',w,'tests/validate_core.py')
        s.has('LBS-15 release workflow requires preflight candidate status',w,'preflight/candidate')
        s.has('LBS-20 release workflow requires Linux candidate gate',w,'preflight/linux')
        s.has('LBS-20 release workflow requires Windows PowerShell gate',w,'preflight/windows-powershell51')
        s.has('LBS-15 release workflow rejects stale candidate main ancestry',w,'git merge-base --is-ancestor origin/main HEAD')
        s.has('LBS-15 release core gate compares previous source basis',w,'tests/validate_core.py --root . --basis-root /tmp/lbs-basis')
        s.has('Release workflow runs permanent boundary validator',w,'tests/validate_boundary.py')
        s.has('Release workflow runs permanent regression validator',w,'tests/validate_regression.py')
        s.has('LBS-16 release workflow records reproducibility marker',w,'/tmp/lbs-release/reproducible.ok')
        s.has('LBS-16 release workflow runs aggregated post-release verification',w,'tools/release_verification.py')
        s.has('LBS-16 release workflow passes candidate SHA into verification',w,'--candidate-sha "$CANDIDATE_SHA"')
        s.has('Release workflow passes work branch into verification',w,'--work-branch "$WORK_BRANCH"')
        s.has('LBS-16 release workflow passes final PR head into verification',w,'--final-sha "$FINAL_SHA"')
        s.has('Release workflow deletes verified work branch after merge',w,'git push origin --delete "$WORK_BRANCH"')
        s.has('Release workflow fail-closes if work branch changed',w,'Work branch changed during release; refusing to delete')
        s.has('Release workflow independently derives release level',w,'classify_release_level')
        s.has('Release workflow rechecks Patch/Hotfix exception reason',w,'work-branch exception requires exactly one Work-Branch-Reason trailer.')
        s.has('Release workflow creates tag only after PR creation',w,'Tag only after all gates and successful PR creation')
        s.has('Release workflow merges and deletes release branch',w,'gh pr merge')
        # LBS-8: the sole public activation operation must be an explicit squash.
        s.has('LBS-8 single PR is squash-merged',w,'gh pr merge "$PR_URL" --repo "$GITHUB_REPOSITORY" --squash')
        s.has('LBS-8 canonical version and PR squash subject',w,'--subject "Publish Lenovo Boot Selector v$VERSION (#$PR_NUMBER)"')
        s.no('LBS-8 rejects legacy normal merge',w,'gh pr merge "$PR_URL" --repo "$GITHUB_REPOSITORY" --merge')
        s.has('LBS-8 validates PR number before squash',w,'Invalid publication PR number:')
        s.has('LBS-8 release verifier checks one-parent squash',release_verification,'validate_squash_merge(')
        s.has('LBS-8 verifier requires one base-main parent',release_verification,'squash release must have exactly one parent equal to pre-activation base main')
        s.has('LBS-8 verifier requires exact main HEAD',release_verification,'squash PR commit is not the exact current main HEAD')
        s.has('LBS-8 verifier requires exact PR-head tree',release_verification,'squash tree differs from verified final PR head tree')
        s.has('LBS-8 annotated ZIP-free source tag remains mandatory',release_verification,'source tag must remain an annotated tag')
        s.has('LBS-8 verifier persists merge proof',release_verification,"'mergeStrategy':squash")
        s.has('LBS-37 release workflow captures exact base main SHA',w,'BASE_MAIN_SHA=$(git rev-parse origin/main)')
        s.has('LBS-37 release workflow runs pre-activation verifier',w,'tools/release_pre_activation.py')
        s.has('LBS-37 pre-activation receives previous public version',w,'--previous-version "$PREVIOUS_VERSION"')
        s.has('LBS-37 pre-activation binds exact base main',w,'--base-main-sha "$BASE_MAIN_SHA"')
        s.has('LBS-37 final verification consumes pre-activation evidence',w,'--pre-activation-json /tmp/lbs-release/release-pre-activation.json')
        pre_activation_index=w.index('python3 -B tools/release_pre_activation.py')
        merge_index=w.index('gh pr merge')
        final_verification_index=w.index('python3 -B tools/release_verification.py')
        s.c('LBS-37 activation ordering is pre-activation PASS then merge then final verification',
            pre_activation_index < merge_index < final_verification_index)
        s.eq('LBS-37 public pointer activation uses exactly one PR merge',w.count('gh pr merge'),1)
        s.no('LBS-37 release workflow has no direct main push activation',w,'refs/heads/main')
        s.no('Release workflow is not version-specific',w,'0.5.10.0')
        s.no('Release workflow has no Base64 patch transport',w,'base64')
        s.no('Release workflow has no source helper branch',w,'source-v')
        s.no('Release workflow has no post-merge finalizer',w,'finalize')
        s.has('Release workflow allows only exact one-time LBS-2 root migration deletes',w,'EXPECTED_LBS2_DELETIONS')
        s.has('LBS-2 delete compatibility is gated by legacy root version',w,'origin/main:version.json')
        s.has('LBS-2 delete compatibility requires missing migrated version on main',w,'origin/main:bin/version.json')
        s.has('LBS-2 delete comparison disables rename detection',w,'--diff-filter=D --no-renames origin/main')
        s.has('Release workflow has one-time LBS-1 migration gate',w,'EXPECTED_LBS1_DELETIONS')
        s.has('LBS-1 migration requires legacy architecture root file',w,'origin/main:ARCHITECTURE_BASELINE.json')
        s.has('LBS-1 migration requires legacy catch-audit root file',w,'origin/main:CATCH_AUDIT.json')
        s.has('LBS-1 migration checks architecture target path',w,'docs/architecture/$path')
        s.has('LBS-1 migration checks audit target path',w,'audits/$path')
        s.has('Release workflow has one-time LBS-13 test-history migration gate',w,'EXPECTED_LBS13_DELETIONS')
        s.has('LBS-13 migration is gated by legacy versioned test path',w,'origin/main:tests/validate_v040.py')
        s.has('LBS-13 migration verifies byte-identical historical blobs',w,'LBS-13 historical validator blob missing')
        s.has('LBS-13 migration scans the committed historical tree',w,'git ls-tree -r HEAD tests-history')
        s.has('Release workflow has one-time LBS-19 template-rename deletion gate',w,'EXPECTED_LBS19_DELETIONS')
        s.has('LBS-19 delete gate requires legacy template on main',w,'origin/main:src/App/LenovoBootMenuTray.template.ps1')
        s.has('LBS-19 delete gate requires canonical template target',w,'src/App/LenovoBootSelector.template.ps1')
    windows_workflow=root/'.github/workflows/windows-powershell51.yml'
    if windows_workflow.is_file():
        ww=txt(windows_workflow)
        s.has('LBS-20 Windows workflow supports reusable calls',ww,'workflow_call:')
        s.has('LBS-20 Windows workflow supports manual benchmarks',ww,'workflow_dispatch:')
        s.has('LBS-20 Windows workflow uses hosted Windows 2025 runner',ww,'runs-on: windows-2025')
        s.has('LBS-20 Windows workflow forces Windows PowerShell shell',ww,'shell: powershell')
        s.has('LBS-20 Windows workflow verifies PowerShell 5.1',ww,'Expected Windows PowerShell 5.1')
        s.has('LBS-20 Windows workflow regenerates deterministic runtime',ww,'tools/build_runtime.py --root .')
        s.has('LBS-20 Windows workflow checks deterministic runtime',ww,'tools/build_runtime.py --root . --check')
        s.has('LBS-20 Windows workflow executes aggregate native wrapper',ww,'Test-WindowsPowerShell51.ps1')
        s.has('LBS-20 Windows workflow publishes dedicated status',ww,'preflight/windows-powershell51')
        s.has('LBS-20 Windows workflow emits machine-readable summary',ww,'WINDOWS_POWERSHELL51_SUMMARY=')
        s.has('LBS-17 Windows workflow parses localization total',ww,"localizationRuntime = Get-TestTotal $logText '^LOCALIZATION TOTAL")
        s.has('LBS-29 Windows workflow parses UI presentation total',ww,"uiPresentation = Get-TestTotal $logText '^UI PRESENTATION TOTAL")
        s.has('LBS-29 Windows workflow includes UI presentation in aggregate passed',ww,'$totals.uiPresentation.passed')
        s.has('LBS-29 Windows workflow includes UI presentation in aggregate expected',ww,'$totals.uiPresentation.expected')
        s.has('LBS-17 Windows workflow includes localization in aggregate passed',ww,'$totals.localizationRuntime.passed')
        s.has('LBS-17 Windows workflow includes localization in aggregate expected',ww,'$totals.localizationRuntime.expected')
        s.has('LBS-27 Windows workflow parses refresh controller total',ww,"refreshController = Get-TestTotal $logText '^REFRESH CONTROLLER TOTAL")
        s.has('LBS-27 Windows workflow includes refresh controller in aggregate passed',ww,'$totals.refreshController.passed')
        s.has('LBS-27 Windows workflow includes refresh controller in aggregate expected',ww,'$totals.refreshController.expected')
        s.has('LBS-26 Windows workflow parses update controller total',ww,"updateController = Get-TestTotal $logText '^UPDATE CONTROLLER TOTAL")
        s.has('LBS-26 Windows workflow includes update controller in aggregate passed',ww,'$totals.updateController.passed')
        s.has('LBS-26 Windows workflow includes update controller in aggregate expected',ww,'$totals.updateController.expected')
        s.has('LBS-28 Windows workflow parses system capability total',ww,"systemCapabilities = Get-TestTotal $logText '^SYSTEM CAPABILITIES TOTAL")
        s.has('LBS-28 Windows workflow includes system capabilities in aggregate passed',ww,'$totals.systemCapabilities.passed')
        s.has('LBS-28 Windows workflow includes system capabilities in aggregate expected',ww,'$totals.systemCapabilities.expected')
        s.has('LBS-31 Windows workflow parses storage infrastructure total',ww,"storageInfrastructure = Get-TestTotal $logText '^STORAGE INFRA TOTAL")
        s.has('LBS-31 Windows workflow includes storage infrastructure in aggregate passed',ww,'$totals.storageInfrastructure.passed')
        s.has('LBS-31 Windows workflow includes storage infrastructure in aggregate expected',ww,'$totals.storageInfrastructure.expected')
        s.has('LBS-20 Windows workflow reports setup timing',ww,'setupMs')
        s.has('LBS-20 Windows workflow reports runtime preparation timing',ww,'runtimePreparationMs')
        s.has('LBS-20 Windows workflow reports test timing',ww,'testMs')
        s.has('LBS-20 Windows workflow verifies exact checkout SHA',ww,'Windows checkout SHA mismatch')

    for rel in ['tests/validate_release.py','tests/validate_core.py','tests/validate_boundary.py','tests/validate_regression.py']:
        s.c(f'Permanent validator exists: {rel}',(root/rel).is_file())
    system_capabilities_path=root/'src/Application/SystemCapabilities.ps1'
    system_capabilities=txt(system_capabilities_path) if system_capabilities_path.is_file() else ''
    system_capabilities_test=txt(root/'tests/Test-SystemCapabilities.ps1') if (root/'tests/Test-SystemCapabilities.ps1').is_file() else ''
    s.c('LBS-28 canonical Application capability model exists',system_capabilities_path.is_file())
    s.has('LBS-28 capability model owns pure derivation',system_capabilities,'function Resolve-SystemFunctionsCapabilities')
    s.has('LBS-28 capability model exposes runtime adapter',system_capabilities,'function Get-CurrentSystemFunctionsCapabilities')
    s.has('LBS-28 direct capability behavior test exists',system_capabilities_test,'SYSTEM CAPABILITIES TOTAL $script:checks/47')
    template=txt(root/'src/App/LenovoBootSelector.template.ps1')
    s.eq('LBS-28 Application model runtime include appears once',template.count('# @include src/Application/SystemCapabilities.ps1'),1)
    default_ui=txt(root/'src/UI/DefaultTargetPresentation.ps1'); popup_ui=txt(root/'src/UI/Popup.ps1')
    popup_composition=txt(root/'src/UI/PopupComposition.ps1') if (root/'src/UI/PopupComposition.ps1').is_file() else ''
    popup_surface=popup_ui+'\n'+popup_composition
    boot_entry_ui=txt(root/'src/UI/BootEntryList.ps1')
    boot_entry_rows=txt(root/'src/UI/BootEntryRows.ps1') if (root/'src/UI/BootEntryRows.ps1').is_file() else ''
    boot_entry_surface=boot_entry_ui+'\n'+boot_entry_rows
    s.has('LBS-17 default target startup check is localized',default_ui,"Get-LocalizedString -Key 'Status.Checking'")
    s.has('LBS-28 default target consumes canonical checking capability',default_ui,'$checking = [bool]$capabilities.IsChecking')
    s.has('LBS-28 default target consumes canonical mutation capability',default_ui,'$enabled = [bool]$capabilities.CanSetDefaultTarget')
    s.has('Default target pending state stays visually readable',default_ui,'$visualEnabled = ($enabled -or $checking)')
    s.c('Default target interaction stays gated by both pending writers',
        '$pendingDefault = [bool]$script:DefaultTargetChangePending' in default_ui and
        '$interactive = ($enabled -and -not [bool]$script:BootNextPendingGuid -and -not $pendingDefault)' in default_ui and
        '$script:DefaultInteractionEnabled = $interactive' in default_ui)
    s.c('Default target chevron is hidden while saving/verifying and returns afterward',
        '$script:DefaultArrowLabel.Visible = (-not $checking -and -not $pendingDefault)' in default_ui and
        "$script:DefaultArrowLabel.Text = '‹'" in default_ui and
        "$script:DefaultValueLabel.Text = if ($pendingDefault) { Get-LocalizedString -Key $key }" in default_ui)
    s.has('Default target amber pending feedback',default_ui,
          '$script:DefaultValueLabel.ForeColor = if ($pendingDefault) { $script:ColorWarning }')
    navigation_gate=fn(popup_composition,'Test-PopupNavigationRowInteractive')
    navigation_invoke=fn(popup_composition,'Invoke-PopupNavigationRow')
    navigation_handlers=fn(popup_composition,'Add-PopupNavigationRowHandlers')
    s.c('Popup default target click and keyboard use shared interaction gate',
        "if ($Row.Name -eq 'DefaultPanel') { return [bool]$script:DefaultInteractionEnabled }" in navigation_gate and
        'if (-not (Test-PopupNavigationRowInteractive -Row $row)) { return }' in navigation_invoke and
        'Show-DefaultTargetMenu -Owner $row' in navigation_invoke and
        navigation_invoke.index('if (-not (Test-PopupNavigationRowInteractive -Row $row)) { return }') < navigation_invoke.index('Show-DefaultTargetMenu -Owner $row') and
        'Invoke-PopupNavigationRow -Control $sender' in navigation_handlers and
        'Add-PopupNavigationRowHandlers -Row $defaultPanel' in popup_composition)
    s.has('Popup stores default target arrow for state updates',popup_surface,'$script:DefaultArrowLabel = $defaultArrow')
    ui=txt(root/'src/UI/UpdatePresentation.ps1'); infra=txt(root/'src/Infrastructure/UpdateClient.ps1'); transport=txt(root/'src/Infrastructure/UpdateTransport.ps1')
    update_controller=txt(root/'src/Application/UpdateController.ps1')
    complete=fn(update_controller,'Complete-UpdateCheckWorkflow')
    complete_presentation=fn(ui,'Complete-UpdateCheckPresentation')
    available_dialog=fn(ui,'Show-AvailableUpdateDialog')
    manual=fn(ui,'Start-ManualUpdateCheck')
    popup_check=fn(ui,'Start-PopupUpdateCheck')
    check_worker=fn(update_controller,'Start-UpdateCheckWorkflow')
    popup_toggle=fn(popup_ui,'Show-OrTogglePopup')
    template=txt(root/'src/App/LenovoBootSelector.template.ps1')
    refresh_ui=txt(root/'src/UI/RefreshPresentation.ps1')
    header_visual=fn(refresh_ui,'Update-HeaderStatusInteractionVisual')
    header_interaction=fn(refresh_ui,'Set-HeaderUpdateInteractionState')
    popup_form=fn(popup_ui,'New-PopupForm')
    s.c('LBS-29 New-PopupForm is composition-sized',len((popup_form or '').splitlines()) <= 80,len((popup_form or '').splitlines()))
    update_popup_rows=fn(boot_entry_ui,'Update-PopupRows')
    s.c('LBS-29 Update-PopupRows is orchestration-sized',len((update_popup_rows or '').splitlines()) <= 100,len((update_popup_rows or '').splitlines()))
    s.has('LBS-29 drag/drop presentation still delegates ordering to canonical manage operation',boot_entry_surface,'Move-ManageEntry -MovedGuid $movedGuid -TargetGuid ([string]$targetRow.Tag) -After:$after')
    alias_editor=fn(boot_entry_surface,'Add-BootEntryAliasEditor')
    alias_close=fn(boot_entry_surface,'Stop-ManageRowAliasEdit')
    s.c('LBS-29 alias apply still updates the canonical manage alias draft',
        'Stop-ManageRowAliasEdit -Guid ([string]$editor.Tag) -Editor $editor -Apply' in alias_editor
        and 'Set-ManageEntryAliasDraft -Guid $Guid -Alias ([string]$Editor.Text)' in alias_close)
    s.no('LBS-29 popup decomposition introduces no generic New-Control factory',popup_surface,'function New-Control')
    s.no('LBS-29 boot-entry decomposition introduces no generic New-Control factory',boot_entry_surface,'function New-Control')
    update_runtime=txt(root/'src/Application/UpdateRuntime.ps1')
    s.has('LBS-17 manual update button is localized',available_dialog,"-SecondaryButtonText (Get-LocalizedString -Key 'Update.InstallNow')")
    s.has('Manual update button still reuses manual update path',available_dialog,'Start-ManualAppUpdate')
    s.has('Manual update check presentation reuses shared available dialog',complete_presentation,'Show-AvailableUpdateDialog')
    s.has('LBS-21 popup check reuses read-only controller worker',popup_check,"Start-UpdateCheckWorkflow -State $script:UpdateState -Mode 'Popup'")
    s.no('LBS-21 popup check has no process-once startup gate',popup_check,'StartupCheckStarted')
    s.has('LBS-21 update controller rejects competing update operations',check_worker,'Test-UpdateRuntimeBusy -State $State')
    s.has('LBS-21 popup open triggers automatic update check',popup_toggle,'[void](Start-PopupUpdateCheck)')
    s.eq('LBS-21 popup open contains one automatic update trigger',popup_toggle.count('Start-PopupUpdateCheck'),1)
    s.has('LBS-21 visible popup hide returns before automatic check',popup_toggle,"if ($script:Popup.Visible) {\n        $script:Popup.Hide()\n        return\n    }")
    s.has('LBS-21 popup keeps fresh boot-target refresh',popup_toggle,'Start-BackgroundBootRefresh')
    s.no('LBS-21 tray startup automatic update trigger removed',template,'Start-StartupUpdateCheck')
    s.no('LBS-21 update runtime has no process-once startup gate',update_runtime,'StartupCheckStarted')
    s.no('LBS-21 update runtime has no startup completion flag',update_runtime,'StartupCheckCompleted')
    s.has('LBS-21 automatic popup check suppresses update dialogs',complete_presentation,'if (-not $isPopup)')
    s.has('LBS-21 popup completion has dedicated diagnostics',complete,'POPUP_UPDATE_CHECK_COMPLETED')
    s.has('LBS-17 header update-available message is localized',refresh_ui,"Get-LocalizedString -Key 'Update.Available'")
    s.has('Header keeps boot refresh as first update-status branch',refresh_ui,"if ($active) {")
    s.has('LBS-17 header boot refresh text is localized',refresh_ui,"Get-LocalizedString -Key 'Header.Refreshing'")
    s.has('Header restores update state after refresh',refresh_ui,"elseif ($updateAvailable)")
    s.has('LBS-14 header status uses focusable button control',popup_surface,'$headerSub = New-Object LenovoFocusButton')
    s.has('LBS-14 header button documents native Enter/Space activation',popup_surface,'native Enter/Space activation')
    s.has('LBS-14 hover enters interactive visual state',popup_surface,'$script:HeaderStatusHovered = $true')
    s.has('LBS-14 hover leave clears interactive visual state',popup_surface,'$script:HeaderStatusHovered = $false')
    s.has('LBS-14 click is gated by update interaction state',popup_surface,'if (-not $script:HeaderUpdateInteractionEnabled) { return }')
    s.has('LBS-14 click opens shared available-update dialog',popup_surface,'[void](Show-AvailableUpdateDialog)')
    s.eq('LBS-14 shared dialog is invoked once from popup header interaction',popup_surface.count('Show-AvailableUpdateDialog'),1)
    language_ui=txt(root/'src/UI/LanguagePresentation.ps1')
    localization=txt(root/'src/Core/Localization.ps1')
    s.has('LBS-17 tray exposes English selector',template,"Set-LanguageFromUi -Locale 'en-US'")
    s.has('LBS-17 tray exposes German selector',template,"Set-LanguageFromUi -Locale 'de-DE'")
    s.has('LBS-17 language selector persists through active locale service',language_ui,'Set-ActiveLocale -Locale $Locale -Persist')
    s.has('LBS-17 language change updates existing popup in place',language_ui,'Update-PopupLocalePresentation')
    s.has('LBS-17 popup strings consume localization API',popup_surface,"Get-LocalizedString -Key 'Popup.NextBootSection'")
    s.has('LBS-17 English catalog exposes tray maintenance',localization,"'Tray.Maintenance' = 'Maintenance'")
    s.has('LBS-17 German catalog exposes tray maintenance',localization,"'Tray.Maintenance' = 'Wartung'")
    catalog_match=re.search(r"'en-US'\s*=\s*\[ordered\]@\{([\s\S]*?)\n\s*\}\n\s*'de-DE'\s*=\s*\[ordered\]@\{([\s\S]*?)\n\s*\}\n\s*\}",localization)
    en_keys=re.findall(r"(?m)^\s*'([^']+)'\s*=",catalog_match.group(1)) if catalog_match else []
    de_keys=re.findall(r"(?m)^\s*'([^']+)'\s*=",catalog_match.group(2)) if catalog_match else []
    s.c('LBS-17 localization catalog parses as two locale blocks',catalog_match is not None)
    s.c('LBS-17 English localization keys are unique',bool(en_keys) and len(en_keys)==len(set(en_keys)))
    s.c('LBS-17 German localization keys are unique',bool(de_keys) and len(de_keys)==len(set(de_keys)))
    s.eq('LBS-17 English and German localization key sets match',set(en_keys),set(de_keys))

    visible_literal_paths=[
        'src/UI/AutostartPresentation.ps1','src/UI/BootEntryList.ps1','src/UI/BootEntryRows.ps1','src/UI/DefaultTargetMenu.ps1',
        'src/UI/DefaultTargetPresentation.ps1','src/UI/DiagnosticsPresentation.ps1','src/UI/Dialogs.ps1',
        'src/UI/LanguagePresentation.ps1','src/UI/MaintenancePresentation.ps1','src/UI/ManageEntries.ps1',
        'src/UI/ManageEntriesState.ps1','src/UI/MenuAppearance.ps1','src/UI/Popup.ps1','src/UI/PopupComposition.ps1',
        'src/UI/RefreshPresentation.ps1','src/UI/StartupRecoveryDialog.ps1','src/UI/UpdatePresentation.ps1',
        'src/App/LenovoBootSelector.template.ps1'
    ]
    visible_patterns=[
        re.compile(r"\.Text\s*=\s*(['\"])(.*?)\1"),
        re.compile(r"New-Label\s+-Text\s+(['\"])(.*?)\1"),
        re.compile(r"\$script:LastStatusText\s*=\s*(['\"])(.*?)\1"),
        re.compile(r"AccessibleDescription\s*=\s*(['\"])(.*?)\1"),
        re.compile(r"SetToolTip\([^,]+,\s*(['\"])(.*?)\1"),
        re.compile(r"ToolStripMenuItem\((['\"])(.*?)\1\)"),
        re.compile(r"-(?:Title|Heading|Message|SecondaryButtonText)\s+(['\"])(.*?)\1")
    ]
    allowed_visible_literals={'Lenovo Boot Selector','v{0}'}
    visible_literal_violations=[]
    for rel in visible_literal_paths:
        source=txt(root/rel)
        for lineno,line in enumerate(source.splitlines(),1):
            for pattern in visible_patterns:
                for match in pattern.finditer(line):
                    value=match.group(2)
                    if not value or not re.search(r'[A-Za-z0-9ÄÖÜäöüß]',value):
                        continue
                    if value in allowed_visible_literals:
                        continue
                    visible_literal_violations.append(f'{rel}:{lineno}:{value}')
    s.c('LBS-17 affected UI/template surfaces contain no uncontrolled hard-coded visible text',not visible_literal_violations,visible_literal_violations[:20])
    dialogs=txt(root/'src/UI/Dialogs.ps1')
    maintenance_ui=txt(root/'src/UI/MaintenancePresentation.ps1')
    diagnostics_ui=txt(root/'src/UI/DiagnosticsPresentation.ps1')
    startup_recovery=txt(root/'src/UI/StartupRecoveryDialog.ps1')
    s.has('LBS-17 maintenance dialog is localized',dialogs,"Get-LocalizedString -Key 'Maintenance.Dialog.RemoveTitle'")
    s.has('LBS-17 restart dialog is localized',dialogs,"Get-LocalizedString -Key 'Restart.Question'")
    s.has('LBS-17 maintenance panel is localized',maintenance_ui,"Get-LocalizedString -Key 'Maintenance.Panel.SetupHeading'")
    s.has('LBS-17 update dialog is localized',ui,"Get-LocalizedString -Key 'Update.AvailableMessage'")
    s.has('LBS-17 diagnostics dialog is localized',diagnostics_ui,"Get-LocalizedString -Key 'Diagnostics.SavedTitle'")
    s.has('LBS-17 startup recovery resolves persisted locale',startup_recovery,'Get-StartupRecoveryLocale')
    s.has('LBS-17 startup recovery uses pure localization core',startup_recovery,"Get-LocalizedStringCore -Key 'Startup.FailedTitle'")
    s.c('LBS-17 localization is included before startup recovery',template.find('# @include src/Core/Localization.ps1') < template.find('# @include src/UI/StartupRecoveryDialog.ps1'))
    s.has('LBS-14 interactive header uses hand cursor',header_visual,'[System.Windows.Forms.Cursors]::Hand')
    s.has('LBS-14 interactive header participates in tab navigation',header_visual,'$script:HeaderStatusLabel.TabStop = $interactive')
    s.c('LBS-270 header native focus is independent of pointer hover',
        '$headerSub = New-Object LenovoFocusButton' in popup_surface and
        '$headerSub.Add_Enter({ Update-HeaderStatusInteractionVisual })' in popup_surface and
        '$headerSub.Add_Leave({ Update-HeaderStatusInteractionVisual })' in popup_surface and
        '$highlight = ($interactive -and [bool]$script:HeaderStatusHovered)' in header_visual and
        '[LenovoInteractionPalette]::Hover' in header_visual and
        '$script:HeaderStatusLabel.Focused' not in header_visual)
    s.c('LBS-14 active boot or popup refresh disables header update interaction',
        '$refreshVisible = -not [string]::IsNullOrEmpty($refreshKey)' in refresh_ui and
        '$popupUpdateActive = ($script:UpdateState -and $script:UpdateState.CheckProcess' in refresh_ui and
        "elseif ($active) { 'Header.Refreshing' }" in refresh_ui and
        'Set-HeaderUpdateInteractionState -Enabled (-not $refreshVisible -and $updateAvailable -and -not $knownRecheck)' in refresh_ui)
    s.has('LBS-14 maintenance disables header update interaction',refresh_ui,'Set-HeaderUpdateInteractionState -Enabled $false')
    s.has('LBS-17 LBS-14 shared dialog title uses canonical localization key',available_dialog,"-Title (Get-LocalizedString -Key 'Update.Available')")
    s.has('LBS-14 shared dialog uses already validated manifest',available_dialog,'$script:UpdateState.AvailableManifest')
    s.no('LBS-14 shared dialog starts no new update workflow',available_dialog,'Start-UpdateCheckWorkflow')
    s.has('No periodic update polling policy retained',ui,'There is no periodic polling')
    s.has('Manual update check remains explicit menu action',template,'$updateCheckItem.Add_Click({ Start-ManualUpdateCheck })')
    s.c('LBS-5 transport module exists',(root/'src/Infrastructure/UpdateTransport.ps1').is_file())
    s.eq('LBS-5 transport include marker exactly once',template.count('# @include src/Infrastructure/UpdateTransport.ps1'),1)
    s.has('Fixed GitHub update source retained',transport,'SaschaP1980/LenovoBootSelector/main/downloads/latest.json')
    s.has('LBS-5 manifest transport is explicitly classified',transport,"-Category 'network' -Stage 'manifest-download'")
    s.has('LBS-5 package transport is explicitly classified',transport,"-Category 'network' -Stage 'package-download'")
    s.has('LBS-5 network status is preserved',transport,'NetworkStatus=$networkStatus')
    s.has('LBS-5 worker result exposes error category',infra,"ErrorCategory=''")
    s.has('LBS-5 hash failures use separate category',infra,"-Category 'hash' -Stage 'package-hash'")
    s.has('LBS-5 installer result persists failure category',infra,'failureCategory=[string]$failureCategory')
    s.has('LBS-5 restart failures are distinct',infra,"$failureCategory='restart'; $failureStage='restart-after-install'")
    s.has('LBS-5 Application diagnostics propagate worker category',update_controller,'errorCategory=$failureCategory')
    s.no('Updater remains unelevated',infra+'\n'+transport,'RunAs')
    s.no('Updater has no TaskBroker mutation',infra+'\n'+transport,'TaskBroker')
    s.no('Updater has no bcdedit',(infra+'\n'+transport).lower(),'bcdedit')

    taskbroker=txt(root/'src/Infrastructure/TaskBroker.ps1')
    installer=txt(root/'bin/Install-LenovoBootMenuTasks.ps1')
    diagnostics=txt(root/'src/Infrastructure/RuntimeDiagnostics.ps1')
    diagnostics_init=fn(diagnostics,'Initialize-RuntimeDiagnostics')
    refresh_native=txt(root/'tests/Test-RefreshRuntime.ps1')
    refresh_controller_native=txt(root/'tests/Test-RefreshController.ps1') if (root/'tests/Test-RefreshController.ps1').is_file() else ''
    s.c('LBS-27 native refresh controller test exists',bool(refresh_controller_native))
    s.has('LBS-143 refresh controller suite keeps fixed total 39',refresh_controller_native,'Write-Host "REFRESH CONTROLLER TOTAL $script:checks/39"')
    s.has('LBS-27 native aggregate runner invokes refresh controller suite',windows_wrapper,"Test-RefreshController.ps1")
    inherited_capture='$script:InheritedRuntimeSessionId = [string]$RuntimeSessionId'
    active_reset='$script:RuntimeSessionId = $null'
    s.c('LBS-22 inherited runtime session is captured before active diagnostics reset',template.find(inherited_capture)>=0 and template.find(active_reset)>template.find(inherited_capture))
    s.has('LBS-22 diagnostics initialization consumes captured inherited session',diagnostics_init,'$candidate = ([string]$script:InheritedRuntimeSessionId).Trim()')
    s.has('LBS-22 parent-session flag is captured before fresh ID generation',diagnostics_init,'$hasParentSession = [bool]$candidate')
    s.has('LBS-22 diagnostics event uses genuine inherited-session flag',diagnostics_init,'parentSession = $hasParentSession')
    s.has('LBS-22 native refresh suite covers all child roles',refresh_native,'All three child roles retain the parent session with independent append ownership and merged evidence')
    s.has('LBS-316 native refresh suite reads merged session snapshot',refresh_native,'Read-RuntimeDiagnosticSessionSnapshot -Path $parentLogDir -SessionId $parentSession')
    s.has('LBS-316 native refresh suite requires three independent append paths',refresh_native,'@($paths|Sort-Object -Unique).Count -eq 3')
    s.has('LBS-22 native refresh suite retains 28-check guard',refresh_native,'if ($checks -ne 28) { throw "Expected 28 refresh checks, got $checks" }')
    state_acl=fn(installer,'Test-TaskBrokerStatePathLeastPrivilege')
    rights_predicate=fn(installer,'Test-TaskBrokerRightsContainMutation')
    broker_summary=fn(diagnostics,'Get-RuntimeDiagnosticBrokerSummary')
    boundary_doc=txt(root/'docs/SECURITY_BOUNDARY.md') if (root/'docs/SECURITY_BOUNDARY.md').is_file() else ''
    s.c('LBS-6 canonical security boundary document exists',(root/'docs/SECURITY_BOUNDARY.md').is_file())
    s.has('LBS-6 security document forbids free task names',boundary_doc,'No runtime API accepts a free Scheduled Task name.')
    s.has('LBS-6 security document preserves one-shot semantics',boundary_doc,'One-Shot Next Boot')
    s.has('LBS-6 runtime supports hardened TaskBroker schema',template,"$script:SupportedTaskBrokerVersions = @('0.2.16')")
    s.has('LBS-6 installer emits hardened TaskBroker schema',installer,"$version = '0.2.16'")
    s.has('LBS-6 installer emits fixed boundary marker',installer,"boundaryContract = 'fixed-task-v2'")
    s.no('LBS-6 runtime has no TaskName-based authorized invocation',taskbroker.lower(),'invoke-authorizedtask -taskname')
    s.has('LBS-6 runtime authorized runner is operation-only',taskbroker,"[ValidateSet('ManagerRefresh','FirmwareRefresh','BootNext','DefaultSet','DefaultClear')]")
    s.has('LBS-6 metadata contract is enforced',taskbroker,'function Test-TaskBrokerMetadataContract')
    s.has('LBS-6 target task names are derived',taskbroker,'function Get-TaskBrokerExpectedTargetTaskName')
    s.has('LBS-6 task ACL least-privilege replacement exists',installer,'function Get-TaskReadExecuteOnlySddl')
    s.has('LBS-6 task ACL rejects dangerous rights',installer,'$dangerousMask')
    s.no('LBS-6 GenericAll is not accepted as success',installer,'$hasAll =')
    s.has('LBS-6 ProgramData state is ACL-protected',installer,'function Protect-TaskBrokerStateDirectory')
    s.has('LBS-6 metadata file is ACL-protected',installer,'function Protect-TaskBrokerMetadataFile')
    s.has('v0.6.4.1 ACL predicate checks concrete write data',rights_predicate,'FileSystemRights]::WriteData')
    s.has('v0.6.4.1 ACL predicate checks append data',rights_predicate,'FileSystemRights]::AppendData')
    s.has('v0.6.4.1 ACL predicate checks ACL ownership mutation',rights_predicate,'FileSystemRights]::TakeOwnership')
    s.no('v0.6.4.1 state ACL validator does not use composite Modify mask',state_acl,'FileSystemRights]::Modify')
    s.has('v0.6.4.1 state ACL validator calls mutation predicate',state_acl,'Test-TaskBrokerRightsContainMutation -Rights $rights')
    s.has('v0.6.4.1 diagnostics report physical presence',broker_summary,'$present = [bool](Test-TaskBrokerInstallationPresent)')
    s.has('v0.6.4.1 diagnostics report metadata readability',broker_summary,'metadataReadable = $true')
    s.has('v0.6.4.1 diagnostics report compatibility separately',broker_summary,'compatible = $compatible')
    s.no('v0.6.4.1 diagnostics do not derive presence from trusted metadata',broker_summary,'$meta = Get-TaskBrokerMetadata')
    s.no('LBS-6 keeps permanent displayorder mutation absent',tray,"'/set', '{fwbootmgr}', 'displayorder'")
    s.no('LBS-6 keeps custom SYSTEM EXE absent',installer,'LenovoBootMenuBroker.exe')
    # LBS-322: permanent workflow/authority ownership and executable focused suites.
    entry_workflow=root/'.github/workflows/candidate-entry.yml'
    observer_workflow=root/'.github/workflows/release-handoff-observer.yml'
    s.c('LBS-322 trusted handoff workflow exists',entry_workflow.is_file())
    s.c('LBS-322 trusted observation workflow exists',observer_workflow.is_file())
    entry_text=txt(entry_workflow) if entry_workflow.is_file() else ''
    observer_text=txt(observer_workflow) if observer_workflow.is_file() else ''
    s.c('LBS-322 handoff checks out only trusted main revision',
        'workflow_run:' in entry_text and "github.ref == 'refs/heads/main'" in entry_text
        and 'ref: ${{ github.sha }}' in entry_text and 'persist-credentials: false' in entry_text)
    s.c('LBS-322 observer has no contents or actions write permission',
        'workflow_dispatch:' in observer_text and 'workflow_run:' not in observer_text
        and 'contents: read' in observer_text and 'actions: read' in observer_text
        and 'contents: write' not in observer_text and 'actions: write' not in observer_text
        and 'needs: handoff' in entry_text and 'needs.handoff.outputs.candidate_sha' in entry_text
        and 'contents: write' not in entry_text.split('\n  observe:',1)[-1]
        and 'actions: write' not in entry_text.split('\n  observe:',1)[-1])
    s.has('LBS-322 Development Completion publishes exact summary artifact',development_completion,
          'development-completion-summary-${{ github.run_id }}-${{ github.run_attempt }}')
    s.has('LBS-322 Candidate explicit dispatch binds exact SHA',candidate_workflow_text,'inputs.candidate_sha == github.sha')
    for test_name in ('test_candidate_entry.py','test_candidate_entry_adapter.py','test_release_handoff_observer.py','test_development_completion_status.py','test_recovery_ledger.py'):
        test_path=root/'tests'/test_name
        if not test_path.is_file():
            s.c('LBS-322 focused suite '+test_name,False,'missing test')
            continue
        test_run=subprocess.run([sys.executable,'-B',str(test_path)],cwd=root,text=True,capture_output=True)
        s.c(('LBS-349' if test_name=='test_recovery_ledger.py' else 'LBS-322')+' focused suite '+test_name,test_run.returncode==0,
            (test_run.stdout+test_run.stderr)[-2000:] if test_run.returncode else '')

    # LBS-349: shared trusted archival owner, no release capability in owner command.
    ledger_tool=txt(root/'tools/recovery_ledger.py')
    ledger_cli=txt(root/'tools/recovery_ledger_cli.py')
    ledger_workflow=txt(root/'.github/workflows/recovery-ledger-update.yml')
    ledger_observer=txt(root/'.github/workflows/release-handoff-observer.yml')
    ledger_entry=txt(root/'tools/candidate_entry.py')
    s.has('LBS-349 trusted archive owner',ledger_entry,'"tools/recovery_ledger.py"')
    s.has('LBS-349 trusted owner CLI authority',ledger_entry,'"tools/recovery_ledger_cli.py"')
    s.has('LBS-349 hosted shared write protocol',ledger_entry,'saved = write_ledger(')
    s.has('LBS-349 owner shared write protocol',ledger_cli,'saved=write_ledger(')
    s.has('LBS-349 verified archive before active PATCH',ledger_tool,'require(saved == body and prior == original_previous')
    s.has('LBS-349 exact active readback',ledger_tool,'require(saved["body"] == active')
    s.has('LBS-349 owner workflow fixed actor',ledger_workflow,"github.actor_id == '75809108'")
    s.has('LBS-349 owner workflow minimal Issue permission',ledger_workflow,'issues: write')
    s.no('LBS-349 owner workflow no content writes',ledger_workflow,'contents: write')
    s.no('LBS-349 owner workflow no Actions writes',ledger_workflow,'actions: write')
    s.no('LBS-349 owner workflow no status writes',ledger_workflow,'statuses: write')
    s.has('LBS-349 shared owner writer concurrency',ledger_workflow,'group: lbs-trusted-candidate-entry')
    s.has('LBS-349 shared recovery observer concurrency',ledger_observer,'group: lbs-trusted-candidate-entry')
    return s.done()
if __name__=='__main__': raise SystemExit(main())
