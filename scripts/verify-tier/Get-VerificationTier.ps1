<#
.SYNOPSIS
  Classifies the changed paths of a commit range and prints the verification tier (T0-T4) and the exact commands it needs.

.DESCRIPTION
  Implements the change class -> tier table and the RUNTIME area map of COMMANDS.md "Verification tiers" (rules kept in
  tier-rules.psd1 next to this script). Each changed path gets one class (CROSS first, then the first matching class; unknown
  paths are UNKNOWN = T4); the range takes the highest tier and the union of the commands. gradle.properties is VERSION (T1)
  when only mod_version / mantle_version / mantle_range lines changed, CROSS (T4) otherwise. A GAMETEST / UITEST-FW / UITEST
  file whose diff adds or removes an event hook, a static initializer or an inert-switch line (GuardPatterns in the rules) is
  CROSS too, with a note: a player's game may load it.

  Works on both layouts: Tinkers (src/main/java/slimeknights/tconstruct) and Mantle (src/main/java/slimeknights/mantle). Mantle
  has no gametest/uitest suites and its unit tests live in the Tinkers suite, so for a Mantle range the Tinkers build and the
  Tinkers suites run too (-Tinkers, default: the sibling ..\tinkers of the repo).

  Datagen: the script cannot know whether a provider change regenerates byte-identical output. A DATAGEN class reports T2 and
  the runData + runServerData + Test-GeneratedUnchanged.ps1 requirement; after the caller verified that the output is
  identical, -DatagenIdentical makes it T1 and lets it carry a certification forward.

  Exit code = the tier (0-4). 10 = usage error (bad repo, bad range).

.PARAMETER Repo
  The git work tree (a Mantle or Tinkers checkout or worktree).

.PARAMETER Range
  A..B (the changes from A to B), or a single commit C (= C^..C).

.PARAMETER DatagenIdentical
  The caller ran runData + runServerData and Test-GeneratedUnchanged.ps1 passed: DATAGEN files count as T1.

.PARAMETER Tinkers
  The Tinkers checkout used for a Mantle range (default: <repo>\..\tinkers).

.PARAMETER Json
  Print one JSON object instead of the text report (used by Invoke-Backport.ps1). The exit code is the same.

.EXAMPLE
  ./Get-VerificationTier.ps1 -Repo C:\dev\tinkers -Range v26.2-3.18.2..HEAD
.EXAMPLE
  ./Get-VerificationTier.ps1 -Repo C:\dev\tinkers -Range 2aee9d877b -DatagenIdentical
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$Repo,
  [Parameter(Mandatory = $true)][string]$Range,
  [switch]$DatagenIdentical,
  [string]$Tinkers,
  [switch]$Json,
  [string]$Rules = (Join-Path $PSScriptRoot 'tier-rules.psd1')
)

$ErrorActionPreference = 'Stop'

function Exit-Usage([string]$message) {
  [Console]::Error.WriteLine("usage error: $message")
  exit 10
}

if (-not (Test-Path -LiteralPath $Repo -PathType Container)) { Exit-Usage "repo folder not found: $Repo" }
$Repo = (Resolve-Path -LiteralPath $Repo).Path
$null = & git -C $Repo rev-parse --show-toplevel 2>$null
if ($LASTEXITCODE -ne 0) { Exit-Usage "not a git work tree: $Repo" }
if (-not (Test-Path -LiteralPath $Rules)) { Exit-Usage "rules file not found: $Rules" }
$config = Import-PowerShellDataFile -LiteralPath $Rules

# --- range -------------------------------------------------------------------------------------------------------------------
if ($Range -match '^(.+?)\.\.(.+)$' -and $Range -notmatch '\.\.\.') {
  $from = $Matches[1]; $to = $Matches[2]
} elseif ($Range -notmatch '\.\.') {
  $from = "$Range^"; $to = $Range
} else {
  Exit-Usage "range must be A..B or a single commit: $Range"
}
foreach ($rev in @($from, $to)) {
  $null = & git -C $Repo rev-parse --verify --quiet "$rev^{commit}" 2>$null
  if ($LASTEXITCODE -ne 0) { Exit-Usage "unknown revision '$rev' in $Repo" }
}
$fromSha = (& git -C $Repo rev-parse "$from^{commit}").Trim()
$toSha = (& git -C $Repo rev-parse "$to^{commit}").Trim()

