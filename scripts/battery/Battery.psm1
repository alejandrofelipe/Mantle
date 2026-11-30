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
function Stop-ProcessTree([int]$Id) {
  Get-CimInstance Win32_Process -Filter "ParentProcessId=$Id" -ErrorAction SilentlyContinue | ForEach-Object { Stop-ProcessTree $_.ProcessId }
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
  'shader errors' = '(?i)(shader.*(compile|link).*(error|fail)|failed to (compile|link) shader)'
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

Export-ModuleMember -Function Get-UnitTestCounts, Get-GameTestCounts, Get-UiTestResults, Get-UiTestOrder, Get-FailedOnlyPlan,
  Get-UiTestPath, Test-SessionLocked, Get-PairProcesses, Stop-ProcessTree, Get-JarModsToml, Get-ClientLogFindings, Get-ClientLogHits
