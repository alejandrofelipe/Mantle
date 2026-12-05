# Helpers of Invoke-Battery.ps1: result parsers, pre-flight checks and the process sweep. Kept apart so Test-Battery.ps1 can
# check the parsers on fixture files without Gradle.

Set-StrictMode -Version 3

# JUnit XML of the unit suite (Tinkers build/test-results/test/TEST-*.xml; Mantle's unit tests live there too)
function Get-UnitTestCounts([string]$ResultsDir) {
  $files = @(Get-ChildItem -LiteralPath $ResultsDir -Filter 'TEST-*.xml' -ErrorAction SilentlyContinue)
  if ($files.Count -eq 0) { return $null }
  $tests = 0; $failures = 0; $errors = 0; $skipped = 0
  $failed = New-Object System.Collections.Generic.List[string]
  foreach ($file in $files) {
    [xml]$doc = Get-Content -LiteralPath $file.FullName -Raw
    $suite = $doc.testsuite
    $tests += [int]$suite.tests; $failures += [int]$suite.failures; $errors += [int]$suite.errors; $skipped += [int]$suite.skipped
    foreach ($case in @($suite.SelectNodes('testcase'))) {
      if ($case.SelectSingleNode('failure') -or $case.SelectSingleNode('error')) { $failed.Add("$($case.classname)#$($case.name)") }
    }
  }
  return [ordered]@{ tests = $tests; passed = $tests - $failures - $errors - $skipped; failures = $failures; errors = $errors; skipped = $skipped; failed = @($failed) }
}

# the vanilla GameTestServer summary (26.2 net.minecraft.gametest.framework.GameTestServer#tick / #logFailedTest):
# "========= N GAME TESTS COMPLETE IN ...", then "All N required tests passed :)" or "N required tests failed :(" followed by
# "   - <id>: <message>" lines, and "N optional tests failed"
function Get-GameTestCounts([string]$Log) {
  if (-not (Test-Path -LiteralPath $Log)) { return $null }
  $lines = Get-Content -LiteralPath $Log
  $total = $null; $failedRequired = 0; $failedOptional = 0; $allPassed = $false
  $failedIds = New-Object System.Collections.Generic.List[string]
  $inFailures = $false
  foreach ($line in $lines) {
    if ($line -match '=+ (\d+) GAME TESTS COMPLETE IN') { $total = [int]$Matches[1]; continue }
    if ($line -match 'All (\d+) required tests passed') { $allPassed = $true; $total = [int]$Matches[1]; $inFailures = $false; continue }
    if ($line -match '(\d+) required tests failed') { $failedRequired = [int]$Matches[1]; $inFailures = $true; continue }
    if ($line -match '(\d+) optional tests failed') { $failedOptional = [int]$Matches[1]; $inFailures = $false; continue }
    if ($inFailures -and $line -match '\]:\s+- ([a-z0-9_.-]+:[a-z0-9_./-]+)') { $failedIds.Add($Matches[1]); continue }
    if ($line -match '={20,}\s*$' -and $line -notmatch 'GAME TESTS') { $inFailures = $false }
  }
  if ($null -eq $total) { return [ordered]@{ complete = $false; total = 0; passed = 0; failedRequired = 0; failedOptional = 0; failed = @() } }
  return [ordered]@{ complete = $true; total = $total; passed = $total - $failedRequired - $failedOptional; failedRequired = $failedRequired
    failedOptional = $failedOptional; allRequiredPassed = $allPassed; failed = @($failedIds) }
}

# run/clientUiTest/uitest-results.json: id -> "ok" | "warn: ..." | "fail: ..." (anything not ok/warn fails the Gradle task)
function Get-UiTestResults([string]$ResultsFile) {
  if (-not (Test-Path -LiteralPath $ResultsFile)) { return $null }
  $json = Get-Content -LiteralPath $ResultsFile -Raw | ConvertFrom-Json
  $ok = 0; $warn = New-Object System.Collections.Generic.List[string]; $failed = New-Object System.Collections.Generic.List[object]
  foreach ($p in $json.PSObject.Properties) {
    $value = [string]$p.Value
    if ($value -eq 'ok') { $ok++ }
    elseif ($value -match '^warn:') { $warn.Add($p.Name) }
    else { $failed.Add([ordered]@{ id = $p.Name; result = $value }) }
  }
  $names = @($json.PSObject.Properties | ForEach-Object { $_.Name })
  return [ordered]@{ total = $names.Count; ok = $ok; warn = $warn.ToArray(); failed = $failed.ToArray(); suiteSetup = ($names -contains 'mantle:suite_setup') }
}

