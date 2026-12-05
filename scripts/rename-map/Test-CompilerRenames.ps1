<#
.SYNOPSIS
  End-to-end tests for CompilerRenames.java / Invoke-CompilerRenames.ps1 (no Pester): builds the fixture APIs of
  Test-ApiFixtures.ps1, derives the member table with FindApiRenames.java, compiles a small client (new class names, old
  member names - the state after the class rename map) against the new jar with javac's flow gate, runs the applier
  (dry run, then -Apply), recompiles and checks what is left. Needs JAVA_HOME = a JDK 24+.

.EXAMPLE
  pwsh -NoProfile -File Test-CompilerRenames.ps1
#>
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("compiler-renames-test-" + [guid]::NewGuid().ToString('N'))
$script:failures = 0
function Assert-Case([string] $name, [bool] $ok, [string] $detail = '') {
  if ($ok) { Write-Host "PASS  $name" }
  else { $script:failures++; Write-Host "FAIL  $name $(if ($detail) { "-- $detail" })" }
}
function New-FixtureJar([string] $dir, [hashtable] $sources, [string] $jar, [string] $cp) {
  $files = @(foreach ($k in $sources.Keys) {
    $p = Join-Path $dir "src/$k"
    New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null
    Set-Content -LiteralPath $p -Value $sources[$k]
    $p
  })
  $classes = Join-Path $dir 'classes'
  New-Item -ItemType Directory -Force $classes | Out-Null
  $cpArgs = @(if ($cp) { '-cp'; $cp })
  & (Join-Path $env:JAVA_HOME 'bin/javac') -d $classes @cpArgs @files
  if ($LASTEXITCODE -ne 0) { throw "javac failed for $dir" }
  [System.IO.Compression.ZipFile]::CreateFromDirectory($classes, $jar)
}
. (Join-Path $PSScriptRoot 'Test-ApiFixtures.ps1')

$client = @{
  'client/MyScreen.java' = @'
package client;

import net.minecraft.fix.GraphicsExtractor;
import net.minecraft.fix.Screen;
import net.minecraft.fix.Other;
import net.minecraft.fix.Unrelated;

public class MyScreen extends Screen {
	@Override
	public void render(GraphicsExtractor g, int x, int y, float pt) {
		super.render(g, x, y, pt);
		g.drawString("drawString stays in this string", 1);
		g
		  .drawString("chained", 2);
		new Other().drawString("other keeps its name", 3);
		int c = GraphicsExtractor.OLD_CONST;
	}

	@Override
	public void renderBackground(GraphicsExtractor g, int x, int y, float pt) {
	}

	@Override
	protected void renderBg(GraphicsExtractor g, float pt, int x, int y) {
	}

	protected void renderLabels(GraphicsExtractor g, int x, int y) {
	}

	public void helper(Unrelated u) {
		this.render(null, 0, 0, 0f);
		u.drawString("unrelated receiver", 4);
		render(null, 1, 1, 1f);
	}
}
'@
  'client/Anon.java' = @'
package client;

import net.minecraft.fix.GraphicsExtractor;
import net.minecraft.fix.Screen;

class Anon {
  @SuppressWarnings({"unused"})
  Object o = register(new Screen() {
    @Override
    public void render(GraphicsExtractor g, int x, int y, float pt) {}
  });

  static Object register(Object o) { return o; }
}
'@
}

function Invoke-Javac([string] $out, [string] $log) {
  $files = Get-ChildItem -LiteralPath (Join-Path $tmp 'client/src') -Recurse -Filter *.java | ForEach-Object FullName
  New-Item -ItemType Directory -Force $out | Out-Null
  & (Join-Path $env:JAVA_HOME 'bin/javac') -d $out -cp $script:newJar '-XDshould-stop.ifError=FLOW' -Xmaxerrs 1000 @files *> $log
  # simulate Gradle, which repeats every error in its failure summary, indented by two spaces
  $lines = @(Get-Content -LiteralPath $log | ForEach-Object { "  $_" }); Add-Content -LiteralPath $log -Value $lines
}
function Invoke-Applier([string] $log, [switch] $Apply) {
  $a = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'Invoke-CompilerRenames.ps1'), '-Log', $log, '-Members', $script:members,
    '-Jar', $script:newJar, '-Root', (Join-Path $tmp 'client'))
  if ($Apply) { $a += '-Apply' }
  $o = & pwsh @a 2>&1 | Out-String
  [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $o }
}

