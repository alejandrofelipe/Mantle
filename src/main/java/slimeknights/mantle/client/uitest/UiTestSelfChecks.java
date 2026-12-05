package slimeknights.mantle.client.uitest;

import com.mojang.blaze3d.platform.NativeImage;
import net.minecraft.client.CameraType;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.GuiGraphicsExtractor;
import net.minecraft.client.gui.components.EditBox;
import net.minecraft.client.gui.screens.PauseScreen;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.client.gui.screens.inventory.AbstractContainerScreen;
import net.minecraft.client.input.CharacterEvent;
import net.minecraft.client.player.LocalPlayer;
import net.minecraft.core.particles.ParticleTypes;
import net.minecraft.network.chat.Component;
import net.minecraft.resources.Identifier;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.SimpleContainer;
import net.minecraft.world.SimpleMenuProvider;
import net.minecraft.world.effect.MobEffectInstance;
import net.minecraft.world.effect.MobEffects;
import net.minecraft.world.entity.EntitySpawnReason;
import net.minecraft.world.entity.EntityTypes;
import net.minecraft.world.entity.EquipmentSlot;
import net.minecraft.world.entity.animal.pig.Pig;
import net.minecraft.world.entity.projectile.FishingHook;
import net.minecraft.world.inventory.ChestMenu;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.GameType;
import net.minecraft.world.phys.Vec3;
import net.neoforged.neoforge.client.event.ClientTickEvent;
import net.neoforged.neoforge.common.NeoForge;
import org.jspecify.annotations.Nullable;
import org.lwjgl.sdl.SDLEvents;
import org.lwjgl.sdl.SDLMouse;
import org.lwjgl.sdl.SDLProperties;
import org.lwjgl.sdl.SDLVideo;
import org.lwjgl.system.MemoryStack;
import org.lwjgl.system.Platform;
import org.lwjgl.system.windows.User32;
import slimeknights.mantle.Mantle;
import slimeknights.mantle.client.render.RenderTargetCapture;

import java.io.File;
import java.io.IOException;
import java.nio.FloatBuffer;
import java.nio.IntBuffer;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import java.util.function.IntPredicate;

/** Scenarios checking the suite itself, registered by {@link UiTestSuite#init()} */
final class UiTestSelfChecks {
  private UiTestSelfChecks() {}

  /**
   * Real OS input must not reach the game while the suite isolates it ({@link UiTestInput}). 26.3 (SDL3): window messages are posted to the game
   * window (Windows), the path of real OS input through SDL's window procedure: cursor moves, a left click, a scroll and the W and E keys in the
   * world. None may reach the game: the parked mouse stays put, no screen opens (E is the inventory key), the player neither moves (W) nor turns,
   * the hotbar slot is kept (scroll). Events pushed with {@code SDL_PushEvent} would not do: SDL delivers them whatever the event state.
   * Text and focus events cannot be posted to an unfocused window (SDL sends them only for the window with the keyboard focus, measured), so for
   * those, and on other platforms for all, the check is that every isolated event type is off in SDL ({@code SDL_EventEnabled}), the state
   * SDL's own senders check before queueing. Also: the edit box holds only the character typed into the screen directly (control), the cursor is
   * not grabbed after {@code setScreen(null)} (vanilla grabs it there when the window is focused), and opening and closing a screen keeps the
   * parked mouse although vanilla reads the OS cursor there ({@code MouseHandler#resyncMousePosition}; control: the OS cursor is elsewhere).
   */
  static final class InputIsolationScenario implements UiTestScenario {
    private static final double PARK_X = 37, PARK_Y = 23;
    private double mouseX, mouseY;
    private float yRot, xRot;
    private Vec3 position = Vec3.ZERO;
    private int slot;
    private List<String> problemsOnOpen = List.of();

    @Override
    public Identifier id() {
      return Mantle.getResource("input_isolation");
    }

    @Override
    public Set<String> tags() {
      return Set.of(UiTestTags.SUITE, UiTestTags.SMOKE, UiTestTags.WORLD);
    }

    @Override
    public void prepare(UiTestContext ctx) {
      // vanilla types characters only into a screen (KeyboardHandler#textInput): a focused edit box, given one character directly as control
      TextScreen screen = new TextScreen();
      ctx.setScreen(screen);
      screen.charTyped(new CharacterEvent(CONTROL_CHAR));
    }

    @Override
    public int prepareSettleTicks() {
      return 20;
    }

