// Credit to Immersive Engineering and blusunrize for this class
// See: https://github.com/BluSunrize/ImmersiveEngineering/blob/1.18/src/main/java/blusunrize/immersiveengineering/common/util/fakeworld/TemplateWorld.java
package slimeknights.mantle.client.book.structure.level;

import net.minecraft.client.Minecraft;
import net.minecraft.client.renderer.block.BlockAndTintGetter;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Holder;
import net.minecraft.core.particles.ExplosionParticleInfo;
import net.minecraft.core.particles.ParticleOptions;
import net.minecraft.core.registries.Registries;
import net.minecraft.sounds.SoundEvent;
import net.minecraft.sounds.SoundSource;
import net.minecraft.util.random.WeightedList;
import net.minecraft.world.attribute.EnvironmentAttributeSystem;
import net.minecraft.world.clock.ClockManager;
import net.minecraft.world.clock.ClockInstance;
import net.minecraft.world.damagesource.DamageSource;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.flag.FeatureFlagSet;
import net.minecraft.world.item.crafting.RecipeAccess;
import net.minecraft.world.level.CardinalLighting;
import net.minecraft.world.level.ColorResolver;
import net.minecraft.world.level.ExplosionDamageCalculator;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.biome.Biome;
import net.minecraft.world.level.biome.Biomes;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.border.WorldBorder;
import net.minecraft.world.level.chunk.ChunkSource;
import net.minecraft.world.level.dimension.BuiltinDimensionTypes;
import net.minecraft.world.level.entity.LevelEntityGetter;
import net.minecraft.world.level.gameevent.GameEvent;
import net.minecraft.world.level.gameevent.GameEvent.Context;
import net.minecraft.world.level.levelgen.structure.templatesystem.StructureTemplate.StructureBlockInfo;
import net.minecraft.world.level.material.Fluid;
import net.neoforged.neoforge.entity.PartEntity;
import net.neoforged.neoforge.model.data.ModelData;
import net.minecraft.world.level.saveddata.maps.MapId;
import net.minecraft.world.level.saveddata.maps.MapItemSavedData;
import net.minecraft.world.level.storage.LevelData.RespawnData;
import net.minecraft.world.phys.Vec3;
import net.minecraft.world.scores.Scoreboard;
import net.minecraft.world.ticks.BlackholeTickAccess;
import net.minecraft.world.ticks.LevelTickAccess;

import org.jspecify.annotations.Nullable;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.function.Predicate;

/**
 * World implementation for the book structures.
 * 26.1: implements the client {@link BlockAndTintGetter} (directional shading, block tints) as {@link Level} no longer does, so block models
 * render against it directly.
 */
public class TemplateLevel extends Level implements BlockAndTintGetter {
  /** Same brightness on every face, like the old {@code getShade} returning 1 */
  private static final CardinalLighting NO_SHADING = new CardinalLighting(1, 1, 1, 1, 1, 1);
  /**
   * 1.21.11: environment attributes with no layers, so every attribute reads its default (full sky light, no weather, biome or time effects).
   * Without layers the system holds no per-tick state, so one instance is shared by every template level.
   */
  private static final EnvironmentAttributeSystem ENVIRONMENT_ATTRIBUTES = EnvironmentAttributeSystem.builder().build();
  /** 26.1: clocks that always read 0 ticks, shared by every template level. 26.3: a clock is a {@link ClockInstance} (was a tick count) */
  private static final ClockInstance STOPPED_CLOCK = new ClockInstance() {
    @Override
    public long totalTicks() {
      return 0;
    }

    @Override
    public float partialTick() {
      return 0;
    }

    @Override
    public float rate() {
      return 0;
    }

    @Override
    public boolean isPaused() {
      return true;
    }
  };
  private static final ClockManager CLOCK_MANAGER = definition -> STOPPED_CLOCK;

  private final Map<MapId, MapItemSavedData> maps = new HashMap<>();
  private final Scoreboard scoreboard = new Scoreboard();
  private final net.minecraft.world.TickRateManager tickRateManager = new net.minecraft.world.TickRateManager();
  private final WorldBorder worldBorder = new WorldBorder();
  private final TemplateChunkSource chunkSource;

  public TemplateLevel(List<StructureBlockInfo> blocks, Predicate<BlockPos> shouldShow) {
    // 1.21.4: the Level constructor dropped the profiler supplier argument
    super(
      new FakeLevelData(), Level.OVERWORLD, Objects.requireNonNull(Minecraft.getInstance().level).registryAccess(),
      Objects.requireNonNull(Minecraft.getInstance().level).registryAccess().lookupOrThrow(Registries.DIMENSION_TYPE).getOrThrow(BuiltinDimensionTypes.OVERWORLD),
      true, false, 0, 0
    );

    this.chunkSource = new TemplateChunkSource(blocks, this, shouldShow);
  }

  @Override
  public void sendBlockUpdated(BlockPos pos, BlockState oldState, BlockState newState, int flags) {}