$raw = & git -C $Repo -c core.quotepath=false diff --name-only --no-renames -z $fromSha $toSha
if ($LASTEXITCODE -ne 0) { Exit-Usage "git diff failed for $Range" }
$paths = @((($raw | Out-String) -split "`0") | ForEach-Object { $_.Trim("`r", "`n") } | Where-Object { $_ })

# --- layout ------------------------------------------------------------------------------------------------------------------
$isMantle = Test-Path -LiteralPath (Join-Path $Repo 'src/main/java/slimeknights/mantle')
$isTinkers = Test-Path -LiteralPath (Join-Path $Repo 'src/main/java/slimeknights/tconstruct')
$layout = if ($isTinkers) { 'tinkers' } elseif ($isMantle) { 'mantle' } else { 'unknown' }
if (-not $Tinkers) {
  $Tinkers = if ($layout -eq 'mantle') { Join-Path (Split-Path $Repo -Parent) 'tinkers' } else { $Repo }
}
$mcVersion = ''
$propsFile = Join-Path $Repo 'gradle.properties'
if (Test-Path -LiteralPath $propsFile) {
  $line = Get-Content -LiteralPath $propsFile | Where-Object { $_ -match '^\s*minecraft_version\s*=' } | Select-Object -First 1
  if ($line) { $mcVersion = ($line -split '=', 2)[1].Trim() }
}
$javaHome = if ($mcVersion -like '1.*') { 'C:\Users\aleja\scoop\apps\temurin21-jdk\current' } else { 'C:\Users\aleja\scoop\apps\temurin25-jdk\current' }
# uitest tags exist from 26.1.2 on (Mantle UiTestTags; the Tinkers build passes -PuitestTags as mantle.uitest.tags); an older
# line ignores -PuitestTags and runs the whole suite, so its slices are given as -PuitestOnly id tokens
$tinkersGradle = Join-Path $Tinkers 'build.gradle'
$uitestTagsSupported = if (Test-Path -LiteralPath $tinkersGradle) { [bool](Select-String -LiteralPath $tinkersGradle -SimpleMatch 'mantle.uitest.tags' -Quiet) } else { $mcVersion -notlike '1.*' }
# runServerData exists where the build declares a serverData run (1.21.4+; the 1.21.1 line has a single data run)
$repoGradle = Join-Path $Repo 'build.gradle'
$hasServerData = -not (Test-Path -LiteralPath $repoGradle) -or [bool](Select-String -LiteralPath $repoGradle -Pattern '^\s*serverData\s*\{' -Quiet)

function Test-VersionAtLeast([string]$version, [string]$minimum) {
  $a = [int[]]@(($version -split '[^0-9]+') | Where-Object { $_ } | ForEach-Object { [int]$_ })
  $b = [int[]]@(($minimum -split '[^0-9]+') | Where-Object { $_ } | ForEach-Object { [int]$_ })
  for ($i = 0; $i -lt [Math]::Max($a.Count, $b.Count); $i++) {
    $x = if ($i -lt $a.Count) { $a[$i] } else { 0 }
    $y = if ($i -lt $b.Count) { $b[$i] } else { 0 }
    if ($x -ne $y) { return $x -gt $y }
  }
  return $true
}

# --- classification ----------------------------------------------------------------------------------------------------------
function Test-AnyMatch([string]$path, $patterns) {
  foreach ($p in @($patterns)) { if ($p -and $path -cmatch $p) { return $true } }
  return $false
}

$classDefs = @{}
foreach ($c in $config.Classes) { $classDefs[$c.Name] = $c }
$classDefs['VERSION'] = @{ Name = 'VERSION'; Tier = 1; Kind = 'version'; CarryForward = $true; Commands = @('build', 'jarCheck')
  Proof = 'build, then the jar''s META-INF/neoforge.mods.toml: versions and ranges; mantle_range against the Mantle tag it names' }
$classDefs['UNKNOWN'] = @{ Name = 'UNKNOWN'; Tier = 4; Kind = 'unknown'; CarryForward = $false; Commands = @('full')
  Proof = 'everything (T4): safe fallback for a path no rule knows' }

