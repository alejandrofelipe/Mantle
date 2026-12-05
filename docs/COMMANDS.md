# Build & Run Commands — Mantle / TinkersConstruct (MC 26.2 / NeoForge 26.2.0.95)

> **Current target: MC 26.2 / NeoForge 26.2.0.95** (branch `26.2` in both repos, the M8 release `1.19` / `3.18.0` plus the post-M8 patch: **Mantle `1.19.1` / Tinkers `3.18.1`**, tags `v26.2-1.19.1` / `v26.2-3.18.1`, and Tinkers **`3.18.2`** (tool item model use states; tag `v26.2-3.18.2`, requires Mantle 1.19, 1.19.1 recommended; Mantle had no release);
> **every Gradle command there needs Java 25** — see the [26.2 notes](#262-notes-m8)). The previous release is MC 26.1.2 / NeoForge
> 26.1.2.130 (branch `26.1.2`, the M7 release `1.18` / `3.17.0` plus the patch Mantle `1.18.1` / Tinkers `3.17.1`; [26.1.2 notes](#2612-notes-m7)).
> The 1.21.1 line carries the patch as Mantle `1.12.2` / Tinkers `3.11.6` (extra hearts fix + slime hitbox only).
> Released lines: `26.1.2` = the 26.1.2 release, `1.21.11` = the 1.21.11 release, `1.21.10` = the 1.21.10 release, `1.21.8` = the 1.21.8 release,
> `1.21.5` = the 1.21.5 release, `1.21.3` = the 1.21.4 release, `1.21.1` = the 1.21.1 release (all Java 21).
> The 1.21.1 notes below still apply except where the [1.21.4 notes](#1214-notes-m1), [1.21.8 notes](#1218-notes-m4),
> [1.21.10 notes](#12110-notes-m5), [1.21.11 notes](#12111-notes-m6), [26.1.2 notes](#2612-notes-m7) or
> [26.2 notes](#262-notes-m8) override them.
> Release tag messages follow [`RELEASE-TAGS.md`](RELEASE-TAGS.md).
> Migration gotchas: [`1.21.1-to-1.21.4.md`](migration/1.21.1-to-1.21.4.md), [`1.21.4-to-1.21.5.md`](migration/1.21.4-to-1.21.5.md),
> [`1.21.5-to-1.21.8.md`](migration/1.21.5-to-1.21.8.md), [`1.21.8-to-1.21.10.md`](migration/1.21.8-to-1.21.10.md),
> [`1.21.10-to-1.21.11.md`](migration/1.21.10-to-1.21.11.md), [`1.21.11-to-26.1.2.md`](migration/1.21.11-to-26.1.2.md),
> [`26.1.2-to-26.2.md`](migration/26.1.2-to-26.2.md).

Canonical, copy-paste-ready commands for this machine. The goal of this file is **zero retries**:
every command here is written for the real environment probed on 2026-06-27. Read the
[Environment](#environment-this-machine) and [One-time prerequisites](#one-time-prerequisites-do-these-first)
sections **before** running any Gradle task — skipping them is the #1 cause of failed runs.

> **Build-state precondition (read this).** The Gradle/NeoForge tasks below (`build`, `runClient`,
> `runData`, NeoForge `dependencies`, etc.) describe the **target** build. As of 2026-06-27 the repo's
> `build.gradle` / `settings.gradle` / `gradle.properties` are **still ForgeGradle (Forge 1.20.1, Java 17)** —
> they are migrated by plan Stage 0 **Tasks 1–4**. Until that migration is committed, these commands will
> either fail or run the *old Forge* build (and `build` still triggers `reobfJar`, producing a `1.20.1-*`
> jar). So the real prerequisites for everything here are: prereqs 1–3 **plus** the Stage 0 build-script
> migration. Commands marked *(post-migration)* only behave as described once that migration is in.

---

## Environment (this machine)

| Fact | Value | Consequence |
|------|-------|-------------|
| OS / shell | Windows 10, PowerShell 7 (`pwsh`) | **Use PowerShell for build commands.** Bash PATH is unreliable here (see `running-windows-scripts` skill). |
| Default Java | Temurin **17** (`JAVA_HOME` → `C:\Users\aleja\scoop\apps\temurin17-jdk\current`) | MC 1.21.1 through 1.21.11 / NeoForge need **Java 21** — must override `JAVA_HOME` per command. From roadmap M7 (MC 26.1.2+) the game needs **Java 25** (installed at `C:\Users\aleja\scoop\apps\temurin25-jdk\current`). |
| Repo root | `C:\Users\aleja\DEV\New Tinkers\repo` | The working dir of the shell tools is the **parent** (`New Tinkers`). Always target the repo explicitly. |
| Branch | `26.2` | Current release (M8, Java 25). Released lines live on `26.1.2` (M7, Java 25), `1.21.11`, `1.21.10`, `1.21.8`, `1.21.5`, `1.21.3` (1.21.4) and `1.21.1` (Java 21). |
| Gradle wrapper | **9.2.1** (`gradle/wrapper/gradle-wrapper.properties`) | Paired with NeoGradle **7.1.39** (used from 1.21.4 through 1.21.11; 1.21.1 used 7.1.38). Already set; don't downgrade. |
| System Gradle | 9.5.1 (Scoop) | **Do not use** for build tasks — always use the wrapper (9.2.1), which pins the exact Gradle that NeoGradle 7.1.39 requires. |
| Scoop CLI tools | `git` 2.54, `grep`, `fd`, `jq`, `python`, `dotnet-sdk` | Available; `git`/`grep` work in both Bash and PowerShell. |

Paths (Scoop JDKs):
- Java 17: `C:\Users\aleja\scoop\apps\temurin17-jdk\current`
- Java 21: `C:\Users\aleja\scoop\apps\temurin21-jdk\current` *(after prereq 1)*
- Java 25: `C:\Users\aleja\scoop\apps\temurin25-jdk\current` *(for M7+; installing a scoop JDK repoints `JAVA_HOME`/`PATH` —
  undo with `scoop reset temurin17-jdk`)*

---

## One-time prerequisites (do these FIRST)

Run once, before any Gradle task. Skipping any of these produces a confusing failure that looks like a
code problem but is not.

### 1. Install JDK 21

```powershell
scoop install temurin21-jdk
```

(The `java` bucket is already added — `temurin17-jdk` came from it. If `scoop` reports the bucket is
missing, run `scoop bucket add java` first.)

### 2. Upgrade the Gradle wrapper to 9.2.1

Edit `gradle/wrapper/gradle-wrapper.properties` and change the `distributionUrl` line to:

```properties
distributionUrl=https\://services.gradle.org/distributions/gradle-9.2.1-bin.zip
```

> **The NeoGradle plugin version and the Gradle version must match.** NeoGradle 7.0.190 requires Gradle 8.13;
> NeoGradle **7.1.39** (what `build.gradle` uses; 7.1.38 on the `1.21.1` branch) requires Gradle **9.x**. We pin Gradle **9.2.1** + foojay
> **1.0.0** to mirror the official [1.21.1 MDK](https://github.com/NeoForgeMDKs/MDK-1.21.1-NeoGradle). Change
> one, cross-check the others.

> **Why edit the file instead of running `gradlew wrapper`?** The current wrapper (8.1.1) and the system
> Gradle (9.5.1) both *configure* the build when the `wrapper` task runs, and NeoGradle 7 rejects both
> versions — a chicken-and-egg failure. Editing the properties file changes the version with **zero build
> evaluation**; the next `gradlew` call downloads 9.2.1 and uses it.

### 3. Point Gradle at Java 21 for every NeoForge task

`JAVA_HOME` controls the JVM that **launches** Gradle itself — that must be a version the wrapper/NeoGradle
accept (Java 21 is safe for both Gradle 9.2.1 and NeoForge 1.21.1). Set it in the **same** PowerShell command
as the Gradle call (PowerShell env vars do **not** persist between separate tool invocations):

> Note: `settings.gradle` applies the `foojay-resolver-convention` plugin, so for the *toolchain* (the JDK
> used to compile/run the mod) Gradle may **auto-provision** a Java 21 toolchain if it can't find one —
> a freshly downloaded JDK appearing under Gradle's caches is expected, not a misconfiguration. Setting
> `JAVA_HOME` to temurin21 still matters for the launching JVM, and avoids relying on a network download.

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\repo\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\repo" <task>
```

This is the canonical form used throughout this file. Alternatively, add this line to
`gradle.properties` once (then `JAVA_HOME` per-command is unnecessary):

```properties
org.gradle.java.installations.paths=C:\\Users\\aleja\\scoop\\apps\\temurin21-jdk\\current
```

---

## The canonical invocation

Because the shell tools start in `New Tinkers` (the parent of the repo), call the wrapper by absolute path
with `-p` so it works regardless of current directory and never triggers a `cd` permission prompt:

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\repo\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\repo" <task>
```

Shorthand used in the table below: **`GW <task>`** = the line above with `<task>` substituted.

Equivalent if you prefer to move into the repo first:

```powershell
Set-Location "C:\Users\aleja\DEV\New Tinkers\repo"; $env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; .\gradlew.bat <task>
```

> The Gradle **daemon is disabled** (`org.gradle.daemon=false`), so every invocation is a cold start —
> expect each command to take longer than a daemon-backed build. Do not "retry" a slow first run; background
> it instead (see the run-in-background note below).

---

## 1.21.4 notes (M1)

- **Datagen is two runs.** `runData` (run type `clientData`: models/blockstates/item defs/atlases/textures)
  and `runServerData` (run type `serverData`: recipes/tags/loot/advancements/fluid transfers), both writing
  to `src/generated/resources`. Run only the side you changed; the other side's files stay (M5, 2026-11-25):
  - The vanilla HashCache deletes every file of the output folder that no provider of the run produced.
    Mantle's `DatagenCacheKeeper` (lowest priority `GatherDataEvent` listener in Mantle and Tinkers)
    registers every provider with a cache file under `src/generated/resources/.cache` that the run lacks as
    a not-run provider, so the cache keeps its files. Texture generators (Mantle `GenericTextureGenerator`,
    Tinkers' generators) write through the data cache too, so they are no longer purged by their own run.
  - It needs the `.cache` files: Mantle commits them, Tinkers ignores them (local only). On a fresh Tinkers
    clone a single run still deletes the other side's files — run **both** once (either order) and the
    tree is complete; after that each run alone is safe.
  - A removed or renamed provider keeps its old files until its `.cache` file (the header names the
    provider) is deleted.
  - Check after any run: `git -C "<repo>" status --short src/generated` lists only intended changes.
  - The 129 Tinkers part textures that used to regenerate a few pixels off (M1's `GreyToColorMapping` port) now
    regenerate byte-identical to the committed upstream ones (fixed in M5).
- **Release tags** are annotated, on the release commit, with the message template in [`RELEASE-TAGS.md`](RELEASE-TAGS.md).
- **Release jars** drop `.DEV` via the `ARTIFACT_VERSION` env var (`version = <mc>-<ARTIFACT_VERSION>`). It
  leaks through the composite build, so build **Mantle and Tinkers separately**:
  ```powershell
  $env:ARTIFACT_VERSION = "1.13";   & "...\repo\gradlew.bat"    -p "...\repo" build
  $env:ARTIFACT_VERSION = "3.12.0"; & "...\tinkers\gradlew.bat" -p "...\tinkers" build
  Remove-Item Env:ARTIFACT_VERSION
  ```
- **Category-by-category porting gate:** plain `compileJava` stops at the first attribution failure. A
  scratchpad init script makes javac report method-body errors too (never commit it to the repo):
  ```groovy
  // flow.init.gradle
  allprojects { tasks.withType(JavaCompile).configureEach { options.compilerArgs.add('-XDshould-stop.ifError=FLOW') } }
  ```
  `gradlew.bat -p <repo> --init-script <scratch>\flow.init.gradle compileJava`
- **"Green" has layers.** Build + unit can pass while the mod fails to load, gametests (server-only) can pass
  while clients can't join, and a uitest `"ok"` only means "no crash" — open the PNGs to check the pixels.

## 1.21.8 notes (M4)

- Toolchain unchanged from 1.21.4 (Gradle 9.2.1 + NeoGradle 7.1.39, Java 21); datagen was still the two mutually
  purging runs (fixed in M5, see above).
- **uitest needs an unlocked screen** — see [`runClientUiTest`](#runclientuitest-self-driving-visual-suite).
- **The real uitest gate is a side-by-side review.** A capture bug once made every PNG show the previous scenario while
  all results said `"ok"`. For a milestone, run the same suite on the previous release (its tags checked out in
  throwaway worktrees outside the workspace) and compare every PNG pair; also check the client log for JEI plugin
  errors.
- Singleplayer never serializes packets: network codec coverage comes from the gametest
  `synced_recipes_stream_codec_round_trip`, not from the uitest.

## 1.21.10 notes (M5)

- Toolchain unchanged (Gradle 9.2.1 + NeoGradle 7.1.39, Java 21). Pins: NeoForge `21.10.64`, Parchment
  `1.21.10 / 2025.10.12`, JEI `26.3.0.31`, Crafting Tweaks `21.10.1` + Balm `21.10.11`, JSON Things `0.16.0` (re-added);
  Immersive Engineering still excluded.
- **Datagen keeps the other run's outputs** — no manual restore step any more (see the [1.21.4 notes](#1214-notes-m1)).
- **Tinkers' `runData` needs the 1.21.4 client jar** (SHA-1 `a7e5a602…`) for the spawn egg template layers. Looked up in
  order: `-PspawnEggTemplateJar=<path>`, the NeoGradle/ForgeGradle caches, the official launcher and Prism Launcher files;
  if none has it, Gradle downloads it once from `piston-data.mojang.com` into `caches/modules-2` (SHA-1 and size
  checked). Offline with nothing cached, `runData` fails naming the cause and `test` skips the real-layer egg check
  (logged). The jar is never committed.
- **`runClientUiTest` fails when any result is not `"ok"`** — see [`runClientUiTest`](#runclientuitest-self-driving-visual-suite).
- **JSON Things gametests:** `runGameTestServer` depends on `prepareGameTestThingpacks`, which syncs
  `src/gametest/thingpacks` into `run/gameTestServer/thingpacks` (JSON Things only reads `<game dir>/thingpacks`).
- Warning counts: `--rerun` belongs to the task right before it, so `compileJava compileTestJava --rerun` reruns only
  `compileTestJava`; use `compileJava --rerun` for main-source warnings.

## 1.21.11 notes (M6)

- Toolchain unchanged (Gradle 9.2.1 + NeoGradle 7.1.39, Java 21). Pins: NeoForge `21.11.48`, Parchment
  `1.21.11 / 2025.12.20` (the last Parchment release), JEI `27.55.0.122`, Crafting Tweaks `21.11.5` + Balm `21.11.9.1`,
  JSON Things `0.17.0`; Immersive Engineering still excluded.
- **Mechanical renames go through the scripts first** — `ResourceLocation` → `Identifier`, moved packages/classes and the
  `package-info` → `@NullMarked` rewrite: see [Mechanical renames](#mechanical-renames-between-versions-rename-map). Then
  the compiler-driven `ResourceKey#location()` → `identifier()` pass (never by regex: `TagKey`/`SoundEvent` keep
  `location()`).
- **The access transformer is not covered by the rename-map** (`src/**/*.java` only). After a bump, check every
  `accesstransformer.cfg` entry against the target jar (moved classes, `Identifier`/`criterion` descriptors): a stale entry
  only logs a warning and the build goes on.
- **Datagen golden diff** after every `runData`/`runServerData` (see [Automated tests](#automated-tests--screenshots)),
  with `-Allow` only for the outputs the step is meant to change.
- **Client log checks** for a uitest run: 0 `Duplicate sprite` (a texture stitched into both the blocks and the items
  atlas), 0 missing textures, no JEI broken-recipe or plugin errors. The 1.21.11 item atlas split fails silently otherwise.
  `Invoke-Battery` runs these checks (and the `FATAL` rule of the uitest section) after every uitest step, slices included:
  any hit makes the step red even when Gradle exited 0.
- JEI API jars for `javap` diffs live under the scoop Gradle home (`C:\Users\aleja\scoop\apps\gradle\current\.gradle\caches`),
  not `~/.gradle`.

## 26.1.2 notes (M7)

- **Java 25** (branch `26.1.2` and later): use `C:\Users\aleja\scoop\apps\temurin25-jdk\current` as `JAVA_HOME` wherever this
  file says temurin21. Gradle 9.2.1 runs on it, and the build toolchain is 25 in both repos. NeoGradle 7.1.39 + Gradle 9.2.1
  are unchanged (they match the official `MDK-26.1.2-NeoGradle`):
  ```powershell
  $env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin25-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\repo\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\repo" <task>
  ```
- **No Parchment**: 26.1 ships unobfuscated with Mojang's parameter names, and the `parchment` block is gone.
- **Lombok is pinned to 1.18.42** (`lombok { version = … }` in both `build.gradle`): the freefair 8.6 default, 1.18.32, crashes
  javac 25 with `NoSuchFieldException: com.sun.tools.javac.code.TypeTag :: UNKNOWN`.
- Cold Mantle setup + `compileJava` takes about 7 min (NeoForm `26.1.2-1`). NeoForm's jar for the rename tools is still
  `repo\build\neoForm\neoFormJoined26.1.2-1\raw.jar`.
- `runClientHotswap` needs a JetBrains Runtime 25 registered in `org.gradle.java.installations.paths` (Tinkers
  `gradle.properties`); the JBR 21 there no longer matches.
- **Mechanical renames (D-TOOL)**: class rules come from the jar diff (`maps/26.1.2.txt`, regenerated from
  `maps/26.1.2.overrides.txt`), member renames from the compiler-driven applier with `maps/26.1.2-members.tsv` — workflow
  under [Mechanical renames](#mechanical-renames-between-versions-rename-map). Baseline proof on Mantle (Phase 0.5b, flow
  gate, unique errors): 770 → 300 after the map → 263 → 261 after two applier passes (third pass: 0 edits).
- **Battery on 26.1.2** (end of M7 Phase 6): Mantle `build` green; Tinkers `build` with **814 unit tests** (812 passing + 2
  `@Disabled`), `runGameTestServer` **172/172** (`All 172 required tests passed :)`), `runClientUiTest` **57/57** results (56
  scenarios + `mantle:suite_setup`). Same tasks as below, Java 25:
  ```powershell
  $env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin25-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" build
  $env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin25-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" runGameTestServer
  $env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin25-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" runClientUiTest
  ```
- **Data runs bind default components** (Mantle `DatagenComponents.bind` from a `GatherDataEvent` listener); without it a
  provider that builds a stack fails with "Components not bound yet". After the first `runData`/`runServerData` on a new
  version, also check that **no folder appeared at the drive root**: 26.1's `PackOutput.PathProvider` with an empty folder
  writes to `C:\<kind>\…`.
- **Client log checks** add, on 26.1.2: 0 `Can't create item stack` (an invalid `ItemStackTemplate` patch), 0 creative tab
  errors ("already been added to the tab"), and only the known `Missing FluidModel for fluid 'tconstruct:potion'`.
- **uitest startup screens:** the suite proceeds past the first-launch accessibility onboarding screen (a fresh run dir or
  worktree; Tinkers' `runClientUiTest` re-enables it in `options.txt` before every run so the skip is always exercised),
  third-party mod loading warnings and a plain world upgrade (a
  `warn:` result under `mantle:world_upgrade`, which the task reports without failing); loading errors, warnings from our
  own mods (`mantle:mod_loading`) and any other world prompt fail — see
  [`runClientUiTest`](#runclientuitest-self-driving-visual-suite).
- **Compat runtime:** JEI 29+ needs the separate `mezz_config` mod (26.2: JEI `30.48.0.244` → `mezz_config` `0.6.6`; dev gets
  it transitively, a player installs it next to JEI). On 26.1.2 `kuma_version` pinned kuma-api to `26.1.2.4` at runtime (Balm's
  `26.1.2.2` crashes the client); 26.2 needs no pin (Balm `26.2.0.9` → kuma-api `26.2.0.1` boots fine).
- Gotchas of the port: [`migration/1.21.11-to-26.1.2.md`](migration/1.21.11-to-26.1.2.md).

## 26.2 notes (M8)

- **Pins:** MC `26.2` (`[26.2,26.3)`), NeoForge `26.2.0.95`, **Java 25**, Gradle `9.2.1` + NeoGradle `7.1.39` + foojay `1.0.0`
  unchanged (official `MDK-26.2-NeoGradle`), Lombok `1.18.42`, JEI `30.48.0.244` (needs `mezz_config` `0.6.6`; the 26.2 line is
  frozen), Crafting Tweaks `26.2.0.4`, Balm `26.2.0.9` (→ kuma-api `26.2.0.1`, **no `kuma_version` pin any more**), JSON Things
  `0.19.0`. Released as Mantle `1.19` / Tinkers `3.18.0` (`mod_version` / `mantle_version` / `mantle_range` bumped in the Phase 7 release commits),
  then patched as Mantle `1.19.1` / Tinkers `3.18.1` (2026-11-29; Tinkers requires Mantle 1.19, 1.19.1 recommended), then Tinkers `3.18.2` (2026-11-30, tag `v26.2-3.18.2`, Mantle unchanged; battery: `build` + 867 unit (2 skipped) + 199/199 gametest + 103/103 uitest OpenGL + the known `warn: mantle:world_upgrade`).
- **NeoForm `26.2-2`** (cold setup + `compileJava` ≈ 8 min). The tree for reading and for the rename tools:
  `repo\build\neoForm\neoFormJoined26.2-2\raw.jar` (classes) and
  `repo\build\neoForm\neoFormJoined26.2-2\steps\transformSource\transformed\` (decompiled sources with NeoForge's patches); the
  `neoFormJoined26.1.2-1` tree sits beside it. NeoForge classes: `javap` on
  `C:\Users\aleja\scoop\apps\gradle\current\.gradle\caches\modules-2\files-2.1\net.neoforged\neoforge\26.2.0.95\…\neoforge-26.2.0.95-universal.jar`.
- **Mechanical renames:** `maps/26.2.txt` + `maps/26.2-members.tsv` + `changed.tsv` are generated from `maps/26.2.overrides.txt`
  with the commands above, using the new **`field`** and **`moved`** rule kinds
  ([Mechanical renames](#mechanical-renames-between-versions-rename-map)). Old jar `neoFormJoined26.1.2-1\raw.jar`, new jar
  `neoFormJoined26.2-2\raw.jar`; title `MC 26.1.2 -> MC 26.2`. Proof on Mantle: 114 → 62 after the map → 46 after the applier
  (second pass 0 edits); Tinkers 985 → 330 → 316 → 309 (AT). Access transformers: `Find-StaleAccessTransformer.ps1` against the
  `26.2-2` jar must print 0 problems (Mantle 11 entries after the end-of-milestone review dropped the orphaned `GameRenderer fogRenderer`, Tinkers 106).
- **Battery on `26.2`** (release state, M8 Phase 7; Mantle `330699eb`, Tinkers `2b644d23af`): Mantle `build` green; Tinkers `build` with **852
  unit tests** (850 passing + 2 `@Disabled`), `runGameTestServer` **199/199** (198 Tinkers + vanilla `always_pass`),
  `runClientUiTest` **75/75** results on OpenGL (74 scenarios incl. the self-checks + `mantle:suite_setup`; plus the expected
  `warn: mantle:world_upgrade`), and the Vulkan smoke below. Same tasks as the 26.1.2 notes, Java 25.
- **Vulkan smoke run:** `runClientUiTest -PuitestBackend=vulkan` forces the graphics backend (see
  [`-PuitestBackend`](#uitest-graphics-backend)); `-PuitestTags` quoted as usual:
  ```powershell
  $env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin25-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" runClientUiTest -PuitestBackend=vulkan "-PuitestTags=render,fluid,book,smoke"
  ```
  Last result: **49/49** results (the `render,fluid,book,smoke` slice incl. `mantle:suite_setup`, plus the same `warn: mantle:world_upgrade`; 43/43 before the end-of-milestone scenarios). OpenGL remains the full gate.
- **NeoForge 26.2.0.95 early window:** the game takes over FML's early loading window (an OpenGL context) whatever the backend;
  on Vulkan `glfwCreateWindowSurface` fails and a blocking error dialog appears. Every uitest run therefore runs with
  `earlyWindowControl = false` (below); for a manual `runClient` on Vulkan, set it in `run/config/fml.toml` yourself.
- **Client log checks** add, on 26.2: 0 shader compile errors and 0 validation messages on **both** backends, 0 `Error drawing
  entity` (a `getId()` on an entity built on a client level, whose id is 0: entities made for rendering need `setId(-1)`), and still 0 `Duplicate sprite`, missing
  textures, `Can't create item stack`, creative tab errors, JEI errors, and since the post-M8 patch 0 `Missing FluidModel` (the potion
  fluid's model is registered).
- **After the first `runData`/`runServerData` on 26.2:** the golden diff needs `-Allow` for the vanilla-defaults omission
  (loot `bonus_rolls`, `add`, recipe `category`, `cookingtime`, geode defaults, `lower_size`), the 10 entity-predicate files, the
  sign blockstates/models and the structure `DataVersion` only; **tags must be byte-identical**
  ([guide](migration/26.1.2-to-26.2.md#data)). Check that nothing appeared at the `C:\` drive root.
- **Reference run for a visual review:** release worktrees outside the workspace (`C:\Users\aleja\DEV\nt-ref-2612\{repo,tinkers}`,
  detached at `26.1.2` HEAD so both runs have the same scenarios), same suite, every PNG pair side by side.
- Gotchas of the port: [`migration/26.1.2-to-26.2.md`](migration/26.1.2-to-26.2.md).

## Task reference

| Goal | Task (`GW <task>`) | Notes / expected signal |
|------|--------------------|-------------------------|
| First sync / download deps | `--refresh-dependencies tasks` | **First run downloads NeoForge + decompiles Minecraft — minutes, large download. Run in background.** Success = task list prints, no resolution errors. |
| List available tasks | `tasks` | Shows `runClient`, `runData`, `runServer`, etc. once NeoGradle is applied. |
| Dependency tree *(post-migration)* | `dependencies --configuration runtimeClasspath` | Confirm `net.neoforged:neoforge:21.11.48` resolves (no `FAILED`). Before Stage 0 migration this still shows the Forge dep. |
| **Compile** (per-stage gate) | `compileJava` | The verification gate for port stages 0–7. Success = `BUILD SUCCESSFUL`, zero `error:` lines. |
| Compile tests (if present) | `compileTestJava` | Only if a test source set exists. |
| **Full build** | `build` | Compiles + runs `jar`. Output: `build/libs/Mantle-1.21.11-*.jar`. |
| **Datagen** | `runData` and/or `runServerData` | 1.21.4: two runs (client assets / server data). Each keeps the other side's outputs since M5 (needs the local `.cache`) — see [1.21.4 notes](#1214-notes-m1) before committing `src/generated/resources/`. Tinkers' `runData` needs the 1.21.4 client jar for the spawn egg templates (found locally or downloaded once by Gradle, or `-PspawnEggTemplateJar=<path>` — see [1.21.10 notes](#12110-notes-m5)). Background them. |
| **Run client** *(post-migration)* | `runClient` | Launches the game. **Background it and watch the log**; success = main menu, `mantle` in the mod list, no `mantle` registration errors. |
| Run server *(post-migration)* | `runServer` | `--nogui` is preconfigured. Background it. |
| Game tests | `runGameTestServer` | **Not defined in Mantle's `build.gradle runs{}`** — Mantle has no game-test suite. The **tinkers** repo defines this run; see [Automated tests & screenshots](#automated-tests--screenshots). |
| Clean | `clean` | Deletes `build/`. The next run re-downloads/re-decompiles — slow. |
| Upgrade wrapper (one-time) | see [prereq 2](#2-upgrade-the-gradle-wrapper-to-921) | Prefer editing the properties file. |

Run-in-background: for `--refresh-dependencies`, `build`, `runData`, `runClient`, `runServer`, use the shell
tool's **`run_in_background: true`** rather than a foreground call with a long timeout — you'll be notified
on completion and avoid spurious timeout retries.

### Per-stage compile gate (filtered)

The port plan's per-stage gate isn't a bare `compileJava` — it filters the output to the package being
ported, e.g. `compileJava 2>&1 | grep -E "network"`. That works in **PowerShell 7**: `2>&1` merges the
error stream and the pipe feeds the Scoop `grep` (on PATH). Canonical form:

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\repo\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\repo" compileJava 2>&1 | Select-String -Pattern "network"
```

`Select-String` is the PowerShell-native filter (no external tool); the Scoop `grep -E "network"` also works
if you prefer it. **Pass condition for the gate:** no `error:` line mentioning the in-scope package. Other
packages may still show errors at that stage — that's expected; only the stage's own package must be clean.

---

## Search & replace (code sweeps)

Stage 1 (Task 6) does repo-wide import renames and `new ResourceLocation(...)` rewrites. Prefer, in order:

1. **The editor's project-wide find/replace** (or the Edit tool with `replace_all`) — primary method; the
   plan calls this out first. Always diff before committing a mechanical sweep.
2. **The Grep tool** (ripgrep-backed) to *find* every site, e.g. pattern `new ResourceLocation\(` over
   `src/main/java`. This is the retry-proof way to locate occurrences — it does not depend on Bash PATH.
3. **PowerShell-native** search/replace if scripting it:

```powershell
# find sites
Select-String -Path "C:\Users\aleja\DEV\New Tinkers\repo\src\main\java\*" -Pattern "new ResourceLocation\(" -Recurse
# count remaining Forge imports per file
Select-String -Path "C:\Users\aleja\DEV\New Tinkers\repo\src\main\java\*" -Pattern "import net.minecraftforge" -Recurse | Group-Object Filename | Sort-Object Count
```

The Scoop `grep` and Git-Bash `find`/`sed` are present and work in the **Bash** tool for read-only searches
(`grep -rn "new ResourceLocation(" src/main/java`), but for edits prefer the editor/Edit tool so changes are
reviewable. Do **not** rely on `sed` in-place edits as the primary mechanism — they are hard to review and
easy to over-match.

## Mechanical renames between versions (rename-map)

From M6 (MC 1.21.11) the scripted renames of a version bump (e.g. `ResourceLocation` → `Identifier`) go through
`scripts/rename-map/`: a map file per milestone (`maps/<version>.txt`, rules `token`/`literal`/`class`/`field`) applied to
`src/**/*.java`. Dry run by default (hits per rule/file + string-literal warnings); `-Apply` rewrites, keeping line endings
and BOMs. Format, workflow and tests: [`scripts/rename-map/README.md`](../scripts/rename-map/README.md).

```powershell
# Mantle (dry run; add -Apply to rewrite)
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map\Invoke-RenameMap.ps1" -Root "C:\Users\aleja\DEV\New Tinkers\repo" -Map "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map\maps\1.21.11.txt"
# Tinkers (same tool, from ../repo/scripts/rename-map/)
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map\Invoke-RenameMap.ps1" -Root "C:\Users\aleja\DEV\New Tinkers\tinkers" -Map "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map\maps\1.21.11.txt"
```

Apply each repo's rename in its own commit, then fix the compiler-driven rest by hand.

Four helpers live next to it (same folder, details in its README):

```powershell
# seed moved-class rules: imports of <repo> that no longer exist in the target jar (NeoForm raw.jar, after the first build)
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map\Find-MovedClasses.ps1" -Root "C:\Users\aleja\DEV\New Tinkers\tinkers" -Jar "<repo>\build\neoForm\neoFormJoined<version>-*\raw.jar"
# 1.21.11: package-info.java -> JSpecify @NullMarked (dry run; add -Apply)
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map\Convert-PackageInfoToNullMarked.ps1" -Root "C:\Users\aleja\DEV\New Tinkers\tinkers"
# M7 Phase 0.6: javax.annotation (jsr305) -> JSpecify @Nullable with type-use placement (dry run; add -Apply)
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map\Convert-NullableToJSpecify.ps1" -Root "C:\Users\aleja\DEV\New Tinkers\tinkers"
# every access transformer entry must still exist in the target jar (exit 2 + MISSING CLASS / BAD METHOD / BAD FIELD lines)
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map\Find-StaleAccessTransformer.ps1" -At "<repo>\src\main\resources\META-INF\accesstransformer.cfg" -Jar "<repo>\build\neoForm\neoFormJoined<version>-*\raw.jar"
```

None of the rename tools touches `accesstransformer.cfg`, and NeoForge skips a stale AT entry silently — run
`Find-StaleAccessTransformer.ps1` on both repos after every version bump (needs `JAVA_HOME` for `javap`; see the
[1.21.11 notes](#12111-notes-m6)).

From M7 (MC 26.1.2) the class rules and the member renames are **derived from the jars**, not written by hand (two Java 25
single-file programs, JDK `java.lang.classfile` API; `JAVA_HOME` = temurin25). Old jar = the previous version's NeoForm
`raw.jar` (e.g. `neoFormJoined1.21.11-20251209.172050`), new jar = the target's (`neoFormJoined26.1.2-1`):

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin25-jdk\current"; $rm = "C:\Users\aleja\DEV\New Tinkers\repo\scripts\rename-map"
$old = "C:\Users\aleja\DEV\New Tinkers\repo\build\neoForm\neoFormJoined1.21.11-20251209.172050\raw.jar"
$new = "C:\Users\aleja\DEV\New Tinkers\repo\build\neoForm\neoFormJoined26.1.2-1\raw.jar"
# 1. jar diff -> maps/26.1.2.txt (class rules) + maps/26.1.2-members.tsv (member table); ~4 s; read the WARNING lines
pwsh -NoProfile -File "$rm\Find-ApiRenames.ps1" -OldJar $old -NewJar $new -Overrides "$rm\maps\26.1.2.overrides.txt" -Out "$env:TEMP\apidiff" -MapOut "$rm\maps\26.1.2.txt" -MembersOut "$rm\maps\26.1.2-members.tsv" -Title "MC 1.21.11 -> MC 26.1.2"
# 2. class rules (dry run first, then -Apply; own commit)
pwsh -NoProfile -File "$rm\Invoke-RenameMap.ps1" -Root "C:\Users\aleja\DEV\New Tinkers\repo" -Map "$rm\maps\26.1.2.txt"
# 3. loop: flow-gate compile -> member applier (dry run, then -Apply) -> compile ... until it reports edits=0
& "C:\Users\aleja\DEV\New Tinkers\repo\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\repo" compileJava --init-script "$rm\flow.init.gradle" *> "$env:TEMP\compile.log"
pwsh -NoProfile -File "$rm\Invoke-CompilerRenames.ps1" -Log "$env:TEMP\compile.log" -Members "$rm\maps\26.1.2-members.tsv" -Jar $new -Root "C:\Users\aleja\DEV\New Tinkers\repo"
# Tinkers: -Root "<tinkers>,<repo>" (Mantle sources are indexed for supertypes)
```

The applier only touches identifiers javac reported (`cannot find symbol` member calls/fields, `does not override`
declarations) and **reports** unresolved overrides (with the overrides file's hints), ambiguous spots, renames matched by
descriptor alone (review once each) and possible dead overrides (un-`@Override`d methods whose supertype method was
renamed/removed). Tests: `Test-FindApiRenames.ps1`, `Test-CompilerRenames.ps1`, `Test-RenameMap.ps1` (README).

From M8 (MC 26.2) two more mechanical groups are covered (README "Map format" / "Moved members"):

- **`field` rules** (generated into `maps/<v>.txt`, they run before the class rules): static fields that **moved to another
  class** (`EntityType.PIG` → `EntityTypes.PIG`, `BlockEntityType.X` → `BlockEntityTypes.X`; same name + descriptor, new
  in exactly one other class; a field pulled up into a supertype gets no rule) and **constants folded into collections**
  (`Items.RED_DYE` → `Items.DYE.pick(DyeColor.RED)`, `Items.EXPOSED_CUT_COPPER` → `Items.CUT_COPPER.weathering().exposed()`).
  `Invoke-RenameMap` rewrites `Owner.NAME` in files that import the old owner (plus every FQN use) and imports what the
  expression names. Single moves into an unrelated class are written commented out (`# weak`) for review.
- **`moved` lines** in `maps/<v>.overrides.txt` (`moved <owner> <member> <replacement>`, owner = the new jar's class javac
  names as the location): the applier replaces the identifier at a `cannot find symbol` caret, a call keeps its arguments —
  `mc.screen` → `mc.gui.screen()`, `mc.setScreen(s)` → `mc.gui.setScreen(s)`, `mc.gui.getChat()` → `mc.gui.hud.getChat()`.
  Method references and assignments to a field that became a call are listed, not rewritten. The jar diff also writes
  `changed.tsv` (same name, other descriptor or type: input for the same-name caller review, S16).

Baseline proof on Mantle (M8 Phase 0.5a, flow gate, unique errors): 114 → 80 after the map (13 class hits + 2 `field` hits,
0 string hits) → 46 after one applier pass (33 `moved` + 4 member edits; second pass: 0 edits).

From M9 (MC 26.3, D-TOOL) the jar diff also covers **NeoForge** and the applier two more cases (README "Renames shadowed by
a surviving overload"): pass both jars per side to one run — `-OldJar "<old raw.jar>,<old neoforge-*-universal.jar>"
-NewJar "<new raw.jar>,<new neoforge-*-universal.jar>" -Prefix 'net/minecraft/,com/mojang/,net/neoforged/'` (universal jars
under `C:\Users\aleja\scoop\apps\gradle\current\.gradle\caches\modules-2\files-2.1\net.neoforged\neoforge\<version>\`) — so
one `maps/<v>.txt` + one member table hold both (NeoForge descriptors naming a renamed MC class are remapped through the MC
pairs; the MC rows are byte-identical to an MC-only run), and give the applier both new jars (`-Jar "<new raw.jar>,<new
universal.jar>"`) so NeoForge types and supertypes resolve. **`call` lines** (`call <owner> <method> <argTypes> <newName>`)
rename a call javac rejects as `no suitable method found for m(A)` because another overload survives
(`PoseStack#mulPose(Quaternionf)` → `rotate`); **`-` lines** (`field|method <owner> <name> <desc|*> -`) reject a wrong
desc-unique pairing that would compile (26.3: `LivingEntity#swingTime`, `BlockStateBase#blocksMotion`).

## Git (port workflow)

The `1.21.1` branch already exists. The plan commits after every green step.

```powershell
# from the repo (shell tools start in the parent, so target the repo):
Set-Location "C:\Users\aleja\DEV\New Tinkers\repo"
git status
git add <paths>
git commit -m "port: <conventional message>"
git log --oneline -5
```

- Commit messages: conventional-commits style, in English.
- `LF will be replaced by CRLF` warnings on commit are **harmless** (Windows line endings) — not a retry trigger.

---

## Hot-reload dev loop (tinkers `runClientHotswap`)

Apply Java changes to a **running** client without restarting — terminal-only, no IDE. Lives in the
**tinkers** repo (`tinkers/build.gradle` + `tinkers/hotswap.ps1`), proven live on this machine.

**How it works:** the `clientHotswap` run selects a **JetBrains Runtime 21** as its JVM (DCEVM built in —
`-XX:+AllowEnhancedClassRedefinition` allows structural class changes) and exposes **JDWP** on
`127.0.0.1:5005`. Reloads are triggered explicitly by `hotswap.ps1`, which finds recently recompiled
`.class` files (tinkers **and** mantle roots) and injects each via `jdb redefine` — the same JDI path IDE
hotswap uses. (HotswapAgent's `autoHotswap` file-watcher was tried first and is **unreliable under
ModLauncher/Windows** — watcher registered but silently delivered no events in 2 of 3 sessions.)

**The loop:**

```powershell
# 1. once per session (background; window opens, keep it open):
GW runClientHotswap           # from the tinkers repo: gradlew.bat -p tinkers runClientHotswap
# 2. edit code, then:
GW compileJava
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Users\aleja\DEV\New Tinkers\tinkers\hotswap.ps1"
# 3. see it in the running client (for datapack-driven paths, /reload in-game first)
```

Data/assets don't need any of this: `GW processResources`, then in-game `/reload` (recipes/tags/loot)
or **F3+T** (textures/models/lang).

**Hard limits (restart required):** newly ADDED classes, registration changes (blocks/items/menus),
new event listeners, changed static initializers. Method-body/GUI/render/recipe-logic edits reload fine.

**Setup notes & gotchas (all hit and solved on this machine):**

| Thing | Detail |
|---|---|
| JBR selection | `org.gradle.java.installations.paths=C:/Users/aleja/tools/jbr21` (tinkers `gradle.properties`) + `javaLauncher` with `JvmVendorSpec.JETBRAINS` in `build.gradle`. Gradle may satisfy the spec with its own cached JetBrains JDK — any DCEVM-capable JBR 21 is fine. A raw `executable` override does NOT work (Gradle 8+ validates it against `javaLauncher` and throws). |
| AMD driver crash at boot | With JDWP active, the FML early window can crash `atio6axx.dll` at "Trying GL version 4.6". Fix: `earlyWindowControl = false` in `tinkers/run/clientHotswap/config/fml.toml` (run-dir config — re-apply if the run dir is wiped). Boot shows no progress window; that's normal, not a hang. |
| Mantle jar stability | Mantle's dev version/manifest are deliberately stable (no git hash, no build timestamp — see repo `build.gradle`). Do NOT reintroduce per-build values: they made every tinkers compile rewrite the jar underneath the running client, breaking its `mantle` pack on `/reload`/rejoin (`Failed to read pack.mcmeta`). |
| `hotswap.ps1` internals | Stages classes into a space-free temp dir (jdb's `redefine` splits on whitespace), uses the explicit `SocketAttach` connector (Windows `-attach` means shared memory), ASCII pipe encoding (PS5 BOM ate the first command), and reports never-loaded classes (datagen-only) as skips. |
| `hotswap-agent.jar` | Still at `C:\Users\aleja\tools\` but **unused** since the jdb pivot — safe to delete. |

---

## Automated tests & screenshots

Three automated suites live in the **tinkers** repo (`tinkers/build.gradle`) — a repeatable alternative
to manual smoke testing after runtime-affecting changes: `test` for the plain-JVM unit suite,
`runGameTestServer` for headless logic tests, and `runClientUiTest` for a self-driving visual GUI suite.
Same `JAVA_HOME` + `-p` pattern as the
[canonical invocation](#the-canonical-invocation), just pointed at `tinkers` instead of `repo`.

> **Boundary contracts (R1).** [`tinkers/docs/boundary-contracts.md`](../../tinkers/docs/boundary-contracts.md) maps every
> vanilla/NeoForge integration point to the test that guards it (plus a gaps list) — review it in each milestone's
> Phase 0; a new integration point gets a row and a guard.
>
> **Datagen golden diff.** After `runData` + `runServerData`, check that generated resources didn't change unexpectedly
> (pass `-Allow '<glob,...>'` for outputs the step is meant to change; details in
> [`scripts/verify-generated/README.md`](../scripts/verify-generated/README.md)):
> ```powershell
> pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\verify-generated\Test-GeneratedUnchanged.ps1" -Repo "C:\Users\aleja\DEV\New Tinkers\tinkers"
> pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\verify-generated\Test-GeneratedUnchanged.ps1" -Repo "C:\Users\aleja\DEV\New Tinkers\repo"
> ```

### `test` (JVM unit tests)

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" test
```

Runs the JUnit 5 + Mockito unit suite (`src/test/java`, `slimeknights.tconstruct.*`) on a plain JVM —
no Minecraft boot. Current suite (1.21.11) = 804 tests: 802 passing + 2 `@Disabled` (each carries its reason in-code).
Mantle has no test source set: its unit tests (transfer helpers, `SingleFluidTank`, datagen cache keeper, …) live in this
suite.
Reports land in `build/reports/tests/test/` (HTML) and `build/test-results/test/` (JUnit XML).

> **UP-TO-DATE trap.** `build` already executes this suite, so a `test` right after a green `build`
> prints `> Task :test UP-TO-DATE` and runs nothing — that is still a pass (the tests ran inside
> `build`); read the reports above for the totals.

> **Coverage (JaCoCo).** `test` is `finalizedBy jacocoTestReport`, so a normal `test` run also refreshes
> a coverage report at `build/reports/jacoco/test/html/index.html` (machine-readable XML alongside at
> `jacocoTestReport.xml`). The measured % is scoped to the pure-logic core: it excludes client
> render/screens, datagen providers, compat plugins, gametests, and registration/holder classes — code
> that isn't unit-testable in isolation and is instead covered by `runClientUiTest` / `runData` / load —
> so it reads higher than a raw whole-mod number would.

### `runGameTestServer` (headless logic tests)

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" runGameTestServer
```

Runs every registered gametest. **1.21.5 framework:** `@GameTest`/`@GameTestHolder` are gone — Tinkers marks
test methods with its own `@TinkerGameTest(template, timeoutTicks)` and `TinkerGameTestRegistration` registers
each as a `TEST_FUNCTION` + `FunctionGameTestInstance` (id `tconstruct:<method_name>`, structure
`tconstruct:<template>`, environment `tconstruct:default`) on `RegisterGameTestsEvent`; the server runs every
registered instance, so the old `neoforge.enabledGameTestNamespaces` property is gone. In-game (dev client):
`/test run tconstruct:<name>`, `/test runfailed`, … Current suite (1.21.11) = 161 Tinkers tests (+ vanilla's built-in
`minecraft:always_pass`, so the log says 162) — smeltery/alloyer/casting/tool-crafting
logic (castless casting included), capabilities and the native transfer API (`CapabilityGameTests`,
`FluidTransferGameTests`, `SmelteryTransferGameTests`: transaction simulate/abort/commit, hopper/pipe interop, item
`ItemAccess` capabilities), menu slots over native handlers (`MenuSlotGameTests`, incl. the `slot_safety_*` safety net),
lazy tool verification and tool copies (`ToolGameTests`), `BlockEntityRoundTripGameTests` (save → load → re-save and client
sync of every Tinkers block entity, empty, filled and filled → empty), `DropGameTests`, `FluidEffectGameTests`,
`JsonThingsGameTests` (registered only when JSON Things is loaded; thingpack synced by `prepareGameTestThingpacks`), the
`*_lookup_populated` recipe-lookup checks,
`RecipeValidationGameTests` (every melting/casting/alloy recipe), `DatapackTagGapGameTests`, `WorldgenGameTests`
(structures/sets/features/biome modifiers resolve,
all 25 island templates load with the right palette, and every island, geode, cobalt ore and slime tree is
force-placed far from the test grid with fixed seeds — the `/place` path; natural generation, i.e. biome tags
+ structure-set spacing on real terrain, is not covered by the flat world), `SaveCompatGameTests` (block entity,
entity and built-tool save → load round-trips checked against the 1.21.5 on-disk keys/types, plus legacy NBT shapes),
`MantleCommandGameTests` (`/mantle` command suggestions and execution), `RecipeSyncGameTests`
(`synced_recipes_stream_codec_round_trip`: every client-synced recipe encoded → decoded → re-encoded with
`RecipeHolder.STREAM_CODEC`, byte-equal — the only coverage of the dedicated-server network path, since singleplayer
never serializes; `client_synced_recipe_types_complete`: every recipe type the client reads is actually sent),
`HandlerRegistrationGameTests` (every block entity type and item exposes exactly its expected item/fluid handlers), and
since 1.21.11 `PermissionGameTests` (op levels through `MantleCommand.hasPermission`), `DeathGameTests` (soulbound with
the `keep_inventory` game rule off/on), `ProjectileGameTests` (access-transformed arrow damage/pierce) and the equipment
asset checks `armor_equipment_assets` / `jsonthings_armor_equipment_assets`, and since M7 Phase 0.5c
`DatapackCompletenessGameTests` (every shipped recipe, loot table and global loot modifier JSON whose `neoforge:conditions`
pass is loaded). Every guard is mapped to its integration point in the boundary-contract catalogue. A green run takes ~1-4 min (cold) and prints
`All 162 required tests passed :)` + `BUILD SUCCESSFUL` (1.21.11).

> **Fresh world every run.** `runGameTestServer` depends on `cleanGameTestWorld`, which deletes
> `run/gameTestServer/world` first — the 1.21.4 server reused that world forever (flat preset, seed 0), so
> placed structures and chunks from a previous run leaked into the next one. The 1.21.5 server reportedly uses
> its own `run/gameTestServer/gametestserver/gametestworld` and recreates it each run — confirm on the first
> green 1.21.5 run, then the task can go.

> **Zero-tests trap.** With no matching tests the run still exits 0 (`No test functions were given!` +
> `BUILD SUCCESSFUL`) — green only means something once you know tests exist. With tests present, a
> failure exits non-zero as expected.

Arena templates are datagen-generated (`gametest/empty_5x5x5` / `empty_9x9x9`, via
`GameTestStructureProvider`); rigs come from `SmelteryRigs` — fail-fast helpers that throw with a
diagnostic message instead of timing out silently.

### `runClientUiTest` (self-driving visual suite)

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" runClientUiTest
```

Boots a real client straight into the committed superflat world `UITest` (`--quickPlaySingleplayer`,
1280×720, `-Dmantle.uitest=true`), drives the 48 registered scenarios (`tinker_station`, `part_builder`,
`crafting_station`, `smeltery`, `melter`, `casting_pour`, `book_materials_and_you`, `jei_melting_category`,
`jei_item_list_cleanup`, `book_interior`, `station_reflow`, `station_collapsed`,
`station_collapsed_overlay`, `extra_hearts`, `dynamic_block_models` — connected glass, a retextured table and a filled
tank in the world, the 1.21.5 block-state-level models —, `head_items` — every Tinkers head in a survival inventory,
one held and one worn, `dynamic_item_icons` — a survival inventory of custom-model items, asserting each has a
distinct, stable GUI model identity (the 1.21.6+ GUI item atlas key), `jei_<category>_category` for the other 11 Tinkers
JEI categories (`casting_table`, `casting_basin`, `molding`, `alloy`, `entity_melting`, `foundry`, `modifiers`,
`severing`, `tool_building`, `part_builder`, `worktable` — each asserts the category is registered and has recipes),
`book_structure` — the smeltery 3D structure preview in "Mighty Smelting" (Mantle's picture-in-picture structure
renderer) —, `crafting_tweaks_rotate` — presses the Crafting Tweaks rotate button on a filled crafting station and
asserts the grid rotated —, and since 1.21.10: `tool_inventory` (a pocket tool opens its inventory through the item
capability), `fluid_blocks` (melter/alloyer/gauge fluids and a faucet → channel → basin pour in the world),
`casting_cooling` (table and basin frozen mid cooling, output fading in), `aoe_outline` / `aoe_outline_high_contrast`
(3×3 hammer outlines + extra-block breaking overlay), `station_carried_clicks` (pick up, double-click gather, tab click
with a carried stack), `jei_tank_clickable` / `jei_smeltery_tank_clickable` / `jei_crafting_station_slot` /
`jei_smeltery_slot` (JEI mouse areas match the cursor), `jei_recipe_transfer` (transfer from a side-inventory chest) and
`jei_category_tooltips` (no-GUI check of the JEI category tooltip lines), and since 1.21.11: `item_atlas_grid` (item
icons across the blocks/items atlas split), `trimmed_armor` / `worn_armor` (worn Tinkers armor and trims, with pixel
asserts), `jei_tinker_station_transfer` / `jei_tool_inventory_transfer` (JEI 27 transfers), and since the R3 pilot `smeltery_tank_world` (the in-world smeltery tank: a liquid below a gas, pixel asserts)), writes
`run/clientUiTest/uitest-screenshots/*.png` +
`run/clientUiTest/uitest-results.json` (scenario id → `"ok"` / `"fail: ..."`), then **exits on its own**. The previous run
is kept for comparison in `uitest-screenshots-previous/` + `uitest-results-previous.json` (each run replaces the older
copy; a filtered run's folder holds only the scenarios it ran)
(verified full run ≈ 6-7 min cold including the build, ~3 min in-world, zero leftover
processes). The suite ignores your mouse and keyboard, so you can keep working while it runs (see **Input isolation**
below). A green 26.1.2 run records 60 results: the 56 Tinkers scenarios, the Mantle self-checks `mantle:input_isolation`,
`mantle:progress_hidden` and `mantle:clear_inventory`, plus `mantle:suite_setup` (below). A green **26.2** run records **75**
(74 scenarios + `mantle:suite_setup`; the new self-checks are `mantle:capture_orientation`, `mantle:menu_close` and
`mantle:focus_loss`, the Phase 5 review added `book_font_options`, the end-of-milestone review the render-path pixel asserts
`smeltery_error_outline`, `transparent_overlay`, `fluid_camera_overlay`, `effect_icons_hud` and `effect_icons_inventory`) and the
expected `warn: mantle:world_upgrade`. Final checks
(`UiTestScenarios#registerFinalCheck`, e.g. `tconstruct:jei_entity_ingredients`) run after the last scenario and add a result only
when they fail.

> **The task fails on any failing result (since M5).** The client always exits 0, so `runClientUiTest` deletes
> `uitest-results.json` before launching and reads it after the client exits: it fails (`BUILD FAILED`, listing each
> `id: result`) when any result — `mantle:suite_setup` included — is neither `"ok"` nor a `"warn: ..."` note, when
> `mantle:suite_setup` is missing, or when the file is missing or older than the run (the client died or quit before the
> suite finished). Since M7, `"warn: ..."` results (e.g. `mantle:world_upgrade` when the committed world needed a plain
> upgrade) are logged as warnings without failing the task. A green run prints `uitest: all N result(s) ok` +
> `BUILD SUCCESSFUL`. The JSON is still written for the details.

> **Screen must be unlocked.** If the Windows session is locked, GL window creation fails in `glfwCreateWindow`
> (`atio6axx.dll`, AMD driver) and the client never boots. That is the lock, not a flake — unlock and rerun.

#### Shared asset index (one NeoGradle cache for every line)

NeoGradle keeps **one** `%GRADLE_USER_HOME%\caches\minecraft\assets\indexes\asset-index.json` plus `assets\objects`
(`mergesDirectory=false`) for every Minecraft version (here `C:\Users\aleja\scoop\apps\gradle\current\.gradle\caches\minecraft\assets`).
Any Gradle run of a checkout on **another** Minecraft version (`runData`, `runGameTestServer`, a `build` that runs
`DownloadAssets`, a client) rewrites the index and deletes the other versions' objects, at any time. A uitest client starting
meanwhile logs `Failed to open pack …assets\objects\<hash>` (`NoSuchFileException`), `Minecraft#clearResourcePacksOnError`
reloads, NeoForge common setup runs twice (`A command suggestion provider is already registered with the name 'mantle:registry'`,
then `… to a broken mod state`) and the client **sits on the error screen forever** (seen 2026-12-04 on 1.21.10 and 1.21.8, 3872
of 3910 objects missing mid-run; a Mantle `build` on 1.21.5 failed in `DownloadAssets` for the same reason).

- **`Invoke-Battery` guards it** (details in `scripts/battery/README.md`): a machine-wide **uitest lock** at
  `%LOCALAPPDATA%\NewTinkers\uitest.lock` (JSON: owner `pid`, `processStartTicks`, `repo`, `startedAt`); every Gradle step waits
  while another process holds it; a uitest step takes it, waits for other checkouts' Gradle runs to end (before the retry too),
  reruns the line's `DownloadAssets` and runs the client under a watchdog that kills it on those lines (found by process tree;
  the whole `gradlew` tree when needed) with one retry when an asset object was missing: an environment failure, not a test
  result.
- **A Gradle command started by hand** (outside the battery: a `runData` on a pre-M5 line, a manual `runClientUiTest`, a
  `build` in another worktree) does not see the lock. Before starting one, check it, and do not start Gradle while another
  process holds it:
  ```powershell
  $lock = Join-Path $env:LOCALAPPDATA 'NewTinkers\uitest.lock'
  if (Test-Path $lock) { $l = try { Get-Content $lock -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { $null }; if (-not $l) { 'being written or unreadable: wait a few seconds and check again' } elseif (Get-Process -Id $l.pid -ErrorAction SilentlyContinue) { "held by PID $($l.pid) ($($l.repo)) since $($l.startedAt): wait" } else { 'stale (owner gone): free' } } else { 'free' }
  ```
  A hand-run uitest client on a line whose last Gradle run was another version's needs the refresh below first.
- **Manual recovery** (a client stuck on `Failed to open pack …assets\objects` / `broken mod state`, or `DownloadAssets` failing
  in a `build`): stop the stuck client JVM, make sure no other checkout's Gradle run is active, then refill the index for the
  line from its checkout (`repo` or `tinkers`) and rerun once:
  ```powershell
  # the task name: the newest build\neoForm\neoFormJoined<minecraft_version>-* folder of the checkout + "DownloadAssets"
  # (26.2: neoFormJoined26.2-2DownloadAssets; 1.21.10: neoFormJoined1.21.10-20251010.172816DownloadAssets)
  $env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin25-jdk\current"; & "<checkout>\gradlew.bat" -p "<checkout>" neoFormJoined26.2-2DownloadAssets --rerun "-Pnet.neoforged.gradle.caching.enabled=false"
  ```
  Without the property NeoGradle's execution cache skips the download (UP-TO-DATE). Java 21 on the 1.21.x lines.

**Deterministic environment.** While the suite is active the MUSIC sound source is muted (set to 0 in this run
dir's `options.txt`; sound effects stay on) and mobs are disabled: at world load the server turns off the game rules
`spawn_mobs`/`spawn_patrols`/`spawn_wandering_traders`/`spawn_phantoms` (1.21.11 `gamerules` ids; before 1.21.11
`doMobSpawning`/`doPatrolSpawning`/`doTraderSpawning`/`doInsomnia` — the new `spawn_monsters` is only a sub-gate of
`spawn_mobs`) and discards every `Mob` in the loaded levels, and an
`EntityJoinLevelEvent` listener cancels any `Mob` joining a server level for the rest of the run (saved mobs in chunks
loaded later by a scenario's `/tp` included). Non-mob entities — armor stands, item frames, displays — are untouched.
The suite verifies this before the first scenario and records it as `"mantle:suite_setup"` in `uitest-results.json`
(`"ok"` or `"fail: ..."`). A scenario that needs a mob tags it with `UiTestSuite.ALLOW_MOB_TAG`
(`mantle_uitest_allow_mob`, e.g. `mob.addTag(...)` or `Tags:["mantle_uitest_allow_mob"]` in `/summon`) before spawning.

#### uitest graphics backend

26.2 has two graphics backends (OpenGL and Vulkan; vanilla tries OpenGL first by default). `-PuitestBackend=<default|opengl|vulkan>`
(Tinkers `build.gradle`) adds vanilla's `--graphicsBackend <value>` to the client arguments and sets the system property
`mantle.uitest.backend`; unset, or blank (`-PuitestBackend=` counts as unset: vanilla would abort the boot on an empty value),
the game picks its default. The suite logs `uitest: graphics backend …` and **fails `mantle:suite_setup` when the backend that
came up differs from the requested one** (a silent fallback to OpenGL would make a "Vulkan" run meaningless;
`UiTestSuite#backendMismatch`). Captures are backend-neutral: OpenGL waits on its own GL sync, other backends on the encoder
fence (`RenderTargetCapture`). The default `runClientUiTest` (no property) is the OpenGL gate; the Vulkan run is a smoke slice
(`"-PuitestTags=render,fluid,book,smoke"`, see the [26.2 notes](#262-notes-m8)).

**No focus needed (26.2, M8 Phase 5).** The uitest window opens without taking the focus, so you can keep playing or working in
another app while the suite runs; it shows up behind the active window (on the taskbar), and losing or never having the focus
changes nothing. Uitest runs only — `runClient` behaves as before.
- **Not focused when shown.** Vanilla creates its window hidden and shows it with `glfwShowWindow` near the end of the
  `Minecraft` constructor; GLFW then focuses it unless its `GLFW_FOCUS_ON_SHOW` attribute is false (on Windows the window itself
  is shown with `SW_SHOWNA`, which does not activate it). Mantle's `UiTestWindow` turns the attribute off on the still hidden
  window from `AddClientReloadListenersEvent`, which `ClientHooks#initClientHooks` fires right before that show (no mixin; a
  creation hint set from mod code would be reset by vanilla's `glfwDefaultWindowHints` anyway). Nothing else in vanilla,
  NeoForge or FML calls `glfwFocusWindow`/`glfwRequestWindowAttention` (jar scan); the run dir is windowed (`fullscreen:false`).
- **No early loading window in uitest runs.** FML creates and shows that window (focused) before any mod code runs and the game
  takes it over, so the Gradle task sets `earlyWindowControl = false` in `run/clientUiTest/config/fml.toml` before every run (it
  also avoided a Vulkan boot failure on NeoForge 26.2.0.95). The boot shows no progress window until the game window appears.
- **Unfocused is the normal state.** The suite drops the focus callback (input isolation, below), so the game sees an unfocused
  window the whole run; vanilla's only focus-driven behaviour, pausing after 500 ms unfocused in a world, is off (above). Vanilla
  does not throttle frames for an unfocused or covered window (`FramerateLimitTracker`): the limit only drops for a minimized
  window (10 fps) and after 1 min / 10 min without input (`inactivityFpsLimit:afk`: 30 / 10 fps), which applies to every run
  since OS input is dropped; captures are tick based, so slower frames only cost time. A covered window keeps rendering and
  presenting. **Minimized is not supported:** vanilla keeps rendering into the off-screen target at 10 fps but skips presenting,
  and Windows reports a 0×0 framebuffer for an iconified window; untested (restoring the window from the suite would activate
  it), so don't minimize the window during a run.
- Guarded by `mantle:suite_setup` (fails unless `GLFW_FOCUS_ON_SHOW` is `GLFW_FALSE` and was turned off while the window was
  still hidden) and `mantle:focus_loss` (tags `suite`, `smoke`, `world`: reports a focus loss to the game, stays in the world
  with no screen for 1.5 s and checks every tick until the capture that no pause menu opened and the game did not pause).
  That the window really stays behind other windows is OS behaviour the suite can't observe: watch the first run.

**Input isolation.** From the moment the suite arms (client setup) until it finishes — on every exit path: done, suite
timeout, a failed setup — Mantle's `UiTestInput` swaps the GLFW callbacks vanilla installs for ones that drop the events:
mouse move, buttons, scroll and file drop, keys, typed characters, IME composition and status, and window focus. Moving the mouse over
the window, clicking or typing into it changes nothing in the game. The scenarios still drive the game directly
(`UiTestContext#parkMouse`/`moveMouse` write the `MouseHandler` position, synthetic screen events, `setScreen`, key
presses sent to a screen), which never goes through those callbacks.
- **The cursor stays free and visible.** Vanilla grabs it (disabled and warped to the window center) on `setScreen(null)`
  or a click in the world, but only while the window is focused. With the focus callback dropped, the game keeps seeing an
  unfocused window, as in an unattended background run, so it never grabs or warps the cursor; you can move the mouse in
  and out of the window freely. A cursor already grabbed when the suite arms is released in place (no
  `MouseHandler#releaseMouse`, which would warp it).
- **Pause on lost focus is off** — the Gradle task rewrites `pauseOnLostFocus:true` to `false` in the run dir's `options.txt`
  before every run, and the suite turns it off in memory too while it runs: an unfocused window would otherwise open the pause
  menu over in-world captures (see **No focus needed** below).
- **Each scenario starts with the cursor at the window center**, where vanilla's grab and release used to leave it, so a
  scenario never depends on where the previous one parked the mouse.
- **Holding Shift, Ctrl or Alt pauses the scenarios.** Code polling the keyboard directly
  (`Minecraft#hasShiftDown`/`hasControlDown`/`hasAltDown` read the GLFW key state, which no callback swap hides) would see them,
  e.g. a shift tooltip. So while one is physically held over the focused window, the suite stops the scenario clock (logged
  once per hold: `uitest: Shift, Ctrl or Alt is held over the window; <id> waits until it is released`): the scenario neither
  opens nor captures, and a capture that was due moves back to the tick before it and, with the progress bar shown on the held
  frames, waits for a frame rendered after the release (tick listeners a scenario registers itself, e.g. the JEI transfer
  pollers, keep running). The scenario timeout pauses too, the suite timeout (10 min) does not:
  a key held that long fails `suite` with `fail: suite timeout (Shift, Ctrl or Alt was held over the window for N tick(s), …)`.
  Closing the window (title bar X, Alt+F4) still works.
- Guarded by `mantle:input_isolation` (tags `suite`, `smoke`): through the callbacks installed on the window it types a
  character into a screen with a focused edit box (vanilla only types into a screen), then fakes a focus gain and feeds cursor
  moves, a left click, a scroll and the W and E keys in the world. It asserts the edit box holds only the character typed into
  the screen directly (control), the parked mouse, the screen (none), the player's position, rotation and hotbar slot are
  unchanged and the cursor is not grabbed (`MouseHandler#isMouseGrabbed` false, GLFW cursor mode normal).

**Progress display.** While the scenarios run, a thin bar on the left edge of the window (XP bar colors: black outline,
dark track, green fill) fills up as scenarios finish, with an `n/N` label above it, and the window title reads
`uitest n/N — <scenario id>` (vanilla's title comes back at the end). The bar is extracted as the last GUI element:
after the HUD layers (`RenderGuiEvent.Post`) with no screen open, else after the screen (`ScreenEvent.Render.Post`) in a new
stratum, so it draws over blur and tooltips. It **never reaches a PNG or a pixel read**: the suite hides it from the tick
before each capture and only captures once a frame was rendered without it (up to 10 ticks, then the capture fails), and
`UiTestContext#captureFrame()` — the suite's capture and every pixel assert — fails with `the progress bar is on the frame
being captured` when the frame still had it. Guarded by `mantle:progress_hidden` (tags `suite`, `smoke`), which opens a
solid-color screen and checks the left strip of two of its frames pixel by pixel: the last frame before the capture wait, read
raw, must show the bar's green fill (control: the bar is drawn over a screen at all), the captured frame must have no trace of
the bar or label; plus that the title shows the progress.

> **Result-reading rule.** A `FATAL` `Error executing task` line in the log overrides an `"ok"` in
> `uitest-results.json` — server-thread scenario guards log there instead of failing the recorded result,
> so check the log even when the JSON (and so the task) looks clean. `Invoke-Battery` reads it after every uitest step and
> turns a hit into a red step.

World regeneration: delete `run/clientUiTest/saves/UITest`; the `prepareUiTestWorld` task re-extracts the
committed `src/uitest/uitest-world.zip` automatically before `runClientUiTest` whenever the world is
missing.

**Adding a scenario:** implement `slimeknights.mantle.client.uitest.UiTestScenario` — driven by the suite
through `id` → `prepare` → `prepareSettleTicks` (wait) → `open` → `settleTicks` (wait) → capture
(screenshot) → `close` → `cleanup` (`close` runs only after a successful capture, so assert there; `cleanup` runs on
every exit path — success, a failing phase, a timeout — so unregister listeners and restore screens, window size and
game mode there) — and call `UiTestScenarios.register(...)` during client setup, gated on
`UiTestScenarios.isActive()`; see `slimeknights.tconstruct.client.uitest.TinkerUiTestScenarios` as the
template. Registration must happen before world load — the suite snapshots the registry at world load.
Every scenario declares `tags()`: at least one, all known to `UiTestTags` (see [tags](#uitest-tags-and-profiles)); the
suite fails a scenario with no or unknown tags (`fail: tags: …`) instead of running it, and Tinkers' unit test
`TinkerUiTestScenariosTest` checks its scenarios at build time. Pixel asserts read the frame with
`UiTestContext#captureFrame()` (never `RenderTargetCapture` directly), which refuses a frame showing the progress bar.
Each scenario starts with the cursor centered, so hover tooltips can cover the capture: call `UiTestContext#parkMouse()` (top
left corner; the JEI category scenarios re-park every tick until capture). Handlers that read the real cursor instead of
the event (Mantle `BookScreen`, JEI key actions) need `UiTestContext#moveMouse(guiX, guiY)` first; synthetic clicks use
`new MouseButtonEvent(x, y, new MouseButtonInfo(button, 0))`.
**Commands vs `runOnServer`:** `UiTestContext#sendCommand` takes a longer way to the server (network thread, then the server
queue) than `UiTestContext#runOnServer` (straight into the queue), and a scenario's `cleanup` runs in the same tick as the next
one's `prepare`. So server work scheduled with `runOnServer` can run **before** a command sent just earlier: a `clear @s` in one
scenario's cleanup used to wipe the armor or tool the next scenario equipped (flaky `trimmed_armor`, `aoe_outline_high_contrast`).
Empty the inventory with `UiTestContext#clearInventory()` (same as `/clear @s`, scheduled through `runOnServer`), and never let
`runOnServer` work depend on a command sent before it; work scheduled with `runOnServer` before a command always runs first.
Guarded by `mantle:clear_inventory` (tags `suite`, `smoke`), which holds the server thread while the clear and a following give
are scheduled, so a clear going through a command would land after the give and fail it.
**Closing a container screen:** `UiTestContext#setScreen(null)` closes an open container menu on the server too (like Escape,
`LocalPlayer#closeContainer`). Closing only the client screen left a block menu open on the server, which syncs only the player's open
menu each tick: armor set later (only the inventory menu has those slots) never reached the client while the player stayed in range of
the block (`trimmed_armor` failed twice in a row right after `dynamic_item_icons` in the Vulkan subset `render,fluid,book,smoke`,
M8 Phase 4: "worn HELMET lacks its trim, found air", the melter menu opened through `useBlock` left open; fixed in Phase 5). Guarded by `mantle:menu_close` (tags `suite`,
`smoke`, `gui`): the server opens a chest menu, the scenario closes it through the context, a helmet set afterwards must reach the client.

**Baseline reset between scenarios (`UiTestBaseline`, test-volume strategy phase 4).** Before every scenario (and once after the last) the suite
puts the player back to the state it found after the world warmup, so a scenario runs the same alone, in its tag slice and in the full order:
- **What it resets:** position, yaw and pitch of the suite spawn (logged as `uitest: baseline Spawn[…]`), with the body, head and hand sway turned
  the same way (`yBodyRot`/`yBodyRotO`/`yHeadRot`/`yHeadRotO`/`xBob`/`yBob`: a teleport does not set them on the local player, so the body kept the
  previous scenario's offset, clamped to 50° of the head — the javelin flake); the spawn game mode and hotbar slot; an empty inventory and carried
  stack (the committed world's player holds a `materials_and_you` book, cleared too); no effects; no screen and no menu, closed on the server too;
  no item in use and every key mapping released; no fishing hook; no fire, full air, health and food, no hurt time, no velocity; first person
  camera on the player; HUD shown; no particles; server ticks not frozen; and every entity spawned during the run (rigs, mobs, projectiles,
  dropped items: tracked from `EntityJoinLevelEvent`, not loaded from disk, never a player) removed, and kept out if its chunk loads again later.
  Time and weather are not touched (the suite does not set them).
- **How:** the client half runs at once; the server half (one `runOnServer` task) runs 2 ticks later, so commands the finished scenario's
  `cleanup` sent practically always land first (a 2-tick margin, not a guarantee; the verification below catches a late one); the suite
  then waits until the client sees the reset (typically 3 ticks, at most 60), re-applies the client-only rotation fields, clears the particles and **verifies** the whole baseline, client and server player. What it could not reset fails the
  scenario that ran before it (`fail: baseline reset after it: …`; before the first scenario, `mantle:suite_setup`). The log closes with
  `uitest: N baseline reset(s), T tick(s) in total, slowest S tick(s)`.
- **For scenario authors:** prepare still states its own starting state (checklist below) — the reset makes a missing step deterministic, it
  does not replace it. Each scenario starts at the spawn, about 700 blocks from the far Tinkers sites, so a world scenario teleports there itself
  and waits for its chunks, exactly as when run alone. A scenario that tests leftover state (an effect the game should remove, a menu left open)
  sets that state up itself.
- Guarded by `mantle:baseline_reset` (tags `suite`, `smoke`, `world`): it dirties survival mode, another hotbar slot with a shield in use, a fishing
  rod with its hook out, an effect with particles, fire, a pig, the player moved and turned, a chest menu open on the server, third person camera,
  hidden HUD, then the held use key, the body and head turned off the view, more particles and a stack only the client has; it checks the dirt
  landed (control) and has no cleanup. The reset after it must verify clean. Mutations (`-PuitestOnly=baseline_reset`): the reset doing nothing
  → red with 20 problems; only the body realignment skipped → red, `body yaw 150.5 … expected 100.5` (and `mantle:suite_setup` red with
  `body yaw 50.5`: the world's saved player starts with the body 50° off the head, the javelin's "50° alone"); only the changed slots sent
  instead of the whole inventory → red, `inventory not empty (slots [5: 1 minecraft:dirt] …)`, and so is `jei_tool_inventory_transfer`.
- **Ghost stacks:** the reset resends the whole inventory (`sendAllDataToRemote`), not only the slots the server thinks changed. Closing a menu
  puts its crafting grid back with `Inventory#placeItemBackInInventory`, which sends the slot straight to the client past the menu's sent-slot
  cache; a server clear right after it then matches that cache and is never sent. Found by the first T4 with the reset:
  `jei_tool_inventory_transfer` left 2 planks in the client's hotbar slot 1 that the server no longer had.

**State dump on failure.** When a scenario fails (any phase, a timeout, the suite timeout) or a reset after it leaves state, the suite writes
`uitest-screenshots/<id path>.fail.txt` (one section per failure, appended) and logs the same as one line (`uitest: state at <id>: …`): the
previous scenario, position, yaw/pitch, body and head yaw (and their previous-tick values, body off the head), game mode, hotbar slot, health,
food, fire, air, hurt time, held items, item in use and ticks left, fishing hook, effects, screen and client/server menu, camera, HUD, FOV
modifier, particle counts, keys down, entities within 16 blocks, game and clock time, rain, tick freeze. It is what makes a red run diagnosable
in one run (the first red rod run would have named the scenario's own Magnetic particles).

**Deterministic-setup checklist (author and reviewer).** A scenario states its whole starting state instead of inheriting it (the suite's
baseline reset above makes the start identical in every order, but a scenario must not lean on what the spawn happens to be):
- **State the whole starting state**: game mode, position, yaw and pitch **and** body/head rotation (`yBodyRot`, `yHeadRot` and
  their previous-tick fields), selected hotbar slot, inventory (`UiTestContext#clearInventory()`), no effects, no open menu
  (`setScreen(null)`), cursor parked.
- **No side effects from the props:** materials and modifiers with traits that add effects, particles or sounds (iron ->
  `magnetic`) are not used unless they are the subject.
- **Passes alone and after any neighbour.** Server work goes through `runOnServer`; nothing depends on a command sent earlier.
- **Wait for a condition, not for ticks**, when the state is observable (item in hand, menu open, use ticks >= n), with a
  timeout that names what it waited for.
- **Pixel asserts:** a positive and a negative control in the same frame; the limit at the midpoint of the measured red and
  green values, both recorded; regions calibrated on at least three runs (alone, slice, full); no translucent background behind
  the measured region, or mask it.
- **A failure message that diagnoses in one run:** measured value and limit; the surrounding state (effects, particle count,
  nearby entities, rotations, open menu) is in the suite's state dump, `<id>.fail.txt`.
- **A stated cause about vanilla behaviour cites the decompiled method or a discriminating measurement.**

**Admission of a new scenario.** Before it joins the suite: green **alone twice**, green **inside its tag slice twice**
(`-PuitestTags=<its tags>`; the 3.18.2 scenarios were green in their slice, one was red in the full order and one was red
alone), the **mutation proof** recorded with both measured values, and the checklist above. A flaky scenario is recorded in
[`tinkers/docs/uitest-flakes.md`](../../tinkers/docs/uitest-flakes.md).

### Focused testing — run only the changed domain

When a change touched one area, run just its slice instead of the whole battery.

**Unit** — native Gradle test filtering (`--tests`, glob on the FQCN/method):

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" test --tests "*ResponsiveLayout*"
```

**uitest** — `-PuitestOnly=<substring>` keeps only scenarios whose id path contains the token
(comma-separated for several); e.g. `station_` runs `station_reflow`, `station_collapsed` and
`station_collapsed_overlay`:

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin21-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" runClientUiTest -PuitestOnly=station_
```

The suite logs `uitest: filtered to N of M scenario(s) via mantle.uitest.only=station_`; an empty match (a typo, or an
empty intersection with `-PuitestTags`) finishes cleanly (no crash) but fails `mantle:filter` (`fail: … matched no scenarios`), so
the task fails instead of passing green with nothing run. Property unset = all scenarios run (the default).

#### uitest tags and profiles

`-PuitestTags=<tag,...>` (sysprop `mantle.uitest.tags`) keeps the scenarios having **any** of the listed tags. With
`-PuitestOnly` as well, **both** filters apply (intersection). The suite logs
`uitest: filtered to N of M scenario(s) via mantle.uitest.only=…, mantle.uitest.tags=…`; a tag the suite doesn't know, or
filters keeping no scenario at all, fail `mantle:filter` (so a typo can't pass as an empty green run). In PowerShell, **quote a property holding a comma** — an
unquoted `-PuitestTags=jei,compat` is parsed as an array and the command fails before Gradle starts:

```powershell
$env:JAVA_HOME = "C:\Users\aleja\scoop\apps\temurin25-jdk\current"; & "C:\Users\aleja\DEV\New Tinkers\tinkers\gradlew.bat" -p "C:\Users\aleja\DEV\New Tinkers\tinkers" runClientUiTest "-PuitestTags=jei,compat"
```

Tags are defined once: the shared ones as constants in Mantle's `UiTestTags`, a mod's own with
`UiTestTags.register(tag, description)` (Tinkers: `TinkerUiTestScenarios.STATION` / `ARMOR`). A scenario usually has one
"where" tag (`gui` / `world`) plus its area tags.

| Tag | Defined by | Meaning |
|-----|------------|---------|
| `smoke` | Mantle | quick cross-section: `tinker_station` (station GUI), `casting_pour` (in-world render), `book_materials_and_you`, `jei_melting_category`, plus the suite self-checks — boot is covered by `mantle:suite_setup` (≈15 s in-world, ≈1 min 15 s with Gradle) |
| `suite` | Mantle | checks of the suite itself: `mantle:input_isolation`, `mantle:progress_hidden`, `mantle:clear_inventory`, `mantle:menu_close`, `mantle:focus_loss`, `mantle:capture_orientation`, `mantle:baseline_reset` |
| `gui` | Mantle | captures or checks a screen |
| `world` | Mantle | captures the world with no screen open (rigs, HUD) |
| `render` | Mantle | model, texture, atlas or render type checks |
| `fluid` | Mantle | fluid rendering or handling (tanks, casting, fluid blocks) |
| `jei` | Mantle | JEI integration (categories, transfer, lookups) |
| `book` | Mantle | Mantle's book system (pages, structures, export) |
| `compat` | Mantle | integration with another third-party mod (Crafting Tweaks: `crafting_station`, `crafting_tweaks_rotate`) |
| `station` | Tinkers | Tinkers station screens: tinker station, part builder, crafting station (layout tiers, input, JEI into them) |
| `armor` | Tinkers | Tinkers armor: trims, armor worn by the player and other entities |

`mantle:suite_setup` (and `mantle:world_upgrade` / `mantle:mod_loading` / `mantle:filter`, and `suite`, the suite timeout,
recorded without a namespace) are results the suite records itself, not scenarios: they are never filtered out.

**Profiles** — which slice to run when:

| Situation | Run |
|-----------|-----|
| Iterating on a fix | the area's tags, e.g. `-PuitestTags=station` or `"-PuitestTags=fluid,render"`; add `-PuitestOnly` to narrow further |
| Datagen phase of a milestone | `-PuitestTags=smoke` |
| Compat phase | `"-PuitestTags=jei,compat"` |
| Patch work, review hand-off | the tier of the diff ([Verification tiers](#verification-tiers)), never above T3 |
| End of a milestone's runtime phase; release certification (T4) | everything (no filter) |

> A tag subset changes which scenario runs before which. A scenario that only passes after a particular neighbour has a
> hidden ordering dependency — fix the scenario rather than the profile.

**gametest** — 1.21.5: `-PgametestOnly=<selector>` forwards to the gametest launcher's `--tests` (wildcards
allowed), e.g. `runGameTestServer -PgametestOnly=tconstruct:smeltery_*`; unset = all 162 tests (161 Tinkers +
`minecraft:always_pass`).

---

## Verification tiers

Verification is **sized to the diff**. The full battery (build + unit + full `runGameTestServer` + full `runClientUiTest`) is a
**certification (T4)**: it runs once per released line, on the release-candidate head, after the reviews and the version bump,
not after every change. Rationale and measurements:
[`2026-11-30-test-volume-and-resolution-strategy.md`](../../tinkers/docs/superpowers/plans/2026-11-30-test-volume-and-resolution-strategy.md).

> **Tooling.** Three scripts under `scripts/` implement this section (details in each folder's README):
> ```powershell
> # classes, tier, uitest slice, carry-forward verdict and the exact commands of a range (exit code = tier; one commit C = C^..C)
> pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\verify-tier\Get-VerificationTier.ps1" -Repo "<checkout>" -Range <A..B> [-DatagenIdentical]
> # run a tier: pre-flight, Gradle steps in order, stop at the first failure, failed-only commands, sweep, build\battery\<sha>.json
> pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\battery\Invoke-Battery.ps1" -Repo "<checkout>" -Tier <0-4> [-Tags a,b] [-Only id,...] [-GameTest] [-Datagen] [-Vulkan] [-DryRun] [-LockTimeoutSeconds n] [-JvmWaitSeconds n] [-SkipJvmWait] [-WatchdogGraceSeconds n]
> # pick commits onto release-line worktrees (R5): class per commit, stop at the first conflict, tier per line
> pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\backport\Invoke-Backport.ps1" -Source "<checkout>" -Commits <shas|A..B> -Lines <line,...> [-DryRun] [-AbortOnConflict] [-AllowLocalChanges]
> ```
> The rules (class patterns, DATAGEN allow-list, area map) live in `scripts/verify-tier/tier-rules.psd1`; keep it, the tables
> below and the strategy's §5.2 in step. `Invoke-Battery` refuses to start while a process of the same checkout pair is alive or,
> before a uitest step, while the session looks locked (input desktop not `Default` or `LogonUI.exe` running; verified only in
> the unlocked state on this machine, see `scripts/battery/README.md`). Each Gradle step waits while another battery holds the
> machine-wide uitest lock, and each uitest step takes it, refreshes the line's assets and runs under a watchdog
> ([Shared asset index](#shared-asset-index-one-neogradle-cache-for-every-line)); hand-run Gradle commands check the lock first.

### The tiers

| Tier | Runs | Typical cost (26.2) |
|---|---|---|
| **T0** | nothing | 0 |
| **T1** | `build` (compiles everything, runs the unit suite) | 3–4 min |
| **T2** | `build` + the changed/added tests + the proof of its class (table below) | 4–8 min |
| **T3** | `build` + full `runGameTestServer` + the uitest slice of the touched area + `smoke` | 8–10 min |
| **T4 — certification** | `build` + full gametest + full uitest on OpenGL (+ the Vulkan slice on 26.2+ when render code changed since the last certified tag) + datagen golden diff clean + jar metadata check + PNG sample review | 13–20 min |

`runGameTestServer` is always run whole: it takes 1–2.5 min, a filter saves nothing worth a rule. The uitest is the suite to slice.

### Change class -> tier

CROSS is checked first (a file matching CROSS is CROSS), then the first matching row wins per file; a commit range takes the
**highest** tier of its files and the union of the commands. There is no "comments" class: a comment-only `.java` edit is
classified by its path.

| Class | Paths | Tier | Proof / command |
|---|---|---|---|
| CROSS (checked first) | registration holders (the `Tinker*` module classes, Mantle `registration/**`), `TConstruct.java`, `TinkerClient`, `**/mixin/**`, `**/network/**`, `*.mixins.json` (at the root of `src/main/resources`), `META-INF/**` (mods.toml, access transformer), `pack.mcmeta`, the switches that keep test code inert (`GameTestHooks.isGametestEnabled()` in `TinkerGameTestRegistration#init`, `UiTestScenarios.isActive()` and its call sites in Mantle `ClientEvents`), a GAMETEST / UITEST-FW / UITEST file whose diff adds or removes an event hook, a `static {` initializer or a guard line (`@EventBusSubscriber`, `@SubscribeEvent`, `isActive(`, `isGametestEnabled(`, `mantle.uitest`: `TinkerUiTestScenarios` is loaded in every client and inert only through `isActive()`; `Get-VerificationTier` prints a note), `build.gradle`, `settings.gradle`, `gradle/**`, `gradlew*`, `lombok.config`, dependency / Minecraft / NeoForge versions in `gradle.properties` | T4 | everything |
| DOC | `docs/**`, `**/*.md`, `LICENSE*`, `.gitignore`, `.gitattributes`, workspace `CLAUDE.md` / `PROGRESS.md`; files neither built nor shipped (`changelog.txt`, `.github/**`, `Jenkinsfile`, formatter settings, `project_files/**`) | T0 | the path list itself |
| TOOLING | `scripts/**`, `hotswap.ps1` (not referenced by any build script, not shipped) | T0 | the `Test-*.ps1` self-tests of the changed script folder |
| VERSION | `gradle.properties` where only `mod_version` / `mantle_version` / `mantle_range` lines changed | T1 | `build`, then read `META-INF/neoforge.mods.toml` inside the jar: versions and ranges; `mantle_range` checked against the Mantle tag it names |
| UNIT | `src/test/**` | T1 | `build` (+ mutation proof for a new guard) |
| GAMETEST | `src/main/java/**/gametest/**`, `src/gametest/**`, generated `structure/gametest/**` | T2 | `build` + full gametest |
| UITEST | Tinkers `src/main/java/**/client/uitest/**`, `src/uitest/**` | T2 | `build` + the changed scenarios **alone** and **inside their tag slice** (order matters), green twice; mutation proof for a new assert |
| UITEST-FW | Mantle `src/main/java/slimeknights/mantle/client/uitest/**` | T2 now | `build` + `"-PuitestTags=suite,smoke"`; the next T4 covers the rest |
| DATAGEN | provider classes — a hand-kept allow-list, because `data` packages also hold runtime code: Tinkers `*Provider.java` / `*Generator.java` under a `data` package **except** `library/client/data/**` (`MaterialPartTextureGenerator`, `AbstractPartSpriteProvider`, `AbstractMaterialSpriteProvider` run in game through `ClientGeneratePartTexturesCommand`) and providers read by non-data code (`world/data/VillagerTradeProvider`, read by `TradeGameTests`); Mantle `datagen/*Provider.java` and, of the mostly runtime `slimeknights.mantle.data`, only `GenericDataProvider`, `BuiltinRegistryTagProvider` and `datamap/*Provider`. Everything else in a data package is RUNTIME | T2 | `runData` + `runServerData` + `Test-GeneratedUnchanged.ps1`. **Output byte-identical => done (T1).** Otherwise the changed generated paths decide (next two rows). A changed public provider (`library/**`, Mantle) also needs a unit test of the changed branch: identical Tinkers output does not cover addons |
| GEN-CACHE | `src/generated/resources/.cache/**` | T0 | none: the generated outputs of the same range decide |
| GEN-CLIENT | `src/generated/resources/assets/**`, `src/main/resources/assets/**` | T2/T3 | `build` + uitest `render` slice + the scenarios of the feature |
| GEN-SERVER | `src/generated/resources/data/**`, `src/main/resources/data/**` | T2/T3 | `build` + full gametest (+ `jei` slice when recipes changed) |
| RUNTIME | any other `src/main/java/**` | T3 | area slice from the map below |
| UNKNOWN | anything else | T4 | safe fallback, as in test impact analysis |

Area map for RUNTIME (uitest tags as defined in `UiTestTags` / `TinkerUiTestScenarios`; checked against the scenario inventory
on 2026-11-30: every tag exists and has scenarios). A RUNTIME path no row matches gets `smoke` only, and `Get-VerificationTier`
prints a note to pick the slice by hand:

| Touched | uitest slice |
|---|---|
| `smeltery/**`, `fluids/**`, Mantle `fluid/**`, `transfer/**` | `fluid` |
| `tables/**`, station screens | `station` |
| `plugin/jei/**` | `jei` |
| other `plugin/**` | `compat` |
| `tools/**`, `library/tools/**`, `library/modifiers/**`, item models | `render,armor` + the id tokens of the feature (e.g. `use_model_,_pose,zoom_,scope_`) |
| `client/**`, `library/client/**`, Mantle `client/**` (not `book`, not `uitest`) | `render,gui` |
| Mantle `client/book/**` | `book` |
| `world/**`, `gadgets/**`, `shared/**`, `common/**` | `smoke` (their logic is guarded by gametests) |

Every slice also includes `smoke`.

**Lines without uitest tags.** `UiTestTags` and `-PuitestTags` exist from 26.1.2 on; the 1.21.x lines (1.21.1 … 1.21.11) only
know `-PuitestOnly` and silently run the **whole suite** when given `-PuitestTags`. There a slice is a list of scenario id
tokens: `Get-VerificationTier` prints `-PuitestOnly=<id tokens of the <tags> scenarios>` (and `-Only` in the battery line)
for such a line, and `Invoke-Battery` never passes `-PuitestTags` to it (a slice without `-Only` is refused). Both detect the
line from the Tinkers `build.gradle` (`mantle.uitest.tags`). Likewise `runServerData` exists only where `build.gradle`
declares a `serverData` run (1.21.4+, branch `1.21.3` and newer, both repositories); on 1.21.1 both scripts keep `runData`
alone and print a note.

### When each tier runs

| Moment | Tier |
|---|---|
| Iterating on a fix (red first -> green -> mutation) | the narrowest test only (`--tests`, `-PuitestOnly`, one gametest) |
| A commit ("green step") | the tier of that commit's diff, never above T3 |
| Handing a range to review | the tier of the range, never above T3. Reviews are read-only and do not need a battery behind them |
| Milestone phase gate | compile phases T1; datagen phase T2 (`smoke`); **runtime phase: one full uitest at the end of the phase**; compat phase `"-PuitestTags=jei,compat"` |
| Release candidate (all reviews done, bump committed, scope frozen) | **T4, once per released line** |
| After a T4 | the carry-forward rule |

**Carry-forward rule.** A green T4 at commit `C` remains the certification of head `H` when the classes of `C..H` are only DOC,
VERSION, UNIT, GAMETEST, UITEST (Tinkers scenarios; not Mantle's uitest framework, UITEST-FW) or DATAGEN with byte-identical
output (TOOLING and GEN-CACHE are neither built nor shipped and do not break it either). `Get-VerificationTier -Range C..H`
prints the verdict. Run only what those classes ask for, and record both
commits in the tag message ("certified at `C`; `C..H`: test-only + docs"). Anything else in `C..H` => a new T4 — which is the
reason to do the reviews first.

Caveat: gametest and uitest classes live in `src/main` and ship in the jar (inert unless `-Dmantle.uitest` / the gametest
server enables them), so the jar's bytes do change with a test-only commit; what carries forward is the certification of
*behaviour*, and `build` proves the jar still assembles.

**Backport lines.** A line that is released gets exactly one T4, at its release head; before it, only `build` + gametest + the
change's own guards (plus the datagen golden diff when the change regenerates data). A line that receives commits but is not
released in the same pass gets no T4 until its release. `scripts/backport/Invoke-Backport.ps1` does the picks
(`git cherry-pick -x` with rerere, in order, one line worktree after the other), classifies each commit (present / present
adapted / identical / same patch / adapted / empty), stops at the first conflict with its files and hunks (the pick is left in
progress; rerun the same command after `git cherry-pick --continue`), and prints each line's tier; `-DryRun` simulates with
`git merge-tree` without touching the worktrees and classifies every commit of every line, predicted conflicts included,
without stopping (a commit touching a file of an earlier predicted conflict is marked: its class may change once it is resolved).

*One commit per fix on the line.* When a line's work ends up as one large commit (several fixes picked and adapted
together), it may be split into one commit per fix before the push, as the 1.21.1 pilot did: each fix then carries its own
guard and `fix(<line>): adapt …` follow-up, and each split commit keeps the `(cherry picked from commit <sha>)` trailers of
the source commits it contains, so `Invoke-Backport` reruns and its completeness check still find them. The intermediate
states of the split are **not** built or tested one by one; that is acceptable when the whole range passes its tier (the tier
is computed and run on `<old head>..<new head>`), because only the end state ships. Say so in the plan; a `git bisect` across
the split may land on a state that never ran (or does not compile), so bisect at the range boundaries first.

## Review findings

The reviewer labels each finding with severity, **ship impact** (does fixing it change what a player, a server or an addon
gets?) and the tier needed to verify the fix. A finding is fixed **before the tag** when it is any of:

1. a blocker or important finding (crash, data loss, save or network incompatibility, wrong gameplay);
2. a behaviour change against the previous release that the patch did not intend, for players **or addons**;
3. the guard of a shipped fix does not prove the fix (passes with the fix removed, or no positive control);
4. a false statement in something that ships with the tag: the tag message, release notes, the migration guide's "fixed in".

Everything else (stronger asserts on a guard that already goes red without the fix, scenario robustness, calibration, comments,
performance nits, refactors) goes to a **"Deferred findings"** list in the plan, picked up by the next patch or the next
milestone's Phase 0.5. A flaky scenario is handled by [Red runs](#red-runs), not by that list.

- Findings are fixed **in one batch per review**, not one round per finding.
- A delta review verifies the fixes and what they could have broken. New non-blocking observations go to "Deferred findings";
  they do not open a round.
- At most two review passes per release (review + delta). A third needs a blocker.
- A small patch (one theme and about ten commits or fewer on the newest line, both repositories together; backport picks,
  adaptation commits, the version bump and docs-only commits not counted; the plan states which case applies when the patch
  is planned, and when in doubt it is larger work) gets **one** review of the whole candidate (Fable, as the release review)
  plus a read-only delta review of the fixes. Larger work keeps an Opus review per item group and ends with the Fable release
  review. Each of these reviews has at most two passes (review + delta); a third needs a blocker. Reviews come before the T4.

## Red runs

A red result stops the queue: no further run is started to "see if it passes". Capture the head commit, the command, the
failing ids, the log excerpt and the PNG, then classify:

| Class | Signs | First experiment |
|---|---|---|
| Environment | client or server died before the suite started; `atio6axx`; missing assets (`Failed to open pack …assets\objects`, then `mantle:registry` already registered / `broken mod state`: the shared asset index, `Invoke-Battery` kills the client and retries once itself); a stale NeoGradle cache path | the troubleshooting table below and [Shared asset index](#shared-asset-index-one-neogradle-cache-for-every-line); fix the environment, do not count it as a test result, do not retry in a loop |
| Test defect | passes alone / fails in order; value near its limit; red on an unrelated diff | the failed-only rerun below |
| Product regression | red after a diff that touches the area; the guard was green at the previous tag | narrowest reproduction, then the diff |
| Pre-existing product bug | the same guard is red on the previous tag or line | record it; it is a new item, not part of this round, unless it blocks the guard |
| Line-specific | red on one line only | compare the decompiled sources of the two versions for the API in the stack or frame |

**Red uitest run, in order:**

1. **No full rerun.** Read `uitest-results.json`; keep the PNG and the log.
2. **Environment first:** a client that died before the world (no `mantle:suite_setup`, run under a minute) is the locked screen
   or GL init. Not so a `mantle:suite_setup` failed with `baseline reset after it: …`: the world loaded and the reset before the
   first scenario could not clean up, a suite framework failure (`Invoke-Battery` reports it as such).
3. **Rerun the failed ids only**, twice alone, then once with the scenario that ran before each of them (the suite logs
   `uitest: [n/N] <id>`). About 1.5 min per run. Failed-only recipe (the result keys are `namespace:path`; `-PuitestOnly`
   matches the path):

```powershell
$r = Get-Content "<tinkers>\run\clientUiTest\uitest-results.json" -Raw | ConvertFrom-Json
$ids = $r.PSObject.Properties | Where-Object { $_.Value -notmatch '^(ok$|warn:)' -and $_.Name -notmatch '^(mantle:(suite_setup|world_upgrade|mod_loading|filter)|suite)$' } | ForEach-Object { ($_.Name -split ':')[-1] }
if (-not $ids) { throw 'no failed scenario id (client died early or results missing): environment failure, see step 2; do not rerun' }
& "<tinkers>\gradlew.bat" -p "<tinkers>" runClientUiTest "-PuitestOnly=$($ids -join ',')"
```

With the predecessor: `runClientUiTest "-PuitestOnly=<prev>,<failed>"`. `Invoke-Battery` prints both commands for a red uitest
step (predecessors from the client log), and none when the failure is environmental (an empty `-PuitestOnly=` would run the
whole suite).

| Alone | With its predecessor | Class | Next step |
|---|---|---|---|
| red | — | deterministic | product bug or wrong test: narrowest reproduction, root cause before fix |
| green | red | order-dependent (isolation) | fix the leak at its source (suite baseline or the leaking scenario); a test-only diff |
| green x2 | green | intermittent | flake-ledger entry; decide by the certification rule below |

**Certification with a flake.** A T4 whose only red results are scenarios that then pass alone twice and with their predecessor
is **green with a flake note** when: at most 2 scenarios are involved, none of them is the only guard of a fix shipping in this
release, and each gets an entry in [`tinkers/docs/uitest-flakes.md`](../../tinkers/docs/uitest-flakes.md). More than 2 =>
systemic => stop and investigate. The tag message says so ("103/103; `<id>` passed on targeted rerun, see the flake ledger").

**Ledger and quarantine.** The ledger records id, first seen (date, line, run), symptom with the measured values, hypothesis and
status. A scenario seen flaky twice without a fix is **quarantined**: it keeps running but its failure is recorded as
`warn: flaky: …` (the suite and the Gradle task already treat `warn:` results as non-failing). Limits: at most 3 scenarios in
quarantine, none for longer than one patch or one milestone, and never the only guard of a shipped fix. A quarantined scenario
does not count as coverage in `boundary-contracts.md` until it is back.

**Root cause before fix.** Before changing code, write one statement in the plan or the report: what happens, because of what,
shown by which evidence, and which alternative was ruled out by which observation. A claim about vanilla or NeoForge behaviour
cites the decompiled class and method; a claim about timing or state cites a measurement that separates the hypotheses. When the
diff does not show the cause in about 15 minutes, use `git bisect run` with a script that maps the narrow test's result to
0 / 1 / 125 (125 when the commit does not build).

**Escalation counts hypotheses, not runs.** `nt-runner`: the failed-only reruns above, then report and stop. `nt-porter`: after
two refuted hypotheses, or three narrow runs that added no information, stop and write the state down; the next step is
`nt-architect`. Anything found on the way that is not needed to make the current guard green is listed for the user, not fixed
in the round.

---

## Troubleshooting — symptom → cause → fix (all retry-savers)

| Symptom in output | Real cause | Fix |
|-------------------|-----------|-----|
| `No matching variant of net.neoforged.gradle:userdev` / `Minimum supported Gradle version` | Wrapper ↔ NeoGradle plugin version mismatch | [Prereq 2](#2-upgrade-the-gradle-wrapper-to-921) — pair Gradle 9.2.1 with NeoGradle 7.1.39 (7.1.38 on `1.21.1`) |
| `Unsupported class file major version` / toolchain error / `No compatible toolchains` | Gradle running on Java 17, or can't find Java 21 | [Prereq 1 + 3](#one-time-prerequisites-do-these-first) — set `JAVA_HOME` to temurin21 in the same command |
| `Plugin [id: 'net.neoforged.gradle.userdev'...] was not found` | `settings.gradle` missing the NeoForged maven, or offline | Ensure `maven { url = 'https://maven.neoforged.net/releases' }` is in `settings.gradle pluginManagement`; check network |
| `Could not resolve net.neoforged:neoforge:21.11.48` | Version typo or transient maven issue | Recheck `neoforge_version` in `gradle.properties` against the NeoForged maven |
| `Could not resolve mezz.jei:...` | JEI version not published for this MC/loader | Reconfirm/adjust `jei_version` against the BlameJared maven |
| Command "hangs" for minutes | Cold start + decompile/download (daemon disabled) | **Not a hang** — background it; don't retry |
| `dotnet`/script "not found" in Bash | Scoop PATH unreliable in Bash | Use the **PowerShell** tool |
| `cd: permission denied` prompt | `cd` in a compound Bash command | Use the absolute `GW` form with `-p`, or `Set-Location` in PowerShell |
| uitest client dies in `glfwCreateWindow` / `atio6axx.dll` before the menu | Windows session locked (no usable display for GL) | Unlock the screen and rerun once — not a flake to retry in a loop. One failure is enough to diagnose; six retries on 2026-11-18 changed nothing. See [Red runs](#red-runs) |
| A blocking error dialog at start on Vulkan (`glfwCreateWindowSurface` failed) | NeoForge 26.2.0.95 takes over FML's early loading window (an OpenGL context) whatever the backend | `earlyWindowControl = false` in the run dir's `config/fml.toml` (every `runClientUiTest` run sets it) |
| `Failed to open pack …\assets\objects\<hash>`, `Missing sound for event` or untranslated keys in a dev run; a client stuck on the error screen after `mantle:registry` already registered / `broken mod state` | The shared NeoGradle asset cache (`caches/minecraft/assets`, one index for every Minecraft version) misses objects of the index: another checkout's Gradle run on another version rewrote it (26.2: 37 of index 32, refilled 2026-11-29; 1.21.8/1.21.10 2026-12-04) | `GW neoFormJoined26.2-2DownloadAssets --rerun "-Pnet.neoforged.gradle.caching.enabled=false"` from the line's checkout (the task name per line and the uitest lock rule: [Shared asset index](#shared-asset-index-one-neogradle-cache-for-every-line); without the property NeoGradle's own execution cache skips the download and the task reports UP-TO-DATE) |
| `:neoFormTransformSource` fails with `NoSuchFileException` on a `…\.gradle\…client-extra.jar` of another (deleted) worktree, in a new worktree | NeoGradle's shared execution cache entry `%GRADLE_USER_HOME%\caches\ng_execute\<hash>\libraries.txt` (here `C:\Users\aleja\scoop\apps\gradle\current\.gradle\caches\ng_execute`) keeps the absolute library paths of the worktree that first filled it, and the new worktree reuses it (found in the 1.21.1 backport) | Do **not** delete the entry: NeoGradle 7.1.38 then fails with an NPE in `ListLibraries`. Rewrite the stale worktree path inside that `libraries.txt` to the new worktree's, and delete the worktree's own `build\neoForm\neoFormJoined<version>\steps\listLibraries\libraries.txt` so it regenerates |

---

## Quick checklist before reporting "it failed"

1. Did you set `JAVA_HOME` to **temurin21** in this exact command?
2. Is the wrapper at **9.2.1** (`gradle-wrapper.properties`), with NeoGradle **7.1.39** in `build.gradle` (7.1.38 on `1.21.1`)?
3. Did you target the **repo** (`-p ...\repo` or `Set-Location`)?
4. Is it actually a failure, or a **slow cold start** that should be backgrounded?

If all four are satisfied and it still fails, it's a real code/port problem — debug it (see the
`systematic-debugging` skill), don't re-run blindly.
