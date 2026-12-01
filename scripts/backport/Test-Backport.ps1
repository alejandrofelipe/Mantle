<#
.SYNOPSIS
  Self-test of Invoke-Backport.ps1 on a throwaway repo with a source branch and release-line worktrees in the temp folder.

.DESCRIPTION
  Source commits on main: c1 identical pick, c3 already on the line (picked with -x before), c4 same patch (the file differs
  elsewhere on the line), c5 empty pick (the line already has the content through another commit), c2 conflicting with a
  line-specific edit, c6 after the conflict, c7 in the conflicted file but apart from it. Checks the dry run (every commit
  classified past the predicted conflict, c7 marked, a second line not stopped, no change to the worktree), the real run (stop at c2 with
  the pick in progress), the precondition refusal, the rerun after resolving (c2 present as adapted, c6 picked, tier
  printed), a second line resolved by -Lines whose identical conflict rerere replays, -AbortOnConflict, and usage errors.
  Exits 0 when every case passes, 1 otherwise.
#>
$ErrorActionPreference = 'Stop'

$tool = Join-Path $PSScriptRoot 'Invoke-Backport.ps1'
$shell = (Get-Process -Id $PID).Path
$root = Join-Path ([IO.Path]::GetTempPath()) ("backport-selftest-" + [Guid]::NewGuid().ToString('N'))
$src = Join-Path $root 'src'
$wt = Join-Path $root 'wt-line'
$wt2 = Join-Path $root 'wt-line2'
$wt3 = Join-Path $root 'wt-line3'
$failures = 0

function Invoke-Git([string]$dir) {
  $out = & git -C $dir @args 2>&1
  if ($LASTEXITCODE -ne 0) { throw "git $args failed in ${dir}: $($out | Out-String)" }
  return $out
}
function Set-Lines([string]$dir, [string]$file, [string[]]$lines) { Set-Content -LiteralPath (Join-Path $dir $file) -Value (($lines -join "`n") + "`n") -NoNewline }
function Get-Lines([string]$dir, [string]$file) { return @(Get-Content -LiteralPath (Join-Path $dir $file)) }
function Edit-Line([string]$dir, [string]$file, [int]$index, [string]$text) { $l = Get-Lines $dir $file; $l[$index] = $text; Set-Lines $dir $file $l }
function Save-Commit([string]$dir, [string]$message) { Invoke-Git $dir add -A | Out-Null; Invoke-Git $dir commit --quiet -m $message | Out-Null; return "$(Invoke-Git $dir rev-parse HEAD)".Trim() }
function Assert-True([string]$name, $condition, [string]$detail = '') {
  if ($condition) { Write-Host "PASS  $name" } else {
    Write-Host "FAIL  $name"; ($detail -split "`r?`n") | Select-Object -Last 25 | ForEach-Object { Write-Host "      $_" }; $script:failures++
  }
}
function Invoke-Tool([string[]]$a) {
  $out = & $shell -NoProfile -NonInteractive -File $tool @a 2>&1 | Out-String
  return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out }
}
function Test-PickInProgress([string]$dir) { $p = "$(& git -C $dir rev-parse --git-path CHERRY_PICK_HEAD)".Trim(); if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $dir $p }; return Test-Path -LiteralPath $p }

