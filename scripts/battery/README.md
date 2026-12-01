# battery — run a verification tier and record it

`Invoke-Battery.ps1` runs the Gradle tasks of one tier of [`docs/COMMANDS.md` "Verification tiers"](../../docs/COMMANDS.md#verification-tiers)
in order, one at a time, stops at the first failure and writes the certification record `build\battery\<sha>.json` in the
checkout. It replaces the ad-hoc `battery.ps1` / `run.ps1` / `release-battery.ps1` scratchpad scripts.
`Get-VerificationTier.ps1` prints the matching `Invoke-Battery` line for a range.

```powershell
# what a tier would run (no Gradle, no record): pre-flight + plan
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\battery\Invoke-Battery.ps1" -Repo "C:\Users\aleja\DEV\New Tinkers\tinkers" -Tier 4 -Vulkan -DryRun
# a runtime change in the smeltery: build + gametest + "-PuitestTags=fluid,smoke"
pwsh -NoProfile -File "...\Invoke-Battery.ps1" -Repo "...\tinkers" -Tier 3 -Tags fluid
# test-only uitest change: build + the changed scenarios alone + their slice
pwsh -NoProfile -File "...\Invoke-Battery.ps1" -Repo "...\tinkers" -Tier 2 -Only use_model_ -Tags render
# certification of a release candidate (background it: 13-20 min)
pwsh -NoProfile -File "...\Invoke-Battery.ps1" -Repo "...\tinkers" -Tier 4
```

| Tier | Steps (Mantle: Mantle `build`, then the Tinkers `build` and the suites in `-Tinkers`, default `..\tinkers`) |
|---|---|
| T0 | nothing |
| T1 | `build` |
| T2 | `build` [+ `runData` + `runServerData` + golden diff with `-Datagen`] [+ `runGameTestServer` with `-GameTest`] [+ uitest `-PuitestOnly=<-Only>`] [+ uitest `-PuitestTags=<-Tags>`] |
| T3 | `build` + `runGameTestServer` [+ uitest `-Only` alone] + uitest `-Tags` + `smoke` |
| T4 | `build` + `runData` + `runServerData` + golden diff + `runGameTestServer` + full `runClientUiTest` [+ Vulkan slice `render,fluid,book,smoke` with `-Vulkan`] + the jar's `neoforge.mods.toml` version lines; prints the manual remainder (PNG sample review, `mantle_range` against the Mantle tag) |

- **`runServerData` only where it exists:** planned when the checkout's `build.gradle` declares a `serverData` run (1.21.4+,
  i.e. the `1.21.3` branch and newer); the 1.21.1 line has a single `data` run, so there `-Datagen` / T4 run `runData` + the
  golden diff and print a note.
- **Lines without uitest tags** (1.21.1 … 1.21.11; detected from the Tinkers `build.gradle`: does it pass
  `mantle.uitest.tags`? Without a `build.gradle`, `minecraft_version` `1.*` = no tags): `-PuitestTags` is never passed there
  (the line would ignore it and run the whole suite). A T2/T3 slice (`-Tags`, and T3's implicit `smoke`) needs the scenario id
  tokens in `-Only`: with `-Only` the run warns and runs `-PuitestOnly` only (step `runClientUiTest (changed + slice ids)`);
  without it the run refuses (exit 2). `-Vulkan` (a tag slice, 26.2+) is refused there too.

- **Client-log checks after every uitest step** (T2 and T3 slices too, COMMANDS.md "Client log checks" and the result-reading
  rule): `Duplicate sprite`, `Can't create item stack`, creative tab duplicates, `Error drawing entity`, `Missing FluidModel`,
  vanilla's missing texture messages, shader errors and a `FATAL` `Error executing task` must all be 0. Any hit makes the step
  red (exit 1, record `red`) even when Gradle exited 0 and `uitest-results.json` says `ok`; a client log older than the step is
  not read.

- **Pre-flight** (refuses with exit 2): a leftover `java`/`cmd`/… process of the project sweep filter whose command line
  contains this checkout pair's folder (the parent of `repo\` and `tinkers\`, so parallel agents in other worktrees are not
  seen); when a uitest step is planned, a locked session (see below; `-SkipLockCheck` overrides a false positive); a
  `JAVA_HOME` without `bin\java.exe`. `JAVA_HOME` defaults from `minecraft_version` (Java 21 for `1.*`, 25 otherwise) and is
  restored afterwards.
- **Lock detection** (`Test-SessionLocked`): locked when the input desktop is not `Default` (or cannot be opened) or
  `LogonUI.exe` runs. Verified on this machine (Windows 10 19045) in the unlocked state only: input desktop `Default`, no
  `LogonUI.exe`. The locked state cannot be produced by an agent without locking the user's session; it rests on Windows
  behaviour (input switches to the `Winlogon` desktop and `LogonUI.exe` runs while locked). A UAC prompt also switches to
  the secure desktop, so a positive can be transient.
- **Each step** logs to `build\battery\<sha10>-<n>-<step>.log`; the report prints only the summary and, on a red step, the
  last 25 log lines.
- **Counts:** unit from `build\test-results\test\TEST-*.xml` (Tinkers), gametest from the vanilla summary in
  `run\gameTestServer\logs\latest.log` (`All N required tests passed`, `N required tests failed` + the `- <id>:` lines,
  `N optional tests failed`), uitest from `run\clientUiTest\uitest-results.json` (only when written by this run).
- **A red uitest step** prints the failed ids, the scenario that ran before each (from the client log's `uitest: [n/N] <id>`)
  and the failed-only commands (alone, twice; with the predecessor). A run with no results file, no `mantle:suite_setup`, or
  only suite results red (`mantle:suite_setup`, `mantle:filter`, `suite` = the suite timeout, …) is an **environment
  failure**: no rerun command is printed (an empty `-PuitestOnly=` would run the whole suite). Exception: `mantle:suite_setup`
  failed by the baseline reset before the first scenario (`baseline reset after it: …`) is a **suite framework failure** (the
  world loaded; investigate `UiTestBaseline`), also without a rerun command.
- **Dirty tree:** a tracked change anywhere or an untracked file under `src/` (an untracked `.java` is compiled in).
- **Sweep:** at the end and on any error, every process of the pair still alive is stopped (the daemon is disabled, so it is
  an orphan) and listed in the record (`sweptOrphans`).
- **Record** `build\battery\<sha>.json`: head, branch, dirty flag, tier, options, each step (command, exit code, seconds,
  log), counts, jar version lines, client-log findings per uitest step, the failed-only plan, the manual remainder, the result
  (`green` / `red` / `error`). A dirty tree is recorded and does not certify the head commit. `gradlew clean` deletes it.
- Exit codes: `0` green, `1` red, `2` pre-flight refused or usage error.
- **Self-test:** `Test-Battery.ps1` checks the parsers (`Battery.psm1`) on `fixtures\`, the `-DryRun` plans of every tier
  and both layouts, and full runs against a fake checkout pair whose `gradlew.bat` only copies fixture outputs (red uitest
  with predecessors, environment and framework failures, client-log hits turning a Gradle-green T2 slice and T4 red, a green
  T4 on a clean client log with an orphan to sweep, the dirty-tree rule, the leftover refusal), and the plans of a line
  with and without uitest tags and with and without a `serverData` run.