    @Override
    public void open(UiTestContext ctx) {
      Minecraft mc = ctx.mc();
      if (!(ctx.screen() instanceof TextScreen screen)) {
        throw new IllegalStateException("expected the edit box screen, found " + ctx.screen());
      }
      List<String> problems = new ArrayList<>();
      String typed = screen.box.getValue();
      if (!typed.equals(String.valueOf(CONTROL_CHAR))) {
        throw new IllegalStateException("control: the edit box holds '" + typed + "', expected the character typed into the screen '" + CONTROL_CHAR + "'");
      }
      ctx.setScreen(null);
      // checked right away too: the E key below would open the inventory, which releases a grabbed cursor again
      cursorProblems(mc).forEach(problem -> problems.add(problem + " after setScreen(null)"));
      ctx.moveMouse(PARK_X, PARK_Y);
      mouseX = mc.mouseHandler.xpos();
      mouseY = mc.mouseHandler.ypos();
      // vanilla reads the OS cursor when a screen opens or closes; control: it is not on the parked position, else that proves nothing
      double[] os = osCursor(mc);
      if (Math.abs(os[0] - mouseX) < 1 && Math.abs(os[1] - mouseY) < 1) {
        throw new IllegalStateException("control: the OS cursor is on the parked position " + mouseX + ", " + mouseY + ", move it and rerun");
      }
      ctx.setScreen(new TextScreen());
      ctx.setScreen(null);
      if (mc.mouseHandler.xpos() != mouseX || mc.mouseHandler.ypos() != mouseY) {
        problems.add("opening and closing a screen moved the mouse from " + mouseX + ", " + mouseY + " to " + mc.mouseHandler.xpos() + ", " + mc.mouseHandler.ypos()
                     + " (OS cursor " + os[0] + ", " + os[1] + ")");
      }
      problemsOnOpen = problems;
      LocalPlayer player = ctx.player();
      yRot = player.getYRot();
      xRot = player.getXRot();
      position = player.position();
      slot = player.getInventory().getSelectedSlot();

      if (OsInput.supported()) {
        long window = mc.getWindow().handle();
        int x = (int) mouseX, y = (int) mouseY;
        OsInput.mouseMove(window, x + 300, y + 200);
        OsInput.mouseMove(window, x + 500, y + 350);
        OsInput.leftButton(window, x + 500, y + 350, true);
        OsInput.wheel(window, -3);
        OsInput.key(window, OsInput.KEY_W, true);
        OsInput.key(window, OsInput.KEY_E, true);
      } else {
        Mantle.logger.warn("uitest: {} posts no OS input on this platform, only the SDL event states are checked", id());
      }
    }

    @Override
    public void close(UiTestContext ctx) {
      Minecraft mc = ctx.mc();
      LocalPlayer player = ctx.player();
      List<String> problems = new ArrayList<>(problemsOnOpen);
      if (ctx.screen() != null) {
        problems.add("a screen opened: " + ctx.screen().getClass().getSimpleName());
      }
      if (mc.mouseHandler.xpos() != mouseX || mc.mouseHandler.ypos() != mouseY) {
        problems.add("the mouse moved from " + mouseX + ", " + mouseY + " to " + mc.mouseHandler.xpos() + ", " + mc.mouseHandler.ypos());
      }
      if (player.getYRot() != yRot || player.getXRot() != xRot) {
        problems.add("the player turned from " + yRot + "/" + xRot + " to " + player.getYRot() + "/" + player.getXRot());
      }
      if (player.position().distanceTo(position) > 0.05) {
        problems.add("the player moved from " + position + " to " + player.position());
      }
      if (player.getInventory().getSelectedSlot() != slot) {
        problems.add("the hotbar slot changed from " + slot + " to " + player.getInventory().getSelectedSlot());
      }
      if (mc.options.keyUp.isDown() || mc.options.keyAttack.isDown()) {
        problems.add("a key mapping is down (forward " + mc.options.keyUp.isDown() + ", attack " + mc.options.keyAttack.isDown() + ")");
      }
      if (mc.getWindow().isFocused()) {
        problems.add("the game sees a focused window");
      }
      for (int type : UiTestInput.ISOLATED_EVENTS) {
        if (SDLEvents.SDL_EventEnabled(type)) {
          problems.add(String.format(Locale.ROOT, "SDL event type 0x%X is on", type));
        }
      }
      problems.addAll(cursorProblems(mc));
      if (!problems.isEmpty()) {
        throw new IllegalStateException("OS input reached the game: " + String.join("; ", problems));
      }
    }

    /** The cursor must stay free and visible: not grabbed by the mouse handler, no relative mouse mode */
    private static List<String> cursorProblems(Minecraft mc) {
      List<String> problems = new ArrayList<>();
      if (mc.mouseHandler.isMouseGrabbed()) {
        problems.add("the mouse handler grabbed the cursor");
      }
      if (SDLMouse.SDL_GetWindowRelativeMouseMode(mc.getWindow().handle())) {
        problems.add("the window is in relative mouse mode");
      }
      return problems;
    }

    /** The OS cursor relative to the window, as {@code MouseHandler#resyncMousePosition} reads it */
    private static double[] osCursor(Minecraft mc) {
      try (MemoryStack stack = MemoryStack.stackPush()) {
        FloatBuffer x = stack.mallocFloat(1), y = stack.mallocFloat(1);
        IntBuffer windowX = stack.mallocInt(1), windowY = stack.mallocInt(1);
        SDLMouse.SDL_GetGlobalMouseState(x, y);
        SDLVideo.SDL_GetWindowPosition(mc.getWindow().handle(), windowX, windowY);
        return new double[] {x.get(0) - windowX.get(0), y.get(0) - windowY.get(0)};
      }
    }

    @Override
    public void cleanup(UiTestContext ctx) {
      // release what was pressed, so SDL's key and button state is clean again
      if (OsInput.supported()) {
        long window = ctx.mc().getWindow().handle();
        OsInput.leftButton(window, (int) mouseX + 500, (int) mouseY + 350, false);
        OsInput.key(window, OsInput.KEY_W, false);
        OsInput.key(window, OsInput.KEY_E, false);
      }
      ctx.setScreen(null);
    }
  }

