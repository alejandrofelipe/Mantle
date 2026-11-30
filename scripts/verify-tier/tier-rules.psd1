# Change class -> verification tier rules for Get-VerificationTier.ps1.
# Source: tinkers/docs/superpowers/plans/2026-11-30-test-volume-and-resolution-strategy.md section 5.2 (class table) and the
# RUNTIME area map, mirrored in repo/docs/COMMANDS.md "Verification tiers". Keep the three in step.
#
# Paths are matched relative to the repo root with forward slashes, as .NET regexes (case-sensitive). CROSS is checked first
# (a file matching CROSS is CROSS), then the other classes top to bottom, and the FIRST class with a matching pattern (and no
# matching Exclude) wins for a file. A range takes the highest tier of its files and the union of their commands. A path no
# class matches is UNKNOWN (T4). gradle.properties is not listed here: the script reads its diff and makes it VERSION when only
# the VersionKeys lines changed, CROSS otherwise. There is no "comments" class: a comment-only edit is classified by its path.
#
# Commands (keys the script turns into Gradle lines): build, gametest, uitestChanged, uitestFramework, datagen, uitestRender,
# uitestArea, selfTest, full.
@{
  VersionKeys = @('mod_version', 'mantle_version', 'mantle_range')

  # Test code that a player's game loads: TinkerUiTestScenarios is an @EventBusSubscriber(Dist.CLIENT) loaded in every client and
  # kept inert only by its UiTestScenarios.isActive() checks; the gametest registration is kept inert by
  # GameTestHooks.isGametestEnabled(). A file of these classes whose diff adds or removes a line matching GuardPatterns (an
  # event hook loaded with the class, a static initializer, or one of the guards) is promoted to CROSS (T4, no carry-forward),
  # with a note. NeoForge.EVENT_BUS.addListener is not listed: in these folders it registers a scenario's or test's own tick
  # poller from inside its body (reached only through the guards), and listing it would make every new poller a T4.
  GuardClasses = @('GAMETEST', 'UITEST-FW', 'UITEST')
  GuardPatterns = @('@EventBusSubscriber', '@SubscribeEvent', '\bisActive\(', '\bisGametestEnabled\(', 'mantle\.uitest', '^\s*static\s*\{')

  Classes = @(
    @{
      # registration holders = the module classes (TinkerTools, TinkerSmeltery, TinkerClient, TinkerTags, ...) and Mantle's
      # registration package; the switches that keep the test code inert in a player's game (GameTestHooks.isGametestEnabled()
      # in TinkerGameTestRegistration#init, UiTestScenarios.isActive() and its call sites in Mantle ClientEvents)
      Name = 'CROSS'; Tier = 4; Kind = 'cross-cutting'; CarryForward = $false; Commands = @('full')
      Proof = 'everything (T4)'
      Patterns = @(
        '^build\.gradle$', '^settings\.gradle$', '^gradle/', '^gradlew(\.bat)?$', '^lombok\.config$',
        '^src/main/resources/META-INF/', '^src/main/resources/[^/]+\.mixins\.json$', '^src/main/resources/pack\.mcmeta$',
        '^src/main/java/(.+/)?mixin/', '^src/main/java/(.+/)?network/',
        '^src/main/java/slimeknights/tconstruct/TConstruct\.java$',
        '^src/main/java/slimeknights/tconstruct/(?!gametest/)[a-z]+/Tinker[A-Z][A-Za-z]*\.java$',
        '^src/main/java/slimeknights/tconstruct/gametest/TinkerGameTestRegistration\.java$',
        '^src/main/java/slimeknights/mantle/Mantle\.java$', '^src/main/java/slimeknights/mantle/registration/',
        '^src/main/java/slimeknights/mantle/client/uitest/UiTestScenarios\.java$',
        '^src/main/java/slimeknights/mantle/client/ClientEvents\.java$'
      )
    }
    @{
      Name = 'DOC'; Tier = 0; Kind = 'docs'; CarryForward = $true; Commands = @()
      Proof = 'the path list itself'
      # beyond the section 5.2 list (docs/**, *.md, LICENSE*, .gitignore, .gitattributes): repository files that are neither
      # built nor shipped (changelog, issue templates, CI file, IDE formatter settings, design sources)
      Patterns = @(
        '^docs/', '\.md$', '^LICENSE', '(^|/)\.gitignore$', '(^|/)\.gitattributes$',
        '^changelog\.txt$', '^\.github/', '^Jenkinsfile$', '^\.editorconfig$', '^eclipse_formatter\.xml$',
        '^TConstruct IntelliJ Formatter\.xml$', '^project_files/', '^multimodel\.txt$'
      )
    }
    @{
      # not in section 5.2: workspace tooling (this folder's siblings, the hotswap helper). Not referenced by any build script,
      # not shipped; its proof is the self-test of the changed tool.
      Name = 'TOOLING'; Tier = 0; Kind = 'tooling'; CarryForward = $true; Commands = @('selfTest')
      Proof = 'the Test-*.ps1 self-tests of the changed script folder'
      Patterns = @('^scripts/', '^hotswap\.ps1$')
    }
    @{
      Name = 'UNIT'; Tier = 1; Kind = 'unit'; CarryForward = $true; Commands = @('build')
      Proof = 'build (+ mutation proof for a new guard)'
      Patterns = @('^src/test/')
    }
    @{
      Name = 'GAMETEST'; Tier = 2; Kind = 'gametest'; CarryForward = $true; Commands = @('build', 'gametest')
      Proof = 'build + full runGameTestServer'
      Patterns = @('^src/main/java/(.+/)?gametest/', '^src/gametest/', '^src/generated/resources/data/[^/]+/structure/gametest/')
    }
    @{
      # Mantle's suite framework: before the Tinkers UITEST row, whose pattern also matches this folder. Not carried forward.
      Name = 'UITEST-FW'; Tier = 2; Kind = 'uitest framework'; CarryForward = $false; Commands = @('build', 'uitestFramework')
      Proof = 'build + "-PuitestTags=suite,smoke" (Tinkers); the next T4 covers the rest'
      Patterns = @('^src/main/java/slimeknights/mantle/client/uitest/')
    }
    @{
      Name = 'UITEST'; Tier = 2; Kind = 'uitest'; CarryForward = $true; Commands = @('build', 'uitestChanged')
      Proof = 'build + the changed scenarios alone and inside their tag slice, green twice; mutation proof for a new assert'
      Patterns = @('^src/main/java/(.+/)?client/uitest/', '^src/uitest/')
    }
    @{
      # the hand-kept allow-list: data packages also hold runtime code (Tinkers MaterialIds/ModifierIds, modifier data
      # records, sprite transformers; most of Mantle's slimeknights.mantle.data and its datagen MantleTags/MantleValues), so
      # only provider/generator classes count. Excluded (RUNTIME): library/client/data/** (MaterialPartTextureGenerator,
      # AbstractPartSpriteProvider, AbstractMaterialSpriteProvider run in game through ClientGeneratePartTexturesCommand) and
      # providers that non-data code reads at run time (VillagerTradeProvider.ANCIENT_TOOL in TradeGameTests). Re-check with a
      # reference scan when a provider starts being used outside datagen (references from TConstruct.java / Tinker* modules
      # are the GatherDataEvent wiring and do not count).
      Name = 'DATAGEN'; Tier = 2; Kind = 'datagen'; CarryForward = $false; Commands = @('build', 'datagen')
      Proof = 'runData + runServerData + Test-GeneratedUnchanged.ps1; byte-identical output => T1 (pass -DatagenIdentical)'
      Patterns = @(
        '^src/main/java/slimeknights/tconstruct/(.+/)?data/(.+/)?[^/]+(Provider|Generator)\.java$',
        '^src/main/java/slimeknights/mantle/datagen/(.+/)?[^/]+Provider\.java$',
        '^src/main/java/slimeknights/mantle/data/(GenericDataProvider|BuiltinRegistryTagProvider)\.java$',
        '^src/main/java/slimeknights/mantle/data/datamap/[^/]+Provider\.java$'
      )
      Exclude = @(
        '^src/main/java/slimeknights/tconstruct/library/client/data/',
        '^src/main/java/slimeknights/tconstruct/world/data/VillagerTradeProvider\.java$'
      )
      # public provider API (addons extend it): identical Tinkers output does not cover addons, so the changed branch also
      # needs a unit test
      ApiPatterns = @('^src/main/java/slimeknights/tconstruct/library/', '^src/main/java/slimeknights/mantle/')
    }
    @{
      # datagen bookkeeping (hashes of the outputs, Mantle commits them): the outputs themselves decide
      Name = 'GEN-CACHE'; Tier = 0; Kind = 'datagen cache'; CarryForward = $true; Commands = @()
      Proof = 'none (the generated outputs of the same range decide)'
      Patterns = @('^src/generated/resources/\.cache/')
    }
    @{
      Name = 'GEN-CLIENT'; Tier = 2; Label = 'T2/T3'; Kind = 'assets'; CarryForward = $false; Commands = @('build', 'uitestRender')
      Proof = 'build + uitest render slice + the scenarios of the feature'
      Patterns = @('^src/generated/resources/assets/', '^src/main/resources/assets/')
    }
    @{
      Name = 'GEN-SERVER'; Tier = 2; Label = 'T2/T3'; Kind = 'data'; CarryForward = $false; Commands = @('build', 'gametest')
      Proof = 'build + full runGameTestServer (+ jei slice when recipes changed)'
      Patterns = @('^src/generated/resources/data/', '^src/main/resources/data/')
    }
    @{
      Name = 'RUNTIME'; Tier = 3; Kind = 'runtime'; CarryForward = $false; Commands = @('build', 'gametest', 'uitestArea')
      Proof = 'build + full runGameTestServer + the uitest slice of the touched area + smoke'
      Patterns = @('^src/main/java/')
    }
  )

  # RUNTIME area map (section 5.2). First matching entry wins per file; every slice also includes smoke. Checked against the
  # scenario inventory on 2026-11-30 (26.2): every tag below is defined (Mantle UiTestTags: smoke, suite, gui, world, render,
  # fluid, jei, book, compat; Tinkers: station, armor) and has scenarios.
  Areas = @(
    @{ Pattern = '^src/main/java/slimeknights/tconstruct/(smeltery|fluids)/'; Tags = @('fluid') }
    @{ Pattern = '^src/main/java/slimeknights/mantle/fluid/'; Tags = @('fluid') }
    @{ Pattern = '^src/main/java/(.+/)?transfer/'; Tags = @('fluid') }
    @{ Pattern = '^src/main/java/slimeknights/tconstruct/tables/'; Tags = @('station') }
    @{ Pattern = '^src/main/java/(.+/)?plugin/jei/'; Tags = @('jei') }
    @{ Pattern = '^src/main/java/(.+/)?plugin/'; Tags = @('compat') }
    @{ Pattern = '^src/main/java/slimeknights/tconstruct/(tools|library/tools|library/modifiers)/'; Tags = @('render', 'armor'); Tokens = $true }
    @{ Pattern = '^src/main/java/slimeknights/mantle/client/book/'; Tags = @('book') }
    @{ Pattern = '^src/main/java/slimeknights/(tconstruct/(.+/)?client|mantle/client)/'; Tags = @('render', 'gui') }
    @{ Pattern = '^src/main/java/slimeknights/tconstruct/(world|gadgets|shared|common)/'; Tags = @('smoke') }
  )

  # a RUNTIME path no area entry matches: smoke only, with a warning to pick the slice by hand
  DefaultAreaTags = @('smoke')

  # T4 on these Minecraft versions adds the Vulkan smoke slice when the range touched client code or client assets
  VulkanFrom = '26.2'
  VulkanTags = 'render,fluid,book,smoke'
}