# scenario order of a run, from the client log lines "uitest: [n/N] <id>"
function Get-UiTestOrder([string]$Log) {
  if (-not (Test-Path -LiteralPath $Log)) { return @() }
  return @(Get-Content -LiteralPath $Log | ForEach-Object { if ($_ -match 'uitest: \[\d+/\d+\] (\S+)') { $Matches[1] } })
}

# COMMANDS.md "Red runs": rerun the failed ids alone (twice), then each with the scenario that ran before it. Suite results
# (mantle:suite_setup, mantle:world_upgrade, mantle:mod_loading, mantle:filter, and "suite", the suite timeout, which
# UiTestSuite records without a namespace) are not scenarios: a red one, or no failed id at all, gets no rerun command (an
# empty -PuitestOnly= would run the whole suite). It is an environment failure, except a mantle:suite_setup failed by the
# baseline reset before the first scenario (UiTestBaseline#recordProblems: "baseline reset after it: ..."), which the world
# loaded for: a suite framework failure (framework = true).
function Get-FailedOnlyPlan($Results, [string[]]$Order) {
  $suiteIds = @('mantle:suite_setup', 'mantle:world_upgrade', 'mantle:mod_loading', 'mantle:filter', 'suite')
  if ($null -eq $Results) {
    return [ordered]@{ environment = $true; framework = $false; reason = 'uitest-results.json missing or not written by this run: the client died before the suite finished (locked screen / GL init?)'; ids = @(); predecessors = [ordered]@{} }
  }
  if (-not $Results.suiteSetup) {
    return [ordered]@{ environment = $true; framework = $false; reason = 'no mantle:suite_setup result: the client died before the world loaded (locked screen / GL init?)'; ids = @(); predecessors = [ordered]@{} }
  }
  $suiteFailed = @($Results.failed | Where-Object { $_.id -in $suiteIds })
  $ids = @($Results.failed | Where-Object { $_.id -notin $suiteIds } | ForEach-Object { $_.id })
  if ($ids.Count -eq 0) {
    $what = if ($suiteFailed.Count) { ($suiteFailed | ForEach-Object { "$($_.id): $($_.result)" }) -join '; ' } else { 'no failed scenario id' }
    $resetFailed = [bool]($suiteFailed | Where-Object { $_.id -eq 'mantle:suite_setup' -and $_.result -match 'baseline reset after it:' })
    if ($resetFailed) {
      return [ordered]@{ environment = $false; framework = $true; reason = "$what — the baseline reset before the first scenario failed: a suite framework failure (UiTestBaseline), not the environment; see COMMANDS.md Baseline reset"; ids = @(); predecessors = [ordered]@{} }
    }
    return [ordered]@{ environment = $true; framework = $false; reason = "$what — environment or suite failure, see COMMANDS.md Red runs step 2; do not rerun"; ids = @(); predecessors = [ordered]@{} }
  }
  $pred = [ordered]@{}
  foreach ($id in $ids) {
    $i = [array]::IndexOf($Order, $id)
    $pred[$id] = if ($i -gt 0) { $Order[$i - 1] } else { $null }
  }
  return [ordered]@{ environment = $false; framework = $false; reason = ''; ids = $ids; predecessors = $pred; suiteFailed = @($suiteFailed | ForEach-Object { $_.id }) }
}

# -PuitestOnly matches the id path (the part after the namespace)
function Get-UiTestPath([string]$Id) { return ($Id -split ':')[-1] }