  // 1.21.5: the sound and level event sources widened from Player to Entity
  @Override
  public void playSeededSound(@Nullable Entity pEntity, double pX, double pY, double pZ, Holder<SoundEvent> pSound, SoundSource pSource, float pVolume, float pPitch, long pSeed) {}

  @Override
  public void playSeededSound(@Nullable Entity pEntity, Entity pSourceEntity, Holder<SoundEvent> pSound, SoundSource pCategory, float pVolume, float pPitch, long pSeed) {}

  @Override
  public String gatherChunkSourceStats() {
    return chunkSource.gatherStats();
  }

  @Nullable
  @Override
  public Entity getEntity(int id) {
    return null;
  }

  @Nullable
  @Override
  public MapItemSavedData getMapData(MapId mapId) {
    return this.maps.get(mapId);
  }

  // 1.21.5: setMapData/getFreeMapId moved off Level (server-side map storage), nothing to override

  @Override
  public void destroyBlockProgress(int breakerId, BlockPos pos, int progress) {}

  @Override
  public Scoreboard getScoreboard() {
    return this.scoreboard;
  }

  @Override
  public RecipeAccess recipeAccess() {
    // 1.21.4: Level#getRecipeManager became Level#recipeAccess; delegate to the real client level
    return Objects.requireNonNull(Minecraft.getInstance().level).recipeAccess();
  }

  @Override
  public void explode(@Nullable Entity entity, @Nullable DamageSource damageSource, @Nullable ExplosionDamageCalculator calculator, double x, double y, double z, float radius, boolean fire, Level.ExplosionInteraction interaction, ParticleOptions smallParticle, ParticleOptions largeParticle, WeightedList<ExplosionParticleInfo> blockParticles, Holder<SoundEvent> sound) {}

  /** 1.21.9: the world border moved off Level into the client/server levels */
  @Override
  public WorldBorder getWorldBorder() {
    return this.worldBorder;
  }

  // 1.21.9: spawn position moved from the level data API to Level#get/setRespawnData
  @Override
  public void setRespawnData(RespawnData respawnData) {
    this.levelData.setSpawn(respawnData);
  }

  @Override
  public RespawnData getRespawnData() {
    return this.levelData.getRespawnData();
  }

  @Override
  public Collection<PartEntity<?>> dragonParts() {
    return List.of();
  }

  @Override
  protected LevelEntityGetter<Entity> getEntities() {
    return FakeEntityGetter.INSTANCE;
  }

  @Override
  public LevelTickAccess<Block> getBlockTicks() {
    return BlackholeTickAccess.emptyLevelList();
  }

  @Override
  public LevelTickAccess<Fluid> getFluidTicks() {
    return BlackholeTickAccess.emptyLevelList();
  }

  @Override
  public ChunkSource getChunkSource() {
    return this.chunkSource;
  }

  /** 1.21.5: block state models read block entity data through the level, so serve it straight from the template's block entities */
  @Override
  public ModelData getModelData(BlockPos pos) {
    BlockEntity blockEntity = getBlockEntity(pos);
    return blockEntity != null ? blockEntity.getModelData() : ModelData.EMPTY;
  }

  @Override
  public void levelEvent(@Nullable Entity entity, int type, BlockPos pos, int data) {}

  @Override
  public void gameEvent(Holder<GameEvent> pEvent, Vec3 pPosition, Context pContext) {}

  /** 26.1: day time moved from the level data to world clocks; the template level's clocks never advance (it used to have day time 0) */
  @Override
  public ClockManager clockManager() {
    return CLOCK_MANAGER;
  }

  @Override
  public EnvironmentAttributeSystem environmentAttributes() {
    return ENVIRONMENT_ATTRIBUTES;
  }

  @Override
  public net.minecraft.world.TickRateManager tickRateManager() {
    return this.tickRateManager;
  }

  @Override
  public FeatureFlagSet enabledFeatures() {
    return FeatureFlagSet.of();
  }

  @Override
  public int getSeaLevel() {
    // 1.21.4: LevelReader#getSeaLevel became abstract; the fake world mimics the overworld
    return 63;
  }

  /** 26.1: replaces {@code getShade} returning 1, structures have no directional shading */
  @Override
  public CardinalLighting cardinalLighting() {
    return NO_SHADING;
  }

  /** 26.1: block tints moved off {@code LevelReader}; same as its old default, the biome color at the position */
  @Override
  public int getBlockTint(BlockPos pos, ColorResolver resolver) {
    return resolver.getColor(getBiome(pos).value(), pos.getX(), pos.getZ());
  }

  @Override
  public List<? extends Player> players() {
    return List.of();
  }

  @Override
  public Holder<Biome> getUncachedNoiseBiome(int x, int y, int z) {
    return registryAccess().lookupOrThrow(Registries.BIOME).getOrThrow(Biomes.PLAINS);
  }
}