try {
  New-Item -ItemType Directory -Force $src | Out-Null
  Invoke-Git $src init --quiet -b main | Out-Null
  Invoke-Git $src config user.email selftest@example.invalid | Out-Null
  Invoke-Git $src config user.name selftest | Out-Null
  Invoke-Git $src config core.autocrlf false | Out-Null
  Invoke-Git $src config rerere.enabled true | Out-Null
  Invoke-Git $src config rerere.autoUpdate false | Out-Null
  $ten = 1..10 | ForEach-Object { "line $_" }
  Set-Lines $src 'a.txt' $ten; Set-Lines $src 'b.txt' $ten; Set-Lines $src 'd.txt' (1..20 | ForEach-Object { "d $_" })
  Set-Lines $src 'e.txt' @('1', '2'); Set-Lines $src 'f.txt' @('f'); Set-Lines $src 'h.txt' $ten
  $null = Save-Commit $src 'base'
  Invoke-Git $src branch line | Out-Null

  # source commits
  Edit-Line $src 'a.txt' 0 'a changed at the top'; $c1 = Save-Commit $src 'c1: identical change'
  Edit-Line $src 'h.txt' 8 'h changed near the end'; $c3 = Save-Commit $src 'c3: already on the line'
  Edit-Line $src 'd.txt' 1 'd changed at line 2'; $c4 = Save-Commit $src 'c4: same patch, other context'
  Set-Lines $src 'e.txt' @('X', 'Y'); $c5 = Save-Commit $src 'c5: the line has it another way'
  Edit-Line $src 'b.txt' 4 'b changed on main'; $c2 = Save-Commit $src 'c2: conflicts on the line'
  Set-Lines $src 'c.txt' @('new file'); $c6 = Save-Commit $src 'c6: after the conflict'
  Edit-Line $src 'b.txt' 9 'b end changed on main'; $c7 = Save-Commit $src 'c7: same file as the conflict, apart'
  $all = "$c1,$c3,$c4,$c5,$c2,$c6,$c7"

  # the release line: line-specific edits, then c3 picked with -x
  Invoke-Git $src worktree add --quiet $wt line | Out-Null
  Edit-Line $wt 'b.txt' 4 'b line-specific'; Edit-Line $wt 'd.txt' 17 'd line-specific far below'
  Set-Lines $wt 'e.txt' @('X', 'Y'); Set-Lines $wt 'f.txt' @('f line')
  $null = Save-Commit $wt 'line: specific edits'
  Invoke-Git $src branch line2 line | Out-Null
  Invoke-Git $wt cherry-pick -x $c3 | Out-Null
  Invoke-Git $src branch -f line2 line | Out-Null   # line2 = the same line state, for the second worktree
  Invoke-Git $src branch line3 line | Out-Null      # line3 = the same again, for the local-changes cases
  $lineHead = "$(Invoke-Git $wt rev-parse HEAD)".Trim()

  # --- dry run ---
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt, '-DryRun')
  Assert-True 'dry run: exit 3 at the predicted conflict' ($r.Code -eq 3 -and $r.Out -match 'CONFLICT predicted' -and $r.Out -match 'b\.txt') $r.Out
  Assert-True 'dry run: classes identical / present / same patch / present (empty)' ($r.Out -match "$($c1.Substring(0,10)) identical" -and $r.Out -match "$($c3.Substring(0,10)) present" -and $r.Out -match "$($c4.Substring(0,10)) same patch" -and $r.Out -match "$($c5.Substring(0,10)) present \(empty\)") $r.Out
  Assert-True 'dry run: does not stop at the conflict, c6 and c7 classified after it' ($r.Out -match "$($c6.Substring(0,10)) identical" -and $r.Out -match "$($c7.Substring(0,10)) same patch" -and $r.Out -match '1 predicted conflict\(s\): the real run stops at the first') $r.Out
  Assert-True 'dry run: c7 marked as touching the conflicted b.txt, c6 not; no tier on a line with a conflict' ($r.Out -match "$($c7.Substring(0,10)) same patch\s+c7: [^\r\n]*touches b\.txt of an earlier predicted conflict" -and $r.Out -notmatch "$($c6.Substring(0,10)) identical\s+c6: [^\r\n]*touches" -and $r.Out -notmatch 'tier of') $r.Out
  Assert-True 'dry run: the worktree is untouched'("$(Invoke-Git $wt rev-parse HEAD)".Trim() -eq $lineHead -and -not (& git -C $wt status --porcelain) -and -not (Test-PickInProgress $wt)) ''

  # --- real run: stops at c2 ---
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt)
  Assert-True 'real run: exit 3, conflict on b.txt with its hunk' ($r.Code -eq 3 -and $r.Out -match 'CONFLICT' -and $r.Out -match 'b\.txt' -and $r.Out -match 'hunk at line 5' -and $r.Out -match 'b line-specific') $r.Out
  Assert-True 'real run: c1 identical and c4 same patch picked, c3 present, c5 skipped empty' ($r.Out -match "$($c1.Substring(0,10)) identical" -and $r.Out -match "$($c4.Substring(0,10)) same patch" -and $r.Out -match "$($c3.Substring(0,10)) present" -and $r.Out -match "$($c5.Substring(0,10)) present \(empty\)") $r.Out
  Assert-True 'real run: the pick is left in progress, c6 not attempted' ((Test-PickInProgress $wt) -and $r.Out -notmatch $c6.Substring(0, 10)) $r.Out
  $log = @(Invoke-Git $wt log --format=%B -n 2)
  Assert-True 'real run: picks carry the -x trailer' ((($log -join "`n") -match "cherry picked from commit $c4") -and (($log -join "`n") -match "cherry picked from commit $c1")) ($log -join "`n")

  # --- a pick in progress is refused ---
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt)
  Assert-True 'rerun while the pick is in progress => exit 2' ($r.Code -eq 2 -and $r.Out -match 'in progress') $r.Out

  # --- resolve, continue, rerun the same list ---
  $b = Get-Lines $wt 'b.txt'; $b = @($b | Where-Object { $_ -notmatch '^(<<<<<<<|=======|>>>>>>>)' -and $_ -ne 'b changed on main' }); $b[4] = 'b line-specific, adapted'; Set-Lines $wt 'b.txt' $b
  Invoke-Git $wt add b.txt | Out-Null
  $env:GIT_EDITOR = 'true'
  Invoke-Git $wt cherry-pick --continue | Out-Null
  Remove-Item Env:GIT_EDITOR
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt)
  Assert-True 'rerun after resolving: exit 0, c2 present (adapted), c6 picked identical' ($r.Code -eq 0 -and $r.Out -match "$($c2.Substring(0,10)) present \(adapted\)" -and $r.Out -match "$($c6.Substring(0,10)) identical" -and $r.Out -match "$($c1.Substring(0,10)) present") $r.Out
  Assert-True 'rerun after resolving: tier of the new range and completeness printed' ($r.Out -match 'tier of [0-9a-f]{10}\.\.[0-9a-f]{10}: T4' -and $r.Out -match 'every commit is on the line') $r.Out
  Assert-True 'after the picks: the note that a clean pick is not a compile (build of the tier)' ($r.Out -match 'clean pick .* is a textual merge, not a compile' -and $r.Out -match 'the tier''s build proves it') $r.Out

  # --- second line by -Lines: the same conflict, replayed by rerere, then -AbortOnConflict ---
  Invoke-Git $src worktree add --quiet $wt2 line2 | Out-Null
  $before = "$(Invoke-Git $wt2 rev-parse HEAD)".Trim()
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', "$wt2,$wt", '-DryRun')
  Assert-True 'dry run over two lines: the conflict on the first does not stop the second' ($r.Code -eq 3 -and $r.Out -match "=== line2 " -and $r.Out -match "=== line " -and $r.Out -match 'nothing new on this line') $r.Out
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Lines', 'line2', '-AbortOnConflict')
  Assert-True '-Lines maps the branch to its worktree; rerere replays the recorded resolution' ($r.Code -eq 3 -and $r.Out -match [regex]::Escape($wt2) -and $r.Out -match 'rerere replayed') $r.Out
  Assert-True '-AbortOnConflict: no pick in progress, clean tree, c1 and c4 kept' (-not (Test-PickInProgress $wt2) -and -not (& git -C $wt2 status --porcelain --untracked-files=no) -and @(Invoke-Git $wt2 rev-list "$before..HEAD").Count -eq 2) $r.Out

  # --- local changes on the line (a red-first guard written before the pick) ---
  Invoke-Git $src worktree add --quiet $wt3 line3 | Out-Null
  $before3 = "$(Invoke-Git $wt3 rev-parse HEAD)".Trim()
  Set-Lines $wt3 'f.txt' @('f guard written red-first')   # tracked, touched by no commit of the list
  Set-Lines $wt3 'guard.txt' @('untracked guard')          # untracked, outside the picks
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt3)
  Assert-True 'local tracked change without -AllowLocalChanges => exit 2, names the file and the switch' ($r.Code -eq 2 -and $r.Out -match 'f\.txt' -and $r.Out -match '-AllowLocalChanges' -and $r.Out -match 'stash') $r.Out
  Edit-Line $wt3 'a.txt' 0 'a guard in a picked file'
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt3, '-AllowLocalChanges')
  Assert-True '-AllowLocalChanges: a change in a file a pick touches => exit 2 naming it, nothing picked' ($r.Code -eq 2 -and $r.Out -match 'a commit still to pick touches \(a\.txt\)' -and "$(Invoke-Git $wt3 rev-parse HEAD)".Trim() -eq $before3) $r.Out
  Invoke-Git $wt3 checkout -- a.txt | Out-Null
  Set-Lines $wt3 'c.txt' @('untracked copy of what c6 adds')
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt3, '-AllowLocalChanges')
  Assert-True 'an untracked file in a path a pick adds => exit 2 naming it' ($r.Code -eq 2 -and $r.Out -match 'untracked files in paths a commit still to pick touches \(c\.txt\)') $r.Out
  Remove-Item -LiteralPath (Join-Path $wt3 'c.txt')
  Invoke-Git $wt3 add f.txt | Out-Null
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt3, '-AllowLocalChanges')
  Assert-True 'a staged change => exit 2 even with -AllowLocalChanges' ($r.Code -eq 2 -and $r.Out -match 'staged changes \(f\.txt\)') $r.Out
  Invoke-Git $wt3 restore --staged f.txt | Out-Null
  $r = Invoke-Tool @('-Source', $src, '-Commits', $all, '-Worktree', $wt3, '-AllowLocalChanges', '-AbortOnConflict')
  $f = (Get-Lines $wt3 'f.txt') -join ''
  Assert-True '-AllowLocalChanges: picks, empty-pick skip and abort run; c1 and c4 committed' ($r.Code -eq 3 -and $r.Out -match "$($c5.Substring(0,10)) present \(empty\)" -and $r.Out -match 'aborted' -and @(Invoke-Git $wt3 rev-list "$before3..HEAD").Count -eq 2) $r.Out
  Assert-True '-AllowLocalChanges: the guard edit and the untracked guard survive, outside the commits' ($f -eq 'f guard written red-first' -and (Test-Path -LiteralPath (Join-Path $wt3 'guard.txt')) -and -not (@(Invoke-Git $wt3 diff --name-only "$before3..HEAD") -contains 'f.txt') -and (@(Invoke-Git $wt3 diff --name-only) -contains 'f.txt')) "f.txt = $f"

  # --- usage errors ---
  $r = Invoke-Tool @('-Source', $src, '-Commits', $c1, '-Lines', 'nope')
  Assert-True 'unknown line => exit 2' ($r.Code -eq 2 -and $r.Out -match 'no worktree') $r.Out
  $r = Invoke-Tool @('-Source', $src, '-Commits', 'deadbeef', '-Worktree', $wt)
  Assert-True 'unknown commit => exit 2' ($r.Code -eq 2) $r.Out
  Invoke-Git $src checkout --quiet -b side "$c1^" | Out-Null
  Set-Lines $src 'g.txt' @('g'); $null = Save-Commit $src 'side'
  Invoke-Git $src checkout --quiet main | Out-Null
  Invoke-Git $src merge --quiet --no-ff -m merge side | Out-Null
  $merge = "$(Invoke-Git $src rev-parse HEAD)".Trim()
  $r = Invoke-Tool @('-Source', $src, '-Commits', $merge, '-Worktree', $wt)
  Assert-True 'merge commit => exit 2' ($r.Code -eq 2 -and $r.Out -match 'merge commit') $r.Out
  $r = Invoke-Tool @('-Source', $src, '-Commits', "$c1...$c2", '-Worktree', $wt)
  Assert-True 'three-dot range => exit 2' ($r.Code -eq 2) $r.Out
} finally {
  Remove-Item Env:GIT_EDITOR -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures -gt 0) {
  Write-Host "$failures self-test case(s) failed"
  exit 1
}
Write-Host 'All self-test cases passed'
exit 0