# Locked session heuristics, verified unlocked on this machine (Windows 10 19045): the input desktop is "Default" and no
# LogonUI.exe runs. Locked: Windows switches input to the "Winlogon" desktop (OpenInputDesktop from a user process then fails
# or names it) and runs LogonUI.exe. A UAC prompt also switches to the secure desktop, so a positive can be transient.
$deskProbe = @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class BatteryDeskProbe {
  [DllImport("user32.dll", SetLastError=true)] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
  [DllImport("user32.dll", SetLastError=true)] static extern bool CloseDesktop(IntPtr h);
  [DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool GetUserObjectInformation(IntPtr h, int index, StringBuilder info, int len, out int needed);
  public static string InputDesktopName() {
    IntPtr h = OpenInputDesktop(0, false, 0x0001);
    if (h == IntPtr.Zero) return null;
    try { var sb = new StringBuilder(256); int n; return GetUserObjectInformation(h, 2, sb, sb.Capacity * 2, out n) ? sb.ToString() : null; }
    finally { CloseDesktop(h); }
  }
}
'@
function Test-SessionLocked {
  if (-not ('BatteryDeskProbe' -as [type])) { Add-Type -TypeDefinition $deskProbe }
  $desktop = [BatteryDeskProbe]::InputDesktopName()
  $logonUi = [bool](Get-Process -Name LogonUI -ErrorAction SilentlyContinue)
  $reasons = @()
  if ($null -eq $desktop) { $reasons += 'the input desktop cannot be opened (locked or secure desktop)' }
  elseif ($desktop -ne 'Default') { $reasons += "the input desktop is '$desktop', not 'Default'" }
  if ($logonUi) { $reasons += 'LogonUI.exe is running' }
  return [ordered]@{ locked = ($reasons.Count -gt 0); inputDesktop = $desktop; logonUi = $logonUi; reasons = $reasons }
}

# the project sweep filter, limited to one checkout pair (the folder holding repo\ and tinkers\) so parallel agents working in
# other worktrees do not see each other
function Get-PairProcesses([string]$PairRoot, [int[]]$ExcludeIds = @()) {
  $needle = ($PairRoot.TrimEnd('\', '/') -replace '/', '\') + '\'
  return @(Get-CimInstance Win32_Process | Where-Object {
      $_.ProcessId -ne $PID -and $_.ProcessId -notin $ExcludeIds -and
      $_.Name -match '^(java|javaw|cmd|conhost|bash|sh|tail|grep|awk)' -and
      $_.CommandLine -match 'New Tinkers|neoforge|gradle|minecraft' -and
      ($_.CommandLine -replace '/', '\').IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0
    } | ForEach-Object { [pscustomobject]@{ ProcessId = $_.ProcessId; Name = $_.Name; Cmd = $_.CommandLine.Substring(0, [Math]::Min(140, $_.CommandLine.Length)) } })
}

# stops a process and its children (children first), so a swept cmd does not leave its java/ping child behind
function Stop-ProcessTree([int]$Id, [System.Collections.Generic.HashSet[int]]$Visited = $null) {
  # a visited set: a PPID cycle (reused PIDs) must not recurse forever or reach this battery itself
  if ($null -eq $Visited) { $Visited = [System.Collections.Generic.HashSet[int]]::new(); [void]$Visited.Add($PID) }
  if (-not $Visited.Add($Id)) { return }
  Get-CimInstance Win32_Process -Filter "ParentProcessId=$Id" -ErrorAction SilentlyContinue | ForEach-Object { Stop-ProcessTree $_.ProcessId $Visited }
  Stop-Process -Id $Id -Force -ErrorAction SilentlyContinue
}

# the version lines of META-INF/neoforge.mods.toml inside a built jar
function Get-JarModsToml([string]$Jar) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [IO.Compression.ZipFile]::OpenRead($Jar)
  try {
    $entry = $zip.GetEntry('META-INF/neoforge.mods.toml')
    if (-not $entry) { return $null }
    $reader = New-Object IO.StreamReader($entry.Open())
    try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
  } finally { $zip.Dispose() }
  return @($text -split "`r?`n" | Where-Object { $_ -match '^\s*(modId|version|versionRange)\s*=' } | ForEach-Object { $_.Trim() })
}

# client log checks of COMMANDS.md ("Client log checks" in the 1.21.11 notes, the result-reading rule of the uitest section):
# each must be 0 after every uitest step; Invoke-Battery turns any hit into a red step (a FATAL "Error executing task" line
# overrides an "ok" in uitest-results.json)
$clientLogChecks = [ordered]@{
  'Duplicate sprite' = 'Duplicate sprite'
  "Can't create item stack" = "Can't create item stack"
  'creative tab duplicates' = 'already been added to the tab'
  'Error drawing entity' = 'Error drawing entity'
  'Missing FluidModel' = 'Missing FluidModel'
  # vanilla's messages (SpriteResourceLoader, MaterialBaker); not a bare "missing texture", which item_atlas_grid logs for every passing sign
  'missing textures' = '(?i)(using missing texture|missing texture(s| references) in model)'
  # up to 26.2: "... shader ... compile/link ... error"; 26.3 (PipelineBuilder, GlPipelineRecompiler, ShaderManager): "Couldn't compile
  # pipeline (...)", "Couldn't compile program for pipeline ...", "Couldn't compile vertex shader for pipeline (...)", "Couldn't find
  # source for VERTEX shader (...)", "Failed to load optional shader programs:" (a failed pipeline is skipped: its geometry vanishes)
  'shader errors' = '(?i)(shader.*(compile|link).*(error|fail)|failed to (compile|link) shader|couldn''t compile (pipeline|program for pipeline|\S+ shader for pipeline)|couldn''t find source for \S+ shader|failed to load (optional|required) shader programs)'
  'Error executing task (FATAL)' = 'Error executing task'
}
function Get-ClientLogFindings([string]$Log) {
  if (-not (Test-Path -LiteralPath $Log)) { return $null }
  $lines = Get-Content -LiteralPath $Log
  $out = [ordered]@{}
  foreach ($k in $clientLogChecks.Keys) {
    $hits = @($lines | Where-Object { $_ -match $clientLogChecks[$k] })
    $out[$k] = [ordered]@{ count = $hits.Count; first = @($hits | Select-Object -First 3) }
  }
  return $out
}

# the names of the client log checks with hits ("name=count"), empty when all are 0
function Get-ClientLogHits($Findings) {
  if ($null -eq $Findings) { return @() }
  return @($Findings.Keys | Where-Object { $Findings[$_].count -gt 0 } | ForEach-Object { "$_=$($Findings[$_].count)" })
}

# --- shared asset index guard ----------------------------------------------------------------------------------------------------
# NeoGradle keeps ONE assets\indexes\asset-index.json (+ assets\objects, mergesDirectory=false) under the Gradle user home for every
# Minecraft version. A Gradle run of a checkout on another version (runData, runGameTestServer, a build that runs DownloadAssets, a
# client) rewrites the index and drops the other versions' objects at any time; a uitest client starting meanwhile logs
# "Failed to open pack ...assets\objects\<hash>", reloads, runs NeoForge common setup twice ("A command suggestion provider is
# already registered with the name 'mantle:registry'"), lands in a broken mod state and sits on the error screen forever.
# Guard: a machine-wide uitest lock (other batteries' Gradle steps wait while it is held), the line's DownloadAssets --rerun right
# before the client, and a watchdog that kills a client stuck on these signatures.

# the lock file: the parameter, else $env:NT_UITEST_LOCK, else %LOCALAPPDATA%\NewTinkers\uitest.lock
function Get-UitestLockPath([string]$Override) {
  if ($Override) { return $Override }
  if ($env:NT_UITEST_LOCK) { return $env:NT_UITEST_LOCK }
  return (Join-Path $env:LOCALAPPDATA 'NewTinkers\uitest.lock')
}

# a process identity that survives PID reuse: exists, and its start time in UTC ticks. Get-Process leaves StartTime empty for
# system processes without elevation (PID 4, svchost, lsass); Win32_Process.CreationDate is readable for them, so it is the
# fallback. ticks stays $null only when neither can be read.
function Get-ProcessStart([int]$Id) {
  $p = Get-Process -Id $Id -ErrorAction SilentlyContinue
  if (-not $p) { return [ordered]@{ exists = $false; ticks = $null } }
  $ticks = $null
  try { $start = $p.StartTime; if ($null -ne $start) { $ticks = $start.ToUniversalTime().Ticks } } catch { }
  if ($null -eq $ticks) {
    try {
      $c = Get-CimInstance Win32_Process -Filter "ProcessId=$Id" -ErrorAction Stop
      if ($c -and $c.CreationDate) { $ticks = $c.CreationDate.ToUniversalTime().Ticks }
    } catch { }
  }
  return [ordered]@{ exists = $true; ticks = $ticks }
}

function New-UitestLockContent([int]$OwnerPid, [string]$Repo) {
  return ([ordered]@{ pid = $OwnerPid; processStartTicks = (Get-ProcessStart $OwnerPid).ticks; repo = $Repo; startedAt = (Get-Date).ToString('o') } | ConvertTo-Json -Compress)
}

# the lock as seen by this process: $null when free, else state 'mine' | 'other' | 'stale' (owner gone, PID reused, or a file
# that stayed unreadable for 30 s) with the owner PID, repo, start time and the raw content
function Read-UitestLock([string]$Path) {
  $raw = $null
  try {
    $raw = [IO.File]::ReadAllText($Path)
    $age = ((Get-Date) - [IO.File]::GetLastWriteTime($Path)).TotalSeconds
  } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
    return $null
  } catch {
    # opened for writing by its creator right now
    return [ordered]@{ state = 'other'; pid = $null; repo = $null; startedAt = $null; raw = $null; reason = 'lock file busy' }
  }
  $info = $null
  try { $info = $raw | ConvertFrom-Json -ErrorAction Stop } catch { }
  if ($null -eq $info -or -not ($info.PSObject.Properties.Name -contains 'pid')) {
    $state = if ($age -lt 30) { 'other' } else { 'stale' }
    return [ordered]@{ state = $state; pid = $null; repo = $null; startedAt = $null; raw = $raw; reason = 'unreadable lock content' }
  }
  $names = @($info.PSObject.Properties.Name)
  $owner = [int]$info.pid
  $out = [ordered]@{ state = 'other'; pid = $owner; repo = $(if ($names -contains 'repo') { [string]$info.repo } else { '' })
    startedAt = $(if ($names -contains 'startedAt') { [string]$info.startedAt } else { '' }); raw = $raw; reason = '' }
  $recorded = if ($names -contains 'processStartTicks' -and $null -ne $info.processStartTicks) { [long]$info.processStartTicks } else { $null }
  $start = Get-ProcessStart $owner
  if (-not $start.exists) { $out.state = 'stale'; $out.reason = "owner PID $owner is not running" }
  elseif ($null -eq $start.ticks -and $null -ne $recorded) {
    # the owner is a battery pwsh of this user, whose start time is always readable: an unreadable one is another process
    $out.state = 'stale'; $out.reason = "PID $owner runs but its start time is unreadable, so it is not the battery that wrote the lock"
  }
  elseif ($null -eq $start.ticks) { $out.reason = "owner PID $owner runs; no start time recorded or readable, so it counts as the owner" }
  elseif ($null -ne $recorded -and $recorded -ne $start.ticks) { $out.state = 'stale'; $out.reason = "PID $owner now belongs to another process" }
  elseif ($owner -eq $PID) { $out.state = 'mine' }
  return $out
}

# one attempt: acquired (also when this process holds it already), or the holder; a stale lock is taken over (takeover = its info)
function Enter-UitestLock([string]$Path, [string]$Repo) {
  $dir = Split-Path $Path -Parent
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
  $takeover = $null
  for ($try = 0; $try -lt 3; $try++) {
    $fs = $null
    try {
      $fs = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    } catch {
      $info = Read-UitestLock $Path
      if ($null -eq $info) { continue }   # released meanwhile
      if ($info.state -eq 'mine') { return [ordered]@{ acquired = $true; holder = $null; takeover = $takeover } }
      if ($info.state -eq 'stale' -and $null -eq $takeover) {
        # delete only the content judged stale (not a lock someone else took over in between)
        $now = try { [IO.File]::ReadAllText($Path) } catch { $null }
        if ($now -eq $info.raw) { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue; $takeover = $info; continue }
      }
      return [ordered]@{ acquired = $false; holder = $info; takeover = $null }
    }
    try {
      $bytes = [Text.Encoding]::UTF8.GetBytes((New-UitestLockContent $PID $Repo))
      $fs.Write($bytes, 0, $bytes.Length)
    } finally { $fs.Dispose() }
    return [ordered]@{ acquired = $true; holder = $null; takeover = $takeover }
  }
  return [ordered]@{ acquired = $false; holder = (Read-UitestLock $Path); takeover = $null }
}

# removes the lock when this process holds it; $true when removed
function Exit-UitestLock([string]$Path) {
  $info = Read-UitestLock $Path
  if ($info -and $info.state -eq 'mine') { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue; return $true }
  return $false
}

function Write-LockStatus($Info, [string]$Path, [double]$Seconds) {
  Write-Host ("      waiting: the uitest lock {0} is held by PID {1} ({2}, since {3}); {4:0}s so far" -f $Path, $Info.pid, $Info.repo, $Info.startedAt, $Seconds)
}

# waits while another live process holds the lock (a stale lock does not hold anyone back); a status line every StatusSeconds
function Wait-UitestLockFree([string]$Path, [int]$TimeoutSeconds, [int]$PollSeconds = 10, [int]$StatusSeconds = 60) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $lastStatus = -1e9
  $holder = $null
  while ($true) {
    $info = Read-UitestLock $Path
    if ($null -eq $info -or $info.state -eq 'mine') { return [ordered]@{ waitedSeconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1); timedOut = $false; holder = $holder; stale = $null } }
    if ($info.state -eq 'stale') {
      Write-Host "warning: stale uitest lock $Path ignored ($($info.reason); repo $($info.repo)); a uitest step takes it over"
      return [ordered]@{ waitedSeconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1); timedOut = $false; holder = $holder; stale = $info.reason }
    }
    $holder = $info
    if ($sw.Elapsed.TotalSeconds -ge $TimeoutSeconds) { return [ordered]@{ waitedSeconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1); timedOut = $true; holder = $holder; stale = $null } }
    if ($sw.Elapsed.TotalSeconds - $lastStatus -ge $StatusSeconds) { Write-LockStatus $info $Path $sw.Elapsed.TotalSeconds; $lastStatus = $sw.Elapsed.TotalSeconds }
    Start-Sleep -Seconds $PollSeconds
  }
}

