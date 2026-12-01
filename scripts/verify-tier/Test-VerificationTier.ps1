<#
.SYNOPSIS
  Self-test of Get-VerificationTier.ps1 against throwaway git repos (a Tinkers-like and a Mantle-like one) in the temp folder.

.DESCRIPTION
  Each case commits a change on top of a base commit and runs the classifier on base..HEAD in a child pwsh (real exit codes,
  -Json output), then checks the exit code (= tier) and selected fields. Exits 0 when every case passes, 1 otherwise.
#>
$ErrorActionPreference = 'Stop'

$classifier = Join-Path $PSScriptRoot 'Get-VerificationTier.ps1'
$shell = (Get-Process -Id $PID).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ("verify-tier-selftest-" + [Guid]::NewGuid().ToString('N'))
$tinkers = Join-Path $root 'tinkers'
$mantle = Join-Path $root 'repo'
$tinkers121 = Join-Path $root 'tinkers121'
$T = 'src/main/java/slimeknights/tconstruct'
$M = 'src/main/java/slimeknights/mantle'

function Invoke-Git([string]$dir) {
  & git -C $dir @args 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "git $args failed in $dir" }
}

function Set-File([string]$dir, [string]$relative, [string]$content) {
  $path = Join-Path $dir $relative
  New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
  Set-Content -LiteralPath $path -Value $content -NoNewline
}

function New-Repo([string]$dir, [hashtable]$files) {
  New-Item -ItemType Directory -Force $dir | Out-Null
  Invoke-Git $dir init --quiet
  Invoke-Git $dir config user.email selftest@example.invalid
  Invoke-Git $dir config user.name selftest
  Invoke-Git $dir config core.autocrlf false
  foreach ($k in $files.Keys) { Set-File $dir $k $files[$k] }
  Invoke-Git $dir add -A
  Invoke-Git $dir commit --quiet -m base
  Invoke-Git $dir tag base
}

# one case = a commit on a fresh branch from base with the given files (path -> content), classified as base..HEAD
function New-Case([string]$dir, [hashtable]$files) {
  Invoke-Git $dir checkout --quiet -B case base
  foreach ($k in $files.Keys) { Set-File $dir $k $files[$k] }
  Invoke-Git $dir add -A
  Invoke-Git $dir commit --quiet -m case
}

$failures = 0
function Test-Case([string]$name, [string]$dir, [hashtable]$files, [int]$expected, [scriptblock]$check = $null, [string[]]$extra = @(), [string]$range = 'base..HEAD') {
  if ($files) { New-Case $dir $files }
  $out = & $shell -NoProfile -NonInteractive -File $classifier -Repo $dir -Range $range -Json @extra 2>&1
  $code = $LASTEXITCODE
  $ok = $code -eq $expected
  $why = "expected exit $expected, got $code"
  if ($ok -and $check) {
    try {
      $r = ($out | Out-String) | ConvertFrom-Json
      $result = & $check $r
      if ($result -ne $true) { $ok = $false; $why = "check failed: $result" }
    } catch { $ok = $false; $why = "check threw: $_" }
  }
  if ($ok) { Write-Host "PASS  $name (exit $code)" } else {
    Write-Host "FAIL  ${name}: $why"
    $out | Select-Object -First 30 | ForEach-Object { Write-Host "      $_" }
    $script:failures++
  }
}

