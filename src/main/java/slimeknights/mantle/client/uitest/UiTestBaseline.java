package slimeknights.mantle.client.uitest;

import net.minecraft.client.CameraType;
import net.minecraft.client.KeyMapping;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.client.player.LocalPlayer;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceKey;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.util.Mth;
import net.minecraft.world.effect.MobEffectInstance;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.player.Inventory;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.GameType;
import net.minecraft.world.level.Level;
import net.minecraft.world.phys.Vec3;
import net.neoforged.neoforge.event.entity.EntityJoinLevelEvent;
import org.jspecify.annotations.Nullable;
import slimeknights.mantle.Mantle;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The state every scenario starts from, applied by {@link UiTestSuite} before each scenario and once after the last: so a scenario runs the
 * same alone, in its tag slice and in the full order, and inherits nothing from the one before it (every known flaky scenario was state
 * leaking from a neighbour). The baseline is the player as the suite found it after the world warmup ({@link Spawn}): position, rotation
 * with the body and head turned the same way, game mode and hotbar slot; plus an empty inventory, no effects, no open screen or menu
 * (closed on the server too), no item in use and no key held, no fishing hook, no fire, full air, health and food, first person camera on
 * the player, HUD shown, no particles, server ticks not frozen, and none of the entities spawned during the run. The reset waits until the
 * client sees it, then verifies it ({@link #verify}); a scenario testing leftover state sets that state up itself.
 * <p>
 * Also writes the state dump of a failed scenario ({@link #describe}).
 */
final class UiTestBaseline {
  /**
   * Client ticks between the start of a reset and its server half: commands the finished scenario's cleanup sent take the network thread
   * before reaching the server queue, and must land before the reset (the clear inventory self-check holds the server 100 ms for the same reason).
   */
  static final int SERVER_DELAY_TICKS = 2;
  /** Ceiling for the client to see the reset; past it the suite verifies anyway and records what is not clean. */
  static final int TIMEOUT_TICKS = 60;
  /** Radius of the entity list in the state dump. */
  private static final double DUMP_RADIUS = 16;
  /** Entities listed at most in the state dump. */
  private static final int DUMP_ENTITIES = 20;

  /** The baseline taken from the player after the world warmup, before the first scenario. */
  record Spawn(ResourceKey<Level> dimension, Vec3 pos, float yRot, float xRot, GameType gameMode, int selectedSlot) {
    static Spawn of(LocalPlayer player) {
      return new Spawn(player.level().dimension(), player.position(), player.getYRot(), player.getXRot(),
                       Objects.requireNonNullElse(player.gameMode(), GameType.CREATIVE), player.getInventory().getSelectedSlot());
    }
  }

  /** Entities that joined a server level during the run, not loaded from disk and not players: removed by the next reset. Server thread. */
  private static final Set<UUID> SPAWNED = ConcurrentHashMap.newKeySet();
  /** Entities a reset removed: kept out if their chunk is loaded again later. */
  private static final Set<UUID> LEFTOVERS = ConcurrentHashMap.newKeySet();

  private final Spawn spawn;
  /** Set by the server half when it ran. */
  private volatile boolean serverDone = false;
  /** Network ids of the entities the server half removed, which the client must lose too. */
  private volatile int[] removedIds = new int[0];

  UiTestBaseline(Spawn spawn) {
    this.spawn = spawn;
  }

  Spawn spawn() {
    return spawn;
  }

  /** Server side join hook: true when the entity is a leftover a reset removed, which must stay out; otherwise tracks entities spawned during the run. */
  static boolean onEntityJoin(EntityJoinLevelEvent event) {
    Entity entity = event.getEntity();
    if (entity instanceof Player) {
      return false;
    }
    if (event.loadedFromDisk()) {
      return LEFTOVERS.contains(entity.getUUID());
    }
    SPAWNED.add(entity.getUUID());
    return false;
  }

  /** Starts a reset on the client thread: everything held by the client, the server half follows after {@link #SERVER_DELAY_TICKS}. */
  void begin(UiTestContext ctx) {
    serverDone = false;
    removedIds = new int[0];
    Minecraft mc = ctx.mc();
    LocalPlayer player = ctx.player();
    // like Escape: a container menu is closed on the server too
    ctx.setScreen(null);
    if (ctx.screen() != null) {
      mc.gui.setScreen(null);
    }
    KeyMapping.releaseAll();
    if (player.isUsingItem()) {
      player.stopUsingItem();
    }
    mc.options.setCameraType(CameraType.FIRST_PERSON);
    if (mc.getCameraEntity() != player) {
      mc.setCameraEntity(player);
    }
    ctx.setHudHidden(false);
    mc.particleEngine.clearParticles();
    player.getInventory().setSelectedSlot(spawn.selectedSlot());
  }

  /** Schedules the server half of the reset. */
  void scheduleServer(UiTestContext ctx) {
    UUID id = ctx.player().getUUID();
    ctx.runOnServer(() -> {
      MinecraftServer server = ctx.serverLevel().getServer();
      ServerPlayer player = Objects.requireNonNull(server.getPlayerList().getPlayer(id), "uitest: no server player");
      if (player.containerMenu != player.inventoryMenu) {
        player.closeContainer();
      }
      if (player.isUsingItem()) {
        player.stopUsingItem();
      }
      if (player.fishing != null) {
        player.fishing.discard();
      }
      player.removeAllEffects();
      player.getInventory().clearOrCountMatchingItems(stack -> true, false, -1, player.inventoryMenu.getCraftSlots());
      // every slot, not only the changed ones: the client can hold a stack the server never tracked as sent. Closing a menu puts its grid back with
      // Inventory#placeItemBackInInventory, which sends the slot straight to the client, past the menu's sent-slot cache; a server clear right
      // after it then matches that cache and is never sent (jei_tool_inventory_transfer left 2 planks in the client's hotbar slot 1)
      player.inventoryMenu.sendAllDataToRemote();
      player.getInventory().setSelectedSlot(spawn.selectedSlot());
      if (player.gameMode() != spawn.gameMode()) {
        player.setGameMode(spawn.gameMode());
      }
      player.clearFire();
      player.setAirSupply(player.getMaxAirSupply());
      player.hurtTime = 0;
      player.setHealth(player.getMaxHealth());
      player.getFoodData().setFoodLevel(20);
      player.resetFallDistance();
      player.setDeltaMovement(Vec3.ZERO);
      server.tickRateManager().setFrozen(false);
      ServerLevel level = Objects.requireNonNull(server.getLevel(spawn.dimension()), "uitest: no level " + spawn.dimension());
      player.teleportTo(level, spawn.pos().x, spawn.pos().y, spawn.pos().z, Set.of(), spawn.yRot(), spawn.xRot(), true);
      // entities a scenario spawned (rigs, mobs, projectiles, dropped items) go, including any in the chunks loaded now; ones in unloaded chunks stay out later
      List<Integer> removed = new ArrayList<>();
      for (UUID uuid : List.copyOf(SPAWNED)) {
        for (ServerLevel each : server.getAllLevels()) {
          Entity entity = each.getEntity(uuid);
          if (entity != null && !(entity instanceof Player)) {
            removed.add(entity.getId());
            entity.discard();
          }
        }
        LEFTOVERS.add(uuid);
        SPAWNED.remove(uuid);
      }
      removedIds = removed.stream().mapToInt(Integer::intValue).toArray();
      serverDone = true;
    });
  }

  /** Whether the client sees the whole reset, checked each tick after the server half. */
  boolean settled(UiTestContext ctx) {
    if (!serverDone) {
      return false;
    }
    Minecraft mc = ctx.mc();
    LocalPlayer player = ctx.player();
    return ctx.screen() == null && player.containerMenu == player.inventoryMenu && player.position().distanceToSqr(spawn.pos()) < 1.0E-4
           && player.getActiveEffects().isEmpty() && !player.isUsingItem() && player.fishing == null && !player.isOnFire()
           && player.gameMode() == spawn.gameMode() && player.getInventory().isEmpty() && player.containerMenu.getCarried().isEmpty()
           && Arrays.stream(removedIds).allMatch(entityId -> Objects.requireNonNull(mc.level).getEntity(entityId) == null);
  }

  /** Ends a reset on the client thread once {@link #settled} or timed out: what a teleport does not set on the client, then the verification. */
  List<String> finish(UiTestContext ctx) {
    Minecraft mc = ctx.mc();
    LocalPlayer player = ctx.player();
    mc.particleEngine.clearParticles();
    // a teleport sets the rotation but not the body, head and hand sway of the local player: the body kept the yaw offset the previous scenario
    // left, only clamped to the head (LivingEntity#tickHeadTurn), so in third person a scenario saw its predecessor's body yaw
    player.setYRot(spawn.yRot());
    player.setXRot(spawn.xRot());
    player.yRotO = spawn.yRot();
    player.xRotO = spawn.xRot();
    player.yBodyRot = player.yBodyRotO = player.yHeadRot = player.yHeadRotO = spawn.yRot();
    player.yBob = player.yBobO = spawn.yRot();
    player.xBob = player.xBobO = spawn.xRot();
    player.setDeltaMovement(Vec3.ZERO);
    player.hurtTime = 0;
    return verify(ctx);
  }

  /** What is not at the baseline, empty when clean; client state plus the server player read on the server thread. */
  List<String> verify(UiTestContext ctx) {
    Minecraft mc = ctx.mc();
    LocalPlayer player = ctx.player();
    List<String> problems = new ArrayList<>();
    if (!serverDone) {
      problems.add("the server half did not run");
    }
    if (ctx.screen() != null) {
      problems.add("screen " + ctx.screen().getClass().getSimpleName() + " open");
    }
    if (player.containerMenu != player.inventoryMenu) {
      problems.add("client menu " + player.containerMenu.getClass().getSimpleName() + " open");
    }
    if (player.position().distanceToSqr(spawn.pos()) >= 1.0E-4) {
      problems.add("position " + format(player.position()) + ", expected " + format(spawn.pos()));
    }
    if (player.getYRot() != spawn.yRot() || player.getXRot() != spawn.xRot()) {
      problems.add("rotation " + player.getYRot() + "/" + player.getXRot() + ", expected " + spawn.yRot() + "/" + spawn.xRot());
    }
    if (player.yBodyRot != spawn.yRot() || player.yBodyRotO != spawn.yRot() || player.yHeadRot != spawn.yRot() || player.yHeadRotO != spawn.yRot()) {
      problems.add("body yaw " + player.yBodyRot + " (previous " + player.yBodyRotO + "), head yaw " + player.yHeadRot + " (previous " + player.yHeadRotO
                   + "), expected " + spawn.yRot());
    }
    if (player.gameMode() != spawn.gameMode()) {
      problems.add("game mode " + player.gameMode() + ", expected " + spawn.gameMode());
    }
    if (player.getInventory().getSelectedSlot() != spawn.selectedSlot()) {
      problems.add("hotbar slot " + player.getInventory().getSelectedSlot() + ", expected " + spawn.selectedSlot());
    }
    if (!player.getInventory().isEmpty() || !player.containerMenu.getCarried().isEmpty()) {
      problems.add("inventory not empty (slots " + inventory(player.getInventory()) + ", carried " + describe(player.containerMenu.getCarried()) + ")");
    }
    if (!player.getActiveEffects().isEmpty()) {
      problems.add("effects " + effects(player.getActiveEffects()));
    }
    if (player.isUsingItem()) {
      problems.add("using " + player.getUseItem());
    }
    if (player.fishing != null) {
      problems.add("fishing hook at " + format(player.fishing.position()));
    }
    if (player.isOnFire()) {
      problems.add("on fire");
    }
    if (player.hurtTime != 0) {
      problems.add("hurt time " + player.hurtTime);
    }
    if (mc.options.getCameraType() != CameraType.FIRST_PERSON || mc.getCameraEntity() != player) {
      problems.add("camera " + mc.options.getCameraType() + " on " + mc.getCameraEntity());
    }
    if (mc.gui.hud.isHidden()) {
      problems.add("HUD hidden");
    }
    List<String> keys = keysDown(mc);
    if (!keys.isEmpty()) {
      problems.add("keys down " + keys);
    }
    int particles = particleTotal(mc.particleEngine.countParticles());
    if (particles != 0) {
      problems.add(particles + " particle(s)");
    }
    List<String> left = Arrays.stream(removedIds).filter(entityId -> Objects.requireNonNull(mc.level).getEntity(entityId) != null)
      .mapToObj(entityId -> describe(Objects.requireNonNull(Objects.requireNonNull(mc.level).getEntity(entityId)))).toList();
    if (!left.isEmpty()) {
      problems.add("removed entities still on the client " + left);
    }
    UUID id = player.getUUID();
    String server = ctx.callOnServer(() -> {
      MinecraftServer minecraftServer = ctx.serverLevel().getServer();
      ServerPlayer serverPlayer = Objects.requireNonNull(minecraftServer.getPlayerList().getPlayer(id), "uitest: no server player");
      List<String> found = new ArrayList<>();
      if (serverPlayer.containerMenu != serverPlayer.inventoryMenu) {
        found.add("menu " + serverPlayer.containerMenu.getClass().getSimpleName() + " open");
      }
      if (!serverPlayer.getActiveEffects().isEmpty()) {
        found.add("effects " + effects(serverPlayer.getActiveEffects()));
      }
      if (serverPlayer.isUsingItem()) {
        found.add("using " + serverPlayer.getUseItem());
      }
      if (serverPlayer.fishing != null) {
        found.add("fishing hook");
      }
      if (!serverPlayer.getInventory().isEmpty()) {
        found.add("inventory not empty");
      }
      if (serverPlayer.getRemainingFireTicks() > 0) {
        found.add("fire ticks " + serverPlayer.getRemainingFireTicks());
      }
      // the server half removed every entity spawned before it; one still here was spawned after it (2 ticks or so) or the removal did not run
      List<String> spawned = new ArrayList<>();
      for (UUID uuid : SPAWNED) {
        for (ServerLevel level : minecraftServer.getAllLevels()) {
          Entity entity = level.getEntity(uuid);
          if (entity != null) {
            spawned.add(describe(entity));
          }
        }
      }
      if (!spawned.isEmpty()) {
        found.add("entities spawned during the run still there " + spawned);
      }
      if (minecraftServer.tickRateManager().isFrozen()) {
        found.add("ticks frozen");
      }
      return String.join(", ", found);
    });
    if (!server.isEmpty()) {
      problems.add("server: " + server);
    }
    return problems;
  }

  /** Total particle count from {@code ParticleEngine#countParticles} (26.2: a debug string ending with {@code T <total>}), -1 when unreadable. */
  static int particleTotal(String counts) {
    int index = counts.lastIndexOf("T ");
    if (index < 0) {
      return -1;
    }
    try {
      return Integer.parseInt(counts.substring(index + 2).trim());
    } catch (NumberFormatException e) {
      return -1;
    }
  }

  /**
   * Records the problems a reset found as a failure of the scenario that ran before it (the one that left the state), appended to an earlier
   * failure of it; {@code previous} null (the reset before the first scenario) records them under {@link UiTestSuite#SETUP_RESULT}.
   */
  static void recordProblems(Map<String, String> results, @Nullable String previous, List<String> problems) {
    String key = previous == null ? UiTestSuite.SETUP_RESULT : previous;
    String message = "baseline reset after it: " + String.join("; ", problems);
    String earlier = results.get(key);
    results.put(key, earlier != null && earlier.startsWith("fail") ? earlier + "; " + message : "fail: " + message);
  }

  /** Names of the key mappings held down. */
  private static List<String> keysDown(Minecraft mc) {
    return Arrays.stream(mc.options.keyMappings).filter(KeyMapping::isDown).map(KeyMapping::getName).toList();
  }

  private static List<String> effects(Collection<MobEffectInstance> effects) {
    return effects.stream().map(effect -> effect.getEffect().getRegisteredName() + " " + effect.getDuration()).toList();
  }

  private static String format(Vec3 pos) {
    return String.format(Locale.ROOT, "(%.2f, %.2f, %.2f)", pos.x, pos.y, pos.z);
  }

  private static String describe(Entity entity) {
    return BuiltInRegistries.ENTITY_TYPE.getKey(entity.getType()).getPath() + "@" + format(entity.position());
  }

  /** The non empty slots of an inventory, as {@code slot: count item} */
  static List<String> inventory(Inventory inventory) {
    List<String> slots = new ArrayList<>();
    for (int slot = 0; slot < inventory.getContainerSize(); slot++) {
      if (!inventory.getItem(slot).isEmpty()) {
        slots.add(slot + ": " + describe(inventory.getItem(slot)));
      }
    }
    return slots;
  }

  private static String describe(ItemStack stack) {
    return stack.isEmpty() ? "empty" : stack.getCount() + " " + BuiltInRegistries.ITEM.getKey(stack.getItem());
  }

  /**
   * Compact state of the client when a scenario failed, one fact per line: what made a red run diagnosable in one run (rotations, effects,
   * open screen and menu, item in use, particles, entities around the player, camera and FOV), plus the scenario that ran before it.
   */
  static List<String> describe(UiTestContext ctx, @Nullable String previous) {
    Minecraft mc = ctx.mc();
    List<String> lines = new ArrayList<>();
    lines.add("previous scenario: " + (previous == null ? "none" : previous));
    LocalPlayer player = mc.player;
    if (player == null || mc.level == null) {
      lines.add("no player in a world");
      return lines;
    }
    lines.add(String.format(Locale.ROOT, "player: pos %s, yaw %.2f, pitch %.2f, body yaw %.2f (previous %.2f), head yaw %.2f (previous %.2f), body off the head %.2f",
                            format(player.position()), player.getYRot(), player.getXRot(), player.yBodyRot, player.yBodyRotO, player.yHeadRot, player.yHeadRotO,
                            Mth.wrapDegrees(player.yBodyRot - player.yHeadRot)));
    lines.add(String.format(Locale.ROOT, "state: game mode %s, hotbar slot %d, health %.1f/%.1f, food %d, fire ticks %d, air %d/%d, hurt time %d",
                            player.gameMode(), player.getInventory().getSelectedSlot(), player.getHealth(), player.getMaxHealth(), player.getFoodData().getFoodLevel(),
                            player.getRemainingFireTicks(), player.getAirSupply(), player.getMaxAirSupply(), player.hurtTime));
    lines.add("held: main hand " + describe(player.getMainHandItem()) + ", off hand " + describe(player.getOffhandItem()) + ", carried " + describe(player.containerMenu.getCarried())
              + "; " + (player.isUsingItem() ? "using " + describe(player.getUseItem()) + " (" + player.getUsedItemHand() + ", " + player.getUseItemRemainingTicks() + " ticks left)" : "not using")
              + "; fishing hook " + (player.fishing == null ? "none" : format(player.fishing.position())));
    lines.add("effects: " + effects(player.getActiveEffects()));
    Screen screen = ctx.screen();
    lines.add("screen: " + (screen == null ? "none" : screen.getClass().getName() + " '" + screen.getTitle().getString() + "'") + "; client menu " + player.containerMenu.getClass().getSimpleName()
              + "; server menu " + serverMenu(ctx));
    lines.add(String.format(Locale.ROOT, "camera: %s on %s, HUD hidden %s, FOV modifier %.3f", mc.options.getCameraType(), mc.getCameraEntity() == player ? "the player" : mc.getCameraEntity(),
                            mc.gui.hud.isHidden(), player.getFieldOfViewModifier(mc.options.getCameraType().isFirstPerson(), mc.options.fovEffectScale().get().floatValue())));
    lines.add("particles: " + mc.particleEngine.countParticles());
    lines.add("keys down: " + keysDown(mc));
    List<String> near = mc.level.getEntities(player, player.getBoundingBox().inflate(DUMP_RADIUS)).stream().map(UiTestBaseline::describe).toList();
    lines.add("entities within " + (int) DUMP_RADIUS + " blocks (" + near.size() + "): " + (near.size() > DUMP_ENTITIES ? near.subList(0, DUMP_ENTITIES) + " ..." : near));
    lines.add("world: game time " + mc.level.getGameTime() + ", clock time " + mc.level.getDefaultClockTime() + ", raining " + mc.level.isRaining() + ", ticks frozen "
              + mc.level.tickRateManager().isFrozen());
    return lines;
  }

  /** The server player's open menu, read on the server thread; the error when it cannot be read. */
  private static String serverMenu(UiTestContext ctx) {
    try {
      UUID id = ctx.player().getUUID();
      return ctx.callOnServer(() -> {
        ServerPlayer player = ctx.serverLevel().getServer().getPlayerList().getPlayer(id);
        return player == null ? "no server player" : player.containerMenu.getClass().getSimpleName();
      });
    } catch (RuntimeException e) {
      return "unreadable (" + e + ")";
    }
  }

  /** Appends a section to the dump file of a scenario ({@code <path>.fail.txt} next to its PNG); a failure to write is only logged. */
  static void writeDump(File dir, String path, String header, List<String> lines) {
    File file = new File(dir, path + ".fail.txt");
    List<String> section = new ArrayList<>();
    section.add(header);
    lines.forEach(line -> section.add("  " + line));
    try {
      dir.mkdirs();
      Files.write(file.toPath(), section, StandardCharsets.UTF_8, StandardOpenOption.CREATE, StandardOpenOption.APPEND);
    } catch (IOException e) {
      Mantle.logger.warn("uitest: could not write the state dump {}", file, e);
    }
  }
}