# takes the lock, waiting while another live process holds it
function Wait-UitestLockAcquired([string]$Path, [string]$Repo, [int]$TimeoutSeconds, [int]$PollSeconds = 10, [int]$StatusSeconds = 60) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $lastStatus = -1e9
  while ($true) {
    $e = Enter-UitestLock $Path $Repo
    if ($e.acquired) { return [ordered]@{ acquired = $true; waitedSeconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1); timedOut = $false; holder = $null; takeover = $e.takeover } }
    if ($sw.Elapsed.TotalSeconds -ge $TimeoutSeconds) { return [ordered]@{ acquired = $false; waitedSeconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1); timedOut = $true; holder = $e.holder; takeover = $null } }
    if ($e.holder -and $sw.Elapsed.TotalSeconds - $lastStatus -ge $StatusSeconds) { Write-LockStatus $e.holder $Path $sw.Elapsed.TotalSeconds; $lastStatus = $sw.Elapsed.TotalSeconds }
    Start-Sleep -Seconds $PollSeconds
  }
}

function Test-CommandLineUnder([string]$CommandLine, [string]$PairRoot) {
  $needle = ($PairRoot.TrimEnd('\', '/') -replace '/', '\') + '\'
  return ([string]$CommandLine -replace '/', '\').IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0
}

# the processes below $RootPid (children, grandchildren, ...), from one process snapshot
function Get-DescendantProcesses([int]$RootPid, $Processes) {
  $byParent = @{}
  foreach ($p in @($Processes)) { $k = [int]$p.ParentProcessId; if (-not $byParent.ContainsKey($k)) { $byParent[$k] = New-Object System.Collections.Generic.List[object] }; $byParent[$k].Add($p) }
  $out = New-Object System.Collections.Generic.List[object]
  $seen = @{ $RootPid = $true }
  $queue = New-Object System.Collections.Generic.Queue[int]
  $queue.Enqueue($RootPid)
  while ($queue.Count) {
    $id = $queue.Dequeue()
    if (-not $byParent.ContainsKey($id)) { continue }
    foreach ($c in $byParent[$id]) {
      $cid = [int]$c.ProcessId
      if ($seen.ContainsKey($cid)) { continue }
      $seen[$cid] = $true; $out.Add($c); $queue.Enqueue($cid)
    }
  }
  return $out.ToArray()
}

# Gradle / NeoGradle processes of other checkouts: java/javaw with gradle|neoforge|minecraft in the command line, and cmd.exe
# running a gradlew.bat (a run that has not started its JVM yet), not under this pair and not below this battery ($OwnerPid):
# any of them may rewrite the shared asset index. A launcher game (PrismLauncher) does not use the NeoGradle cache and is left out.
function Get-OtherCheckoutJvms([string]$PairRoot, $Processes = $null, [int]$OwnerPid = $PID) {
  if ($null -eq $Processes) { $Processes = Get-CimInstance Win32_Process }
  $mine = @{}
  foreach ($d in @(Get-DescendantProcesses $OwnerPid $Processes)) { $mine[[int]$d.ProcessId] = $true }
  return @($Processes | Where-Object {
      $_.ProcessId -ne $PID -and -not $mine.ContainsKey([int]$_.ProcessId) -and
      (($_.Name -match '^javaw?\.exe$' -and $_.CommandLine -match 'gradle|neoforge|minecraft') -or ($_.Name -eq 'cmd.exe' -and $_.CommandLine -match 'gradlew')) -and
      $_.CommandLine -notmatch 'PrismLauncher' -and -not (Test-CommandLineUnder $_.CommandLine $PairRoot)
    })
}

# the cmd.exe processes running gradlew.bat that this battery ($OwnerPid) started (`& gradlew.bat` spawns one per run)
function Get-GradlewRoots([int]$OwnerPid, $Processes = $null) {
  if ($null -eq $Processes) { $Processes = Get-CimInstance Win32_Process }
  return @($Processes | Where-Object { [int]$_.ParentProcessId -eq $OwnerPid -and $_.Name -eq 'cmd.exe' -and $_.CommandLine -match 'gradlew' })
}

# the game JVM(s) of this battery's run: the java/javaw below its gradlew.bat tree that is not Gradle itself (wrapper, daemon,
# worker). Found by process tree, not command line: Gradle shortens a long client command line with a pathing jar.
function Select-ClientJvm([int]$OwnerPid, $Processes = $null) {
  if ($null -eq $Processes) { $Processes = Get-CimInstance Win32_Process }
  $out = @()
  foreach ($r in @(Get-GradlewRoots $OwnerPid $Processes)) {
    $out += @(Get-DescendantProcesses ([int]$r.ProcessId) $Processes | Where-Object {
        $_.Name -match '^javaw?\.exe$' -and $_.CommandLine -notmatch 'GradleWrapperMain|GradleDaemon|GradleWorkerMain|org\.gradle\.launcher\.'
      })
  }
  return $out
}

# waits until no Gradle process of another checkout runs, confirmed by a second empty poll ConfirmSeconds later (a gradlew started
# right after its battery saw the lock free is caught); a status line every StatusSeconds naming them. $Source (tests) replaces
# the process snapshot.
function Wait-NoOtherCheckoutJvm([string]$PairRoot, [int]$TimeoutSeconds, [int]$PollSeconds = 10, [int]$StatusSeconds = 60, [int]$ConfirmSeconds = 5, [scriptblock]$Source = $null) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $lastStatus = -1e9
  $polls = 0
  $emptyOnce = $false
  while ($true) {
    $polls++
    $snapshot = if ($Source) { & $Source } else { Get-CimInstance Win32_Process }
    $others = @(Get-OtherCheckoutJvms $PairRoot @($snapshot))
    $list = @($others | ForEach-Object { "$($_.ProcessId) $($_.CommandLine.Substring(0, [Math]::Min(120, $_.CommandLine.Length)))" })
    if ($others.Count -eq 0) {
      if ($emptyOnce) { return [ordered]@{ waitedSeconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1); timedOut = $false; blocking = @(); polls = $polls } }
      $emptyOnce = $true
      Start-Sleep -Seconds $ConfirmSeconds
      continue
    }
    $emptyOnce = $false
    if ($sw.Elapsed.TotalSeconds -ge $TimeoutSeconds) { return [ordered]@{ waitedSeconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1); timedOut = $true; blocking = $list; polls = $polls } }
    if ($sw.Elapsed.TotalSeconds - $lastStatus -ge $StatusSeconds) {
      Write-Host ("      waiting: {0} Gradle process(es) of other checkouts may rewrite the shared asset index; {1:0}s so far" -f $others.Count, $sw.Elapsed.TotalSeconds)
      foreach ($l in $list) { Write-Host "        $l" }
      $lastStatus = $sw.Elapsed.TotalSeconds
    }
    Start-Sleep -Seconds $PollSeconds
  }
}

