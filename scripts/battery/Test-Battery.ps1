<#
.SYNOPSIS
  Self-test of Invoke-Battery.ps1 and Battery.psm1: parsers on the fixture files, -DryRun plans, and full runs against a fake
  checkout pair whose gradlew.bat only copies fixture outputs (no Gradle, no game).

.DESCRIPTION
  Exits 0 when every case passes, 1 otherwise. Leaves no process behind (the leftover/orphan cases start and stop their own
  dummy processes) and deletes its temp folder.
#>
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'Battery.psm1') -Force
$battery = Join-Path $PSScriptRoot 'Invoke-Battery.ps1'
$fx = Join-Path $PSScriptRoot 'fixtures'
$shell = (Get-Process -Id $PID).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ("battery-selftest-" + [Guid]::NewGuid().ToString('N'))
$failures = 0

function Assert-True([string]$name, $condition, [string]$detail = '') {
  if ($condition) { Write-Host "PASS  $name" } else { Write-Host "FAIL  $name"; ($detail -split "\r?\n") | Select-Object -Last 15 | ForEach-Object { Write-Host "      $_" }; $script:failures++ }
}

function Invoke-Git([string]$dir) {
  & git -C $dir @args 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "git $args failed in $dir" }
}

function Stop-Tree([int]$id) {
  Get-CimInstance Win32_Process -Filter "ParentProcessId=$id" -ErrorAction SilentlyContinue | ForEach-Object { Stop-Tree $_.ProcessId }
  Stop-Process -Id $id -Force -ErrorAction SilentlyContinue
}