  /**
   * Real OS input for {@link InputIsolationScenario}: window messages posted to the game window, which SDL's window procedure turns into input
   * events as for a real keyboard and mouse. Windows only.
   */
  private static final class OsInput {
    /** Virtual key and set 1 scan code of the physical W and E keys (vanilla binds physical keys: forward and inventory) */
    static final int[] KEY_W = {0x57, 0x11}, KEY_E = {0x45, 0x12};
    private static final int WM_KEYDOWN = 0x0100, WM_KEYUP = 0x0101, WM_MOUSEMOVE = 0x0200, WM_LBUTTONDOWN = 0x0201, WM_LBUTTONUP = 0x0202, WM_MOUSEWHEEL = 0x020A;
    private static final int WHEEL_DELTA = 120;

    static boolean supported() {
      return Platform.get() == Platform.WINDOWS;
    }

    private static long hwnd(long window) {
      long hwnd = SDLProperties.SDL_GetPointerProperty(SDLVideo.SDL_GetWindowProperties(window), SDLVideo.SDL_PROP_WINDOW_WIN32_HWND_POINTER, 0);
      if (hwnd == 0) {
        throw new IllegalStateException("uitest: no Win32 window handle for the game window");
      }
      return hwnd;
    }

    private static void post(long window, int message, long wParam, long lParam) {
      if (!User32.PostMessage(null, hwnd(window), message, wParam, lParam)) {
        throw new IllegalStateException("uitest: PostMessage 0x" + Integer.toHexString(message) + " failed");
      }
    }

    private static long point(int x, int y) {
      return ((long) (y & 0xFFFF) << 16) | (x & 0xFFFF);
    }

    static void mouseMove(long window, int x, int y) {
      post(window, WM_MOUSEMOVE, 0, point(x, y));
    }

    static void leftButton(long window, int x, int y, boolean down) {
      post(window, down ? WM_LBUTTONDOWN : WM_LBUTTONUP, down ? 1 : 0, point(x, y));
    }

    /** Scrolls by whole notches, negative is down */
    static void wheel(long window, int notches) {
      post(window, WM_MOUSEWHEEL, ((long) ((notches * WHEEL_DELTA) & 0xFFFF)) << 16, point(0, 0));
    }

    static void key(long window, int[] key, boolean down) {
      long lParam = 1 | ((long) key[1] << 16) | (down ? 0 : (3L << 30));
      post(window, down ? WM_KEYDOWN : WM_KEYUP, key[0], lParam);
    }
  }

  /**
   * The progress bar never reaches a capture: opens a screen filled with one color in {@code prepare}, then checks the left part of the
   * window, where the bar and its label are drawn, on two frames of that screen. Control: the last frame before the suite starts hiding the
   * bar, read raw in {@code open}, has the bar's fill color there. Check: the captured frame has exactly the screen color there. Both are
   * pixel reads, independent of the suite's own bookkeeping ({@link UiTestProgress#lastFrameClean()}). Also checks the window title shows
   * the progress.
   */
  static final class ProgressHiddenScenario implements UiTestScenario {
    /** Opaque fill of the screen, ARGB as {@link NativeImage#getPixel} returns it */
    private static final int COLOR = 0xFF3060A0;
    /** Width in GUI pixels of the checked strip on the left edge, covering the bar and its label */
    private static final int STRIP = 48;
    /** Per channel tolerance when looking for the bar's fill color */
    private static final int FILL_TOLERANCE = 8;

    @Override
    public Identifier id() {
      return Mantle.getResource("progress_hidden");
    }

    @Override
    public Set<String> tags() {
      return Set.of(UiTestTags.SUITE, UiTestTags.SMOKE, UiTestTags.GUI);
    }

    @Override
    public void prepare(UiTestContext ctx) {
      ctx.setScreen(new SolidScreen());
      ctx.parkMouse();
    }

    @Override
    public void open(UiTestContext ctx) {
      requireSolidScreen(ctx);
      // control: the frame before the capture wait, read raw (captureFrame refuses a frame with the bar), shows the bar over this screen
      try (NativeImage image = RenderTargetCapture.capture(ctx.mainRenderTarget(), false)) {
        int[] fill = scanStrip(ctx, image, color -> isNear(color, UiTestProgress.FILL));
        if (fill[0] == 0) {
          throw new IllegalStateException("control: the uncaptured frame of the solid screen has no pixel of the progress bar fill #"
                                          + Integer.toHexString(UiTestProgress.FILL) + " in the left strip, so the capture check proves nothing");
        }
      }
    }