# neoFormJoined<mc>-<suffix>DownloadAssets from build\neoForm folder names (newest first) or `gradlew tasks --all` lines; the
# NeoForm suffix varies per line (26.2-2, 1.21.10-20251010.172816); stale folders of other lines are ignored
function Get-DownloadAssetsTask([string[]]$Candidates, [string]$MinecraftVersion) {
  $mc = if ($MinecraftVersion) { [regex]::Escape($MinecraftVersion) } else { '[0-9.]+' }
  $rx = "(?<!\S)(neoFormJoined$mc-[0-9.]+?)(?:DownloadAssets)?(?=\s|$)"
  foreach ($c in @($Candidates)) {
    $m = [regex]::Match([string]$c, $rx)
    if ($m.Success) { return "$($m.Groups[1].Value)DownloadAssets" }
  }
  return $null
}

# the client log lines that mean a client stuck for good (Minecraft#clearResourcePacksOnError -> second common setup -> error
# screen); assetIndex: a missing object of the shared asset cache was logged (the cause is the environment, not the product)
$assetObjectMissing = 'Failed to open pack .*[\\/]assets[\\/]objects[\\/]'
$clientFatalSignatures = [ordered]@{
  'asset object missing' = $assetObjectMissing
  'future wait failed' = 'Failed to wait for future'
  'mantle:registry registered twice' = "already registered with the name 'mantle:registry'"
  'broken mod state' = 'to a broken mod state'
}
function Find-ClientFatalSignature([string[]]$Lines) {
  $lines = @($Lines)
  $assetIndex = [bool]($lines | Where-Object { $_ -match $assetObjectMissing } | Select-Object -First 1)
  foreach ($line in $lines) {
    foreach ($k in $clientFatalSignatures.Keys) {
      if ($line -match $clientFatalSignatures[$k]) { return [ordered]@{ signature = $k; line = $line.Substring(0, [Math]::Min(300, $line.Length)); assetIndex = $assetIndex } }
    }
  }
  return $null
}