$notes = New-Object System.Collections.Generic.List[string]

function Get-GradlePropertiesClass {
  $diff = & git -C $Repo diff -U0 --no-color $fromSha $toSha -- gradle.properties
  $keys = @($diff | Where-Object { $_ -match '^[+-]' -and $_ -notmatch '^(\+\+\+|---)' } |
    ForEach-Object { $_.Substring(1).Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') } |
    ForEach-Object { ($_ -split '=', 2)[0].Trim() } | Sort-Object -Unique)
  $other = @($keys | Where-Object { $_ -notin $config.VersionKeys })
  if ($other.Count -gt 0) {
    $script:notes.Add("gradle.properties changes $($other -join ', ') (not only $($config.VersionKeys -join '/')): CROSS")
    return 'CROSS'
  }
  return 'VERSION'
}

# the changed lines of a test file that match GuardPatterns (tier-rules.psd1): an event hook, a static initializer or a guard
function Get-GuardLines([string]$path) {
  $diff = & git -C $Repo -c core.quotepath=false diff -U0 --no-color --no-renames $fromSha $toSha -- $path
  return @($diff | Where-Object { $_ -match '^[+-]' -and $_ -notmatch '^(\+\+\+|---) ' } | ForEach-Object { $_.Substring(1) } |
    Where-Object { Test-AnyMatch $_ $config.GuardPatterns } | ForEach-Object { $_.Trim() })
}

$entries = foreach ($path in $paths) {
  $name = $null
  if ($path -eq 'gradle.properties') {
    $name = Get-GradlePropertiesClass
  } else {
    foreach ($c in $config.Classes) {
      if ((Test-AnyMatch $path $c.Patterns) -and -not (Test-AnyMatch $path $c.Exclude)) { $name = $c.Name; break }
    }
  }
  if ($name -and $name -in @($config.GuardClasses)) {
    $guardLines = @(Get-GuardLines $path)
    if ($guardLines.Count -gt 0) {
      $notes.Add("$path ($name) changes an event hook, static initializer or inert-switch line ($($guardLines -join ' | ')): promoted to CROSS, since a player's game may load it (T4, no carry-forward)")
      $name = 'CROSS'
    }
  }
  if (-not $name) { $name = 'UNKNOWN' }
  $def = $classDefs[$name]
  $tier = [int]$def.Tier
  $label = if ($def.Label) { $def.Label } else { "T$tier" }
  if ($name -eq 'DATAGEN' -and $DatagenIdentical) { $tier = 1; $label = 'T1' }
  [pscustomobject]@{ Path = $path; Class = $name; Tier = $tier; Label = $label }
}
$entries = @($entries)

$tier = 0
if ($entries.Count -gt 0) { $tier = ($entries | Measure-Object -Property Tier -Maximum).Maximum }
$atMax = @($entries | Where-Object { $_.Tier -eq $tier })
$tierLabel = if ($atMax | Where-Object { $_.Label -ne "T$tier" }) { ($atMax | Where-Object { $_.Label -ne "T$tier" } | Select-Object -First 1).Label } else { "T$tier" }
$kinds = @($atMax | ForEach-Object { $k = $classDefs[$_.Class].Kind; if ($_.Class -eq 'DATAGEN' -and $DatagenIdentical) { 'datagen identical' } else { $k } } | Sort-Object -Unique)
$classNames = @($entries | ForEach-Object { $_.Class } | Sort-Object -Unique)

$carry = $true
$blocking = New-Object System.Collections.Generic.List[string]
foreach ($e in $entries) {
  $ok = [bool]$classDefs[$e.Class].CarryForward
  if ($e.Class -eq 'DATAGEN') { $ok = [bool]$DatagenIdentical }
  if (-not $ok) { $carry = $false; if (-not $blocking.Contains($e.Class)) { $blocking.Add($e.Class) } }
}

# --- uitest slices -----------------------------------------------------------------------------------------------------------
$areaTags = New-Object System.Collections.Generic.List[string]
$unmapped = New-Object System.Collections.Generic.List[string]
$needTokens = $false
foreach ($e in @($entries | Where-Object { $_.Class -eq 'RUNTIME' })) {
  $area = $config.Areas | Where-Object { $e.Path -cmatch $_.Pattern } | Select-Object -First 1
  $tags = if ($area) { $area.Tags } else { $unmapped.Add($e.Path); $config.DefaultAreaTags }
  if ($area -and $area.Tokens) { $needTokens = $true }
  foreach ($t in $tags) { if (-not $areaTags.Contains($t)) { $areaTags.Add($t) } }
}
if ($areaTags.Count -gt 0 -and -not $areaTags.Contains('smoke')) { $areaTags.Add('smoke') }
$recipesChanged = [bool]($entries | Where-Object { $_.Class -eq 'GEN-SERVER' -and $_.Path -match '/recipe/' })
$renderChanged = [bool]($entries | Where-Object { $_.Class -eq 'GEN-CLIENT' -or ($_.Path -match '^src/main/java/' -and $_.Path -match '/client/') })
$uitestFolders = @($entries | Where-Object { $_.Class -eq 'UITEST' } | ForEach-Object { $_.Path })
$apiProviders = @($entries | Where-Object { $_.Class -eq 'DATAGEN' -and (Test-AnyMatch $_.Path $classDefs['DATAGEN'].ApiPatterns) } | ForEach-Object { $_.Path })

# --- commands ----------------------------------------------------------------------------------------------------------------
function Format-Gradle([string]$dir, [string]$taskArgs) {
  return "`$env:JAVA_HOME = `"$javaHome`"; & `"$dir\gradlew.bat`" -p `"$dir`" $taskArgs"
}
$keys = New-Object System.Collections.Generic.HashSet[string]
foreach ($e in $entries) {
  foreach ($k in $classDefs[$e.Class].Commands) {
    if ($e.Class -eq 'DATAGEN' -and $DatagenIdentical -and $k -eq 'datagen') { continue }
    [void]$keys.Add($k)
  }
}
$full = $keys.Contains('full')
$requirements = New-Object System.Collections.Generic.List[string]
$commands = New-Object System.Collections.Generic.List[string]
$uitestTags = New-Object System.Collections.Generic.List[string]
$batteryArgs = New-Object System.Collections.Generic.List[string]

foreach ($c in $classNames) { $requirements.Add("${c}: $($classDefs[$c].Proof)") }
if ($apiProviders.Count -gt 0) {
  $requirements.Add("public provider API changed ($($apiProviders.Count) file(s)): a unit test of the changed branch too (identical Tinkers output does not cover addons)")
}
if ($DatagenIdentical -and ($classNames -contains 'DATAGEN')) {
  $requirements.Add('DATAGEN counted as T1: the caller stated runData + runServerData left Test-GeneratedUnchanged.ps1 clean')
}
if ($unmapped.Count -gt 0) {
  $notes.Add("no area entry for $($unmapped.Count) runtime path(s) (slice = smoke only; add tags by hand if the change is visible): $($unmapped -join ', ')")
}

if ($tier -ge 1 -or $keys.Contains('build')) {
  $commands.Add((Format-Gradle $Repo 'build'))
  if ($layout -eq 'mantle') { $commands.Add((Format-Gradle $Tinkers 'build')) }
}
if (($full -or $keys.Contains('datagen')) -and -not $hasServerData) {
  $notes.Add("this line has no runServerData task (no serverData run in $repoGradle): runData alone regenerates everything")
}
if ($full) {
  $commands.Add((Format-Gradle $Repo 'runData'))
  if ($hasServerData) { $commands.Add((Format-Gradle $Repo 'runServerData')) }
  $commands.Add("pwsh -NoProfile -File `"$(Join-Path (Split-Path $PSScriptRoot -Parent) 'verify-generated\Test-GeneratedUnchanged.ps1')`" -Repo `"$Repo`"")
  $commands.Add((Format-Gradle $Tinkers 'runGameTestServer'))
  $commands.Add((Format-Gradle $Tinkers 'runClientUiTest'))
  $vulkan = $mcVersion -and (Test-VersionAtLeast $mcVersion $config.VulkanFrom) -and $renderChanged
  if ($vulkan) { $commands.Add((Format-Gradle $Tinkers "runClientUiTest -PuitestBackend=vulkan `"-PuitestTags=$($config.VulkanTags)`"")) }
  $requirements.Add('T4 also: the jar''s META-INF/neoforge.mods.toml (versions, mantle_range), the client-log greps (COMMANDS.md), a PNG sample review' + $(if ($vulkan) { '; the Vulkan slice (render code changed)' } else { '' }))
  $batteryArgs.Add('-Tier 4'); if ($vulkan) { $batteryArgs.Add('-Vulkan') }
} else {
  if ($keys.Contains('datagen')) {
    $commands.Add((Format-Gradle $Repo 'runData'))
    if ($hasServerData) { $commands.Add((Format-Gradle $Repo 'runServerData')) }
    $commands.Add("pwsh -NoProfile -File `"$(Join-Path (Split-Path $PSScriptRoot -Parent) 'verify-generated\Test-GeneratedUnchanged.ps1')`" -Repo `"$Repo`"")
  }
  if ($keys.Contains('gametest')) { $commands.Add((Format-Gradle $Tinkers 'runGameTestServer')) }
  if ($keys.Contains('uitestChanged')) {
    $commands.Add((Format-Gradle $Tinkers 'runClientUiTest "-PuitestOnly=<changed scenario ids>"') + '   # alone, twice')
    if ($uitestTagsSupported) {
      $commands.Add((Format-Gradle $Tinkers 'runClientUiTest "-PuitestTags=<their tags>"') + '   # inside their tag slice, twice')
    } else {
      $commands.Add((Format-Gradle $Tinkers 'runClientUiTest "-PuitestOnly=<changed scenario ids>,<id tokens of the scenarios of their area>"') + '   # their slice as id tokens (no uitest tags on this line), twice')
    }
    $requirements.Add("changed uitest files: $($uitestFolders -join ', ')")
  }
  if ($keys.Contains('uitestFramework')) { foreach ($t in 'suite', 'smoke') { if (-not $uitestTags.Contains($t)) { $uitestTags.Add($t) } } }
  if ($keys.Contains('uitestRender')) { if (-not $uitestTags.Contains('render')) { $uitestTags.Add('render') } }
  if ($keys.Contains('uitestArea')) { foreach ($t in $areaTags) { if (-not $uitestTags.Contains($t)) { $uitestTags.Add($t) } } }
  if ($recipesChanged -and -not $uitestTags.Contains('jei')) { $uitestTags.Add('jei') }
  if ($uitestTags.Count -gt 0) {
    if ($uitestTagsSupported) {
      $commands.Add((Format-Gradle $Tinkers "runClientUiTest `"-PuitestTags=$($uitestTags -join ',')`""))
    } else {
      $commands.Add((Format-Gradle $Tinkers "runClientUiTest `"-PuitestOnly=<id tokens of the $($uitestTags -join ',') scenarios>`"") + '   # no uitest tags on this line')
    }
    if ($keys.Contains('uitestRender')) { $requirements.Add('assets changed: also run the scenarios of the feature (-PuitestOnly=<feature id tokens>)') }
    if ($needTokens) { $requirements.Add('tools/modifiers changed: also run the id tokens of the feature (-PuitestOnly=<tokens>, e.g. use_model_,_pose,zoom_,scope_)') }
  }
  if ($keys.Contains('jarCheck')) { $requirements.Add('version bump: read META-INF/neoforge.mods.toml inside build\libs\*.jar (Invoke-Battery prints it)') }
  if ($keys.Contains('selfTest')) {
    $folders = @($entries | Where-Object { $_.Class -eq 'TOOLING' -and $_.Path -like 'scripts/*' } | ForEach-Object { ($_.Path -split '/')[0..1] -join '/' } | Sort-Object -Unique)
    foreach ($f in $folders) {
      foreach ($t in @(Get-ChildItem -LiteralPath (Join-Path $Repo $f) -Filter 'Test-*.ps1' -ErrorAction SilentlyContinue)) {
        $commands.Add("pwsh -NoProfile -File `"$($t.FullName)`"")
      }
    }
  }
  if ($tier -ge 1) {
    $batteryArgs.Add("-Tier $tier")
    if ($tier -eq 2 -and $keys.Contains('gametest')) { $batteryArgs.Add('-GameTest') }
    if ($tier -eq 2 -and $keys.Contains('datagen')) { $batteryArgs.Add('-Datagen') }
    $onlyParts = New-Object System.Collections.Generic.List[string]
    if ($keys.Contains('uitestChanged')) { $onlyParts.Add('<changed scenario ids>') }
    if ($uitestTagsSupported) {
      $tagList = @($uitestTags | Where-Object { -not ($tier -eq 3 -and $_ -eq 'smoke') })
      if ($tagList.Count -gt 0) { $batteryArgs.Add("-Tags $($tagList -join ',')") }
    } elseif ($uitestTags.Count -gt 0) {
      $onlyParts.Add("<id tokens of the $($uitestTags -join ',') scenarios>")
    }
    if ($onlyParts.Count -gt 0) { $batteryArgs.Add("-Only $($onlyParts -join ',')") }
  }
}
if (-not $uitestTagsSupported -and ($uitestTags.Count -gt 0 -or $keys.Contains('uitestChanged'))) {
  $notes.Add("this line (MC $mcVersion) has no uitest tags (UiTestTags and -PuitestTags are 26.1.2+): -PuitestTags would be ignored and run the whole suite, so each slice is given as -PuitestOnly id tokens (Invoke-Battery -Only)")
}
$battery = if ($batteryArgs.Count -gt 0) {
  "pwsh -NoProfile -File `"$(Join-Path (Split-Path $PSScriptRoot -Parent) 'battery\Invoke-Battery.ps1')`" -Repo `"$Repo`" $($batteryArgs -join ' ')"
} else { '' }

# --- output ------------------------------------------------------------------------------------------------------------------
$summary = [ordered]@{
  repo = $Repo; layout = $layout; minecraft = $mcVersion; range = "$fromSha..$toSha"
  tier = [int]$tier; label = $tierLabel; kinds = $kinds; carryForward = $carry; carryForwardBlockedBy = @($blocking)
  classes = @($classNames | ForEach-Object { $n = $_; [ordered]@{ name = $n; tier = [int]($entries | Where-Object { $_.Class -eq $n } | Select-Object -First 1).Tier; paths = @($entries | Where-Object { $_.Class -eq $n } | ForEach-Object { $_.Path }) } })
  uitestTags = @($uitestTags); uitestTagsSupported = $uitestTagsSupported; requirements = @($requirements); commands = @($commands); battery = $battery; notes = @($notes)
}

if ($Json) {
  $summary | ConvertTo-Json -Depth 6
  exit ([int]$tier)
}

$short = "$($fromSha.Substring(0, 10))..$($toSha.Substring(0, 10))"
Write-Host "Range:  $short ($($paths.Count) changed path(s)) in $Repo [$layout, MC $mcVersion]"
Write-Host ("Tier:   $tierLabel" + $(if ($kinds.Count) { " ($($kinds -join ', '))" } else { '' }) + "   [exit $tier]")
Write-Host 'Classes:'
foreach ($n in $classNames) {
  $items = @($entries | Where-Object { $_.Class -eq $n })
  Write-Host ("  {0,-11} {1,-5} {2,4} file(s)  e.g. {3}" -f $n, $items[0].Label, $items.Count, $items[0].Path)
}
if ($carry) {
  Write-Host 'Carry-forward after a green T4: yes (only DOC/VERSION/UNIT/GAMETEST/UITEST/identical DATAGEN or unshipped files)'
} else {
  Write-Host "Carry-forward after a green T4: no ($($blocking -join ', ')) => a new T4 before a tag"
}
if ($uitestTags.Count -gt 0) { Write-Host "uitest slice: $($uitestTags -join ',')" }
Write-Host 'Requirements:'
foreach ($r in $requirements) { Write-Host "  - $r" }
if ($commands.Count -gt 0) {
  Write-Host 'Commands:'
  foreach ($c in $commands) { Write-Host "  $c" }
} else {
  Write-Host 'Commands: none (T0)'
}
if ($battery) { Write-Host "Battery:  $battery" }
foreach ($n in $notes) { Write-Host "note: $n" }
exit ([int]$tier)
