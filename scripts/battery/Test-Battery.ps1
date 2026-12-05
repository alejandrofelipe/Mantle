<#
.SYNOPSIS
  Self-test of Invoke-Battery.ps1 and Battery.psm1: parsers on the fixture files, -DryRun plans, the shared asset index guard
  (uitest lock, fatal client signatures, JVM filters, DownloadAssets discovery, watchdog), and full runs against a fake checkout
  pair whose gradlew.bat only copies fixture outputs (no Gradle, no game; a java.exe from JAVA_HOME or PATH stands in for a
  stuck client in the watchdog runs, which are skipped without one).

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
  # shader errors: the 26.3 messages (synthetic lines, exact text of PipelineBuilder / GlPipelineRecompiler / ShaderManager), one log each
  $shaderLog = Join-Path $root 'shader\latest.log'
  New-Item -ItemType Directory -Force (Split-Path $shaderLog) | Out-Null
  $shaderHits = [ordered]@{
    'pipeline' = "[05dez.2026 19:48:01.000] [Render thread/ERROR] [com.mojang.renderpearl.frontend.shaders.PipelineBuilder/]: Couldn't compile pipeline (mantle:pipeline/block_entity_emissive): "
    'program' = "[05dez.2026 19:48:01.000] [Render thread/ERROR] [com.mojang.renderpearl.backend.opengl.GlPipelineRecompiler/]: Couldn't compile program for pipeline mantle:pipeline/block_entity_emissive"
    'stage' = "[05dez.2026 19:48:01.000] [Render thread/ERROR] [com.mojang.renderpearl.backend.opengl.GlPipelineRecompiler/]: Couldn't compile fragment shader for pipeline (mantle:pipeline/block_entity_emissive): 0:12(3): error: syntax error"
    'source' = "[05dez.2026 19:48:01.000] [Render thread/ERROR] [com.mojang.renderpearl.frontend.shaders.PipelineBuilder/]: Couldn't find source for VERTEX shader (mantle:core/block_entity_emissive)"
    'optional' = "[05dez.2026 19:48:01.000] [Render thread/WARN] [net.minecraft.client.renderer.ShaderManager/]: Failed to load optional shader programs:"
    'pre-26.3 pattern kept' = '[27jun.2026 21:31:41.275] [Render thread/ERROR] [net.minecraft.client.renderer.ShaderManager/]: Failed to compile shader rendertype_entity_translucent_emissive'
  }
  foreach ($k in $shaderHits.Keys) {
    Set-Content -LiteralPath $shaderLog -Value @('[05dez.2026 19:48:00.000] [Render thread/INFO] [Mantle/]: uitest: start', $shaderHits[$k], ' - mantle:pipeline/block_entity_emissive')
    $hits = @(Get-ClientLogHits (Get-ClientLogFindings $shaderLog)) -join ','
    Assert-True "client log checks: shader error ($k) counted once" ($hits -eq 'shader errors=1') $hits
  }
  # benign shader lines of real 26.2 / 26.3 client logs must not count
  Set-Content -LiteralPath $shaderLog -Value @(
    '[05dez.2026 19:47:59.302] [Render thread/INFO] [net.minecraft.client.Minecraft/]: Using graphics device extensions: GL_ARB_multi_draw_indirect, GL_ARB_shader_draw_parameters, GL_KHR_debug'
    '[05dez.2026 19:48:08.286] [Render thread/WARN] [net.minecraft.client.renderer.ShaderManager/]: Requested post effect does not exist: minecraft:end_of_frame'
    '[05dez.2026 19:47:58.403] [modloading-worker-0/DEBUG] [net.neoforged.fml.javafmlmod.AutomaticEventSubscriber/LOADING]: Subscribing method static void slimeknights.mantle.client.render.MantleShaders.registerPipelines(net.neoforged.neoforge.client.event.RegisterRenderPipelinesEvent) to the event bus of mod mantle'
    '[30nov.2026 19:44:17.151] [ForkJoinPool.commonPool-worker-6/DEBUG] [net.neoforged.fml.loading.moddiscovery.locators.GameLocator/]: Masking access to assets/minecraft/shaders/core/blit_screen.fsh since it''s from a different Minecraft distribution.'
    '[27jun.2026 21:31:41.275] [Render thread/WARN] [net.minecraft.client.renderer.ShaderInstance/]: Shader rendertype_entity_translucent_emissive could not find sampler named Sampler2 in the specified shader program.'
  )
  $hits = @(Get-ClientLogHits (Get-ClientLogFindings $shaderLog)) -join ','
  Assert-True 'client log checks: benign shader lines (extensions, missing post effect, pipeline registration, masked shader assets, missing sampler) not counted' ($hits -eq '') $hits

  $lock = Test-SessionLocked
  Assert-True 'lock probe returns a verdict' ($null -ne $lock -and $lock.Contains('locked') -and $lock.Contains('inputDesktop')) ($lock | ConvertTo-Json -Compress)

  # --- shared asset index guard: fatal client signatures ------------------------------------------------------------------------
  $sig = Find-ClientFatalSignature (Get-Content (Join-Path $fx 'uitest-asset-index.log'))
  Assert-True 'fatal signature: a missing asset object is found and marked as the asset index' ($sig -and $sig.signature -eq 'asset object missing' -and $sig.assetIndex -and $sig.line -match 'Failed to open pack') ($sig | ConvertTo-Json -Compress)
  $sig = Find-ClientFatalSignature (Get-Content (Join-Path $fx 'uitest-broken-mod-state.log'))
  Assert-True 'fatal signature: broken mod state without a missing asset object is not the asset index' ($sig -and $sig.signature -eq 'broken mod state' -and -not $sig.assetIndex) ($sig | ConvertTo-Json -Compress)
  $sig = Find-ClientFatalSignature @("[x] [resourceLoad/ERROR] [FMLModContainer/]: Exception caught during firing event: A command suggestion provider is already registered with the name 'mantle:registry'")
  Assert-True "fatal signature: mantle:registry registered twice" ($sig -and $sig.signature -eq 'mantle:registry registered twice') ($sig | ConvertTo-Json -Compress)
  $sig = Find-ClientFatalSignature @('[x] [Render thread/ERROR] [Minecraft/]: Failed to wait for future')
  Assert-True 'fatal signature: Failed to wait for future' ($sig -and $sig.signature -eq 'future wait failed') ($sig | ConvertTo-Json -Compress)
  Assert-True 'fatal signature: the clean client log does not trigger' ($null -eq (Find-ClientFatalSignature (Get-Content (Join-Path $fx 'uitest-latest-clean.log'))))
  Assert-True 'fatal signature: a red-but-running client log (FATAL task, duplicate sprite) does not trigger' ($null -eq (Find-ClientFatalSignature (Get-Content (Join-Path $fx 'uitest-latest.log'))))

  # --- shared asset index guard: DownloadAssets task discovery -------------------------------------------------------------------
  $dirs = @('neoFormJoined1.21.5-20250325.162830', '26.2-2', 'neoFormJoined26.2-2', 'neoFormJoined1.21.10-20251010.172816', 'neoFormJoined1.21.1-20240808.144430')
  Assert-True 'assets task: 26.2 from the build\neoForm folder names (stale folders of other lines ignored)' ((Get-DownloadAssetsTask $dirs '26.2') -eq 'neoFormJoined26.2-2DownloadAssets') (Get-DownloadAssetsTask $dirs '26.2')
  Assert-True 'assets task: 1.21.10 with a dated NeoForm suffix' ((Get-DownloadAssetsTask $dirs '1.21.10') -eq 'neoFormJoined1.21.10-20251010.172816DownloadAssets') (Get-DownloadAssetsTask $dirs '1.21.10')
  Assert-True 'assets task: 1.21.1 does not take 1.21.10' ((Get-DownloadAssetsTask @('neoFormJoined1.21.10-20251010.172816') '1.21.1') -eq $null)
  Assert-True 'assets task: the first matching candidate wins (callers sort newest first)' ((Get-DownloadAssetsTask @('neoFormJoined26.2-3', 'neoFormJoined26.2-2') '26.2') -eq 'neoFormJoined26.2-3DownloadAssets')
  $taskList = Get-Content (Join-Path $fx 'gradle-tasks-all.txt')
  Assert-True 'assets task: from a `gradlew tasks --all` listing (not ExtractNatives, not supplyRawJarFor...)' ((Get-DownloadAssetsTask $taskList '26.2') -eq 'neoFormJoined26.2-2DownloadAssets') (Get-DownloadAssetsTask $taskList '26.2')
  Assert-True 'assets task: a listing of another line => none' ($null -eq (Get-DownloadAssetsTask $taskList '1.21.8'))

  # --- shared asset index guard: other checkouts' JVMs and the client JVM ---------------------------------------------------------
  $pairFx = 'C:\dev\New Tinkers'
  # 200 = this battery: 201 cmd gradlew.bat -> 202 wrapper -> 203 single-use daemon -> 204 client (a pathing-jar classpath: no
  # pair path in its command line); 205 its conhost. 300 = another battery whose client 108 runs under cmd 301.
  $procs = @(
    [pscustomobject]@{ ProcessId = 101; ParentProcessId = 90; Name = 'java.exe'; CommandLine = '"C:\jdk\bin\java.exe" -classpath "C:\Users\x\DEV\nt-bp-1218\tinkers\gradle\wrapper\gradle-wrapper.jar" org.gradle.wrapper.GradleWrapperMain runData' }
    [pscustomobject]@{ ProcessId = 102; ParentProcessId = 101; Name = 'java.exe'; CommandLine = '"C:\jdk\bin\java.exe" -cp C:\gradle\lib org.gradle.launcher.daemon.bootstrap.GradleDaemon 9.2.1' }
    [pscustomobject]@{ ProcessId = 103; ParentProcessId = 91; Name = 'java.exe'; CommandLine = '"C:\jdk\bin\java.exe" -classpath "C:\dev\New Tinkers\tinkers\gradle\wrapper\gradle-wrapper.jar" org.gradle.wrapper.GradleWrapperMain build' }
    [pscustomobject]@{ ProcessId = 105; ParentProcessId = 92; Name = 'java.exe'; CommandLine = 'java.exe -jar C:\tools\some-language-server.jar' }
    [pscustomobject]@{ ProcessId = 106; ParentProcessId = 93; Name = 'cmd.exe'; CommandLine = 'C:\WINDOWS\system32\cmd.exe /c ""C:\Users\x\DEV\nt-bp-1215\tinkers\gradlew.bat" -p C:\Users\x\DEV\nt-bp-1215\tinkers build"' }
    [pscustomobject]@{ ProcessId = 109; ParentProcessId = 93; Name = 'cmd.exe'; CommandLine = 'cmd /c echo gradle build' }
    [pscustomobject]@{ ProcessId = 107; ParentProcessId = 94; Name = 'javaw.exe'; CommandLine = '"C:\jdk\bin\javaw.exe" -Djava.library.path=C:\Users\x\AppData\Roaming\PrismLauncher\instances\1.21.1\natives net.minecraft.client.main.Main' }
    [pscustomobject]@{ ProcessId = 301; ParentProcessId = 300; Name = 'cmd.exe'; CommandLine = 'C:\WINDOWS\system32\cmd.exe /c ""C:\Users\x\DEV\nt-bp-12110\tinkers\gradlew.bat" runClientUiTest"' }
    [pscustomobject]@{ ProcessId = 108; ParentProcessId = 301; Name = 'javaw.exe'; CommandLine = '"C:\jdk\bin\javaw.exe" -cp C:\Users\x\scoop\apps\gradle\current\.gradle\caches\neoforge.jar net.neoforged.devlaunch.Main C:\Users\x\DEV\nt-bp-12110\tinkers\run\clientUiTest' }
    [pscustomobject]@{ ProcessId = 201; ParentProcessId = 200; Name = 'cmd.exe'; CommandLine = 'C:\WINDOWS\system32\cmd.exe /c ""C:\dev\New Tinkers\tinkers\gradlew.bat" -p "C:\dev\New Tinkers\tinkers" runClientUiTest"' }
    [pscustomobject]@{ ProcessId = 202; ParentProcessId = 201; Name = 'java.exe'; CommandLine = '"C:\jdk\bin\java.exe" -classpath "C:\dev\New Tinkers\tinkers\gradle\wrapper\gradle-wrapper.jar" org.gradle.wrapper.GradleWrapperMain runClientUiTest' }
    [pscustomobject]@{ ProcessId = 203; ParentProcessId = 202; Name = 'java.exe'; CommandLine = '"C:\jdk\bin\java.exe" -cp C:\gradle\lib org.gradle.launcher.daemon.bootstrap.GradleDaemon 9.2.1' }
    [pscustomobject]@{ ProcessId = 204; ParentProcessId = 203; Name = 'java.exe'; CommandLine = '"C:\jdk\bin\java.exe" -cp C:\Users\x\AppData\Local\Temp\gradle-javaexec-classpath123.jar net.neoforged.devlaunch.Main' }
    [pscustomobject]@{ ProcessId = 205; ParentProcessId = 200; Name = 'conhost.exe'; CommandLine = '\??\C:\WINDOWS\system32\conhost.exe 0x4' }
  )
  $others = @(Get-OtherCheckoutJvms $pairFx $procs 200 | ForEach-Object { $_.ProcessId })
  Assert-True 'other-checkout JVMs: other worktrees'' wrapper/daemon/client and gradlew.bat cmd in; this pair, this battery''s tree, non-Gradle JVMs, other cmd and the Prism game out' (($others -join ',') -eq '101,102,106,301,108') ($others -join ',')
  Assert-True 'gradlew roots: the cmd running gradlew.bat under the battery, not its conhost' ((@(Get-GradlewRoots 200 $procs | ForEach-Object { $_.ProcessId }) -join ',') -eq '201')
  $clients = @(Select-ClientJvm 200 $procs | ForEach-Object { $_.ProcessId })
  Assert-True 'client JVM: the non-Gradle JVM under this battery''s gradlew tree, whatever its command line' (($clients -join ',') -eq '204') ($clients -join ',')
  $clients = @(Select-ClientJvm 999 $procs | ForEach-Object { $_.ProcessId })
  Assert-True 'client JVM: never another battery''s client' ($clients.Count -eq 0) ($clients -join ',')
  # two empty polls in a row are needed: a gradlew started between the lock check and the first poll is still seen
  $script:probe = @(@(), @($procs | Where-Object { $_.ProcessId -eq 106 }), @(), @())
  $script:probeN = 0
  $w = Wait-NoOtherCheckoutJvm $pairFx 30 1 60 1 { $i = [Math]::Min($script:probeN, $script:probe.Count - 1); $script:probeN++; ,$script:probe[$i] }
  Assert-True 'other-JVM wait: an empty poll is confirmed by a second one; a busy poll in between restarts it' (-not $w.timedOut -and $w.polls -eq 4) ($w | ConvertTo-Json -Compress)

  # --- shared asset index guard: the machine-wide uitest lock ---------------------------------------------------------------------
  $lockDir = Join-Path $root 'lock'
  $lockPath = Join-Path $lockDir 'uitest.lock'
  $env:NT_UITEST_LOCK = ''
  Assert-True 'lock path: default under LOCALAPPDATA\NewTinkers' ((Get-UitestLockPath) -eq (Join-Path $env:LOCALAPPDATA 'NewTinkers\uitest.lock')) (Get-UitestLockPath)
  $env:NT_UITEST_LOCK = $lockPath
  Assert-True 'lock path: NT_UITEST_LOCK overrides, a parameter overrides both' ((Get-UitestLockPath) -eq $lockPath -and (Get-UitestLockPath 'C:\x.lock') -eq 'C:\x.lock')
  $env:NT_UITEST_LOCK = ''
  Assert-True 'lock: none => Read returns null' ($null -eq (Read-UitestLock $lockPath))
  $e = Enter-UitestLock $lockPath 'C:\dev\pair\tinkers'
  $info = Read-UitestLock $lockPath
  Assert-True 'lock: acquire creates the folder and the file (owner PID, repo), state mine' ($e.acquired -and $info.state -eq 'mine' -and $info.pid -eq $PID -and $info.repo -eq 'C:\dev\pair\tinkers') ($info | ConvertTo-Json -Compress)
  Assert-True 'lock: acquiring again from the owner is allowed' ((Enter-UitestLock $lockPath 'C:\dev\pair\tinkers').acquired)
  Assert-True 'lock: release removes it' ((Exit-UitestLock $lockPath) -and -not (Test-Path $lockPath))
  $holder = Start-Process -FilePath cmd.exe -ArgumentList '/c', "ping -n 30 127.0.0.1 >nul & rem lock holder $root" -WindowStyle Hidden -PassThru
  try {
    Set-Content -LiteralPath $lockPath -Value (New-UitestLockContent $holder.Id 'C:\other\tinkers') -NoNewline
    $info = Read-UitestLock $lockPath
    $e = Enter-UitestLock $lockPath 'C:\dev\pair\tinkers'
    Assert-True 'lock: held by another live process => state other, not acquired, holder named' ($info.state -eq 'other' -and -not $e.acquired -and $e.holder.pid -eq $holder.Id) ($e | ConvertTo-Json -Compress -Depth 4)
    Assert-True 'lock: release by a non-owner leaves it' (-not (Exit-UitestLock $lockPath) -and (Test-Path $lockPath))
    $w = Wait-UitestLockFree $lockPath 2 1 60
    Assert-True 'lock: waiting while another process holds it times out' ($w.timedOut -and $w.waitedSeconds -ge 2) ($w | ConvertTo-Json -Compress)
    $w = Wait-UitestLockAcquired $lockPath 'C:\dev\pair\tinkers' 2 1 60
    Assert-True 'lock: acquiring while another process holds it times out' (-not $w.acquired -and $w.timedOut) ($w | ConvertTo-Json -Compress)
    $reused = (New-UitestLockContent $holder.Id 'C:\other\tinkers') -replace '"processStartTicks":\d+', '"processStartTicks":1'
    Set-Content -LiteralPath $lockPath -Value $reused -NoNewline
    Assert-True 'lock: a live PID with another start time (PID reused) is stale' ((Read-UitestLock $lockPath).state -eq 'stale') (Read-UitestLock $lockPath | ConvertTo-Json -Compress)
  } finally { Stop-Tree $holder.Id }
  # PID 4 (System) exists; Get-Process cannot read its start time without elevation, Win32_Process.CreationDate can. A lock left
  # by a dead battery whose PID now belongs to a system process (e.g. after a reboot) must be stale, not hold every battery
  Set-Content -LiteralPath $lockPath -Value '{"pid":4,"processStartTicks":1,"repo":"C:\\sys","startedAt":"2026-12-04T10:00:00"}' -NoNewline
  Assert-True 'lock: a recorded owner whose PID is now a system process => stale (CreationDate fallback / unreadable start)' ((Read-UitestLock $lockPath).state -eq 'stale') (Read-UitestLock $lockPath | ConvertTo-Json -Compress)
  $sys = & (Get-Module Battery) { Get-ProcessStart 4 }
  Assert-True 'process start: PID 4 has a start time through Win32_Process.CreationDate' ($null -ne $sys.ticks) ($sys | ConvertTo-Json -Compress)
  # no start ticks recorded (old lock format) and the PID runs: held
  Set-Content -LiteralPath $lockPath -Value '{"pid":4,"processStartTicks":null,"repo":"C:\\sys","startedAt":"2026-12-04T10:00:00"}' -NoNewline
  Assert-True 'lock: a live owner with no recorded start time => held (other)' ((Read-UitestLock $lockPath).state -eq 'other') (Read-UitestLock $lockPath | ConvertTo-Json -Compress)
  $dead = Start-Process -FilePath cmd.exe -ArgumentList '/c', 'exit 0' -WindowStyle Hidden -PassThru
  $dead.WaitForExit()
  Set-Content -LiteralPath $lockPath -Value ('{"pid":' + $dead.Id + ',"processStartTicks":null,"repo":"C:\\gone\\tinkers","startedAt":"2026-12-04T10:00:00"}') -NoNewline
  $info = Read-UitestLock $lockPath
  $w = Wait-UitestLockFree $lockPath 5 1 60
  Assert-True 'lock: a dead owner => stale; waiting on it returns at once' ($info.state -eq 'stale' -and $info.reason -match 'not running' -and -not $w.timedOut -and $w.waitedSeconds -lt 2 -and $w.stale) ($w | ConvertTo-Json -Compress)
  $e = Enter-UitestLock $lockPath 'C:\dev\pair\tinkers'
  Assert-True 'lock: a stale lock is taken over (reported) and becomes mine' ($e.acquired -and $e.takeover -and $e.takeover.repo -eq 'C:\gone\tinkers' -and (Read-UitestLock $lockPath).state -eq 'mine') ($e | ConvertTo-Json -Compress -Depth 4)
  Exit-UitestLock $lockPath | Out-Null
  Set-Content -LiteralPath $lockPath -Value '' -NoNewline
  Assert-True 'lock: an empty file just created (being written) counts as held' ((Read-UitestLock $lockPath).state -eq 'other')
  (Get-Item $lockPath).LastWriteTime = (Get-Date).AddMinutes(-5)
  Assert-True 'lock: an unreadable file older than 30 s is stale' ((Read-UitestLock $lockPath).state -eq 'stale')
  Remove-Item -LiteralPath $lockPath

  # --- shared asset index guard: the client log watchdog (no client to kill here: the pair folder has no process) ----------------
  $wlog = Join-Path $root 'watch\latest.log'
  New-Item -ItemType Directory -Force (Split-Path $wlog) | Out-Null
  Copy-Item (Join-Path $fx 'uitest-asset-index.log') $wlog
  (Get-Item $wlog).LastWriteTime = (Get-Date).AddMinutes(-10)
  $hit = Watch-ClientLog -LogFile $wlog -Since (Get-Date).AddMinutes(-1) -OwnerPid 2147483000 -PollSeconds 1 -TimeoutSeconds 3
  Assert-True 'watchdog: a client log older than the step (previous run) is not read' ($null -eq $hit) ($hit | ConvertTo-Json -Compress)
  $since = Get-Date
  Copy-Item (Join-Path $fx 'uitest-latest-clean.log') $wlog -Force
  $hit = Watch-ClientLog -LogFile $wlog -Since $since -OwnerPid 2147483000 -PollSeconds 1 -TimeoutSeconds 3
  Assert-True 'watchdog: a clean client log of this step => no hit' ($null -eq $hit) ($hit | ConvertTo-Json -Compress)
  $job = Start-ThreadJob -ArgumentList $wlog, (Join-Path $fx 'uitest-asset-index.log') -ScriptBlock { param($f, $src) Start-Sleep -Seconds 2; Add-Content -LiteralPath $f -Value (Get-Content -LiteralPath $src) }
  $hit = Watch-ClientLog -LogFile $wlog -Since $since -OwnerPid 2147483000 -PollSeconds 1 -TimeoutSeconds 15
  $job | Wait-Job | Remove-Job
  Assert-True 'watchdog: lines appended later are read; the hit names the signature, asset index, no client found' ($hit -and $hit.signature -eq 'asset object missing' -and $hit.assetIndex -and @($hit.killed).Count -eq 0) ($hit | ConvertTo-Json -Compress)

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
if "%3"=="tasks" goto tasks
echo %3| findstr /c:"DownloadAssets" >nul && goto assets
exit /b 0
:tasks
type "%BATTERY_FX%\gradle-tasks-all.txt"
exit /b 0
:assets
if not exist "%D%run" mkdir "%D%run"
echo %*>> "%D%run\assets-calls.txt"
if "%BATTERY_ASSETS_EXIT%"=="1" exit /b 1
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
if defined NT_UITEST_LOCK if exist "%NT_UITEST_LOCK%" type "%NT_UITEST_LOCK%" > "%D%run\lock-during-uitest.txt"
if "%BATTERY_UITEST%"=="crash" exit /b 1
if "%BATTERY_UITEST%"=="assetonce" if exist "%D%run\attempt1" goto uitestclean
if "%BATTERY_UITEST%"=="assetonce" goto uitesthang
if "%BATTERY_UITEST%"=="asset" goto uitesthang
if "%BATTERY_UITEST%"=="stuck" goto uitesthang
if "%BATTERY_UITEST%"=="stuckhang" goto uitesthang
if "%BATTERY_UITEST%"=="stuckping" goto uitesthang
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
:uitesthang
rem a client stuck on the error screen: the fatal lines, then a real JVM that only the watchdog stops (bounded: 60 s); its
rem command line holds no path of the pair (Sleep.java lives outside it, like a real client behind a pathing jar)
echo hang> "%D%run\attempt1"
set HANGLOG=uitest-asset-index.log
if "%BATTERY_UITEST%"=="stuck" set HANGLOG=uitest-broken-mod-state.log
if "%BATTERY_UITEST%"=="stuckhang" set HANGLOG=uitest-broken-mod-state.log
if "%BATTERY_UITEST%"=="stuckping" set HANGLOG=uitest-broken-mod-state.log
type "%BATTERY_FX%\%HANGLOG%" > "%D%run\clientUiTest\logs\latest.log"
rem stuckping: no JVM at all (nothing to kill: the watchdog stops the gradlew tree)
if "%BATTERY_UITEST%"=="stuckping" ping -n 60 127.0.0.1 >nul
if "%BATTERY_UITEST%"=="stuckping" exit /b 1
"%BATTERY_REALJAVA%" "%BATTERY_SLEEPJAVA%"
rem stuckhang: Gradle does not return after its client died (the watchdog stops the gradlew tree after the grace time)
if "%BATTERY_UITEST%"=="stuckhang" ping -n 60 127.0.0.1 >nul
exit /b 1
:uitestclean
type "%BATTERY_FX%\uitest-latest-clean.log" > "%D%run\clientUiTest\logs\latest.log"
goto uitestgreen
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
  # the children use a lock of their own (never the machine-wide one) and do not wait for other checkouts' JVMs (machine state)
  $childLock = Join-Path $root 'childlock\uitest.lock'
  $env:NT_UITEST_LOCK = $childLock

  function Invoke-Battery-Child([string[]]$a) {
    [string[]]$extra = if ($a -contains '-JvmWaitSeconds') { @() } else { @('-SkipJvmWait') }
    $out = & $shell -NoProfile -NonInteractive -File $battery @a -JavaHome $fakeJava @extra 2>&1 | Out-String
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

  # --- shared asset index guard in real runs: uitest lock, assets refresh, watchdog ----------------------------------------------
  function Reset-UitestMarks { foreach ($f in 'attempt1', 'assets-calls.txt', 'lock-during-uitest.txt') { Remove-Item -LiteralPath (Join-Path $tinkers "run\$f") -ErrorAction SilentlyContinue } }
  $env:BATTERY_UITEST = 'green'; $env:BATTERY_UILOG = 'clean'
  Reset-UitestMarks
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck', '-JvmWaitSeconds', '1', '-LockPollSeconds', '1')
  $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
  $u = $rec.steps[-1]
  $calls = @(Get-Content (Join-Path $tinkers 'run\assets-calls.txt') -ErrorAction SilentlyContinue)
  $during = Get-Content (Join-Path $tinkers 'run\lock-during-uitest.txt') -Raw -ErrorAction SilentlyContinue
  Assert-True 'uitest step: green, assets refreshed once with the task of the line (from `tasks --all`: no build\neoForm)' ($run.Code -eq 0 -and @($u.assets).Count -eq 1 -and $u.assets[0].task -eq 'neoFormJoined26.2-2DownloadAssets' -and $u.assets[0].exitCode -eq 0) $run.Out
  Assert-True 'uitest step: the refresh reruns the task with NeoGradle caching off' (@($calls).Count -eq 1 -and $calls[0] -match 'neoFormJoined26\.2-2DownloadAssets --rerun' -and $calls[0] -match 'caching\.enabled') (@($calls) -join ' | ')
  Assert-True 'uitest step: the lock is held by this battery during the client and released after' ($during -match [regex]::Escape(($tinkers -replace '\\', '\\')) -and -not (Test-Path $childLock) -and $rec.uitestLock -eq $childLock) "$during`n$($run.Out)"
  Assert-True 'uitest step: other checkouts'' JVMs checked (wait recorded), no watchdog kill, no retry' ($u.PSObject.Properties.Name -contains 'jvmWaitSeconds' -and $u.watchdogKills -eq 0 -and $u.retries -eq 0 -and @($u.attempts).Count -eq 1 -and $run.Out -match 'other checkouts'' JVMs') $run.Out
  Assert-True 'uitest step record: seconds = the uitest Gradle run only, stepSeconds = wall time with lock/JVM waits and the refresh' ($u.seconds -eq $u.attempts[0].seconds -and $u.stepSeconds -ge ($u.seconds + $u.assets[0].seconds)) ($u | ConvertTo-Json -Depth 5)
  New-Item -ItemType Directory -Force (Join-Path $tinkers 'build\neoForm\neoFormJoined26.2-7') | Out-Null
  Reset-UitestMarks
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck')
  $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
  Assert-True 'uitest step: the task comes from build\neoForm when the build made it' ($run.Code -eq 0 -and $rec.steps[-1].assets[0].task -eq 'neoFormJoined26.2-7DownloadAssets') $run.Out
  Remove-Item -LiteralPath (Join-Path $tinkers 'build\neoForm') -Recurse -Force

  $env:BATTERY_ASSETS_EXIT = '1'
  Reset-UitestMarks
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck')
  $env:BATTERY_ASSETS_EXIT = ''
  $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
  Assert-True 'assets refresh failed: environment failure, the client is not started' ($run.Code -eq 1 -and $rec.result -eq 'red' -and @($rec.steps[-1].attempts).Count -eq 0 -and $run.Out -match 'ENVIRONMENT failure' -and $run.Out -match 'DownloadAssets' -and -not (Test-Path (Join-Path $tinkers 'run\lock-during-uitest.txt')) -and -not (Test-Path $childLock)) $run.Out

  $realJava = $null
  if ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME 'bin\java.exe'))) { $realJava = Join-Path $env:JAVA_HOME 'bin\java.exe' }
  elseif (Get-Command java -ErrorAction SilentlyContinue) { $realJava = (Get-Command java).Source }
  if (-not $realJava) {
    Write-Host 'SKIP  watchdog runs: no java.exe (JAVA_HOME or PATH) to stand in for the client JVM'
  } else {
    $env:BATTERY_REALJAVA = $realJava
    # outside the pair: the stand-in client's command line holds no path of the checkout (like a real client behind a pathing jar)
    $sleepJava = Join-Path $root 'client\Sleep.java'
    New-Item -ItemType Directory -Force (Split-Path $sleepJava) | Out-Null
    Set-Content $sleepJava 'class Sleep { public static void main(String[] a) throws Exception { Thread.sleep(60000); } }'
    $env:BATTERY_SLEEPJAVA = $sleepJava
    # killed for real: the stand-in sleeps 60 s, so an attempt that ends well before that was stopped by the watchdog
    function Test-Killed($attempt) { $attempt.seconds -lt 40 -and $attempt.watchdog -and (@($attempt.watchdog.killed).Count -ge 1 -or $attempt.watchdog.treeKilled) }
    $env:BATTERY_UITEST = 'assetonce'
    Reset-UitestMarks
    $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck', '-JvmWaitSeconds', '1', '-LockPollSeconds', '1')
    $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
    $u = $rec.steps[-1]
    Assert-True 'watchdog: a missing asset object kills the client JVM (found through the battery''s gradlew tree), the retry after a second refresh goes green' ($run.Code -eq 0 -and $rec.result -eq 'green' -and $u.watchdogKills -eq 1 -and $u.retries -eq 1 -and @($u.attempts).Count -eq 2 -and @($u.assets).Count -eq 2 -and @($u.attempts[0].watchdog.killed).Count -ge 1 -and (Test-Killed $u.attempts[0]) -and $u.attempts[0].watchdog.assetIndex) ($run.Out + ($u | ConvertTo-Json -Depth 6))
    Assert-True 'watchdog: the kill and the retry are printed as environment' ($run.Out -match 'watchdog' -and $run.Out -match 'retry' -and $run.Out -match 'asset object missing') $run.Out
    Assert-True 'watchdog retry: other checkouts'' JVMs are waited for again before the second attempt' ($null -ne $u.attempts[0].jvmWaitSeconds -and $null -ne $u.attempts[1].jvmWaitSeconds -and ([regex]::Matches($run.Out, "other checkouts' JVMs")).Count -ge 2) ($run.Out + ($u.attempts | ConvertTo-Json -Depth 4))

    $env:BATTERY_UITEST = 'asset'
    Reset-UitestMarks
    $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck')
    $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
    Assert-True 'watchdog: the asset index broken again on the retry => both clients killed, red, environment, no failed-only reruns' ($run.Code -eq 1 -and $rec.result -eq 'red' -and $rec.steps[-1].watchdogKills -eq 2 -and @($rec.steps[-1].attempts).Count -eq 2 -and (Test-Killed $rec.steps[-1].attempts[0]) -and (Test-Killed $rec.steps[-1].attempts[1]) -and $rec.failedOnly.environment -and $run.Out -match 'ENVIRONMENT failure' -and $run.Out -notmatch 'Failed-only reruns') $run.Out

    $env:BATTERY_UITEST = 'stuck'
    Reset-UitestMarks
    $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck')
    $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
    Assert-True 'watchdog: broken mod state without a missing asset object => killed, no retry, red, not environment' ($run.Code -eq 1 -and $rec.steps[-1].watchdogKills -eq 1 -and (Test-Killed $rec.steps[-1].attempts[0]) -and $rec.steps[-1].retries -eq 0 -and -not $rec.failedOnly.environment -and $run.Out -match 'not the asset index' -and $run.Out -notmatch 'ENVIRONMENT failure') $run.Out

    $env:BATTERY_UITEST = 'stuckping'
    Reset-UitestMarks
    $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck')
    $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
    $a = $rec.steps[-1].attempts[0]
    Assert-True 'watchdog: no client JVM to kill => the gradlew tree is stopped, the battery does not hang' ($run.Code -eq 1 -and $a.seconds -lt 40 -and $a.watchdog.treeKilled -and @($a.watchdog.killed).Count -eq 0 -and $rec.steps[-1].watchdogKills -eq 1 -and $run.Out -match 'no client JVM found' -and -not (Test-Path $childLock)) ($run.Out + ($a | ConvertTo-Json -Depth 4))

    $env:BATTERY_UITEST = 'stuckhang'
    Reset-UitestMarks
    $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '2', '-Tags', 'smoke', '-SkipLockCheck', '-WatchdogGraceSeconds', '3')
    $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
    $a = $rec.steps[-1].attempts[0]
    Assert-True 'watchdog: client killed but Gradle does not return => the gradlew tree is stopped after the grace time' ($run.Code -eq 1 -and $a.seconds -lt 40 -and @($a.watchdog.killed).Count -ge 1 -and $a.watchdog.treeKilled -and -not (Test-Path $childLock)) ($run.Out + ($a | ConvertTo-Json -Depth 4))
    Assert-True 'watchdog runs: no stand-in client or ping left, lock released' (-not (Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -and ($_.CommandLine -like "*$sleepJava*" -or $_.CommandLine -like "*$tinkers\gradlew.bat*") }) -and -not (Test-Path $childLock))
  }
  $env:BATTERY_UITEST = ''; $env:BATTERY_UILOG = ''

  # every Gradle step waits while another process holds the uitest lock
  New-Item -ItemType Directory -Force (Split-Path $childLock) | Out-Null
  $holder = Start-Process -FilePath cmd.exe -ArgumentList '/c', "ping -n 30 127.0.0.1 >nul & rem lock holder $root" -WindowStyle Hidden -PassThru
  try {
    Set-Content -LiteralPath $childLock -Value (New-UitestLockContent $holder.Id 'C:\other\tinkers') -NoNewline
    $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '1', '-LockTimeoutSeconds', '2', '-LockPollSeconds', '1')
    $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
    Assert-True 'lock held by another process: the build waits, then times out => error, no step ran, lock kept' ($run.Code -eq 1 -and $rec.result -eq 'error' -and @($rec.steps).Count -eq 0 -and $run.Out -match "PID $($holder.Id)" -and $run.Out -match 'C:\\other\\tinkers' -and (Test-Path $childLock)) $run.Out
  } finally { Stop-Tree $holder.Id }
  $holder = Start-Process -FilePath cmd.exe -ArgumentList '/c', "ping -n 4 127.0.0.1 >nul & rem lock holder $root" -WindowStyle Hidden -PassThru
  try {
    Set-Content -LiteralPath $childLock -Value (New-UitestLockContent $holder.Id 'C:\other\tinkers') -NoNewline
    $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '1', '-LockTimeoutSeconds', '60', '-LockPollSeconds', '1')
    $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
    Assert-True 'lock released by its owner meanwhile: the build starts after the wait (recorded)' ($run.Code -eq 0 -and $rec.result -eq 'green' -and $rec.steps[0].lockWaitSeconds -ge 1) $run.Out
  } finally { Stop-Tree $holder.Id }
  Remove-Item -LiteralPath $childLock -ErrorAction SilentlyContinue
  $dead = Start-Process -FilePath cmd.exe -ArgumentList '/c', 'exit 0' -WindowStyle Hidden -PassThru
  $dead.WaitForExit()
  Set-Content -LiteralPath $childLock -Value ('{"pid":' + $dead.Id + ',"processStartTicks":null,"repo":"C:\\gone\\tinkers","startedAt":"2026-12-04T10:00:00"}') -NoNewline
  $run = Invoke-Battery-Child @('-Repo', $tinkers, '-Tier', '1', '-LockTimeoutSeconds', '5', '-LockPollSeconds', '1')
  $rec = Get-Content $recordFile -Raw | ConvertFrom-Json
  Assert-True 'a stale lock (owner gone) does not hold the build back, with a warning; no lockWaitSeconds when nothing was waited for' ($run.Code -eq 0 -and $run.Out -match 'stale' -and $rec.steps[0].PSObject.Properties.Name -notcontains 'lockWaitSeconds') $run.Out
  Remove-Item -LiteralPath $childLock -ErrorAction SilentlyContinue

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
  Remove-Item Env:BATTERY_FX, Env:BATTERY_UITEST, Env:BATTERY_ORPHAN, Env:BATTERY_UILOG, Env:BATTERY_ASSETS_EXIT, Env:BATTERY_REALJAVA, Env:BATTERY_SLEEPJAVA, Env:NT_UITEST_LOCK -ErrorAction SilentlyContinue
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