    @Override
    public void close(UiTestContext ctx) {
      requireSolidScreen(ctx);
      try (NativeImage image = ctx.captureFrame()) {
        int[] wrong = scanStrip(ctx, image, color -> color != COLOR);
        if (wrong[0] > 0) {
          throw new IllegalStateException(wrong[0] + " pixel(s) of the left strip are not the screen color #" + Integer.toHexString(COLOR)
                                          + " (first at " + wrong[1] + ", " + wrong[2] + ": #" + Integer.toHexString(wrong[3]) + "): the progress display is on the captured frame");
        }
      }
      String title = SDLVideo.SDL_GetWindowTitle(ctx.mc().getWindow().handle());
      if (title == null || !title.startsWith("uitest ") || !title.endsWith(" — " + id())) {
        throw new IllegalStateException("the window title '" + title + "' does not show the progress 'uitest n/N — " + id() + "'");
      }
      ctx.setScreen(null);
    }

    private static void requireSolidScreen(UiTestContext ctx) {
      if (!(ctx.screen() instanceof SolidScreen)) {
        throw new IllegalStateException("expected the solid screen, found " + ctx.screen());
      }
    }

    /** Scans the left {@link #STRIP} GUI pixels of the frame: the count of pixels matching, then x, y and color of the first one */
    private static int[] scanStrip(UiTestContext ctx, NativeImage image, IntPredicate match) {
      double scale = (double) image.getWidth() / ctx.mc().getWindow().getGuiScaledWidth();
      int width = Math.min(image.getWidth(), (int) Math.ceil(STRIP * scale));
      int[] result = new int[4];
      for (int y = 0; y < image.getHeight(); y++) {
        for (int x = 0; x < width; x++) {
          int color = image.getPixel(x, y);
          if (match.test(color)) {
            if (result[0] == 0) {
              result[1] = x;
              result[2] = y;
              result[3] = color;
            }
            result[0]++;
          }
        }
      }
      return result;
    }

    /** Checks each color channel of the pixel is within {@link #FILL_TOLERANCE} of the expected color */
    private static boolean isNear(int color, int expected) {
      for (int shift = 0; shift <= 16; shift += 8) {
        if (Math.abs(((color >> shift) & 0xFF) - ((expected >> shift) & 0xFF)) > FILL_TOLERANCE) {
          return false;
        }
      }
      return true;
    }

    @Override
    public void cleanup(UiTestContext ctx) {
      ctx.setScreen(null);
    }
  }

  /**
   * {@link UiTestContext#clearInventory} empties the inventory like {@code /clear @s} (main inventory, armor, offhand) and in order with
   * {@link UiTestContext#runOnServer}: the server thread is held while the clear and a following give are scheduled, and the client waits long
   * enough for a command to reach the server queue meanwhile, so a clear sent as a command (network thread first) would land after the give
   * and wipe it. The order matters as a scenario's {@code cleanup} and the next one's {@code prepare} run in the same tick.
   */
  static final class ClearInventoryScenario implements UiTestScenario {
    /** Client wait with the server held, far longer than a command needs to reach the server queue */
    private static final int HOLD_MILLIS = 100;
    private static final int SEEDED_SLOT = 5;

    @Override
    public Identifier id() {
      return Mantle.getResource("clear_inventory");
    }

    @Override
    public Set<String> tags() {
      return Set.of(UiTestTags.SUITE, UiTestTags.SMOKE, UiTestTags.WORLD);
    }

