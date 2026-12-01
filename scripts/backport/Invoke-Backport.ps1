<#
.SYNOPSIS
  Cherry-picks source commits onto release-line worktrees (R5), classifies each commit and prints the tier each line needs.

.DESCRIPTION
  Strategy doc section 7 (tinkers/docs/superpowers/plans/2026-11-30-test-volume-and-resolution-strategy.md). For each target
  line, in its own worktree and in the given order:
    - a commit already on the line is skipped: same patch id (`git cherry`) or a `(cherry picked from commit <sha>)` trailer
      (the latter = it was adapted when picked);
    - otherwise `git cherry-pick -x` with rerere on (`-c rerere.enabled=true -c rerere.autoUpdate=false`: a replayed
      resolution is left unstaged for review);
    - a clean pick is classified: identical (same patch id and every touched file now equals the source commit's blob),
      same patch (same patch id, a touched file differs elsewhere between the lines) or adapted (the patch id changed);
    - a pick that turns out empty (the change is already there in another form) is skipped (`--skip`) and reported;
    - the first conflict stops everything: the conflicted files and hunks are printed, files whose markers rerere already
      replayed are named, and the pick is left in progress to resolve (`-AbortOnConflict` aborts it instead). Rerunning with
      the same commit list after `git cherry-pick --continue` is safe: the picked commits are recognised as present.
  After a line's picks, Get-VerificationTier.ps1 classifies <old head>..HEAD and the tier, the carry-forward verdict and the
  Invoke-Battery line are printed. -DryRun simulates the picks with `git merge-tree --write-tree` (no ref, index or file of
  the worktree changes) and classifies every commit of every line without stopping: a predicted conflict is reported and the
  simulation goes on without that commit (a later commit touching one of its files is marked, its class may change once the
  conflict is resolved); the tier is left to the real run on a line with a predicted conflict.

  Exit codes: 0 done, 3 stopped at a conflict (dry run: at least one conflict predicted), 2 usage or precondition error
  (dirty worktree, pick in progress, unknown line), 1 unexpected git failure.

.PARAMETER Commits
  Source commits in order: shas, or ranges A..B (expanded oldest first, merges refused). Comma-separated strings work.

.PARAMETER Lines
  Target release lines = branch names; each is mapped to the worktree that has it checked out (git worktree list of -Source).

.PARAMETER Worktree
  Target worktrees given directly (in addition to -Lines).

.PARAMETER Source
  A checkout of the repository the commits come from (worktrees share the object store). Default: the current folder.

.PARAMETER AllowLocalChanges
  Accept unstaged changes to tracked files (e.g. a red-first guard written on the line before the pick) when no commit still
  to pick touches them; git leaves such files alone in a pick, an empty-pick --skip and an --abort. Staged changes are always
  refused. Untracked files are always accepted unless a commit still to pick touches their path (git would refuse the pick).

.EXAMPLE
  ./Invoke-Backport.ps1 -Source C:\dev\tinkers -Commits 98b4de0535..fc5d164c9e -Lines 1.21.11,1.21.10 -DryRun
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string[]]$Commits,
  [string[]]$Lines = @(),
  [string[]]$Worktree = @(),
  [string]$Source = (Get-Location).Path,
  [switch]$DryRun,
  [switch]$AbortOnConflict,
  [switch]$AllowLocalChanges
)

$ErrorActionPreference = 'Stop'
$classifier = Join-Path (Split-Path $PSScriptRoot -Parent) 'verify-tier\Get-VerificationTier.ps1'

