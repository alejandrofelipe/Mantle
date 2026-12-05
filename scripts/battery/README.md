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
  vanilla's missing texture messages, shader errors (up to 26.2 a `shader … compile/link … error/fail` line; 26.3 `Couldn't
  compile pipeline`, `Couldn't compile program for pipeline`, `Couldn't compile <stage> shader for pipeline`, `Couldn't find
  source for <TYPE> shader`, `Failed to load optional/required shader programs`: a pipeline that fails is skipped and its
  geometry vanishes) and a `FATAL` `Error executing task` must all be 0. Any hit makes the step
  red (exit 1, record `red`) even when Gradle exited 0 and `uitest-results.json` says `ok`; a client log older than the step is
  not read.

- **Shared asset index guard.** NeoGradle keeps **one** `caches\minecraft\assets\indexes\asset-index.json` (+ `assets\objects`)
  under the Gradle user home for every Minecraft version. A Gradle run of another checkout on another version (`runData`,
  `runGameTestServer`, a `build` that runs `DownloadAssets`, a client) rewrites it and drops the other versions' objects at any
  time; a uitest client starting meanwhile logs `Failed to open pack …assets\objects\<hash>`, reloads, runs NeoForge common
  setup twice (`A command suggestion provider is already registered with the name 'mantle:registry'`), lands in a broken mod
  state and sits on the error screen forever. The battery therefore:
  - keeps a **machine-wide uitest lock** at `%LOCALAPPDATA%\NewTinkers\uitest.lock` (`-UitestLock <path>` or
    `$env:NT_UITEST_LOCK` override it; the self-test uses its own). Content: JSON with the owner `pid`, its
    `processStartTicks` (so a reused PID is not mistaken for the owner), `repo` and `startedAt`. A lock whose owner is gone
    (or whose PID now belongs to another process, or that stayed unreadable for 30 s) is **stale**: waiters ignore it with a
    warning and the next uitest step takes it over;
  - makes **every Gradle step wait while another process holds the lock** (status line every 60 s, poll `-LockPollSeconds`,
    default 10; after `-LockTimeoutSeconds`, default 5400, the run stops with result `error`);
  - in a **uitest step**: takes the lock (same wait); before **each** attempt (the retry too) waits until no Gradle process of
    another checkout runs (`java`/`javaw` with `gradle|neoforge|minecraft` in the command line, or a `cmd.exe` running a
    `gradlew.bat` that has not started its JVM yet; not under this checkout pair, not below this battery's own process, a
    `PrismLauncher` game excluded), confirmed by a second empty poll up to 5 s later (a `gradlew` started by a battery that saw
    the lock free just before it was taken is still caught); after `-JvmWaitSeconds`, default 1800, it goes on with a warning;
    `-SkipJvmWait` skips it. Then it runs the line's
    `neoFormJoined<mc>-<suffix>DownloadAssets --rerun "-Pnet.neoforged.gradle.caching.enabled=false"` in the Tinkers checkout
    (task name from the newest `build\neoForm\neoFormJoined<mc>-*` folder of the line, else from `gradlew tasks --all`; none
    found = refresh skipped with a warning), then the uitest under a **watchdog** that reads the client log as it grows. On
    `Failed to open pack …assets\objects`, `Failed to wait for future`, the duplicate `mantle:registry` or `to a broken mod
    state` it kills the client JVM, found **by process tree**: a `java`/`javaw` below the `cmd.exe` running `gradlew.bat` that
    this battery started, that is not Gradle's wrapper, daemon or worker (not by command line: Gradle shortens a long client
    command line with a pathing jar; never another battery's client). If none is found, or that `gradlew` tree has not ended
    `-WatchdogGraceSeconds` (default 30) after the kill, it stops the whole `gradlew` tree, so the battery never hangs holding
    the lock. With a missing asset object in the log the step is an **environment** failure and the uitest is retried **once**
    after another refresh; without one (a broken mod state of its own) it is red at once (`CLIENT STUCK AT STARTUP`), no retry.
    A failed refresh is an environment failure and the client is not started. The lock is released after the step and in the
    run's `finally` (errors, Ctrl+C).
  - Start times come from `Get-Process`, else `Win32_Process.CreationDate` (readable for system processes without elevation). A
    lock whose recorded PID now runs with another or an unreadable start time is stale (the owner is a battery pwsh of this user,
    whose start time is always readable; e.g. a lock left before a reboot whose PID became a service); a live PID with no recorded
    start time counts as the owner.
  - Not covered: a Gradle command started by hand (outside the battery) does not look at the lock. COMMANDS.md "Shared asset
    index" has the rule for hand runs and the manual recovery.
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
- **Record** `build\battery\<sha>.json`: head, branch, dirty flag, tier, options, the uitest lock path, each step (command,
  exit code, seconds, log; `lockWaitSeconds` only on a Gradle step that actually waited for the lock; for a uitest step
  `seconds` is the uitest Gradle run(s) only and `stepSeconds` the wall time including `lockWaitSeconds` (always written),
  `jvmWaitSeconds` (sum over the attempts; `null` with `-SkipJvmWait`) and the refreshes; also `lockTakeover`,
  `jvmWaitTimedOut` / `jvmBlocking`, `assets` (task, exit code, seconds, log of each refresh), `attempts` (exit code, Gradle
  seconds, log, `jvmWaitSeconds` and the watchdog hit: signature, line, `assetIndex`, `killed` client PIDs, `treeKilled` /
  `treeKilledPids`), `watchdogKills` (attempts where the watchdog actually killed something), `retries`), counts, jar version lines, client-log findings per uitest step, the failed-only plan, the manual
  remainder, the result (`green` / `red` / `error`). A dirty tree is recorded and does not certify the head commit. `gradlew clean` deletes it.
- Exit codes: `0` green, `1` red, `2` pre-flight refused or usage error.
- **Self-test:** `Test-Battery.ps1` checks the parsers (`Battery.psm1`) on `fixtures\`, the `-DryRun` plans of every tier
  and both layouts, and full runs against a fake checkout pair whose `gradlew.bat` only copies fixture outputs (red uitest
  with predecessors, environment and framework failures, client-log hits turning a Gradle-green T2 slice and T4 red, a green
  T4 on a clean client log with an orphan to sweep, the dirty-tree rule, the leftover refusal), and the plans of a line
  with and without uitest tags and with and without a `serverData` run. The asset index guard: the fatal signatures on
  `fixtures\uitest-asset-index.log` / `uitest-broken-mod-state.log` (and no hit on the clean and red-but-running logs),
  `DownloadAssets` discovery on folder names and on `fixtures\gradle-tasks-all.txt` (a real 26.2 `tasks --all` excerpt), the
  process filters on a synthetic process tree (other checkouts' JVMs and `gradlew.bat` cmd, this battery's tree, the client
  found by tree with a pathing-jar command line), the confirming second poll, the lock (acquire, re-entry, release, held by a
  live process, unreadable start time, PID reuse, dead owner, stale takeover, a file being written), the watchdog on a growing
  log (and not on the previous run's), and full runs: the refresh and the lock around the client, a failed refresh, a stuck
  client killed and retried green (other checkouts' JVMs waited for again before the retry), killed twice (environment), a
  broken mod state without an asset line (red, no retry), no client JVM to kill and a Gradle that does not return after the
  kill (the `gradlew` tree is stopped), Gradle steps waiting for another holder (timeout, release, stale). The watchdog runs
  start a real `java.exe` (from `JAVA_HOME` or `PATH`; skipped without one) as the stuck client, with a command line outside
  the checkout pair; "killed" is proven by the attempt ending well before the stand-in's 60 s sleep.