# a client-loaded scenario class kept inert by its guard (the shape of TinkerUiTestScenarios#clientSetup)
function Get-Scenarios([string]$setup = "    if (!UiTestScenarios.isActive()) {`n      return;`n    }`n    register();", [string]$body = '    int settle = 5;', [string]$extra = '') {
  return "@EventBusSubscriber(modid = `"tconstruct`", value = Dist.CLIENT)`npublic class TinkerUiTestScenarios {`n  @SubscribeEvent`n  static void clientSetup(FMLClientSetupEvent event) {`n$setup`n  }`n`n  static void scenarioBody() {`n$body`n  }`n$extra}`n"
}

try {
  New-Repo $tinkers @{
    'gradle.properties' = "mod_version=1.0.0`nminecraft_version=26.2`nneoforge_version=26.2.0.95`nmantle_version=1.0`nmantle_range=[1.0,)`n"
    'README.md' = 'readme'
    'build.gradle' = "runs {`n  data {`n    runType 'clientData'`n  }`n  serverData {`n    runType 'serverData'`n  }`n  clientUiTest {`n    if (project.hasProperty('uitestTags')) {`n      systemProperty 'mantle.uitest.tags', project.property('uitestTags')`n    }`n  }`n}`n"
    "$T/TConstruct.java" = 'class TConstruct {}'
    "$T/client/uitest/TinkerUiTestScenarios.java" = (Get-Scenarios)
    "$T/gametest/FooGameTests.java" = "public class FooGameTests {`n  static void test() {`n    int x = 1;`n  }`n}`n"
  }
  New-Repo $mantle @{
    'gradle.properties' = "mod_version=1.0.0`nminecraft_version=1.21.11`n"
    "$M/Mantle.java" = 'class Mantle {}'
  }
  # a 1.21.1 Tinkers line: its build passes -PuitestOnly only (no uitest tags before 26.1.2) and has one data run
  New-Repo $tinkers121 @{
    'gradle.properties' = "mod_version=1.0.0`nminecraft_version=1.21.1`n"
    'build.gradle' = "runs {`n  data {`n    arguments.addAll '--all'`n  }`n  clientUiTest {`n    if (project.hasProperty('uitestOnly')) {`n      systemProperty 'mantle.uitest.only', project.property('uitestOnly')`n    }`n  }`n}`n"
    "$T/TConstruct.java" = 'class TConstruct {}'
  }

  # --- T0 ---
  Test-Case 'docs only => T0' $tinkers @{ 'docs/a.md' = 'x'; 'CHANGES.md' = 'x'; 'changelog.txt' = 'x' } 0 { param($r) if ($r.carryForward -and $r.commands.Count -eq 0) { $true } else { 'carry/commands' } }
  Test-Case 'scripts => T0 tooling, self-test command' $tinkers @{ 'scripts/tool/Test-Tool.ps1' = 'x' } 0 { param($r) if (($r.commands -join ' ') -match 'Test-Tool\.ps1') { $true } else { 'no self-test command' } }
  Test-Case 'datagen cache only => T0' $tinkers @{ 'src/generated/resources/.cache/abc' = 'x' } 0

  # --- T1 ---
  Test-Case 'unit test => T1, carry-forward' $tinkers @{ 'src/test/java/FooTest.java' = 'x' } 1 { param($r) if ($r.carryForward) { $true } else { 'not carried' } }
  Test-Case 'mod_version bump => T1 VERSION' $tinkers @{ 'gradle.properties' = "mod_version=1.0.1`nminecraft_version=26.2`nneoforge_version=26.2.0.95`nmantle_version=1.0`nmantle_range=[1.0,)`n" } 1 { param($r) if ($r.classes[0].name -eq 'VERSION' -and $r.carryForward) { $true } else { $r.classes[0].name } }
  Test-Case 'mantle_range + comment => T1 VERSION' $tinkers @{ 'gradle.properties' = "# comment`nmod_version=1.0.0`nminecraft_version=26.2`nneoforge_version=26.2.0.95`nmantle_version=1.0`nmantle_range=[1.1,)`n" } 1
  Test-Case 'neoforge_version bump => T4 CROSS' $tinkers @{ 'gradle.properties' = "mod_version=1.0.1`nminecraft_version=26.2`nneoforge_version=26.2.0.96`nmantle_version=1.0`nmantle_range=[1.0,)`n" } 4 { param($r) if ($r.classes[0].name -eq 'CROSS' -and -not $r.carryForward) { $true } else { $r.classes[0].name } }

  # --- T2 ---
  Test-Case 'gametest => T2 GAMETEST, full gametest' $tinkers @{ "$T/gametest/FooGameTests.java" = 'x' } 2 { param($r) if (($r.commands -join ' ') -match 'runGameTestServer' -and $r.carryForward) { $true } else { 'no gametest' } }
  Test-Case 'Tinkers uitest scenario => T2 UITEST, carry-forward' $tinkers @{ "$T/client/uitest/FooScenarios.java" = 'x' } 2 { param($r) if ($r.classes[0].name -eq 'UITEST' -and $r.carryForward) { $true } else { $r.classes[0].name } }
  Test-Case 'uitest world zip => T2 UITEST' $tinkers @{ 'src/uitest/uitest-world.zip' = 'x' } 2
  # guard lines in client-loaded test code (F2 of the phase 2+4 review)
  $S = "$T/client/uitest/TinkerUiTestScenarios.java"
  Test-Case 'uitest: scenario body + its own tick poller => stays UITEST, carry-forward' $tinkers @{ $S = (Get-Scenarios -body "    int settle = 6;`n    NeoForge.EVENT_BUS.addListener(ClientTickEvent.Post.class, poller);") } 2 { param($r) if ($r.classes[0].name -eq 'UITEST' -and $r.carryForward -and -not (($r.notes -join ' ') -match 'promoted')) { $true } else { "$($r.classes[0].name) $($r.notes)" } }
  Test-Case 'uitest: the isActive() guard removed => CROSS T4 + note' $tinkers @{ $S = (Get-Scenarios -setup '    register();') } 4 { param($r) if ($r.classes[0].name -eq 'CROSS' -and -not $r.carryForward -and ($r.notes -join ' ') -match 'TinkerUiTestScenarios\.java \(UITEST\).*isActive\(\).*promoted to CROSS') { $true } else { "$($r.classes[0].name) $($r.notes)" } }
  Test-Case 'uitest: an unguarded @SubscribeEvent added => CROSS T4' $tinkers @{ $S = (Get-Scenarios -extra "`n  @SubscribeEvent`n  static void onTick(ClientTickEvent.Post event) {`n    poke();`n  }`n") } 4 { param($r) if ($r.classes[0].name -eq 'CROSS' -and ($r.notes -join ' ') -match '@SubscribeEvent') { $true } else { "$($r.classes[0].name) $($r.notes)" } }
  Test-Case 'uitest: a static initializer added => CROSS T4' $tinkers @{ $S = (Get-Scenarios -extra "`n  static {`n    poke();`n  }`n") } 4
  Test-Case 'gametest: an @EventBusSubscriber added => CROSS T4' $tinkers @{ "$T/gametest/FooGameTests.java" = "@EventBusSubscriber(modid = `"tconstruct`")`npublic class FooGameTests {`n  static void test() {`n    int x = 1;`n  }`n}`n" } 4 { param($r) if ($r.classes[0].name -eq 'CROSS') { $true } else { $r.classes[0].name } }
  Test-Case 'gametest: a test body edited => stays GAMETEST' $tinkers @{ "$T/gametest/FooGameTests.java" = "public class FooGameTests {`n  static void test() {`n    int x = 2;`n  }`n}`n" } 2 { param($r) if ($r.classes[0].name -eq 'GAMETEST' -and $r.carryForward) { $true } else { $r.classes[0].name } }
  Test-Case 'provider => T2 DATAGEN, no carry-forward' $tinkers @{ "$T/tools/data/FooProvider.java" = 'x' } 2 { param($r) if ($r.classes[0].name -eq 'DATAGEN' -and -not $r.carryForward -and (($r.commands -join ' ') -match 'runServerData')) { $true } else { 'datagen fields' } }
  Test-Case 'provider -DatagenIdentical => T1, carry-forward' $tinkers $null 1 { param($r) if ($r.carryForward -and -not (($r.commands -join ' ') -match 'runData')) { $true } else { 'identical fields' } } @('-DatagenIdentical')
  Test-Case 'library provider => unit test requirement' $tinkers @{ "$T/library/data/AbstractFooProvider.java" = 'x' } 2 { param($r) if (($r.requirements -join ' ') -match 'public provider API') { $true } else { 'no API note' } }
  Test-Case 'generated assets => T2/T3 render slice' $tinkers @{ 'src/generated/resources/assets/tconstruct/models/item/a.json' = 'x' } 2 { param($r) if ($r.label -eq 'T2/T3' -and ($r.uitestTags -contains 'render')) { $true } else { "$($r.label) $($r.uitestTags)" } }
  Test-Case 'generated recipe => T2/T3 gametest + jei' $tinkers @{ 'src/generated/resources/data/tconstruct/recipe/a.json' = 'x' } 2 { param($r) if (($r.uitestTags -contains 'jei') -and (($r.commands -join ' ') -match 'runGameTestServer')) { $true } else { 'jei/gametest' } }

  # --- T3 ---
  Test-Case 'client data generator => RUNTIME (not DATAGEN)' $tinkers @{ "$T/library/client/data/MaterialPartTextureGenerator.java" = 'x' } 3
  Test-Case 'VillagerTradeProvider => RUNTIME (read by a gametest)' $tinkers @{ "$T/world/data/VillagerTradeProvider.java" = 'x' } 3
  Test-Case 'non-provider in a data package => RUNTIME' $tinkers @{ "$T/tools/data/ModifierIds.java" = 'x' } 3
  Test-Case 'smeltery => T3 fluid,smoke' $tinkers @{ "$T/smeltery/block/Foo.java" = 'x' } 3 { param($r) if ((($r.uitestTags | Sort-Object) -join ',') -eq 'fluid,smoke') { $true } else { $r.uitestTags -join ',' } }
  Test-Case 'tools => T3 render,armor,smoke' $tinkers @{ "$T/tools/item/Foo.java" = 'x' } 3 { param($r) if ((($r.uitestTags | Sort-Object) -join ',') -eq 'armor,render,smoke') { $true } else { $r.uitestTags -join ',' } }
  Test-Case 'unmapped runtime => smoke + note' $tinkers @{ "$T/library/recipe/Foo.java" = 'x' } 3 { param($r) if (($r.uitestTags -join ',') -eq 'smoke' -and ($r.notes -join ' ') -match 'no area entry') { $true } else { 'slice/note' } }
  Test-Case 'comment-only java edit is RUNTIME by path' $tinkers @{ "$T/tables/Foo.java" = '// only a comment' } 3 { param($r) if ($r.uitestTags -contains 'station') { $true } else { $r.uitestTags -join ',' } }
  Test-Case 'docs + runtime range => highest tier' $tinkers @{ 'docs/x.md' = 'x'; "$T/fluids/Foo.java" = 'x' } 3

  # --- T4 ---
  Test-Case 'mixin => T4' $tinkers @{ "$T/mixin/FooMixin.java" = 'x' } 4
  Test-Case 'mixins.json at the resources root => T4' $tinkers @{ 'src/main/resources/tconstruct.mixins.json' = 'x' } 4
  Test-Case 'META-INF => T4' $tinkers @{ 'src/main/resources/META-INF/accesstransformer.cfg' = 'x' } 4
  Test-Case 'module holder => T4' $tinkers @{ "$T/tools/TinkerTools.java" = 'x' } 4
  Test-Case 'TinkerGameTestRegistration (inert switch) => T4' $tinkers @{ "$T/gametest/TinkerGameTestRegistration.java" = 'x' } 4
  Test-Case 'gametest annotation class stays GAMETEST' $tinkers @{ "$T/gametest/TinkerGameTest.java" = 'x' } 2
  Test-Case 'CROSS is checked first (network under gametest)' $tinkers @{ "$T/gametest/network/FooPacket.java" = 'x' } 4
  Test-Case 'build.gradle => T4 with full uitest + Vulkan when client changed' $tinkers @{ 'build.gradle' = 'x'; "$T/library/client/Foo.java" = 'x' } 4 { param($r) $c = $r.commands -join "`n"; if ($c -match 'runClientUiTest\s*$' -or $c -match 'runClientUiTest(\r?\n|$)') { if ($c -match 'uitestBackend=vulkan') { $true } else { 'no vulkan' } } else { 'no full uitest' } }
  Test-Case 'unknown path => T4' $tinkers @{ 'weird.bin' = 'x' } 4 { param($r) if ($r.classes[0].name -eq 'UNKNOWN') { $true } else { $r.classes[0].name } }

  # --- Mantle layout ---
  Test-Case 'Mantle uitest framework => T2, not carried, Tinkers build + suite,smoke' $mantle @{ "$M/client/uitest/UiTestSuite.java" = 'x' } 2 { param($r) $c = $r.commands -join "`n"; if (-not $r.carryForward -and ($r.uitestTags -join ',') -eq 'suite,smoke' -and $c -match [regex]::Escape("$tinkers\gradlew.bat")) { $true } else { 'fields' } }
  Test-Case 'Mantle UiTestScenarios (inert switch) => T4' $mantle @{ "$M/client/uitest/UiTestScenarios.java" = 'x' } 4
  Test-Case 'Mantle uitest framework: a @SubscribeEvent added => CROSS T4' $mantle @{ "$M/client/uitest/UiTestSuite.java" = "public class UiTestSuite {`n  @SubscribeEvent`n  static void onTick(ClientTickEvent.Post event) {}`n}`n" } 4 { param($r) if ($r.classes[0].name -eq 'CROSS') { $true } else { $r.classes[0].name } }
  Test-Case 'Mantle ClientEvents => T4' $mantle @{ "$M/client/ClientEvents.java" = 'x' } 4
  Test-Case 'Mantle book => T3 book,smoke' $mantle @{ "$M/client/book/Foo.java" = 'x' } 3 { param($r) if ((($r.uitestTags | Sort-Object) -join ',') -eq 'book,smoke') { $true } else { $r.uitestTags -join ',' } }
  Test-Case 'Mantle datagen provider => DATAGEN' $mantle @{ "$M/datagen/MantleFooProvider.java" = 'x' } 2 { param($r) if ($r.classes[0].name -eq 'DATAGEN') { $true } else { $r.classes[0].name } }
  Test-Case 'Mantle datagen MantleTags => RUNTIME' $mantle @{ "$M/datagen/MantleTags.java" = 'x' } 3
  Test-Case 'Mantle data runtime class => RUNTIME' $mantle @{ "$M/data/loadable/Foo.java" = 'x' } 3
  Test-Case 'Mantle GenericDataProvider => DATAGEN' $mantle @{ "$M/data/GenericDataProvider.java" = 'x' } 2
  Test-Case 'Mantle 1.21.x line => Java 21 in commands' $mantle @{ 'src/test/java/A.java' = 'x' } 1 { param($r) if (($r.commands -join ' ') -match 'temurin21') { $true } else { 'not java 21' } }

  # --- lines without uitest tags (1.21.x): slices as -PuitestOnly / -Only, never -PuitestTags / -Tags ---
  Test-Case '26.2 line (build passes mantle.uitest.tags): -PuitestTags and -Tags' $tinkers @{ "$T/smeltery/Foo.java" = 'x' } 3 { param($r) if ($r.uitestTagsSupported -and (($r.commands -join ' ') -match '-PuitestTags=fluid,smoke') -and $r.battery -match '-Tags fluid') { $true } else { "$($r.uitestTagsSupported) $($r.battery)" } }
  Test-Case '1.21.x line, runtime: slice as -PuitestOnly id tokens, -Only in the battery, note' $tinkers121 @{ "$T/smeltery/Foo.java" = 'x' } 3 { param($r) $c = $r.commands -join "`n"; if (-not $r.uitestTagsSupported -and $c -notmatch 'PuitestTags' -and $c -match '-PuitestOnly=<id tokens of the fluid,smoke scenarios>' -and $r.battery -notmatch '-Tags' -and $r.battery -match '-Only <id tokens of the fluid,smoke scenarios>' -and ($r.notes -join ' ') -match 'no uitest tags') { $true } else { "$($r.uitestTagsSupported) | $c | $($r.battery)" } }
  Test-Case '1.21.x line, changed scenario: alone + slice both as -PuitestOnly' $tinkers121 @{ "$T/client/uitest/FooScenarios.java" = 'x' } 2 { param($r) $c = $r.commands -join "`n"; if ($c -notmatch 'PuitestTags' -and $c -match '-PuitestOnly=<changed scenario ids>,<id tokens of the scenarios of their area>' -and $r.battery -match '-Only <changed scenario ids>' -and $r.battery -notmatch '-Tags') { $true } else { "$c | $($r.battery)" } }
  Test-Case 'Mantle 1.21.x without a Tinkers build.gradle: the MC version decides (no tags)' $mantle @{ "$M/client/book/Foo.java" = 'x' } 3 { param($r) if (-not $r.uitestTagsSupported -and $r.battery -match '-Only <id tokens of the book,smoke scenarios>' -and $r.battery -notmatch '-Tags') { $true } else { "$($r.uitestTagsSupported) $($r.battery)" } } @('-Tinkers', (Join-Path $root 'no-tinkers'))

  # --- runServerData only where the build declares a serverData run (not on 1.21.1) ---
  Test-Case '1.21.1 line, provider: runData without runServerData, note' $tinkers121 @{ "$T/tools/data/FooProvider.java" = 'x' } 2 { param($r) $c = $r.commands -join "`n"; if ($c -match ' runData' -and $c -notmatch 'runServerData' -and ($r.notes -join ' ') -match 'no runServerData task') { $true } else { "$c | $($r.notes)" } }
  Test-Case '1.21.1 line, T4: runData without runServerData' $tinkers121 @{ 'build.gradle' = "runs {`n  data {`n  }`n}`n" } 4 { param($r) $c = $r.commands -join "`n"; if ($c -match ' runData' -and $c -notmatch 'runServerData') { $true } else { $c } }
  Test-Case 'serverData run declared: runServerData kept' $tinkers @{ "$T/tools/data/BarProvider.java" = 'x' } 2 { param($r) $c = $r.commands -join "`n"; if ($c -match 'runServerData' -and ($r.notes -join ' ') -notmatch 'no runServerData') { $true } else { $c } }

  # --- range forms and usage errors ---
  New-Case $tinkers @{ 'src/test/java/BarTest.java' = 'x' }
  Test-Case 'single commit range (C = C^..C)' $tinkers $null 1 $null @() 'HEAD'
  Test-Case 'empty range => T0' $tinkers $null 0 $null @() 'HEAD..HEAD'
  Test-Case 'unknown revision => exit 10' $tinkers $null 10 $null @() 'nope..HEAD'
  Test-Case 'three-dot range => exit 10' $tinkers $null 10 $null @() 'base...HEAD'
  $out = & $shell -NoProfile -NonInteractive -File $classifier -Repo (Join-Path $root 'missing') -Range 'HEAD' 2>&1
  if ($LASTEXITCODE -eq 10) { Write-Host 'PASS  missing repo => exit 10' } else { Write-Host "FAIL  missing repo: exit $LASTEXITCODE"; $failures++ }

  # text report (no -Json) prints the tier line
  New-Case $tinkers @{ "$T/smeltery/Foo.java" = 'x' }
  $text = & $shell -NoProfile -NonInteractive -File $classifier -Repo $tinkers -Range 'base..HEAD' 2>&1 | Out-String
  if ($LASTEXITCODE -eq 3 -and $text -match 'Tier:\s+T3' -and $text -match 'Invoke-Battery\.ps1.*-Tier 3 -Tags fluid') { Write-Host 'PASS  text report' } else { Write-Host "FAIL  text report (exit $LASTEXITCODE)"; Write-Host $text; $failures++ }
} finally {
  Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures -gt 0) {
  Write-Host "$failures self-test case(s) failed"
  exit 1
}
Write-Host 'All self-test cases passed'
exit 0
