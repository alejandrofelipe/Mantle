# verify-tier — which verification a commit range needs

`Get-VerificationTier.ps1` classifies the changed paths of a range with the change class table of
[`docs/COMMANDS.md` "Verification tiers"](../../docs/COMMANDS.md#verification-tiers) and prints the classes, the tier (T0–T4),
the uitest slice of the touched areas, whether a green T4 carries forward over the range, and the exact commands (plus the
matching `Invoke-Battery.ps1` line). Exit code = the tier; `10` = usage error.

```powershell
# a range, or one commit (C = C^..C); works on Mantle and Tinkers checkouts and their worktrees
pwsh -NoProfile -File "C:\Users\aleja\DEV\New Tinkers\repo\scripts\verify-tier\Get-VerificationTier.ps1" -Repo "C:\Users\aleja\DEV\New Tinkers\tinkers" -Range v26.2-3.18.2..HEAD
# after runData + runServerData left Test-GeneratedUnchanged.ps1 clean: provider changes count as T1
pwsh -NoProfile -File "...\Get-VerificationTier.ps1" -Repo "...\tinkers" -Range 2aee9d877b -DatagenIdentical
# machine-readable (Invoke-Backport.ps1 uses it)
pwsh -NoProfile -File "...\Get-VerificationTier.ps1" -Repo "...\tinkers" -Range A..B -Json
```

- **Rules** live in `tier-rules.psd1` (class patterns, the DATAGEN allow-list and its exclusions, the RUNTIME area map).
  CROSS is checked first, then the first matching class wins per file; a range takes the highest tier and the union of the
  commands. `gradle.properties` is VERSION (T1) when only `mod_version` / `mantle_version` / `mantle_range` lines changed
  (comments ignored), CROSS otherwise. A path no rule knows is UNKNOWN (T4).
- **Guard lines in test code:** a GAMETEST / UITEST-FW / UITEST file whose diff adds or removes a line matching
  `GuardPatterns` (`@EventBusSubscriber`, `@SubscribeEvent`, `isActive(`, `isGametestEnabled(`, `mantle.uitest`, a `static {`
  initializer) is promoted to CROSS with a `note:`: `TinkerUiTestScenarios` is an `@EventBusSubscriber(Dist.CLIENT)` loaded
  in every client and inert only through `UiTestScenarios.isActive()`. `addListener` is not listed: in these folders it
  registers a scenario's own tick poller from inside its body.
- **Added to the strategy's table:** `TOOLING` (T0: `scripts/**`, `hotswap.ps1`; proof = the folder's `Test-*.ps1`),
  `GEN-CACHE` (T0: `src/generated/resources/.cache/**`, the outputs decide) and non-shipped repository files under `DOC`
  (changelog, issue templates, CI file, formatter settings, `project_files/`).
- **Datagen:** the script cannot see whether a provider regenerates byte-identical output. DATAGEN reports T2 with the
  `runData` + `runServerData` + golden diff requirement; `-DatagenIdentical` (after the caller verified it) makes it T1 and
  carry-forward eligible. A changed public provider (`library/**`, Mantle) also asks for a unit test of the changed branch.
  `runServerData` is printed only when the checkout's `build.gradle` declares a `serverData` run (1.21.4+); on the 1.21.1
  line (one `data` run) the commands keep `runData` alone, with a `note:`.
- **Mantle ranges** add the Tinkers `build` (Mantle's unit tests live in the Tinkers suite) and run the suites in the Tinkers
  checkout (`-Tinkers`, default the sibling `..\tinkers`).
- **GEN-CLIENT / GEN-SERVER** report exit code 2 with the label `T2/T3`: their proof (render slice / full gametest) is the
  class's own command set, not the T3 one.
- **Lines without uitest tags** (1.21.1 … 1.21.11: no `UiTestTags`, the Tinkers build passes only `-PuitestOnly`): detected
  from the Tinkers `build.gradle` (does it pass `mantle.uitest.tags`?), or from `minecraft_version` (`1.*` = no tags) when
  there is no `build.gradle`. There `-PuitestTags` would be ignored and run the whole suite, so every slice is printed as
  `-PuitestOnly=<id tokens of the <tags> scenarios>` and the battery line uses `-Only` instead of `-Tags`, with a `note:`;
  the JSON says `uitestTagsSupported`.
- **RUNTIME paths with no area entry** get the `smoke` slice and a `note:`; extend the area map when that happens.
- **Self-test:** `Test-VerificationTier.ps1` builds throwaway Tinkers-like and Mantle-like repos and checks every class,
  the exclusions, CROSS precedence, guard-line promotion, area slices, lines with and without uitest tags, Vulkan, Java 21 vs
  25, range forms and usage errors.

Gate replay (strategy §12, phase 2) on Tinkers 3.18.2, each commit as `<sha>^..<sha>`: `98b4de0535` T2/T3 (assets, datagen,
uitest), `125b5c4489` T1, `42f7e001a8` T2 (uitest), `646ba52fcc` T1 (version), `2aee9d877b` T2 (datagen), `9e1638235a` T1,
`fc5d164c9e` T2 (uitest) — all as expected.