function Exit-With([int]$code, [string]$message) { Write-Host $message; exit $code }
function Split-List([string[]]$values) { return @($values | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }

function Invoke-GitText([string]$dir) {
  $out = & git -C $dir @args 2>&1
  if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed in ${dir}: $($out | Out-String)" }
  return @($out | ForEach-Object { "$_" })
}

if (-not (Test-Path -LiteralPath $Source -PathType Container)) { Exit-With 2 "usage: source not found: $Source" }
$Source = (Resolve-Path -LiteralPath $Source).Path
$null = & git -C $Source rev-parse --git-dir 2>$null
if ($LASTEXITCODE -ne 0) { Exit-With 2 "usage: not a git checkout: $Source" }

# --- the commit list ---------------------------------------------------------------------------------------------------------
$list = New-Object System.Collections.Generic.List[string]
foreach ($item in (Split-List $Commits)) {
  if ($item -match '\.\.') {
    if ($item -match '\.\.\.') { Exit-With 2 "usage: use A..B, not A...B: $item" }
    $revs = & git -C $Source rev-list --reverse $item 2>$null
    if ($LASTEXITCODE -ne 0) { Exit-With 2 "usage: bad range $item" }
    foreach ($r in $revs) { $list.Add($r.Trim()) }
  } else {
    $sha = & git -C $Source rev-parse --verify --quiet "$item^{commit}" 2>$null
    if ($LASTEXITCODE -ne 0) { Exit-With 2 "usage: unknown commit $item" }
    $list.Add($sha.Trim())
  }
}
if ($list.Count -eq 0) { Exit-With 2 'usage: no commits' }
foreach ($c in $list) {
  $parents = @((& git -C $Source rev-list --parents -n 1 $c) -split ' ')
  if ($parents.Count -gt 2) { Exit-With 2 "usage: $($c.Substring(0, 10)) is a merge commit; pick its parent side explicitly" }
}
$subjects = @{}
foreach ($c in $list) { $subjects[$c] = (& git -C $Source log -1 --format=%s $c).Trim() }

# --- the targets -------------------------------------------------------------------------------------------------------------
$targets = New-Object System.Collections.Generic.List[object]
if ($Lines.Count) {
  $porcelain = Invoke-GitText $Source worktree list --porcelain
  $map = @{}; $current = $null
  foreach ($l in $porcelain) {
    if ($l -like 'worktree *') { $current = $l.Substring(9) }
    elseif ($l -like 'branch refs/heads/*') { $map[$l.Substring(18)] = $current }
  }
  foreach ($line in (Split-List $Lines)) {
    if (-not $map.ContainsKey($line)) { Exit-With 2 "precondition: no worktree has branch '$line' checked out (git -C `"$Source`" worktree add <dir> $line)" }
    $targets.Add([pscustomobject]@{ Line = $line; Dir = ($map[$line] -replace '/', '\') })
  }
}
foreach ($w in (Split-List $Worktree)) {
  if (-not (Test-Path -LiteralPath $w -PathType Container)) { Exit-With 2 "usage: worktree not found: $w" }
  $dir = (Resolve-Path -LiteralPath $w).Path
  $branch = (& git -C $dir rev-parse --abbrev-ref HEAD).Trim()
  $targets.Add([pscustomobject]@{ Line = $branch; Dir = $dir })
}
if ($targets.Count -eq 0) { Exit-With 2 'usage: give -Lines or -Worktree' }

# --- helpers -----------------------------------------------------------------------------------------------------------------
function Get-PatchId([string]$dir, [string]$rev) {
  $out = & git -C $dir show --format= --no-color --no-ext-diff $rev | & git -C $dir patch-id --stable
  if (-not $out) { return '' }
  return ("$out" -split ' ')[0]
}

function Test-InProgress([string]$dir) {
  foreach ($p in 'CHERRY_PICK_HEAD', 'sequencer', 'REVERT_HEAD', 'MERGE_HEAD', 'rebase-merge', 'rebase-apply') {
    $path = (& git -C $dir rev-parse --git-path $p).Trim()
    if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path $dir $path }
    if (Test-Path -LiteralPath $path) { return $p }
  }
  return $null
}

# is c already on the line? same patch id since the merge base (git cherry), or an -x trailer naming it
function Get-Presence([string]$dir, [string]$head, [string]$c) {
  $mark = (& git -C $dir cherry $head $c "$c^" 2>$null | Select-Object -First 1)
  if ("$mark" -match '^-\s') { return 'patch-id' }
  $trailer = & git -C $dir log --format=%H -F --grep="cherry picked from commit $c" -n 1 $head
  if ($trailer) { return 'trailer' }
  return $null
}

# the classes of section 7.1 for a commit n on the line that carries the change of source commit c
function Get-PickClass([string]$dir, [string]$c, [string]$n) {
  $same = (Get-PatchId $dir $c) -eq (Get-PatchId $dir $n)
  if (-not $same) { return 'adapted' }
  $files = @(& git -C $dir diff-tree --no-commit-id --name-only -r --no-renames $c)
  foreach ($f in $files) {
    $a = & git -C $dir rev-parse --verify --quiet "${c}:$f" 2>$null
    $b = & git -C $dir rev-parse --verify --quiet "${n}:$f" 2>$null
    if ("$a" -ne "$b") { return 'same patch' }
  }
  return 'identical'
}

# why the local state of a line worktree would make the picks unsafe (empty = fine): staged changes; unstaged tracked changes
# without -AllowLocalChanges or in a path a commit still to pick touches; an untracked file in such a path
function Get-LocalStateProblems([string]$dir, [string]$head) {
  $pending = @($list | Where-Object { -not (Get-Presence $dir $head $_) })
  $touched = New-Object System.Collections.Generic.HashSet[string]
  foreach ($c in $pending) { foreach ($f in @(& git -C $dir -c core.quotepath=false diff-tree --no-commit-id --name-only -r --no-renames $c)) { [void]$touched.Add("$f") } }
  $staged = @(& git -C $dir -c core.quotepath=false diff --cached --name-only)
  $unstaged = @(& git -C $dir -c core.quotepath=false diff --name-only)
  $untracked = @(& git -C $dir -c core.quotepath=false ls-files --others --exclude-standard)
  $problems = New-Object System.Collections.Generic.List[string]
  if ($staged.Count) { $problems.Add("staged changes ($($staged -join ', ')): a pick would refuse them; unstage (git restore --staged) or commit them") }
  if ($unstaged.Count -and -not $AllowLocalChanges) {
    $problems.Add("uncommitted changes in tracked files ($($unstaged -join ', ')): commit them, git stash push -- <files> (pop after the picks), or pass -AllowLocalChanges when no pick touches them")
  } elseif ($unstaged.Count) {
    $hit = @($unstaged | Where-Object { $touched.Contains($_) })
    if ($hit.Count) { $problems.Add("local changes in files a commit still to pick touches ($($hit -join ', ')): commit or stash them first") }
  }
  $hitUntracked = @($untracked | Where-Object { $touched.Contains($_) })
  if ($hitUntracked.Count) { $problems.Add("untracked files in paths a commit still to pick touches ($($hitUntracked -join ', ')): git would refuse to overwrite them; move them away or git stash push -u -- <files>") }
  return $problems.ToArray()
}

function Get-ConflictHunks([string]$dir, [string]$file, [int]$maxHunks = 3, [int]$maxLines = 14) {
  $path = Join-Path $dir $file
  if (-not (Test-Path -LiteralPath $path)) { return @('    (file deleted on one side)') }
  $lines = Get-Content -LiteralPath $path
  $out = New-Object System.Collections.Generic.List[string]
  $hunks = 0; $i = 0
  while ($i -lt $lines.Count -and $hunks -lt $maxHunks) {
    if ($lines[$i] -like '<<<<<<<*') {
      $hunks++
      $out.Add("    hunk at line $($i + 1):")
      $shown = 0
      while ($i -lt $lines.Count) {
        if ($shown -lt $maxLines) { $out.Add("      $($i + 1): $($lines[$i])"); $shown++ }
        if ($lines[$i] -like '>>>>>>>*') { break }
        $i++
      }
      if ($shown -ge $maxLines) { $out.Add('      ...') }
    }
    $i++
  }
  return $out.ToArray()
}

# --- run -----------------------------------------------------------------------------------------------------------------------
$table = New-Object System.Collections.Generic.List[object]
$exitCode = 0
$tiers = New-Object System.Collections.Generic.List[object]

foreach ($t in $targets) {
  $dir = $t.Dir
  Write-Host "=== $($t.Line) ($dir)$(if ($DryRun) { ' [dry run]' })"
  $base = "$(Invoke-GitText $dir rev-parse HEAD)".Trim()
  if (-not $DryRun) {
    $state = Test-InProgress $dir
    if ($state) { Exit-With 2 "precondition: $($t.Line) has a $state in progress; finish it (or --abort / --quit) first" }
    $problems = @(Get-LocalStateProblems $dir $base)
    if ($problems.Count) { Exit-With 2 "precondition: $($t.Line) has $($problems -join '; ')" }
    if ((& git -C $dir config --get rerere.enabled) -ne 'true') { Write-Host 'note: rerere.enabled is not set in this repository; enabled for these picks only' }
  }
  $head = $base
  $stopped = $false
  $conflictFiles = New-Object System.Collections.Generic.HashSet[string]

  foreach ($c in $list) {
    $short = $c.Substring(0, 10)
    $row = [ordered]@{ Line = $t.Line; Commit = $short; Subject = $subjects[$c]; Class = ''; Result = '' }
    $presence = Get-Presence $dir $head $c
    if ($presence) {
      $row.Class = if ($presence -eq 'patch-id') { 'present' } else { 'present (adapted)' }
      $row.Result = 'skipped'
      $table.Add([pscustomobject]$row); Write-Host ("  {0} {1,-18} {2}" -f $short, $row.Class, $row.Subject)
      continue
    }

    if ($DryRun) {
      # a predicted conflict does not stop the dry run: the simulated head stays without that commit, so a later commit that
      # touches one of its files is classified against a state the real run will not have (marked in the row)
      $caveat = ''
      if ($conflictFiles.Count) {
        $shared = @(& git -C $dir diff-tree --no-commit-id --name-only -r --no-renames $c | Where-Object { $conflictFiles.Contains("$_") })
        if ($shared.Count) { $caveat = " (touches $($shared -join ', ') of an earlier predicted conflict: may change once it is resolved)" }
      }
      $merged = @(& git -C $dir merge-tree --write-tree --name-only --merge-base="$c^" $head $c 2>&1)
      $code = $LASTEXITCODE
      if ($code -eq 0) {
        $tree = "$($merged[0])".Trim()
        $parentTree = (& git -C $dir rev-parse "$head^{tree}").Trim()
        if ($tree -eq $parentTree) {
          $row.Class = 'present (empty)'; $row.Result = 'would skip'
        } else {
          $sim = (& git -C $dir commit-tree $tree -p $head -m "backport simulation of $c").Trim()
          $row.Class = Get-PickClass $dir $c $sim; $row.Result = 'would pick'
          $head = $sim
        }
        $row.Result += $caveat
        $table.Add([pscustomobject]$row); Write-Host ("  {0} {1,-18} {2}{3}" -f $short, $row.Class, $row.Subject, $caveat)
        continue
      }
      if ($code -eq 1) {
        $files = @($merged | Select-Object -Skip 1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and $_ -notmatch '^(Auto-merging|CONFLICT)' })
        $row.Class = 'conflict'; $row.Result = "would stop$caveat"
        $table.Add([pscustomobject]$row)
        Write-Host ("  {0} {1,-18} {2}{3}" -f $short, 'CONFLICT predicted', $row.Subject, $caveat)
        foreach ($f in $files) { Write-Host "    $f"; [void]$conflictFiles.Add($f) }
        continue
      }
      throw "git merge-tree failed for ${short}: $($merged | Out-String)"
    }

    $out = & git -C $dir -c rerere.enabled=true -c rerere.autoUpdate=false cherry-pick -x $c 2>&1
    $code = $LASTEXITCODE
    if ($code -eq 0) {
      $n = "$(Invoke-GitText $dir rev-parse HEAD)".Trim()
      $row.Class = Get-PickClass $dir $c $n; $row.Result = "picked as $($n.Substring(0, 10))"
      $head = $n
      $table.Add([pscustomobject]$row); Write-Host ("  {0} {1,-18} {2}" -f $short, $row.Class, $row.Subject)
      continue
    }

    $unmerged = @(& git -C $dir diff --name-only --diff-filter=U)
    $staged = @(& git -C $dir diff --cached --name-only)
    if ((Test-InProgress $dir) -eq 'CHERRY_PICK_HEAD' -and $unmerged.Count -eq 0 -and $staged.Count -eq 0) {
      $null = & git -C $dir cherry-pick --skip 2>&1
      $row.Class = 'present (empty)'; $row.Result = 'skipped (empty pick)'
      $table.Add([pscustomobject]$row); Write-Host ("  {0} {1,-18} {2}" -f $short, $row.Class, $row.Subject)
      continue
    }
    if ($unmerged.Count -eq 0) { throw "git cherry-pick $short failed without a conflict: $($out | Out-String)" }

    $row.Class = 'conflict'; $row.Result = if ($AbortOnConflict) { 'aborted' } else { 'stopped (pick in progress)' }
    $table.Add([pscustomobject]$row)
    Write-Host ("  {0} {1,-18} {2}" -f $short, 'CONFLICT', $row.Subject)
    foreach ($f in $unmerged) {
      $hunks = @(Get-ConflictHunks $dir $f)
      if ($hunks.Count -eq 0) { Write-Host "    $f — rerere replayed a recorded resolution (no markers left): review git diff, then git add" }
      else { Write-Host "    $f"; foreach ($h in $hunks) { Write-Host $h } }
    }
    if ($AbortOnConflict) {
      $null = & git -C $dir cherry-pick --abort 2>&1
      Write-Host "  aborted: $($t.Line) is back at $($head.Substring(0, 10))"
    } else {
      Write-Host "  resolve in $dir (minimal, note the adaptation in the message), git add <the resolved files> (not -A, which would sweep local changes in), git cherry-pick --continue; then rerun this command with the same commit list (picked commits are skipped as present)"
    }
    $stopped = $true; break
  }

  if (-not $DryRun -and -not $stopped -and (Test-InProgress $dir)) { Write-Host "warning: $($t.Line) still has a sequencer state; clear it (git cherry-pick --quit)" }
  $predicted = @($table | Where-Object { $_.Line -eq $t.Line -and $_.Class -eq 'conflict' })
  if ($DryRun -and $predicted.Count) {
    Write-Host "  $($predicted.Count) predicted conflict(s): the real run stops at the first ($($predicted[0].Commit)); the tier is printed by the real run once they are resolved"
    $exitCode = 3
    continue
  }
  if ($head -ne $base -and -not $stopped) {
    Write-Host '  note: a clean pick (identical / same patch / adapted) is a textual merge, not a compile: same patch can still miss an import or a symbol the line lacks; the tier''s build proves it'
    if ($DryRun) {
      Write-Host "  tier: run Get-VerificationTier on the line after the picks (simulated head $($head.Substring(0, 10)) is not a branch)"
      $json = & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -File $classifier -Repo $dir -Range "$base..$head" -Json 2>$null
    } else {
      $json = & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -File $classifier -Repo $dir -Range "$base..HEAD" -Json 2>$null
    }
    $tierCode = $LASTEXITCODE
    if ($tierCode -le 4) {
      $v = ($json | Out-String) | ConvertFrom-Json
      $tiers.Add([pscustomobject]@{ Line = $t.Line; Tier = $v.label; Kinds = ($v.kinds -join ', '); Carry = $v.carryForward; Battery = $v.battery; Range = "$($base.Substring(0, 10))..$($head.Substring(0, 10))" })
      Write-Host "  tier of $($base.Substring(0, 10))..$($head.Substring(0, 10)): $($v.label) ($($v.kinds -join ', ')); carry-forward: $(if ($v.carryForward) { 'yes' } else { 'no' })"
      if ($v.battery) { Write-Host "  battery: $($v.battery)" }
      Write-Host '  before the line''s T4: every guard of the change (alone and in its slice), one mutation proof per adapted guard; T4 once at the line''s release head (COMMANDS.md "Backport lines")'
    } else {
      Write-Host "  tier: Get-VerificationTier failed (exit $tierCode)"
    }
  } elseif (-not $stopped) {
    Write-Host '  nothing new on this line'
  }
  if (-not $DryRun -and -not $stopped) {
    $missing = @($list | Where-Object { -not (Get-Presence $dir 'HEAD' $_) })
    $skippedEmpty = @($table | Where-Object { $_.Line -eq $t.Line -and $_.Class -eq 'present (empty)' } | ForEach-Object { $_.Commit })
    $missing = @($missing | Where-Object { $_.Substring(0, 10) -notin $skippedEmpty })
    if ($missing.Count) { Write-Host "  completeness: $($missing.Count) commit(s) not found on the line: $(($missing | ForEach-Object { $_.Substring(0, 10) }) -join ', ')" }
    else { Write-Host '  completeness: every commit is on the line (git cherry / -x trailer)' }
  }
  if ($stopped) { $exitCode = 3; break }
}

Write-Host ''
Write-Host 'Summary:'
$table | Format-Table -AutoSize Line, Commit, Class, Result, Subject | Out-String -Width 220 | Write-Host
if ($tiers.Count) { $tiers | Format-Table -AutoSize Line, Range, Tier, Kinds, Carry | Out-String -Width 220 | Write-Host }
exit $exitCode