try {
  # --- parsers -----------------------------------------------------------------------------------------------------------------
  $u = Get-UnitTestCounts (Join-Path $fx 'test-results')
  Assert-True 'unit counts: 8 tests, 1 failure, 1 error, 1 skipped, 5 passed' ($u.tests -eq 8 -and $u.failures -eq 1 -and $u.errors -eq 1 -and $u.skipped -eq 1 -and $u.passed -eq 5) ($u | ConvertTo-Json -Compress)
  Assert-True 'unit failed cases named' ((@($u.failed) -join ',') -eq 'slimeknights.BarTest#broken(),slimeknights.BarTest#crashes()') (@($u.failed) -join ',')
  Assert-True 'unit: no result files => null' ($null -eq (Get-UnitTestCounts (Join-Path $fx 'nope')))

  $g = Get-GameTestCounts (Join-Path $fx 'gametest-green.log')
  Assert-True 'gametest green: 199/199' ($g.complete -and $g.total -eq 199 -and $g.passed -eq 199 -and $g.allRequiredPassed -and $g.failedRequired -eq 0)
  $g = Get-GameTestCounts (Join-Path $fx 'gametest-red.log')
  Assert-True 'gametest red: 2 required + 1 optional failed' ($g.complete -and $g.failedRequired -eq 2 -and $g.failedOptional -eq 1 -and $g.passed -eq 196 -and -not $g.allRequiredPassed)
  Assert-True 'gametest red: required failed ids (rotation suffix stripped)' ((@($g.failed) -join ',') -eq 'tconstruct:melter_melts_iron,tconstruct:casting_basin') (@($g.failed) -join ',')
  $g = Get-GameTestCounts (Join-Path $fx 'gametest-crashed.log')
  Assert-True 'gametest crashed: no summary => incomplete' (-not $g.complete)

  $r = Get-UiTestResults (Join-Path $fx 'uitest-results-green.json')
  Assert-True 'uitest green: 5 results, 4 ok, 1 warn, 0 failed' ($r.total -eq 5 -and $r.ok -eq 4 -and @($r.warn).Count -eq 1 -and @($r.failed).Count -eq 0 -and $r.suiteSetup)
  $red = Get-UiTestResults (Join-Path $fx 'uitest-results-red.json')
  Assert-True 'uitest red: 2 failed' (@($red.failed).Count -eq 2)
  $order = Get-UiTestOrder (Join-Path $fx 'uitest-latest.log')
  Assert-True 'uitest order from the client log' (($order -join ',') -eq 'tconstruct:tinker_station,tconstruct:part_builder,tconstruct:smeltery,tconstruct:use_model_rod') ($order -join ',')
  $plan = Get-FailedOnlyPlan $red $order
  Assert-True 'failed-only plan: ids + predecessors' (-not $plan.environment -and ($plan.ids -join ',') -eq 'tconstruct:part_builder,tconstruct:use_model_rod' -and $plan.predecessors['tconstruct:part_builder'] -eq 'tconstruct:tinker_station' -and $plan.predecessors['tconstruct:use_model_rod'] -eq 'tconstruct:smeltery')
  $plan = Get-FailedOnlyPlan (Get-UiTestResults (Join-Path $fx 'uitest-results-suite-failed.json')) $order
  Assert-True 'failed-only plan: only mantle:suite_setup red => environment, no ids (no empty -PuitestOnly)' ($plan.environment -and @($plan.ids).Count -eq 0)
  $plan = Get-FailedOnlyPlan (Get-UiTestResults (Join-Path $fx 'uitest-results-no-setup.json')) $order
  Assert-True 'failed-only plan: no mantle:suite_setup => environment' ($plan.environment)
  $plan = Get-FailedOnlyPlan $null $order
  Assert-True 'failed-only plan: results missing => environment' ($plan.environment)
  $plan = Get-FailedOnlyPlan (Get-UiTestResults (Join-Path $fx 'uitest-results-suite-timeout.json')) $order
  Assert-True 'failed-only plan: suite timeout ("suite", no namespace) is a suite result, not a scenario to rerun' ($plan.environment -and @($plan.ids).Count -eq 0 -and $plan.reason -match 'suite timeout') ($plan | ConvertTo-Json -Compress)
  $plan = Get-FailedOnlyPlan (Get-UiTestResults (Join-Path $fx 'uitest-results-reset-failed.json')) $order
  Assert-True 'failed-only plan: suite_setup failed by the baseline reset => framework failure, not environment' (-not $plan.environment -and $plan.framework -and @($plan.ids).Count -eq 0) ($plan | ConvertTo-Json -Compress)
  $plan = Get-FailedOnlyPlan (Get-UiTestResults (Join-Path $fx 'uitest-results-suite-failed.json')) $order
  Assert-True 'failed-only plan: suite_setup failed otherwise => environment, not framework' ($plan.environment -and -not $plan.framework)
  Assert-True 'uitest path of an id' ((Get-UiTestPath 'tconstruct:use_model_rod') -eq 'use_model_rod')
  $cl = Get-ClientLogFindings (Join-Path $fx 'uitest-latest.log')
  Assert-True 'client log checks: Duplicate sprite 1, FATAL task 1, others 0' ($cl['Duplicate sprite'].count -eq 1 -and $cl['Error executing task (FATAL)'].count -eq 1 -and $cl['Missing FluidModel'].count -eq 0)
  Assert-True 'client log checks: vanilla missing texture counted, a passing item_atlas_grid line not' ($cl['missing textures'].count -eq 1 -and $cl['missing textures'].first[0] -match 'Using missing texture') ($cl['missing textures'] | ConvertTo-Json -Compress)
  Assert-True 'client log hits: the three checks with hits' ((@(Get-ClientLogHits $cl) -join ',') -eq 'Duplicate sprite=1,missing textures=1,Error executing task (FATAL)=1') (@(Get-ClientLogHits $cl) -join ',')
  Assert-True 'client log hits: a clean log (with a passing item_atlas_grid line) has none' (@(Get-ClientLogHits (Get-ClientLogFindings (Join-Path $fx 'uitest-latest-clean.log'))).Count -eq 0)

  $lock = Test-SessionLocked
  Assert-True 'lock probe returns a verdict' ($null -ne $lock -and $lock.Contains('locked') -and $lock.Contains('inputDesktop')) ($lock | ConvertTo-Json -Compress)

  # --- fake checkout pair ------------------------------------------------------------------------------------------------------
  $pair = Join-Path $root 'pair'
  $tinkers = Join-Path $pair 'tinkers'
  $mantle = Join-Path $pair 'repo'
  $fakeJava = Join-Path $root 'jdk'
  New-Item -ItemType Directory -Force (Join-Path $fakeJava 'bin') | Out-Null
  Set-Content (Join-Path $fakeJava 'bin\java.exe') 'fake' -NoNewline
  $fxRun = Join-Path $root 'fx'
  New-Item -ItemType Directory -Force $fxRun | Out-Null
  Copy-Item (Join-Path $fx '*') $fxRun -Recurse
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $stage = Join-Path $root 'jarstage'
  New-Item -ItemType Directory -Force (Join-Path $stage 'META-INF') | Out-Null
  Set-Content (Join-Path $stage 'META-INF\neoforge.mods.toml') "modLoader=`"javafml`"`n[[mods]]`nmodId=`"tconstruct`"`nversion=`"3.18.2`"`n[[dependencies.tconstruct]]`nmodId=`"mantle`"`nversionRange=`"[1.19,)`"`n" -NoNewline
  [IO.Compression.ZipFile]::CreateFromDirectory($stage, (Join-Path $fxRun 'fake.jar'))

  $gradlew = @'
@echo off
rem fake gradlew for Test-Battery.ps1: %1=-p %2=dir %3=task
set D=%~dp0
echo fake gradle %*
if "%3"=="build" goto build
if "%3"=="runGameTestServer" goto gametest
if "%3"=="runClientUiTest" goto uitest
exit /b 0
:build
if not exist "%D%build\test-results\test" mkdir "%D%build\test-results\test"
copy /y "%BATTERY_FX%\test-results\TEST-slimeknights.FooTest.xml" "%D%build\test-results\test\" >nul
if not exist "%D%build\libs" mkdir "%D%build\libs"
type "%BATTERY_FX%\fake.jar" > "%D%build\libs\Fake-1.0.jar"
rem an orphan that outlives this "build": a hidden cmd (no window, bounded ping) that does not inherit the log pipe (start /b would)
if "%BATTERY_ORPHAN%"=="1" pwsh -NoProfile -NonInteractive -WindowStyle Hidden -Command "Start-Process cmd.exe -ArgumentList '/c','ping -n 20 127.0.0.1 >nul & rem gradle orphan %D%' -WindowStyle Hidden"
exit /b 0
:gametest
if not exist "%D%run\gameTestServer\logs" mkdir "%D%run\gameTestServer\logs"
type "%BATTERY_FX%\gametest-green.log" > "%D%run\gameTestServer\logs\latest.log"
exit /b 0
:uitest
if not exist "%D%run\clientUiTest\logs" mkdir "%D%run\clientUiTest\logs"
if "%BATTERY_UITEST%"=="crash" exit /b 1
set UILOG=uitest-latest.log
if "%BATTERY_UILOG%"=="clean" set UILOG=uitest-latest-clean.log
type "%BATTERY_FX%\%UILOG%" > "%D%run\clientUiTest\logs\latest.log"
if "%BATTERY_UITEST%"=="green" goto uitestgreen
if "%BATTERY_UITEST%"=="env" goto uitestenv
if "%BATTERY_UITEST%"=="reset" goto uitestreset
type "%BATTERY_FX%\uitest-results-red.json" > "%D%run\clientUiTest\uitest-results.json"
exit /b 1
:uitestreset
type "%BATTERY_FX%\uitest-results-reset-failed.json" > "%D%run\clientUiTest\uitest-results.json"
exit /b 1
:uitestgreen
type "%BATTERY_FX%\uitest-results-green.json" > "%D%run\clientUiTest\uitest-results.json"
exit /b 0
:uitestenv
type "%BATTERY_FX%\uitest-results-suite-failed.json" > "%D%run\clientUiTest\uitest-results.json"
exit /b 1
'@
  foreach ($dir in @($tinkers, $mantle)) {
    New-Item -ItemType Directory -Force $dir | Out-Null
    Invoke-Git $dir init --quiet
    Invoke-Git $dir config user.email selftest@example.invalid
    Invoke-Git $dir config user.name selftest
    Set-Content (Join-Path $dir 'gradlew.bat') ($gradlew -replace "`r?`n", "`r`n") -NoNewline  # batch labels need CRLF
    Set-Content (Join-Path $dir 'gradle.properties') "minecraft_version=26.2`n"
    Set-Content (Join-Path $dir '.gitignore') "build/`nrun/`n"
  }
  New-Item -ItemType Directory -Force (Join-Path $tinkers 'src\main\java\slimeknights\tconstruct') | Out-Null
  Set-Content (Join-Path $tinkers 'src\main\java\slimeknights\tconstruct\A.java') 'class A {}'
  New-Item -ItemType Directory -Force (Join-Path $mantle 'src\main\java\slimeknights\mantle') | Out-Null
  Set-Content (Join-Path $mantle 'src\main\java\slimeknights\mantle\M.java') 'class M {}'
  foreach ($dir in @($tinkers, $mantle)) { Invoke-Git $dir add -A; Invoke-Git $dir commit --quiet -m base }
  $env:BATTERY_FX = $fxRun

  function Invoke-Battery-Child([string[]]$a) {
    $out = & $shell -NoProfile -NonInteractive -File $battery @a -JavaHome $fakeJava 2>&1 | Out-String
    return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out }
  }

  # --- dry runs ------------------------------------------------------------------------------------------------------------------
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '0', '-DryRun')
  Assert-True 'dry run T0: nothing to run' ($d.Code -eq 0 -and $d.Out -match 'nothing to run') $d.Out
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '1', '-DryRun')
  Assert-True 'dry run T1: build only' ($d.Code -eq 0 -and $d.Out -match '1\. build' -and $d.Out -notmatch 'runGameTestServer' -and $d.Out -match 'Dry run') $d.Out
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Datagen', '-GameTest', '-Only', 'use_model_', '-Tags', 'render', '-DryRun')
  Assert-True 'dry run T2: datagen + golden + gametest + changed alone + slice' ($d.Code -eq 0 -and $d.Out -match 'runServerData' -and $d.Out -match 'golden diff' -and $d.Out -match 'runGameTestServer' -and $d.Out -match '-PuitestOnly=use_model_' -and $d.Out -match '-PuitestTags=render') $d.Out
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '3', '-Tags', 'fluid,station', '-DryRun')
  Assert-True 'dry run T3: gametest + slice with smoke' ($d.Code -eq 0 -and $d.Out -match 'runGameTestServer' -and $d.Out -match '"-PuitestTags=fluid,station,smoke"') $d.Out
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '4', '-Vulkan', '-DryRun')
  Assert-True 'dry run T4: datagen, gametest, full uitest, vulkan, jar/client-log remainder' ($d.Code -eq 0 -and $d.Out -match 'runClientUiTest \(full\)' -and $d.Out -match 'uitestBackend=vulkan' -and $d.Out -match 'runData' -and $d.Out -match 'PNG sample review') $d.Out
  $d = Invoke-Battery-Child @('-Repo', $mantle, '-Tier', '1', '-DryRun')
  Assert-True 'dry run Mantle T1: Mantle build + Tinkers build' ($d.Code -eq 0 -and $d.Out -match 'build \(tinkers\)' -and $d.Out -match [regex]::Escape("$tinkers\gradlew.bat")) $d.Out
  $d = Invoke-Battery-Child @('-Repo', (Join-Path $root 'missing'), '-Tier', '1')
  Assert-True 'missing repo => exit 2' ($d.Code -eq 2)
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '1', '-DryRun')
  Assert-True 'clean tree: no uncommitted-changes warning' ($d.Out -notmatch 'uncommitted changes') $d.Out
  $untracked = Join-Path $tinkers 'src\main\java\slimeknights\tconstruct\B.java'
  Set-Content $untracked 'class B {}'
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '1', '-DryRun')
  Remove-Item -LiteralPath $untracked
  Assert-True 'an untracked .java under src/ makes the tree dirty' ($d.Out -match 'uncommitted changes') $d.Out
  $untracked = Join-Path $tinkers 'notes.txt'
  Set-Content $untracked 'scratch'
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '1', '-DryRun')
  Remove-Item -LiteralPath $untracked
  Assert-True 'an untracked file outside src/ does not' ($d.Out -notmatch 'uncommitted changes') $d.Out

  # lines without uitest tags (1.21.x: the Tinkers build passes only -PuitestOnly): never pass -PuitestTags there
  $buildGradle = Join-Path $tinkers 'build.gradle'   # untracked, outside src/: the tree stays clean
  Set-Content $buildGradle "runs { clientUiTest { if (project.hasProperty('uitestTags')) { systemProperty 'mantle.uitest.tags', project.property('uitestTags') } } }"
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '3', '-Tags', 'fluid', '-DryRun')
  Assert-True 'build passes mantle.uitest.tags: T3 slice with -PuitestTags' ($d.Code -eq 0 -and $d.Out -match '"-PuitestTags=fluid,smoke"') $d.Out
  Set-Content $buildGradle "runs { clientUiTest { if (project.hasProperty('uitestOnly')) { systemProperty 'mantle.uitest.only', project.property('uitestOnly') } } }"
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '3', '-Tags', 'fluid', '-Only', 'smeltery_,smoke_', '-DryRun')
  Assert-True 'no uitest tags: T3 runs -Only, no -PuitestTags, warns about the slice' ($d.Code -eq 0 -and $d.Out -match 'runClientUiTest \(changed \+ slice ids\)\s.*"-PuitestOnly=smeltery_,smoke_"' -and $d.Out -notmatch 'PuitestTags=' -and $d.Out -match 'no uitest tags' -and $d.Out -match 'cover the slice fluid,smoke') $d.Out
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '3', '-DryRun')
  Assert-True 'no uitest tags: a T3 without -Only => exit 2 asking for -Only' ($d.Code -eq 2 -and $d.Out -match 'no uitest tags' -and $d.Out -match '-Only' -and $d.Out -notmatch 'Plan:') $d.Out
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '4', '-Vulkan', '-DryRun')
  Assert-True 'no uitest tags: -Vulkan (a tag slice) => exit 2' ($d.Code -eq 2 -and $d.Out -match 'Vulkan') $d.Out
  # runServerData only where the build declares a serverData run (the 1.21.1 build above has none)
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Datagen', '-DryRun')
  Assert-True 'no serverData run: -Datagen plans runData + golden diff, no runServerData, note' ($d.Code -eq 0 -and $d.Out -match '\. runData ' -and $d.Out -match 'golden diff' -and $d.Out -notmatch '\. runServerData' -and $d.Out -match 'no runServerData task') $d.Out
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '4', '-DryRun')
  Assert-True 'no serverData run: T4 without runServerData' ($d.Code -eq 0 -and $d.Out -match '\. runData ' -and $d.Out -notmatch '\. runServerData') $d.Out
  Set-Content $buildGradle "runs {`n  data {`n  }`n  serverData {`n  }`n}"
  $d = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Datagen', '-DryRun')
  Assert-True 'serverData run declared: runServerData planned' ($d.Code -eq 0 -and $d.Out -match '\. runServerData' -and $d.Out -notmatch 'no runServerData task') $d.Out
  Remove-Item -LiteralPath $buildGradle

  # --- real runs on the fake pair ------------------------------------------------------------------------------------------------
  $head = (& git -C $tinkers rev-parse HEAD).Trim()
  $recordFile = Join-Path $tinkers "build\battery\$head.json"

  $env:BATTERY_UITEST = 'red'
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '3', '-Tags', 'fluid', '-SkipLockCheck')
  $rec = if (Test-Path $recordFile) { Get-Content $recordFile -Raw | ConvertFrom-Json } else { $null }
  Assert-True 'red T3 run: exit 1, record red' ($run.Code -eq 1 -and $rec -and $rec.result -eq 'red' -and $rec.tier -eq 3 -and $rec.head -eq $head) $run.Out
  Assert-True 'red T3 run: three steps ran in order' ($rec -and (@($rec.steps | ForEach-Object { $_.name }) -join ',') -eq 'build,runGameTestServer,runClientUiTest (slice)') $run.Out
  Assert-True 'red T3 run: counts unit 5 / gametest 199 / uitest 2 failed' ($rec -and $rec.counts.unit.tests -eq 5 -and $rec.counts.gametest.total -eq 199 -and @($rec.counts.uitest.'runClientUiTest (slice)'.failed).Count -eq 2) ($rec | ConvertTo-Json -Depth 6)
  Assert-True 'red T3 run: failed-only command and predecessors printed' ($run.Out -match '-PuitestOnly=part_builder,use_model_rod' -and $run.Out -match '-PuitestOnly=tinker_station,part_builder' -and $run.Out -match '-PuitestOnly=smeltery,use_model_rod') $run.Out
  Assert-True 'red T3 run: jar version lines recorded' ($rec -and (($rec.jar.'Fake-1.0.jar') -join ' ') -match 'version="3.18.2"' -and (($rec.jar.'Fake-1.0.jar') -join ' ') -match 'versionRange="\[1.19,\)"') ($rec.jar | ConvertTo-Json)

  $env:BATTERY_UITEST = 'env'
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck')
  Assert-True 'environment failure: reported, no failed-only command' ($run.Code -eq 1 -and $run.Out -match 'ENVIRONMENT failure' -and $run.Out -notmatch 'Failed-only reruns') $run.Out

  $env:BATTERY_UITEST = 'reset'
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck')
  Assert-True 'baseline reset failed before the first scenario: framework failure, not environment, no rerun command' ($run.Code -eq 1 -and $run.Out -match 'SUITE FRAMEWORK failure' -and $run.Out -notmatch 'ENVIRONMENT failure' -and $run.Out -notmatch 'Failed-only reruns') $run.Out

  $env:BATTERY_UITEST = 'crash'
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Only', 'smeltery', '-SkipLockCheck')
  Assert-True 'client died, no results file: environment failure' ($run.Code -eq 1 -and $run.Out -match 'ENVIRONMENT failure' -and $run.Out -match 'not written by this run') $run.Out

  # the client log checks gate every uitest step: Gradle green + a FATAL line in a T2 slice => red
  $env:BATTERY_UITEST = 'green'
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck')
  $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
  Assert-True 'T2 slice, Gradle green, client log with hits: exit 1, record red' ($run.Code -eq 1 -and $rec.result -eq 'red' -and $rec.steps[-1].exitCode -eq 0) $run.Out
  Assert-True 'T2 slice: the FATAL check is read and named' ($rec.clientLog.'runClientUiTest (slice)'.'Error executing task (FATAL)'.count -eq 1 -and $run.Out -match 'RED at .runClientUiTest \(slice\).: Gradle exited 0' -and $run.Out -match 'Error executing task \(FATAL\)=1') $run.Out

  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '4', '-SkipLockCheck')
  $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
  Assert-True 'T4, Gradle green, client log with hits: exit 1, record red at the full uitest' ($run.Code -eq 1 -and $rec.result -eq 'red' -and @($rec.steps).Count -eq 6 -and $rec.steps[-1].name -eq 'runClientUiTest (full)') $run.Out
  Assert-True 'T4 with hits: client-log findings recorded and printed' ($rec.clientLog.'runClientUiTest (full)'.'Duplicate sprite'.count -eq 1 -and $run.Out -match 'Duplicate sprite = 1') $run.Out

  $env:BATTERY_UILOG = 'clean'
  $env:BATTERY_ORPHAN = '1'
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '4', '-SkipLockCheck')
  $env:BATTERY_ORPHAN = ''
  $env:BATTERY_UILOG = ''
  $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
  Assert-True 'green T4 run (clean client log): exit 0, record green, all steps' ($run.Code -eq 0 -and $rec.result -eq 'green' -and @($rec.steps).Count -eq 6) $run.Out
  Assert-True 'green T4 run: client-log checks all 0' ($rec.clientLog.'runClientUiTest (full)'.'Duplicate sprite'.count -eq 0 -and $run.Out -match 'client log runClientUiTest \(full\): all checks 0') $run.Out
  Assert-True 'green T4 run: the orphan left by build was swept' (@($rec.sweptOrphans).Count -ge 1 -and @(Get-PairProcesses $pair).Count -eq 0) $run.Out

  # --- pre-flight refuses a leftover of the pair ---------------------------------------------------------------------------------
  $dummy = Start-Process -FilePath cmd.exe -ArgumentList '/c', "ping -n 20 127.0.0.1 >nul & rem gradle $tinkers" -WindowStyle Hidden -PassThru  # hidden, bounded
  Start-Sleep -Milliseconds 500
  try {
    $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '1')
    Assert-True 'pre-flight refuses with a leftover process of the pair (exit 2)' ($run.Code -eq 2 -and $run.Out -match 'REFUSED' -and $run.Out -match "$($dummy.Id)") $run.Out
    $other = Join-Path $root 'otherpair\tinkers'
    New-Item -ItemType Directory -Force $other | Out-Null
    Assert-True 'a leftover of another pair is not seen' (@(Get-PairProcesses (Join-Path $root 'otherpair')).Count -eq 0)
  } finally { Stop-Tree $dummy.Id }
} finally {
  Remove-Item Env:BATTERY_FX, Env:BATTERY_UITEST, Env:BATTERY_ORPHAN, Env:BATTERY_UILOG -ErrorAction SilentlyContinue
  # every dummy of this run (any process name, e.g. the ping under a dummy cmd), also when a case failed
  Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.IndexOf($root, [StringComparison]::OrdinalIgnoreCase) -ge 0 } | ForEach-Object { Stop-Tree $_.ProcessId }
  Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures -gt 0) {
  Write-Host "$failures self-test case(s) failed"
  exit 1
}
Write-Host 'All self-test cases passed'
exit 0