    @Override
    public void prepare(UiTestContext ctx) {
      ctx.setScreen(null);
      UUID id = ctx.player().getUUID();
      ctx.runOnServer(() -> {
        ServerPlayer player = serverPlayer(ctx, id);
        player.getInventory().setItem(SEEDED_SLOT, new ItemStack(Items.DIRT));
        player.setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET));
        player.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.SHIELD));
      });
      CountDownLatch release = new CountDownLatch(1);
      ctx.runOnServer(() -> {
        try {
          if (!release.await(5, TimeUnit.SECONDS)) {
            Mantle.logger.error("uitest: {} held the server thread without release", id());
          }
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        }
      });
      try {
        ctx.clearInventory();
        ctx.runOnServer(() -> serverPlayer(ctx, id).getInventory().setItem(0, new ItemStack(Items.STONE)));
        Thread.sleep(HOLD_MILLIS);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      } finally {
        release.countDown();
      }
    }

    private static ServerPlayer serverPlayer(UiTestContext ctx, UUID id) {
      return Objects.requireNonNull(ctx.serverLevel().getServer().getPlayerList().getPlayer(id), "uitest: no server player");
    }

    @Override
    public int prepareSettleTicks() {
      return 20;
    }

    @Override
    public void open(UiTestContext ctx) {}

    @Override
    public void close(UiTestContext ctx) {
      LocalPlayer player = ctx.player();
      List<String> problems = new ArrayList<>();
      if (!player.getInventory().getItem(0).is(Items.STONE)) {
        problems.add("the stone given after the clear is missing, slot 0 holds " + player.getInventory().getItem(0) + ": the clear ran after it");
      }
      if (!player.getInventory().getItem(SEEDED_SLOT).isEmpty()) {
        problems.add("slot " + SEEDED_SLOT + " still holds " + player.getInventory().getItem(SEEDED_SLOT));
      }
      for (EquipmentSlot slot : List.of(EquipmentSlot.HEAD, EquipmentSlot.OFFHAND)) {
        if (!player.getItemBySlot(slot).isEmpty()) {
          problems.add(slot + " still holds " + player.getItemBySlot(slot));
        }
      }
      if (!problems.isEmpty()) {
        throw new IllegalStateException("clearInventory: " + String.join("; ", problems));
      }
    }

    @Override
    public void cleanup(UiTestContext ctx) {
      ctx.clearInventory();
    }
  }

  /**
   * {@link UiTestContext#setScreen} with null closes an open container menu on the server too, like Escape. The server syncs only the player's
   * {@code containerMenu} each tick, and armor slots exist only in the inventory menu, so with a menu left open on the server armor set
   * afterwards never reaches the client. The server opens a chest menu (control: the client shows it), the scenario closes it through the
   * context and the server puts a helmet on: the client must see the helmet, and the server must be back on the inventory menu.
   */
  static final class MenuCloseScenario implements UiTestScenario {
    @Nullable
    private String openFailure;

    @Override
    public Identifier id() {
      return Mantle.getResource("menu_close");
    }

    @Override
    public Set<String> tags() {
      return Set.of(UiTestTags.SUITE, UiTestTags.SMOKE, UiTestTags.GUI);
    }

    @Override
    public void prepare(UiTestContext ctx) {
      ctx.setScreen(null);
      ctx.clearInventory();
      UUID id = ctx.player().getUUID();
      // a chest menu over a plain container: it stays valid wherever the player is, like a block menu while in range
      ctx.runOnServer(() -> serverPlayer(ctx, id).openMenu(new SimpleMenuProvider(
        (containerId, inventory, player) -> ChestMenu.threeRows(containerId, inventory, new SimpleContainer(27)), Component.literal("uitest menu_close"))));
    }

    @Override
    public int prepareSettleTicks() {
      return 10;
    }

    @Override
    public void open(UiTestContext ctx) {
      LocalPlayer player = ctx.player();
      openFailure = player.containerMenu instanceof ChestMenu ? null : "control: the chest menu did not open on the client, container menu " + player.containerMenu;
      ctx.setScreen(null);
      UUID id = player.getUUID();
      ctx.runOnServer(() -> serverPlayer(ctx, id).setItemSlot(EquipmentSlot.HEAD, new ItemStack(Items.IRON_HELMET)));
    }

    @Override
    public int settleTicks() {
      return 20;
    }

    @Override
    public void close(UiTestContext ctx) {
      List<String> problems = new ArrayList<>();
      if (openFailure != null) {
        problems.add(openFailure);
      }
      LocalPlayer player = ctx.player();
      if (!player.getItemBySlot(EquipmentSlot.HEAD).is(Items.IRON_HELMET)) {
        problems.add("the helmet set after closing the menu did not reach the client, head holds " + player.getItemBySlot(EquipmentSlot.HEAD));
      }
      UUID id = player.getUUID();
      // server state is read on the server thread
      String serverMenu = ctx.callOnServer(() -> {
        ServerPlayer server = serverPlayer(ctx, id);
        return server.containerMenu == server.inventoryMenu ? null : String.valueOf(server.containerMenu);
      });
      if (serverMenu != null) {
        problems.add("the server still has the menu open: " + serverMenu);
      }
      if (!problems.isEmpty()) {
        throw new IllegalStateException("setScreen(null): " + String.join("; ", problems));
      }
    }

    @Override
    public void cleanup(UiTestContext ctx) {
      ctx.setScreen(null);
      ctx.clearInventory();
    }
  }

  private static ServerPlayer serverPlayer(UiTestContext ctx, UUID id) {
    return Objects.requireNonNull(ctx.serverLevel().getServer().getPlayerList().getPlayer(id), "uitest: no server player");
  }

  /**
   * The suite runs without the window focus: the window does not take it when shown ({@link UiTestWindow}) and the user may work in another
   * window meanwhile. Vanilla opens the pause menu once the window has been unfocused for 500 ms in a world with no screen open
   * ({@code Minecraft#pauseIfInactive}), which would cover in-world captures. A window that was never focused never pauses (vanilla's
   * {@code lastActiveTime} still holds a value from another clock), so the scenario reports a real focus gain and then a loss to the game, as
   * vanilla's focus handler does ({@code Window#focused}: focused for {@link #FOCUSED_TICKS} ticks, then unfocused), stays in the world with no
   * screen for 1.5 s and checks every tick up to the capture that no pause menu opened and the game did not pause. Control: the game sees an
   * unfocused window at the end.
   */
  static final class FocusLossScenario implements UiTestScenario {
    /** Ticks the window is reported focused, so vanilla records an active time on the current clock */
    private static final int FOCUSED_TICKS = 2;
    private final List<String> problems = new ArrayList<>();
    private int ticks = 0;
    private final Consumer<ClientTickEvent.Post> watcher = event -> {
      Minecraft mc = Minecraft.getInstance();
      ticks++;
      if (ticks == FOCUSED_TICKS) {
        UiTestInput.setWindowFocused(mc.getWindow(), false);
      }
      if (problems.size() < 3 && (mc.gui.screen() instanceof PauseScreen || mc.isPaused())) {
        problems.add("paused " + (ticks - FOCUSED_TICKS) + " tick(s) after the focus loss (screen " + mc.gui.screen() + ")");
      }
    };

    @Override
    public Identifier id() {
      return Mantle.getResource("focus_loss");
    }

    @Override
    public Set<String> tags() {
      return Set.of(UiTestTags.SUITE, UiTestTags.SMOKE, UiTestTags.WORLD);
    }

    @Override
    public void prepare(UiTestContext ctx) {
      problems.clear();
      ticks = 0;
      // close first: vanilla grabs the cursor on setScreen(null) only while focused
      ctx.setScreen(null);
      UiTestInput.setWindowFocused(ctx.mc().getWindow(), true);
      NeoForge.EVENT_BUS.addListener(ClientTickEvent.Post.class, watcher);
    }

    @Override
    public int prepareSettleTicks() {
      return FOCUSED_TICKS + 30; // then 1.5 s unfocused, three times vanilla's 500 ms
    }

    @Override
    public void open(UiTestContext ctx) {
      if (ctx.mc().getWindow().isFocused()) {
        problems.add("control: the game still sees a focused window");
      }
    }

    @Override
    public int settleTicks() {
      return 10;
    }

    @Override
    public void close(UiTestContext ctx) {
      NeoForge.EVENT_BUS.unregister(watcher);
      if (ctx.screen() != null) {
        problems.add("a screen opened in the world: " + ctx.screen());
      }
      Mantle.logger.info("uitest: {} frame rate throttle {}", id(), ctx.mc().getFramerateLimitTracker().getThrottleReason());
      if (!problems.isEmpty()) {
        throw new IllegalStateException("focus loss: " + String.join("; ", problems));
      }
    }

    @Override
    public void cleanup(UiTestContext ctx) {
      NeoForge.EVENT_BUS.unregister(watcher);
      UiTestInput.setWindowFocused(ctx.mc().getWindow(), false);
      ctx.setScreen(null);
    }
  }

  /**
   * The suite's capture path reads the frame the right way up, with the right channel order, and the latest frame (M8 plan R1 guard S2: a rewrite of
   * {@link RenderTargetCapture} on a new buffer or texture format API can flip the rows, swap red and blue or return an older frame while every
   * scenario still reports ok). The screen fills the four quadrants with colors whose channels all differ and draws a marker square encoding a
   * counter of its extracted frames. Checked twice: the frame read by {@link UiTestContext#captureFrame()} and the PNG the suite wrote from it must
   * have the exact quadrant color in each corner, and a marker equal to the counter of the last extracted frame.
   */
  static final class CaptureOrientationScenario implements UiTestScenario {
    /** Quadrant colors, ARGB as {@link NativeImage#getPixel} returns it: no two share a channel value, so a swap or a flip changes them all */
    static final int TOP_LEFT = 0xFFE01020, TOP_RIGHT = 0xFF20C040, BOTTOM_LEFT = 0xFF3050D0, BOTTOM_RIGHT = 0xFFF0B060;
    /** Half the size of the marker square in GUI pixels */
    private static final int MARKER = 4;

    @Override
    public Identifier id() {
      return Mantle.getResource("capture_orientation");
    }

    @Override
    public Set<String> tags() {
      return Set.of(UiTestTags.SUITE, UiTestTags.SMOKE, UiTestTags.GUI, UiTestTags.RENDER);
    }

    @Override
    public void prepare(UiTestContext ctx) {
      ctx.setScreen(new QuadrantScreen());
      ctx.parkMouse();
    }

    @Override
    public int prepareSettleTicks() {
      return 5;
    }

    @Override
    public void open(UiTestContext ctx) {
      requireScreen(ctx);
    }

    @Override
    public int settleTicks() {
      return 5;
    }

    @Override
    public void close(UiTestContext ctx) {
      QuadrantScreen screen = requireScreen(ctx);
      int frame = screen.frames;
      List<String> problems = new ArrayList<>();
      try (NativeImage image = ctx.captureFrame()) {
        check(ctx, image, "captured frame", frame, problems);
      }
      File png = new File(new File(ctx.mc().gameDirectory, UiTestSuite.SCREENSHOT_DIR), id().getPath() + ".png");
      try (NativeImage image = NativeImage.read(Files.newInputStream(png.toPath()))) {
        check(ctx, image, "written PNG", frame, problems);
      } catch (IOException e) {
        problems.add("cannot read back " + png + ": " + e);
      }
      if (!problems.isEmpty()) {
        throw new IllegalStateException("capture: " + String.join("; ", problems));
      }
      ctx.setScreen(null);
    }

    private static QuadrantScreen requireScreen(UiTestContext ctx) {
      if (!(ctx.screen() instanceof QuadrantScreen screen)) {
        throw new IllegalStateException("expected the quadrant screen, found " + ctx.screen());
      }
      return screen;
    }

    /** Checks the corners and the marker of one image of the screen */
    private static void check(UiTestContext ctx, NativeImage image, String name, int frame, List<String> problems) {
      int width = image.getWidth(), height = image.getHeight();
      int[][] corners = {{0, 0, TOP_LEFT}, {width - 1, 0, TOP_RIGHT}, {0, height - 1, BOTTOM_LEFT}, {width - 1, height - 1, BOTTOM_RIGHT}};
      String[] names = {"top left", "top right", "bottom left", "bottom right"};
      for (int i = 0; i < corners.length; i++) {
        int color = image.getPixel(corners[i][0], corners[i][1]);
        if (color != corners[i][2]) {
          problems.add(String.format(Locale.ROOT, "%s: the %s corner is #%08X, expected #%08X", name, names[i], color, corners[i][2]));
        }
      }
      int marker = image.getPixel(width / 2, height / 2);
      if (marker != markerColor(frame)) {
        int seen = marker & 0xFFFF;
        problems.add(String.format(Locale.ROOT, "%s: the frame marker is #%08X (frame %d), expected frame %d: not the latest frame", name, marker, seen, frame & 0xFFFF));
      }
      if (width != ctx.mc().getWindow().getWidth() || height != ctx.mc().getWindow().getHeight()) {
        problems.add(name + " is " + width + "x" + height + ", the window " + ctx.mc().getWindow().getWidth() + "x" + ctx.mc().getWindow().getHeight());
      }
    }

    /** Marker color of the extracted frame: the low 16 bits of the counter in green and blue, red fixed */
    static int markerColor(int frame) {
      return 0xFF800000 | (frame & 0xFFFF);
    }

    @Override
    public void cleanup(UiTestContext ctx) {
      ctx.setScreen(null);
    }
  }

  /**
   * The suite's baseline reset ({@link UiTestBaseline}) leaves the next scenario a clean start whatever the scenario before it left. This scenario
   * dirties the state the known flaky scenarios inherited, checks it landed (control) and leaves it behind, with no cleanup: survival mode, a
   * shield held and used in another hotbar slot, a fishing rod in the off hand with its hook out, an effect with particles, fire, a pig next to the
   * player, the player moved and turned, a chest menu open on the server, the camera in third person, the HUD hidden; after the capture also the
   * use key held, the body and head turned off the view, extra particles, and a stack only the client has. The reset that follows verifies the baseline and records what it
   * could not reset as a failure of this scenario, so without the reset this scenario is red, also when it runs last or alone.
   */
  static final class BaselineResetScenario implements UiTestScenario {
    private static final int DIRTY_SLOT = 3, GHOST_SLOT = 5;

    @Override
    public Identifier id() {
      return Mantle.getResource("baseline_reset");
    }

    @Override
    public Set<String> tags() {
      return Set.of(UiTestTags.SUITE, UiTestTags.SMOKE, UiTestTags.WORLD);
    }

    @Override
    public void prepare(UiTestContext ctx) {
      ctx.setScreen(null);
      UUID id = ctx.player().getUUID();
      ctx.runOnServer(() -> {
        ServerPlayer player = serverPlayer(ctx, id);
        ServerLevel level = player.level();
        player.setGameMode(GameType.SURVIVAL);
        player.getInventory().setItem(DIRTY_SLOT, new ItemStack(Items.SHIELD));
        player.getInventory().setSelectedSlot(DIRTY_SLOT);
        player.setItemSlot(EquipmentSlot.OFFHAND, new ItemStack(Items.FISHING_ROD));
        player.teleportTo(level, player.getX() + 2, player.getY(), player.getZ() + 2, Set.of(), player.getYRot() + 90, 30, true);
        player.addEffect(new MobEffectInstance(MobEffects.SPEED, 6000, 0, false, true, true));
        player.setRemainingFireTicks(200);
        // the hook stays out while the player holds a rod in either hand (FishingHook#shouldStopFishing); placed on the ground next to the player
        // instead of cast, so it does not depend on where a cast lands
        FishingHook hook = new FishingHook(player, level, 0, 0);
        hook.setPos(player.getX() - 1.5, player.getY(), player.getZ());
        hook.setDeltaMovement(Vec3.ZERO);
        level.addFreshEntity(hook);
        Pig pig = Objects.requireNonNull(EntityTypes.PIG.create(level, EntitySpawnReason.COMMAND), "uitest: no pig");
        pig.addTag(UiTestSuite.ALLOW_MOB_TAG);
        pig.setNoAi(true);
        pig.setPos(player.getX(), player.getY(), player.getZ() + 3);
        level.addFreshEntity(pig);
      });
      ctx.player().getInventory().setSelectedSlot(DIRTY_SLOT);
      ctx.mc().options.setCameraType(CameraType.THIRD_PERSON_BACK);
      ctx.setHudHidden(true);
    }

    @Override
    public int prepareSettleTicks() {
      return 20;
    }

    @Override
    public void open(UiTestContext ctx) {
      UUID id = ctx.player().getUUID();
      // the server starts the use (the client follows its flags, LocalPlayer#onSyncedDataUpdated) and opens the menu over it: with a screen open the client
      // runs no key binds, so the use goes on
      ctx.runOnServer(() -> {
        ServerPlayer player = serverPlayer(ctx, id);
        player.startUsingItem(InteractionHand.MAIN_HAND);
        player.openMenu(new SimpleMenuProvider(
          (containerId, inventory, menuPlayer) -> ChestMenu.threeRows(containerId, inventory, new SimpleContainer(27)), Component.literal("uitest baseline_reset")));
      });
    }

    @Override
    public int settleTicks() {
      return 10;
    }

    @Override
    public void close(UiTestContext ctx) {
      Minecraft mc = ctx.mc();
      LocalPlayer player = ctx.player();
      List<String> missing = new ArrayList<>();
      if (!(ctx.screen() instanceof AbstractContainerScreen<?>) || !(player.containerMenu instanceof ChestMenu)) {
        missing.add("chest menu (screen " + ctx.screen() + ", menu " + player.containerMenu + ")");
      }
      if (!player.hasEffect(MobEffects.SPEED)) {
        missing.add("speed effect");
      }
      if (!player.isUsingItem() || !player.getUseItem().is(Items.SHIELD)) {
        missing.add("shield in use (using " + player.getUseItem() + ")");
      }
      if (player.fishing == null) {
        UUID id = player.getUUID();
        missing.add("fishing hook (server: " + ctx.callOnServer(() -> {
          ServerPlayer server = serverPlayer(ctx, id);
          return "owner hook " + server.fishing + ", hooks near " + server.level().getEntitiesOfClass(FishingHook.class, server.getBoundingBox().inflate(32));
        }) + ")");
      }
      // entity tags are server side only, the client sees an untagged pig
      if (Objects.requireNonNull(mc.level).getEntitiesOfClass(Pig.class, player.getBoundingBox().inflate(8)).isEmpty()) {
        missing.add("pig near the player");
      }
      if (!player.isOnFire()) {
        missing.add("fire");
      }
      if (player.gameMode() != GameType.SURVIVAL || player.getInventory().getSelectedSlot() != DIRTY_SLOT) {
        missing.add("survival mode and hotbar slot " + DIRTY_SLOT + " (" + player.gameMode() + ", slot " + player.getInventory().getSelectedSlot() + ")");
      }
      if (mc.options.getCameraType() != CameraType.THIRD_PERSON_BACK || !mc.gui.hud.isHidden()) {
        missing.add("third person camera and hidden HUD");
      }
      if (!missing.isEmpty()) {
        throw new IllegalStateException("control: the dirty state did not land, so the reset check proves nothing: " + String.join("; ", missing));
      }
      // left for the reset too: a held key, the body and head turned off the view, particles of the client's own, and a stack only the client has (the
      // server never sends a slot it believes the client already has right)
      mc.options.keyUse.setDown(true);
      player.getInventory().setItem(GHOST_SLOT, new ItemStack(Items.DIRT));
      player.yBodyRot = player.yBodyRotO = player.getYRot() + 45;
      player.yHeadRot = player.yHeadRotO = player.getYRot() - 30;
      for (int i = 0; i < 20; i++) {
        mc.level.addParticle(ParticleTypes.FLAME, player.getX() + (i % 5) * 0.2, player.getEyeY(), player.getZ() + 1, 0, 0, 0);
      }
      Mantle.logger.info("uitest: {} leaves the state dirty for the baseline reset: {}", id(), String.join(" | ", UiTestBaseline.describe(ctx, null)));
    }

    // no cleanup on purpose: the suite's baseline reset has to clear all of it
  }

  /** Screen for {@link CaptureOrientationScenario}: four colored quadrants and a frame counter marker in the middle */
  private static final class QuadrantScreen extends Screen {
    /** Frames extracted so far */
    private int frames;

    private QuadrantScreen() {
      super(Component.empty());
    }

    @Override
    public void extractRenderState(GuiGraphicsExtractor graphics, int mouseX, int mouseY, float partialTick) {
      super.extractRenderState(graphics, mouseX, mouseY, partialTick);
      frames++;
      int halfWidth = this.width / 2, halfHeight = this.height / 2;
      graphics.fill(0, 0, halfWidth, halfHeight, CaptureOrientationScenario.TOP_LEFT);
      graphics.fill(halfWidth, 0, this.width, halfHeight, CaptureOrientationScenario.TOP_RIGHT);
      graphics.fill(0, halfHeight, halfWidth, this.height, CaptureOrientationScenario.BOTTOM_LEFT);
      graphics.fill(halfWidth, halfHeight, this.width, this.height, CaptureOrientationScenario.BOTTOM_RIGHT);
      int marker = CaptureOrientationScenario.MARKER;
      graphics.fill(halfWidth - marker, halfHeight - marker, halfWidth + marker, halfHeight + marker, CaptureOrientationScenario.markerColor(frames));
    }
  }

  /** Character typed into the edit box directly by {@link InputIsolationScenario}, the only one it may hold */
  private static final char CONTROL_CHAR = 'x';

  /** Screen with one focused edit box, for {@link InputIsolationScenario} */
  private static final class TextScreen extends Screen {
    private EditBox box;

    private TextScreen() {
      super(Component.empty());
    }

    @Override
    protected void init() {
      box = addRenderableWidget(new EditBox(font, width / 2 - 100, height / 2 - 10, 200, 20, Component.empty()));
      setInitialFocus(box);
    }
  }

  /** Screen filling the whole window with {@link ProgressHiddenScenario#COLOR} */
  private static final class SolidScreen extends Screen {
    private SolidScreen() {
      super(Component.empty());
    }

    @Override
    public void extractRenderState(GuiGraphicsExtractor graphics, int mouseX, int mouseY, float partialTick) {
      super.extractRenderState(graphics, mouseX, mouseY, partialTick);
      graphics.fill(0, 0, this.width, this.height, ProgressHiddenScenario.COLOR);
    }
  }
}