try {
  if (-not $env:JAVA_HOME) { throw 'JAVA_HOME must point to a JDK 24+' }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  New-Item -ItemType Directory -Force $tmp | Out-Null
  $oldJar = Join-Path $tmp 'old.jar'; $script:newJar = Join-Path $tmp 'new.jar'
  New-FixtureJar (Join-Path $tmp 'old') $OldApi $oldJar
  New-FixtureJar (Join-Path $tmp 'new') $NewApi $script:newJar
  $ov = Join-Path $tmp 'overrides.txt'
  Set-Content -LiteralPath $ov -Value @(
    'hint net.minecraft.fix.Screen renderBg merge into extractBackground'
    'moved net.minecraft.fix.Minecraft screen gui.screen()'
    'moved net.minecraft.fix.Minecraft setScreen gui.setScreen'
    'moved net.minecraft.fix.Minecraft getMainRenderTarget gameRenderer.mainRenderTarget'
    'call net.minecraft.fix.PoseStack mulPose org.joml.fix.Quaternionfc rotate'
    'call net.minecraft.fix.Single only org.joml.fix.Quaternionfc turn'
    'moved net.minecraft.fix.Actor invulnerableTime damageCooldownTime'
  )
  $script:members = Join-Path $tmp 'members.tsv'
  $null = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'Find-ApiRenames.ps1') -OldJar $oldJar -NewJar $script:newJar -Out (Join-Path $tmp 'diff') -Overrides $ov -MembersOut $script:members
  if ($LASTEXITCODE -ne 0) { throw 'Find-ApiRenames failed' }

  foreach ($k in $client.Keys) {
    $p = Join-Path $tmp "client/src/main/java/$k"
    New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null
    [System.IO.File]::WriteAllText($p, $client[$k].Replace("`r`n", "`n").Replace("`n", "`r`n"))
  }
  $screen = Join-Path $tmp 'client/src/main/java/client/MyScreen.java'
  $anon = Join-Path $tmp 'client/src/main/java/client/Anon.java'
  $before = Get-FileHash $screen

  $log1 = Join-Path $tmp 'c1.log'
  Invoke-Javac (Join-Path $tmp 'o1') $log1
  $dry = Invoke-Applier $log1
  Assert-Case 'dry run exits 0' ($dry.Exit -eq 0) $dry.Out
  Assert-Case 'dry run writes nothing' ((Get-FileHash $screen).Hash -eq $before.Hash)
  Assert-Case 'repeated (indented) log errors are counted once' ($dry.Out -match 'raw=18 unique=9;') $dry.Out
  Assert-Case '(b) override renamed (render -> extractRenderState)' ($dry.Out -match 'MyScreen\.java:10  render -> extractRenderState  \[b:override') $dry.Out
  Assert-Case '(b) same-descriptor sibling renamed by name (renderBackground -> extractBackground)' ($dry.Out -match 'MyScreen\.java:20  renderBackground -> extractBackground  \[b:override') $dry.Out
  Assert-Case '(b) override inside an anonymous class passed as an argument' ($dry.Out -match 'Anon\.java:10  render -> extractRenderState  \[b:override') $dry.Out
  Assert-Case '(a) super call' ($dry.Out -match 'MyScreen\.java:11  render -> extractRenderState  \[a:call') $dry.Out
  Assert-Case '(a) call on a variable of a renamed type' ($dry.Out -match 'MyScreen\.java:12  drawString -> text  \[a:call') $dry.Out
  Assert-Case '(a) chained call on its own line' ($dry.Out -match 'MyScreen\.java:14  drawString -> text  \[a:call') $dry.Out
  Assert-Case '(a) static field' ($dry.Out -match 'MyScreen\.java:16  OLD_CONST -> NEW_CONST  \[a:field') $dry.Out
  Assert-Case 'unrelated receiver untouched; this.render still resolves to MyScreen.render in pass 1' ($dry.Out -notmatch 'MyScreen\.java:3[123] ') $dry.Out
  Assert-Case 'removed super method: unresolved override with hint' ($dry.Out -match 'MyScreen\.java:23  MyScreen#renderBg/4  HINT Screen#renderBg: merge into extractBackground') $dry.Out
  Assert-Case '(c) dead override reported' ($dry.Out -match 'MyScreen\.java:27  MyScreen#renderLabels/3 -> super renamed to extractLabels@Screen') $dry.Out
  Assert-Case 'summary line' ($dry.Out -match 'edits=7 files=2 ambiguous=0 unresolvedOverrides=1 deadOverrides=1') ($dry.Out -split "`n" | Select-String 'errors=' | Out-String)

  $app = Invoke-Applier $log1 -Apply
  Assert-Case 'apply exits 0 and writes 2 files' ($app.Exit -eq 0 -and $app.Out -match 'written=2') $app.Out
  $t = [System.IO.File]::ReadAllText($screen)
  Assert-Case 'string literal untouched' ($t -match '"drawString stays in this string"' -and $t -match 'new Other\(\)\.drawString\(') $t
  Assert-Case 'CRLF and tabs kept' ($t -match "`r`n" -and ($t -replace "`r`n", '') -notmatch "`n" -and $t -match "`tpublic void extractRenderState\(") $t

  # pass 2: renaming MyScreen.render exposed this.render(..) (javac prints no location for this./super.)
  $log2 = Join-Path $tmp 'c2.log'
  Invoke-Javac (Join-Path $tmp 'o2') $log2
  $p2 = Invoke-Applier $log2 -Apply
  Assert-Case 'pass 2: this.render and an unqualified render resolved through the enclosing source class' ($p2.Out -match 'MyScreen\.java:31  render -> extractRenderState  \[a:call' -and $p2.Out -match 'MyScreen\.java:33  render -> extractRenderState  \[a:call' -and $p2.Out -match 'edits=2 ') $p2.Out

  $log3 = Join-Path $tmp 'c3.log'
  Invoke-Javac (Join-Path $tmp 'o3') $log3
  $left = @(Get-Content $log3 | Select-String ': error: ' | ForEach-Object { $_.Line.Trim() } | Sort-Object -Unique)
  Assert-Case 'recompile: only renderBg and the unrelated receiver are left' ($left.Count -eq 2 -and ($left -join "`n") -match 'MyScreen\.java:23: error: method does not override' -and ($left -join "`n") -match 'MyScreen\.java:32: error: cannot find symbol') ($left -join "`n")
  $again = Invoke-Applier $log3
  Assert-Case 'pass 3 changes nothing (loop ends), dead override still reported' ($again.Out -match 'edits=0 ' -and $again.Out -match 'deadOverrides=1') $again.Out

  # --- 'moved' lines: members reached through another object now (Minecraft#screen -> gui.screen()) ---
  $mcDir = Join-Path $tmp 'client2/src/main/java/client2'
  New-Item -ItemType Directory -Force $mcDir | Out-Null
  $mcFile = Join-Path $mcDir 'UsesMc.java'
  [System.IO.File]::WriteAllText($mcFile, (@'
package client2;

import java.util.function.Supplier;
import net.minecraft.fix.Minecraft;
import net.minecraft.fix.Screen;
import net.minecraft.fix.Unrelated;

public class UsesMc {
	record Holder(Minecraft mc) {
		Object target() { return mc.getMainRenderTarget(); }
	}

	void run(Minecraft mc, Screen s, Unrelated u) {
		Screen cur = mc.screen;
		mc.setScreen(s);
		Minecraft.getInstance()
			.setScreen(null);
		Object rt = mc.getMainRenderTarget();
		mc.screen = s;
		Supplier<Object> sup = mc::getMainRenderTarget;
		Object other = u.screen;
		String str = "mc.screen stays in this string";
		mc.setScreen(mc.screen);
	}
}
'@).Replace("`r`n", "`n").Replace("`n", "`r`n"))
  function Invoke-Javac2([string] $out, [string] $log) {
    New-Item -ItemType Directory -Force $out | Out-Null
    & (Join-Path $env:JAVA_HOME 'bin/javac') -d $out -cp $script:newJar '-XDshould-stop.ifError=FLOW' -Xmaxerrs 1000 $mcFile *> $log
  }
  function Invoke-Applier2([string] $log, [switch] $Apply) {
    $a = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'Invoke-CompilerRenames.ps1'), '-Log', $log, '-Members', $script:members, '-Jar', $script:newJar, '-Root', (Join-Path $tmp 'client2'))
    if ($Apply) { $a += '-Apply' }
    $o = & pwsh @a 2>&1 | Out-String
    [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $o }
  }
  $m1 = Join-Path $tmp 'm1.log'
  Invoke-Javac2 (Join-Path $tmp 'm1') $m1
  $mv = Invoke-Applier2 $m1 -Apply
  Assert-Case 'moved: field access becomes a call through the new owner' ($mv.Out -match 'UsesMc\.java:14  screen -> gui\.screen\(\)  \[a:moved Minecraft\]') $mv.Out
  Assert-Case 'moved: call keeps its arguments (variable receiver)' ($mv.Out -match 'UsesMc\.java:15  setScreen -> gui\.setScreen  \[a:moved Minecraft\]') $mv.Out
  Assert-Case 'moved: chained call on its own line (location = class)' ($mv.Out -match 'UsesMc\.java:17  setScreen -> gui\.setScreen  \[a:moved Minecraft\]') $mv.Out
  Assert-Case 'moved: record component receiver' ($mv.Out -match 'UsesMc\.java:10  getMainRenderTarget -> gameRenderer\.mainRenderTarget  \[a:moved Minecraft\]') $mv.Out
  Assert-Case 'moved: assignment and method reference refused and listed' ($mv.Out -match 'UsesMc\.java:19  Minecraft#screen -> gui\.screen\(\)  MOVED, not rewritten: assignment' -and $mv.Out -match 'UsesMc\.java:20  Minecraft#getMainRenderTarget -> gameRenderer\.mainRenderTarget  MOVED, not rewritten: method reference') $mv.Out
  # javac reports only the argument of mc.setScreen(mc.screen): the outer call shows up in the next compile (pass 2)
  Assert-Case 'moved: two moved errors on one line, pass 1 rewrites the argument only' ($mv.Out -match 'UsesMc\.java:23  screen -> gui\.screen\(\)  \[a:moved Minecraft\]' -and $mv.Out -notmatch 'UsesMc\.java:23  setScreen') $mv.Out
  Assert-Case 'moved: summary counts the moved edits' ($mv.Out -match 'edits=6 files=1 .* moved=6') ($mv.Out -split "`n" | Select-String 'errors=' | Out-String)
  $t2 = [System.IO.File]::ReadAllText($mcFile)
  Assert-Case 'moved: rewritten text (string and unrelated receiver untouched, CRLF kept)' ($t2.Contains("Screen cur = mc.gui.screen();`r`n") -and $t2.Contains("mc.gui.setScreen(s);") -and $t2.Contains("`t`t`t.gui.setScreen(null);") -and $t2.Contains("Object rt = mc.gameRenderer.mainRenderTarget();") -and $t2.Contains("return mc.gameRenderer.mainRenderTarget();") -and $t2.Contains('Object other = u.screen;') -and $t2.Contains('"mc.screen stays in this string"') -and $t2.Contains('mc.setScreen(mc.gui.screen());')) $t2
  $stale = Invoke-Applier2 $m1 -Apply
  Assert-Case 'moved: re-applying a stale log changes nothing (no gui.gui.screen()())' ($stale.Out -match 'edits=0 ' -and $stale.Out -match 'written=0' -and [System.IO.File]::ReadAllText($mcFile) -eq $t2 -and $stale.Out -match 'UsesMc\.java:14  Minecraft#screen -> gui\.screen\(\)  MOVED, not rewritten: ') ($stale.Out + [System.IO.File]::ReadAllText($mcFile))
  $m2 = Join-Path $tmp 'm2.log'
  Invoke-Javac2 (Join-Path $tmp 'm2') $m2
  $left2 = @(Get-Content $m2 | Select-String ': error: ' | ForEach-Object { $_.Line.Trim() })
  Assert-Case 'moved: recompile reports the outer call of line 23' ($left2.Count -eq 4 -and ($left2 -join "`n") -match 'UsesMc\.java:23:') ($left2 -join "`n")
  $p2m = Invoke-Applier2 $m2 -Apply
  Assert-Case 'moved: pass 2 rewrites the outer call (mc.gui.setScreen(mc.gui.screen()))' ($p2m.Out -match 'UsesMc\.java:23  setScreen -> gui\.setScreen  \[a:moved Minecraft\]' -and $p2m.Out -match 'edits=1 ' -and [System.IO.File]::ReadAllText($mcFile).Contains('mc.gui.setScreen(mc.gui.screen());')) ($p2m.Out + [System.IO.File]::ReadAllText($mcFile))
  $m3 = Join-Path $tmp 'm3.log'
  Invoke-Javac2 (Join-Path $tmp 'm3') $m3
  $left3 = @(Get-Content $m3 | Select-String ': error: ' | ForEach-Object { $_.Line.Trim() })
  Assert-Case 'moved: recompile leaves only the assignment, the method reference and the unrelated receiver' ($left3.Count -eq 3 -and ($left3 -join "`n") -match 'UsesMc\.java:19:' -and ($left3 -join "`n") -match 'UsesMc\.java:20:' -and ($left3 -join "`n") -match 'UsesMc\.java:21:') ($left3 -join "`n")

  # --- 'call' lines: a rename shadowed by surviving overloads (PoseStack#mulPose(Quaternionfc) -> rotate) ---
  $cDir = Join-Path $tmp 'client3/src/main/java/client3'
  New-Item -ItemType Directory -Force $cDir | Out-Null
  $cFile = Join-Path $cDir 'UsesPose.java'
  [System.IO.File]::WriteAllText($cFile, (@'
package client3;

import net.minecraft.fix.PoseStack;
import net.minecraft.fix.Single;
import org.joml.fix.Matrix4fc;
import org.joml.fix.Quaternionf;
import org.joml.fix.Quaternionfc;
import org.joml.fix.Vector3f;

public class UsesPose {
	static class MyStack extends PoseStack {}

	void run(PoseStack ps, MyStack my, Quaternionf q, Quaternionfc qc, Vector3f v, Matrix4fc m, Single s) {
		ps.mulPose(q);
		ps.mulPose(qc);
		my.mulPose(q);
		ps.mulPose(v);
		ps.mulPose(m);
		ps.mulPose(q); ps.mulPose(m);
		s.only(q);
		ps
			.mulPose(q);
		String str = "ps.mulPose(q) stays in this string";
		new net.minecraft.fix.Gizmo().mulPose(q);
	}
}
'@).Replace("`r`n", "`n").Replace("`n", "`r`n"))
  function Invoke-Javac3([string] $out, [string] $log, [switch] $FlowGate) {
    New-Item -ItemType Directory -Force $out | Out-Null
    if ($FlowGate) {
      # the javac flags of flow.init.gradle itself (the compile the port runs), so the single-candidate form is covered there
      $gate = [regex]::Match((Get-Content -Raw (Join-Path $PSScriptRoot 'flow.init.gradle')), 'compilerArgs\s*\+=\s*\[([^\]]*)\]').Groups[1].Value
      $flags = @([regex]::Matches($gate, "'([^']*)'") | ForEach-Object { $_.Groups[1].Value })
      & (Join-Path $env:JAVA_HOME 'bin/javac') -d $out -cp $script:newJar @flags $cFile *> $log
    } else {
      & (Join-Path $env:JAVA_HOME 'bin/javac') -d $out -cp $script:newJar '-XDshould-stop.ifError=FLOW' -Xmaxerrs 1000 $cFile *> $log
    }
  }
  function Invoke-Applier3([string] $log, [switch] $Apply) {
    $a = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'Invoke-CompilerRenames.ps1'), '-Log', $log, '-Members', $script:members, '-Jar', $script:newJar, '-Root', (Join-Path $tmp 'client3'))
    if ($Apply) { $a += '-Apply' }
    $o = & pwsh @a 2>&1 | Out-String
    [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $o }
  }
  Assert-Case 'call: call rows copied into the member table' ((Get-Content -Raw $script:members) -match "(?m)^call`tnet/minecraft/fix/PoseStack`tnet/minecraft/fix/PoseStack`tmulPose`trotate`torg\.joml\.fix\.Quaternionfc`t") (Get-Content -Raw $script:members)
  $k1 = Join-Path $tmp 'k1.log'
  Invoke-Javac3 (Join-Path $tmp 'k1') $k1
  Assert-Case 'call: javac reports the shadowed rename as "no suitable method" (not cannot find symbol)' ((Get-Content -Raw $k1) -match 'UsesPose\.java:14: error: no suitable method found for mulPose\(Quaternionf\)' -and (Get-Content -Raw $k1) -match 'method PoseStack\.mulPose\(Matrix4fc\) is not applicable') (Get-Content -Raw $k1)
  $c1 = Invoke-Applier3 $k1 -Apply
  Assert-Case 'call: argument subtype (Quaternionf for a Quaternionfc line) rewritten' ($c1.Out -match 'UsesPose\.java:14  mulPose -> rotate  \[a:call-rule PoseStack\]') $c1.Out
  Assert-Case 'call: exact argument type rewritten' ($c1.Out -match 'UsesPose\.java:15  mulPose -> rotate  \[a:call-rule PoseStack\]') $c1.Out
  Assert-Case 'call: subclass receiver (javac lists the supertype''s candidates) rewritten' ($c1.Out -match 'UsesPose\.java:16  mulPose -> rotate  \[a:call-rule PoseStack\]') $c1.Out
  Assert-Case 'call: other argument type untouched and listed' ($c1.Out -notmatch 'UsesPose\.java:17  mulPose' -and $c1.Out -match 'UsesPose\.java:17  PoseStack#mulPose\(Vector3f\)  CALL rule not applied: it covers \(org\.joml\.fix\.Quaternionfc\)') $c1.Out
  Assert-Case 'call: two calls on one line, only the rejected one (caret) rewritten; chained call on its own line' ($c1.Out -match 'UsesPose\.java:19  mulPose -> rotate' -and $c1.Out -match 'UsesPose\.java:22  mulPose -> rotate') $c1.Out
  Assert-Case 'call: same method name on an unrelated owner (Gizmo#mulPose) untouched' ($c1.Out -notmatch 'UsesPose\.java:24  ') $c1.Out
  Assert-Case 'call: single-candidate compact form (incompatible types) not handled without -Xdiags:verbose' ($c1.Out -notmatch 'UsesPose\.java:20  ') $c1.Out
  Assert-Case 'call: summary counts the call edits' ($c1.Out -match 'edits=5 files=1 .* calls=5' -and $c1.Out -match ' call=6 ') ($c1.Out -split "`n" | Select-String 'errors=|call=' | Out-String)
  $t3 = [System.IO.File]::ReadAllText($cFile)
  Assert-Case 'call: rewritten text (string untouched, surviving overload kept, CRLF kept)' ($t3.Contains("`t`tps.rotate(q);`r`n") -and $t3.Contains('ps.rotate(qc);') -and $t3.Contains('my.rotate(q);') -and $t3.Contains('ps.mulPose(v);') -and $t3.Contains("`t`tps.mulPose(m);`r`n") -and $t3.Contains('ps.rotate(q); ps.mulPose(m);') -and $t3.Contains("`t`t`t.rotate(q);") -and $t3.Contains('"ps.mulPose(q) stays in this string"')) $t3
  $c1s = Invoke-Applier3 $k1 -Apply
  Assert-Case 'call: re-applying a stale log changes nothing (line 19 keeps mulPose(m))' ($c1s.Out -match 'edits=0 ' -and [System.IO.File]::ReadAllText($cFile) -eq $t3 -and $c1s.Out -match 'UsesPose\.java:19  PoseStack#mulPose\(Quaternionf\) -> rotate  CALL, not rewritten: the source line changed') ($c1s.Out + [System.IO.File]::ReadAllText($cFile))
  $k2 = Join-Path $tmp 'k2.log'
  Invoke-Javac3 (Join-Path $tmp 'k2') $k2 -FlowGate
  $c2 = Invoke-Applier3 $k2 -Apply
  Assert-Case 'call: flow.init.gradle compiles with -Xdiags:verbose: single-candidate form ("method only in class Single cannot be applied") rewritten' ((Get-Content -Raw $k2) -match 'error: method only in class Single cannot be applied to given types' -and $c2.Out -match 'UsesPose\.java:20  only -> turn  \[a:call-rule Single\]' -and $c2.Out -match 'edits=1 ') ($c2.Out + (Get-Content -Raw $k2))
  $k3 = Join-Path $tmp 'k3.log'
  Invoke-Javac3 (Join-Path $tmp 'k3') $k3
  $left4 = @(Get-Content $k3 | Select-String ': error: ' | ForEach-Object { $_.Line.Trim() })
  Assert-Case 'call: recompile leaves only the uncovered argument type and the unrelated owner' ($left4.Count -eq 2 -and ($left4 -join "`n") -match 'UsesPose\.java:17: error: no suitable method found for mulPose\(Vector3f\)' -and ($left4 -join "`n") -match 'UsesPose\.java:24: error: no suitable method found for mulPose\(Quaternionf\)') ($left4 -join "`n")

  # --- 'moved' at 'has private access': Entity#invulnerableTime private in 26.3, LivingEntity#damageCooldownTime took over ---
  $pDir = Join-Path $tmp 'client5/src/main/java/client5'
  New-Item -ItemType Directory -Force $pDir | Out-Null
  $pFile = Join-Path $pDir 'UsesActor.java'
  [System.IO.File]::WriteAllText($pFile, (@'
package client5;

import net.minecraft.fix.Actor;
import net.minecraft.fix.Living;

public class UsesActor {
	void run(Living living, Actor actor) {
		living.invulnerableTime = 0;
		int t = living.invulnerableTime + 1;
		actor.invulnerableTime = 0;
		String str = "living.invulnerableTime stays in this string";
	}
}
'@).Replace("`r`n", "`n").Replace("`n", "`r`n"))
  function Invoke-Javac5([string] $out, [string] $log) {
    New-Item -ItemType Directory -Force $out | Out-Null
    & (Join-Path $env:JAVA_HOME 'bin/javac') -d $out -cp $script:newJar '-XDshould-stop.ifError=FLOW' -Xmaxerrs 1000 $pFile *> $log
  }
  function Invoke-Applier5([string] $log, [string] $members, [switch] $Apply) {
    $a = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'Invoke-CompilerRenames.ps1'), '-Log', $log, '-Members', $members, '-Jar', $script:newJar, '-Root', (Join-Path $tmp 'client5'))
    if ($Apply) { $a += '-Apply' }
    $o = & pwsh @a 2>&1 | Out-String
    [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $o }
  }
  $p1 = Join-Path $tmp 'p1.log'
  Invoke-Javac5 (Join-Path $tmp 'p1') $p1
  Assert-Case 'private: javac reports the field as private access (not cannot find symbol)' ((Get-Content -Raw $p1) -match 'UsesActor\.java:8: error: invulnerableTime has private access in Actor') (Get-Content -Raw $p1)
  # control: without the moved line the applier leaves the spots alone
  $noMoved = Join-Path $tmp 'members-no-moved.tsv'
  Get-Content $script:members | Where-Object { $_ -notmatch "^moved`tnet/minecraft/fix/Actor`t" } | Set-Content -LiteralPath $noMoved
  $p0 = Invoke-Applier5 $p1 $noMoved
  Assert-Case 'private: control without the moved line edits nothing' ($p0.Out -match 'edits=0 ' -and $p0.Out -match ' private=0 ') $p0.Out
  $pa = Invoke-Applier5 $p1 $script:members -Apply
  Assert-Case 'private: field on the subclass receiver rewritten (assignment and read)' ($pa.Out -match 'UsesActor\.java:8  invulnerableTime -> damageCooldownTime  \[a:moved Actor\]' -and $pa.Out -match 'UsesActor\.java:9  invulnerableTime -> damageCooldownTime  \[a:moved Actor\]') $pa.Out
  Assert-Case 'private: summary counts the private-access spots' ($pa.Out -match ' private=3 ' -and $pa.Out -match 'edits=3 .* moved=3 ') $pa.Out
  $tp = [System.IO.File]::ReadAllText($pFile)
  Assert-Case 'private: rewritten text (string untouched, CRLF kept)' ($tp.Contains("`t`tliving.damageCooldownTime = 0;`r`n") -and $tp.Contains('int t = living.damageCooldownTime + 1;') -and $tp.Contains('"living.invulnerableTime stays in this string"')) $tp
  $p2 = Join-Path $tmp 'p2.log'
  Invoke-Javac5 (Join-Path $tmp 'p2') $p2
  $leftP = @(Get-Content $p2 | Select-String ': error: ' | ForEach-Object { $_.Line.Trim() })
  Assert-Case 'private: a receiver without the replacement fails loudly in the next compile (base-class Actor only)' ($leftP.Count -eq 1 -and ($leftP -join "`n") -match 'UsesActor\.java:10: error: cannot find symbol') ((Get-Content -Raw $p2))
  $ps = Invoke-Applier5 $p1 $script:members -Apply
  Assert-Case 'private: re-applying a stale log changes nothing' ($ps.Out -match 'edits=0 ' -and [System.IO.File]::ReadAllText($pFile) -eq $tp) $ps.Out

  # --- NeoForge: one member table from MC + NeoForge jars; -Jar with the NeoForge jar resolves NeoForge types ---
  $oldNf = Join-Path $tmp 'old-nf.jar'; $newNf = Join-Path $tmp 'new-nf.jar'
  New-FixtureJar (Join-Path $tmp 'old-nf') $OldNeoApi $oldNf $oldJar
  New-FixtureJar (Join-Path $tmp 'new-nf') $NewNeoApi $newNf $script:newJar
  $nfMembers = Join-Path $tmp 'members-nf.tsv'
  $null = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'Find-ApiRenames.ps1') -OldJar "$oldJar,$oldNf" -NewJar "$($script:newJar),$newNf" -Out (Join-Path $tmp 'diff-nf') -Overrides $ov -MembersOut $nfMembers -Prefix 'net/minecraft/,net/neoforged/'
  $nDir = Join-Path $tmp 'client4/src/main/java/client4'
  New-Item -ItemType Directory -Force $nDir | Out-Null
  $nFile = Join-Path $nDir 'UsesNeo.java'
  [System.IO.File]::WriteAllText($nFile, (@'
package client4;

import net.minecraft.fix.GraphicsExtractor;
import net.neoforged.fix.BlockScreenEvent;

public class UsesNeo {
	static class MyEvent extends BlockScreenEvent {
		@Override
		public void draw(GraphicsExtractor g) {}
	}

	int on(BlockScreenEvent e) {
		return e.getBlockPos();
	}
}
'@).Replace("`r`n", "`n").Replace("`n", "`r`n"))
  function Invoke-Javac4([string] $out, [string] $log) {
    New-Item -ItemType Directory -Force $out | Out-Null
    & (Join-Path $env:JAVA_HOME 'bin/javac') -d $out -cp "$($script:newJar);$newNf" '-XDshould-stop.ifError=FLOW' -Xmaxerrs 1000 $nFile *> $log
  }
  function Invoke-Applier4([string] $log, [string] $jars, [switch] $Apply) {
    $a = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'Invoke-CompilerRenames.ps1'), '-Log', $log, '-Members', $nfMembers, '-Jar', $jars, '-Root', (Join-Path $tmp 'client4'))
    if ($Apply) { $a += '-Apply' }
    $o = & pwsh @a 2>&1 | Out-String
    [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $o }
  }
  $n1 = Join-Path $tmp 'n1.log'
  Invoke-Javac4 (Join-Path $tmp 'n1') $n1
  $mcOnly = Invoke-Applier4 $n1 $script:newJar
  Assert-Case 'neoforge: with the MC jar alone NeoForge types do not resolve (no edit)' ($mcOnly.Exit -eq 0 -and $mcOnly.Out -match 'edits=0 ') $mcOnly.Out
  $both = Invoke-Applier4 $n1 "$($script:newJar),$newNf" -Apply
  Assert-Case 'neoforge: call on a NeoForge type renamed from the merged table' ($both.Out -match 'UsesNeo\.java:13  getBlockPos -> getPos  \[a:call BlockScreenEvent desc-unique') $both.Out
  Assert-Case 'neoforge: override of a NeoForge method whose descriptor names a renamed MC class' ($both.Out -match 'UsesNeo\.java:9  draw -> extract  \[b:override BlockScreenEvent desc-unique' -and $both.Out -match 'edits=2 ') $both.Out
  $n2 = Join-Path $tmp 'n2.log'
  Invoke-Javac4 (Join-Path $tmp 'n2') $n2
  $left5 = @(Get-Content $n2 | Select-String ': error: ')
  Assert-Case 'neoforge: recompile is clean' ($left5.Count -eq 0) (Get-Content -Raw $n2)

  $r = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'Invoke-CompilerRenames.ps1') -Log (Join-Path $tmp 'nope.log') -Members $script:members -Jar $script:newJar -Root $tmp 2>&1 | Out-String
  Assert-Case 'missing log exits 1' ($LASTEXITCODE -eq 1) $r
} finally {
  Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
}
if ($script:failures -gt 0) { Write-Host "$($script:failures) failure(s)"; exit 1 }
Write-Host 'all passed'