# the watchdog: reads the client log written since $Since (an older file is the previous run's) as it grows; on a fatal signature
# kills the client JVM(s) below the battery's ($OwnerPid) gradlew.bat tree. When there is none, or that tree has not ended
# GraceSeconds after the kill, it stops the whole gradlew.bat tree, so the battery never hangs holding the lock. Returns the hit
# (killed = client PIDs, treeKilled / treeKilledPids), or $null at TimeoutSeconds (0 = never). $State (a synchronized hashtable)
# gets hit = $true the moment a signature is seen.
function Watch-ClientLog([string]$LogFile, [datetime]$Since, [int]$OwnerPid = $PID, [int]$PollSeconds = 2, [int]$TimeoutSeconds = 0, [int]$GraceSeconds = 30, $State = $null) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $offset = 0L
  $pending = ''
  $assetSeen = $false
  while ($TimeoutSeconds -le 0 -or $sw.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
    $item = Get-Item -LiteralPath $LogFile -ErrorAction SilentlyContinue
    if ($item -and $item.LastWriteTime -ge $Since) {
      if ($item.Length -lt $offset) { $offset = 0L; $pending = '' }   # a new file (log rotation)
      if ($item.Length -gt $offset) {
        $text = ''
        try {
          $fs = [IO.File]::Open($LogFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
          try {
            [void]$fs.Seek($offset, [IO.SeekOrigin]::Begin)
            $reader = New-Object IO.StreamReader($fs)
            $text = $reader.ReadToEnd()
            $offset = $fs.Position
          } finally { $fs.Dispose() }
        } catch { $text = '' }
        $chunk = ($pending + $text) -split "\r?\n"
        $pending = $chunk[-1]
        $complete = if ($chunk.Count -gt 1) { $chunk[0..($chunk.Count - 2)] } else { @() }
        $hit = Find-ClientFatalSignature $complete
        if ($complete | Where-Object { $_ -match $assetObjectMissing } | Select-Object -First 1) { $assetSeen = $true }
        if ($hit) {
          if ($null -ne $State) { $State['hit'] = $true }
          $hit.assetIndex = $assetSeen
          $hit['at'] = (Get-Date).ToString('o')
          $killed = @()
          foreach ($p in @(Select-ClientJvm $OwnerPid)) { Stop-ProcessTree $p.ProcessId; $killed += [int]$p.ProcessId }
          $treePids = @()
          if ($killed.Count) {
            $grace = [Diagnostics.Stopwatch]::StartNew()
            while ($grace.Elapsed.TotalSeconds -lt $GraceSeconds -and @(Get-GradlewRoots $OwnerPid).Count) { Start-Sleep -Seconds 1 }
          }
          foreach ($r in @(Get-GradlewRoots $OwnerPid)) { Stop-ProcessTree $r.ProcessId; $treePids += [int]$r.ProcessId }
          $hit['killed'] = $killed
          $hit['treeKilled'] = [bool]$treePids.Count
          $hit['treeKilledPids'] = $treePids
          return $hit
        }
      }
    }
    Start-Sleep -Seconds $PollSeconds
  }
  return $null
}

Export-ModuleMember -Function Get-UnitTestCounts, Get-GameTestCounts, Get-UiTestResults, Get-UiTestOrder, Get-FailedOnlyPlan,
  Get-UiTestPath, Test-SessionLocked, Get-PairProcesses, Stop-ProcessTree, Get-JarModsToml, Get-ClientLogFindings, Get-ClientLogHits,
  Get-UitestLockPath, New-UitestLockContent, Read-UitestLock, Enter-UitestLock, Exit-UitestLock, Wait-UitestLockFree,
  Wait-UitestLockAcquired, Get-DescendantProcesses, Get-OtherCheckoutJvms, Get-GradlewRoots, Select-ClientJvm,
  Wait-NoOtherCheckoutJvm, Get-DownloadAssetsTask,
  Find-ClientFatalSignature, Watch-ClientLog