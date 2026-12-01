<#
.SYNOPSIS
  Runs the Gradle tasks of a verification tier (COMMANDS.md "Verification tiers") in order and writes the certification record.

.DESCRIPTION
  Pre-flight: no leftover Java/Gradle process of this checkout pair (the folder holding repo\ and tinkers\; other worktrees are
  not looked at), an unlocked screen when a uitest step is planned, JAVA_HOME present. Then one Gradle run at a time, each
  logged to build\battery\<sha>-<n>-<task>.log; the first failure stops the queue. A red uitest step prints the failed ids, the
  scenario that ran before each and the failed-only commands (COMMANDS.md "Red runs"); a client that died before the world is
  reported as an environment failure, without a rerun command. After every uitest step the client log checks run (COMMANDS.md
  "Client log checks" and the result-reading rule): any hit (Duplicate sprite, missing textures, a FATAL "Error executing
  task", ...) makes the step red even when Gradle exited 0. At the end (and on any error) the processes of the pair are swept.
  The record build\battery\<sha>.json holds the tier, the head commit, each step's command, exit code and duration, the
  unit / gametest / uitest counts, the jar's neoforge.mods.toml version lines and the client-log checks of each uitest step.

  Tiers (Mantle: the Mantle build, then the Tinkers build and suites in -Tinkers):
    T0  nothing
    T1  build
    T2  build [+ runData + runServerData + golden diff (-Datagen)] [+ runGameTestServer (-GameTest)]
        [+ uitest -Only alone] [+ uitest -Tags slice]
    T3  build + runGameTestServer [+ uitest -Only alone] + uitest (-Tags + smoke)
    T4  build + runData + runServerData + golden diff + runGameTestServer + full uitest [+ Vulkan slice (-Vulkan)] + jar check;
        the PNG sample review stays manual (printed)
    Every uitest step (T2-T4) is followed by the client-log checks.

  Exit codes: 0 green, 1 a step failed (red), 2 pre-flight refused or usage error.

.EXAMPLE
  ./Invoke-Battery.ps1 -Repo C:\dev\tinkers -Tier 3 -Tags fluid
.EXAMPLE
  ./Invoke-Battery.ps1 -Repo C:\dev\tinkers -Tier 4 -Vulkan -DryRun
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$Repo,
  [Parameter(Mandatory = $true)][ValidateRange(0, 4)][int]$Tier,
  [string[]]$Tags = @(),
  [string[]]$Only = @(),
  [switch]$GameTest,
  [switch]$Datagen,
  [switch]$Vulkan,
  [string]$JavaHome,
  [string]$Tinkers,
  [switch]$SkipLockCheck,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Battery.psm1') -Force

function Split-List([string[]]$values) { return @($values | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
$Tags = Split-List $Tags
$Only = Split-List $Only

if (-not (Test-Path -LiteralPath $Repo -PathType Container)) { Write-Host "usage: repo folder not found: $Repo"; exit 2 }
$Repo = (Resolve-Path -LiteralPath $Repo).Path
$head = (& git -C $Repo rev-parse HEAD 2>$null)
if ($LASTEXITCODE -ne 0) { Write-Host "usage: not a git work tree: $Repo"; exit 2 }
$head = $head.Trim()
$branch = (& git -C $Repo rev-parse --abbrev-ref HEAD).Trim()
# dirty: a tracked change anywhere, or an untracked file under src/ (an untracked .java is compiled into the build)
$dirty = [bool](& git -C $Repo status --porcelain --untracked-files=no) -or
  [bool](& git -C $Repo status --porcelain --untracked-files=all -- src | Where-Object { $_ -like '`?`? *' })
$isMantle = (Test-Path -LiteralPath (Join-Path $Repo 'src/main/java/slimeknights/mantle')) -and -not (Test-Path -LiteralPath (Join-Path $Repo 'src/main/java/slimeknights/tconstruct'))
$pairRoot = Split-Path $Repo -Parent
if (-not $Tinkers) { $Tinkers = if ($isMantle) { Join-Path $pairRoot 'tinkers' } else { $Repo } }
if ($Tier -ge 2 -and -not (Test-Path -LiteralPath (Join-Path $Tinkers 'gradlew.bat'))) { Write-Host "usage: Tinkers checkout not found: $Tinkers (pass -Tinkers)"; exit 2 }

$mcVersion = ''
$props = Join-Path $Repo 'gradle.properties'
if (Test-Path -LiteralPath $props) {
  $line = Get-Content -LiteralPath $props | Where-Object { $_ -match '^\s*minecraft_version\s*=' } | Select-Object -First 1
  if ($line) { $mcVersion = ($line -split '=', 2)[1].Trim() }
}
if (-not $JavaHome) { $JavaHome = if ($mcVersion -like '1.*') { 'C:\Users\aleja\scoop\apps\temurin21-jdk\current' } else { 'C:\Users\aleja\scoop\apps\temurin25-jdk\current' } }
# uitest tags exist from 26.1.2 on (the Tinkers build passes -PuitestTags as mantle.uitest.tags); an older line ignores
# -PuitestTags and runs the whole suite, so a slice there is given as -Only id tokens
$tinkersGradle = Join-Path $Tinkers 'build.gradle'
$uitestTagsSupported = if (Test-Path -LiteralPath $tinkersGradle) { [bool](Select-String -LiteralPath $tinkersGradle -SimpleMatch 'mantle.uitest.tags' -Quiet) } else { $mcVersion -notlike '1.*' }
$golden = Join-Path (Split-Path $PSScriptRoot -Parent) 'verify-generated\Test-GeneratedUnchanged.ps1'

# --- plan --------------------------------------------------------------------------------------------------------------------
$steps = New-Object System.Collections.Generic.List[object]
function Add-Gradle([string]$name, [string]$dir, [string[]]$taskArgs, [string]$kind) {
  $steps.Add([pscustomobject]@{ Name = $name; Dir = $dir; Args = $taskArgs; Kind = $kind })
}
function Add-Uitest([string]$name, [string[]]$extra) { Add-Gradle $name $Tinkers (@('runClientUiTest') + $extra) 'uitest' }

if ($Tier -ge 1) {
  Add-Gradle 'build' $Repo @('build') 'build'
  if ($isMantle) { Add-Gradle 'build (tinkers)' $Tinkers @('build') 'build' }
}
$wantDatagen = $Tier -eq 4 -or ($Tier -eq 2 -and $Datagen)
if ($wantDatagen) {
  Add-Gradle 'runData' $Repo @('runData') 'datagen'
  # runServerData exists where the build declares a serverData run (1.21.4+; the 1.21.1 line has a single data run)
  $repoGradle = Join-Path $Repo 'build.gradle'
  if (-not (Test-Path -LiteralPath $repoGradle) -or (Select-String -LiteralPath $repoGradle -Pattern '^\s*serverData\s*\{' -Quiet)) {
    Add-Gradle 'runServerData' $Repo @('runServerData') 'datagen'
  } else {
    Write-Host "note: this line has no runServerData task (no serverData run in $repoGradle): runData alone regenerates everything"
  }
  $steps.Add([pscustomobject]@{ Name = 'golden diff'; Dir = $Repo; Args = @(); Kind = 'golden' })
}
if ($Tier -ge 3 -or ($Tier -eq 2 -and $GameTest)) { Add-Gradle 'runGameTestServer' $Tinkers @('runGameTestServer') 'gametest' }
if ($Tier -eq 4) {
  Add-Uitest 'runClientUiTest (full)' @()
  if ($Vulkan) {
    if (-not $uitestTagsSupported) { Write-Host "usage: -Vulkan runs a tag slice, and this line (MC $mcVersion) has no uitest tags (26.1.2+; the Vulkan backend is 26.2+)"; exit 2 }
    Add-Uitest 'runClientUiTest (vulkan slice)' @('-PuitestBackend=vulkan', '-PuitestTags=render,fluid,book,smoke')
  }
} elseif ($Tier -ge 2) {
  $sliceTags = @($Tags)
  if ($Tier -eq 3 -and $sliceTags -notcontains 'smoke') { $sliceTags += 'smoke' }
  if ($sliceTags.Count -and -not $uitestTagsSupported) {
    if (-not $Only.Count) {
      Write-Host "usage: this line (MC $mcVersion) has no uitest tags (UiTestTags and -PuitestTags are 26.1.2+): -PuitestTags=$($sliceTags -join ',') would be ignored and run the whole suite. Pass the slice's scenario id tokens with -Only (Get-VerificationTier prints the placeholder)"
      exit 2
    }
    Write-Host "warning: this line (MC $mcVersion) has no uitest tags: -PuitestTags is not passed (it would run the whole suite); the -Only tokens must cover the slice $($sliceTags -join ',')"
    $sliceTags = @()
    $onlyName = 'runClientUiTest (changed + slice ids)'
  } else {
    $onlyName = 'runClientUiTest (changed, alone)'
  }
  if ($Only.Count) { Add-Uitest $onlyName @("-PuitestOnly=$($Only -join ',')") }
  if ($sliceTags.Count) { Add-Uitest 'runClientUiTest (slice)' @("-PuitestTags=$($sliceTags -join ',')") }
}
if ($Tier -eq 2 -and -not ($Datagen -or $GameTest -or $Only.Count -or $Tags.Count)) {
  Write-Host 'warning: T2 without -Datagen / -GameTest / -Only / -Tags runs only build; pass the switches Get-VerificationTier printed'
}
$hasUitest = [bool]($steps | Where-Object { $_.Kind -eq 'uitest' })

function Format-Command($step) {
  if ($step.Kind -eq 'golden') { return "pwsh -NoProfile -File `"$golden`" -Repo `"$($step.Dir)`"" }
  $quoted = @($step.Args | ForEach-Object { if ($_ -match '[,\s]') { "`"$_`"" } else { $_ } })
  return "`$env:JAVA_HOME = `"$JavaHome`"; & `"$($step.Dir)\gradlew.bat`" -p `"$($step.Dir)`" $($quoted -join ' ')"
}

Write-Host "Battery T$Tier on $Repo ($branch @ $($head.Substring(0, 10))$(if ($dirty) { ', uncommitted changes' })) [$(if ($isMantle) { 'mantle' } else { 'tinkers' }), MC $mcVersion]"
Write-Host "JAVA_HOME = $JavaHome"
Write-Host 'Plan:'
if ($steps.Count -eq 0) { Write-Host '  nothing to run (T0)' }
$n = 0
foreach ($s in $steps) { $n++; Write-Host ("  {0}. {1,-34} {2}" -f $n, $s.Name, (Format-Command $s)) }
if ($hasUitest) { Write-Host '  after each uitest step: client-log checks (any hit => red)' }
if ($Tier -eq 4) { Write-Host '  then: jar neoforge.mods.toml check; manual: PNG sample review, mantle_range against the Mantle tag' }

# --- pre-flight ----------------------------------------------------------------------------------------------------------------
$refuse = New-Object System.Collections.Generic.List[string]
$leftovers = @(Get-PairProcesses $pairRoot)
if ($leftovers.Count) {
  $refuse.Add("$($leftovers.Count) leftover process(es) of $pairRoot (sweep them first):")
  foreach ($p in $leftovers) { $refuse.Add("    $($p.ProcessId) $($p.Name) $($p.Cmd)") }
}
$lock = $null
if ($hasUitest) {
  $lock = Test-SessionLocked
  if ($lock.locked -and -not $SkipLockCheck) { $refuse.Add("the session looks locked ($($lock.reasons -join '; ')): a uitest client cannot create its GL window. Unlock the screen (or -SkipLockCheck if this is a false positive)") }
}
if ($steps.Count -and -not (Test-Path -LiteralPath (Join-Path $JavaHome 'bin\java.exe'))) { $refuse.Add("JAVA_HOME has no bin\java.exe: $JavaHome") }
Write-Host ('Pre-flight: leftovers={0}{1}' -f $leftovers.Count, $(if ($lock) { "; input desktop=$($lock.inputDesktop), LogonUI=$($lock.logonUi), locked=$($lock.locked)" } else { '' }))
if ($dirty) { Write-Host 'warning: the tree has uncommitted changes; the record will say so and does not certify the head commit' }

if ($DryRun) {
  foreach ($r in $refuse) { Write-Host "pre-flight would refuse: $r" }
  Write-Host 'Dry run: nothing executed, no record written.'
  exit 0
}
if ($refuse.Count) {
  foreach ($r in $refuse) { Write-Host "REFUSED: $r" }
  exit 2
}
if ($steps.Count -eq 0) { Write-Host 'T0: nothing to run.'; exit 0 }

# --- run -----------------------------------------------------------------------------------------------------------------------
$outDir = Join-Path $Repo 'build\battery'
New-Item -ItemType Directory -Force $outDir | Out-Null
$record = [ordered]@{
  head = $head; branch = $branch; dirty = $dirty; tier = $Tier; repo = $Repo; tinkers = $Tinkers; minecraft = $mcVersion
  javaHome = $JavaHome; tags = @($Tags); only = @($Only); vulkan = [bool]$Vulkan
  startedAt = (Get-Date).ToString('o'); finishedAt = $null; result = 'running'; steps = @(); counts = [ordered]@{}; jar = $null
  clientLog = $null; failedOnly = $null; manual = @()
}
$recordFile = Join-Path $outDir "$head.json"
$savedJavaHome = $env:JAVA_HOME
$failedStep = $null
$exitCode = 0
$stepRecords = New-Object System.Collections.Generic.List[object]

try {
  $env:JAVA_HOME = $JavaHome
  $n = 0
  foreach ($s in $steps) {
    $n++
    $logName = '{0}-{1:00}-{2}.log' -f $head.Substring(0, 10), $n, (($s.Name -replace '[^A-Za-z0-9]+', '-').Trim('-'))
    $log = Join-Path $outDir $logName
    Write-Host ("[{0}/{1}] {2} ... (log: {3})" -f $n, $steps.Count, $s.Name, $log)
    $started = Get-Date
    $watch = [Diagnostics.Stopwatch]::StartNew()
    if ($s.Kind -eq 'golden') {
      & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -File $golden -Repo $s.Dir *> $log
    } else {
      & (Join-Path $s.Dir 'gradlew.bat') -p $s.Dir @($s.Args) *> $log
    }
    $code = $LASTEXITCODE
    $watch.Stop()
    $entry = [ordered]@{ name = $s.Name; command = (Format-Command $s); exitCode = $code; seconds = [Math]::Round($watch.Elapsed.TotalSeconds, 1); log = $log }

    switch ($s.Kind) {
      'build' {
        if ($s.Dir -eq $Tinkers) { $record.counts['unit'] = Get-UnitTestCounts (Join-Path $Tinkers 'build\test-results\test') }
        $jar = Get-ChildItem -LiteralPath (Join-Path $s.Dir 'build\libs') -Filter '*.jar' -ErrorAction SilentlyContinue |
          Where-Object { $_.Name -notmatch '-(sources|javadoc|api)\.jar$' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($jar) {
          if (-not $record.jar) { $record.jar = [ordered]@{} }
          $record.jar[$jar.Name] = @(Get-JarModsToml $jar.FullName)
        }
      }
      'gametest' { $record.counts['gametest'] = Get-GameTestCounts (Join-Path $Tinkers 'run\gameTestServer\logs\latest.log') }
      'uitest' {
        $resultsFile = Join-Path $Tinkers 'run\clientUiTest\uitest-results.json'
        $results = $null
        if ((Test-Path -LiteralPath $resultsFile) -and (Get-Item -LiteralPath $resultsFile).LastWriteTime -ge $started) { $results = Get-UiTestResults $resultsFile }
        $entry['uitest'] = if ($results) { [ordered]@{ total = $results.total; ok = $results.ok; warn = $results.warn; failed = $results.failed } } else { $null }
        if (-not $record.counts.Contains('uitest')) { $record.counts['uitest'] = [ordered]@{} }
        $record.counts['uitest'][$s.Name] = $entry['uitest']
        if ($code -ne 0) {
          $plan = Get-FailedOnlyPlan $results (Get-UiTestOrder (Join-Path $Tinkers 'run\clientUiTest\logs\latest.log'))
          if ($watch.Elapsed.TotalSeconds -lt 60 -and -not $plan.environment) { $plan.reason = 'note: the run took under a minute' }
          $record.failedOnly = $plan
        }
        # the client log checks after every uitest step (COMMANDS.md "Client log checks" and the result-reading rule: a FATAL
        # "Error executing task" overrides an "ok" in the JSON); a hit makes the step red even when Gradle exited 0
        $clientLogFile = Join-Path $Tinkers 'run\clientUiTest\logs\latest.log'
        $findings = $null
        if ((Test-Path -LiteralPath $clientLogFile) -and (Get-Item -LiteralPath $clientLogFile).LastWriteTime -ge $started) { $findings = Get-ClientLogFindings $clientLogFile }
        if (-not $record.clientLog) { $record.clientLog = [ordered]@{} }
        $record.clientLog[$s.Name] = $findings
        $hits = @(Get-ClientLogHits $findings)
        if ($hits.Count) { $entry['clientLogHits'] = $hits }
      }
    }
    $stepRecords.Add($entry)
    Write-Host ("      exit {0} in {1}s{2}" -f $code, $entry.seconds, $(if ($entry.Contains('clientLogHits')) { "; client log checks: $($entry['clientLogHits'] -join ', ') (expected 0)" } else { '' }))
    if ($code -ne 0 -or $entry.Contains('clientLogHits')) { $failedStep = $s; break }
  }

  if ($Tier -eq 4 -and -not $failedStep) {
    $record.manual = @('PNG sample review of run\clientUiTest\uitest-screenshots', 'mantle_range in the jar against the Mantle tag it names')
  }
  $exitCode = if ($failedStep) { 1 } else { 0 }
  $record.result = if ($failedStep) { 'red' } else { 'green' }
} catch {
  $record.result = 'error'
  $record['error'] = "$_"
  Write-Host "ERROR: $_"
  $exitCode = 1
} finally {
  $env:JAVA_HOME = $savedJavaHome
  $record.steps = $stepRecords.ToArray()
  $record.finishedAt = (Get-Date).ToString('o')
  # sweep: with the daemon disabled, anything of this pair still alive after the Gradle runs returned is an orphan
  $orphans = @(Get-PairProcesses $pairRoot)
  foreach ($p in $orphans) {
    Write-Host "sweep: stopping orphan $($p.ProcessId) $($p.Name) $($p.Cmd)"
    Stop-ProcessTree $p.ProcessId
  }
  $record['sweptOrphans'] = @($orphans | ForEach-Object { $_.ProcessId })
  $record | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $recordFile -Encoding utf8
}

# --- report --------------------------------------------------------------------------------------------------------------------
$u = $record.counts['unit']
if ($u) { Write-Host ("unit: {0} tests, {1} passed, {2} failed, {3} errors, {4} skipped" -f $u.tests, $u.passed, $u.failures, $u.errors, $u.skipped) }
$g = $record.counts['gametest']
if ($g) { Write-Host ("gametest: {0}" -f $(if ($g.complete) { "$($g.passed)/$($g.total) passed, $($g.failedRequired) required failed, $($g.failedOptional) optional failed" } else { 'no summary line in the server log' })) }
if ($record.counts.Contains('uitest')) {
  foreach ($k in $record.counts['uitest'].Keys) {
    $r = $record.counts['uitest'][$k]
    if ($r) { Write-Host ("uitest {0}: {1}/{2} ok, {3} warn, {4} failed" -f $k, $r.ok, $r.total, @($r.warn).Count, @($r.failed).Count) } else { Write-Host "uitest ${k}: no results written by this run" }
  }
}
if ($record.jar) { foreach ($k in $record.jar.Keys) { Write-Host "jar $k : $($record.jar[$k] -join ' | ')" } }
if ($record.clientLog) {
  foreach ($step in $record.clientLog.Keys) {
    $f = $record.clientLog[$step]
    if ($null -eq $f) { Write-Host "client log ${step}: not written by this run"; continue }
    $bad = @($f.Keys | Where-Object { $f[$_].count -gt 0 })
    if ($bad.Count) { foreach ($k in $bad) { Write-Host "client log ${step}: $k = $($f[$k].count) (expected 0); e.g. $($f[$k].first[0])" } } else { Write-Host "client log ${step}: all checks 0" }
  }
}
if ($record.failedOnly) {
  $p = $record.failedOnly
  if ($p.environment) {
    Write-Host "uitest red: ENVIRONMENT failure — $($p.reason). Not a test result: do not rerun in a loop (COMMANDS.md Red runs)."
  } elseif ($p.framework) {
    Write-Host "uitest red: SUITE FRAMEWORK failure — $($p.reason). The world loaded, so not the locked screen: reproduce with the suite's own slice (-PuitestTags=suite,smoke) and read the state dump."
  } else {
    Write-Host "uitest red: failed scenario(s): $($p.ids -join ', ')"
    $paths = @($p.ids | ForEach-Object { Get-UiTestPath $_ })
    Write-Host 'Failed-only reruns (do not rerun the suite):'
    Write-Host ('  alone, twice:      ' + (Format-Command ([pscustomobject]@{ Kind = 'uitest'; Dir = $Tinkers; Args = @('runClientUiTest', "-PuitestOnly=$($paths -join ',')") })))
    foreach ($id in $p.ids) {
      $prev = $p.predecessors[$id]
      if ($prev) {
        Write-Host ("  with predecessor:  " + (Format-Command ([pscustomobject]@{ Kind = 'uitest'; Dir = $Tinkers; Args = @('runClientUiTest', "-PuitestOnly=$(Get-UiTestPath $prev),$(Get-UiTestPath $id)") })) + "   # $prev ran before $id")
      } else {
        Write-Host "  with predecessor:  none ($id ran first or is not in the client log order)"
      }
    }
  }
}
if ($failedStep) {
  $last = $stepRecords[-1]
  if ($last.exitCode -eq 0 -and $last.Contains('clientLogHits')) {
    Write-Host "RED at '$($failedStep.Name)': Gradle exited 0 but the client log checks found $($last['clientLogHits'] -join ', ') (expected 0; see the client log lines above)"
  } else {
    Write-Host "RED at '$($failedStep.Name)'; last lines of its log:"; Get-Content -LiteralPath ($last.log) -Tail 25 | ForEach-Object { Write-Host "  | $_" }
  }
}
foreach ($m in $record.manual) { Write-Host "manual: $m" }
Write-Host "record: $recordFile ($($record.result))"
exit $exitCode
