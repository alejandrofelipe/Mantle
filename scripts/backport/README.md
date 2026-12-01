# backport — scripted cherry-picks onto release lines (R5)

`Invoke-Backport.ps1` implements section 7 of the
[test-volume strategy](../../../tinkers/docs/superpowers/plans/2026-11-30-test-volume-and-resolution-strategy.md): it picks
source commits onto one or more release-line worktrees with `git cherry-pick -x`, classifies each commit, stops at the first
conflict with a report, and prints the tier each line needs (through `Get-VerificationTier.ps1`).

```powershell
# what would happen (git merge-tree simulation: no ref, index or file of the worktrees changes; classifies every commit)
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\backport\Invoke-Backport.ps1" -Source "C:\Users\aleja\DEV\New Tinkers\tinkers" -Commits 98b4de0535..fc5d164c9e -Lines 1.21.11,1.21.10 -DryRun
# pick for real (lines = branch names mapped to their worktrees; or -Worktree <dir>)
pwsh -NoProfile -File "...\Invoke-Backport.ps1" -Source "...\tinkers" -Commits 98b4de0535..fc5d164c9e -Lines 1.21.11
```

| Class | Meaning |
|---|---|
| `present` | already on the line with the same patch id (`git cherry <line> <c> <c>^` marks it `-`); skipped |
| `present (adapted)` | on the line through a `(cherry picked from commit <c>)` trailer but with another patch id (resolved by hand when it was picked); skipped |
| `identical` | clean pick, same patch id, and every file the commit touches now equals the source commit's blob |
| `same patch` | clean pick, same patch id, a touched file differs elsewhere between the lines (it may still not compile, see below) |
| `adapted` | clean pick whose patch id changed (the 3-way merge altered a hunk) |
| `present (empty)` | the pick came out empty (the line already has the change in another form); `--skip`ped |
| `conflict` | the run stops here (`-DryRun`: predicted, and the simulation goes on) |

- **Clean is not compiled:** the classes describe the text of the merge, not the build. A `same patch` (or even `identical`)
  pick can still fail to compile on the line: in the 1.21.1 pilot a `same patch` pick lost an import the line's file did not
  have. Every pick range still needs the `build` of its tier (T1 and up; the script prints this after the picks), and a
  line-specific fix goes in its own `fix(<line>): adapt …` commit.
- **Dry run:** `-DryRun` classifies **every** commit of every line and does not stop at a predicted conflict: the simulation
  continues without the conflicting commit, so a later commit that touches one of its files is marked "touches <file> of an
  earlier predicted conflict" (its class may change once the conflict is resolved). A line with a predicted conflict prints
  how many and the one the real run will stop at, and no tier (the real run prints it after the resolution). Exit `3` when any
  conflict is predicted. Only the real run stops at the first conflict.

- **Order and cascade:** commits are picked in the given order (a range `A..B` expands oldest first; merges are refused).
  Pick from the nearest already-adapted line when cascading (COMMANDS.md "Backport lines"); the trailer then names the
  intermediate commit, which `git cherry` still matches by patch id.
- **Conflicts:** rerere is on for the picks (`-c rerere.enabled=true -c rerere.autoUpdate=false`, both repositories also have
  it in their config); a replayed resolution is left unstaged and the file is named "rerere replayed …": review `git diff`,
  then `git add`. Without replay the conflicted files and their hunks (with line numbers) are printed. The pick stays in
  progress: resolve minimally, say what was adapted in the message, `git cherry-pick --continue`, and rerun the same command
  (picked commits are recognised as present, so the rerun continues after the conflict). `-AbortOnConflict` aborts instead.
  Line-specific follow-ups belong in a separate `fix(<line>): adapt …` commit.
- **Preconditions** (exit 2): no cherry-pick / revert / merge / rebase in progress; no staged change; no uncommitted change
  in a tracked file (unless `-AllowLocalChanges`, below); no untracked file in a path that a commit still to pick touches (git
  would refuse to overwrite it mid-run); each `-Lines` branch is checked out in a worktree of `-Source`.
- **Red-first guards written before the picks** (the guard proven red on the line, then the fix picked): an untracked new
  file is accepted as is. An edit to a tracked file (e.g. a new case in an existing gametest class) needs `-AllowLocalChanges`,
  which accepts unstaged tracked changes as long as no commit still to pick touches those files (checked up front, exit 2
  naming them). Git leaves such files alone in a pick, an empty-pick `--skip` and an `--abort` (the self-test checks all
  three). When resolving a conflict with local changes around, `git add` only the resolved files, never `-A`. If the guard
  sits in a file the picks touch, commit it first or `git stash push -- <files>` before and `git stash pop` after.
- **After the picks** of a line: `Get-VerificationTier` on `<old head>..HEAD` (tier, carry-forward verdict, Invoke-Battery
  line) and a completeness check (every commit on the line by patch id or trailer). Generated files picked as `identical`
  are only identical for the strategy's purpose once `runData` (+ `runServerData`) leaves the tree clean on that line.
- Exit codes: `0` done, `3` stopped at a conflict, `2` usage or precondition error, `1` unexpected git failure.
- **Self-test:** `Test-Backport.ps1` builds a throwaway repo with a source branch and two line worktrees and checks the dry
  run (every commit classified past a predicted conflict, the commit touching its file marked, a second line not stopped), the
  stop at a conflict (pick left in progress, hunk printed), the refusal while it is in progress, the rerun after the
  resolution (adapted + identical + tier + completeness), rerere replaying the same conflict on a second line reached by
  `-Lines`, `-AbortOnConflict`, the local-change preconditions (tracked change without the switch, in a picked file, an
  untracked file in a picked path, a staged change) and a run with `-AllowLocalChanges` whose guard edit and untracked guard
  survive the picks, the empty-pick skip and the abort, and usage errors.

Replayed on the shipped 3.18.2 backport (`-Lines 26.1.2 -DryRun`): the four test commits are `present`, `98b4de0535` and
`2aee9d877b` `present (adapted)` (picked with `-x`, patch id changed while picking), nothing new on the line.
