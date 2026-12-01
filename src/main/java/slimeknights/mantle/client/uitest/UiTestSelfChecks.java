package slimeknights.mantle.client.uitest;

import com.mojang.blaze3d.platform.NativeImage;
import net.minecraft.client.Minecraft;
import net.minecraft.client.Screenshot;
import net.minecraft.client.gui.GuiGraphics;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.client.player.LocalPlayer;
import net.minecraft.network.chat.Component;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.util.FastColor;
import net.minecraft.world.phys.Vec3;
import org.lwjgl.glfw.GLFW;
import org.lwjgl.glfw.GLFWCharModsCallback;
import org.lwjgl.glfw.GLFWCursorPosCallback;
import org.lwjgl.glfw.GLFWKeyCallback;
import org.lwjgl.glfw.GLFWMouseButtonCallback;
import org.lwjgl.glfw.GLFWScrollCallback;
import org.lwjgl.glfw.GLFWWindowFocusCallback;
import slimeknights.mantle.Mantle;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.function.IntPredicate;

/** Scenarios checking the suite itself, registered by {@link UiTestSuite#init()} */
final class UiTestSelfChecks {
  private UiTestSelfChecks() {}

  /**
   * Feeds fake OS events through the GLFW callbacks installed on the window, the entry point of real OS input: a focus gain, cursor
   * moves, a left click, a scroll, the W and E keys and a typed character. While the suite isolates input ({@link UiTestInput}), none
   * of them may reach the game: the parked mouse stays put, no screen opens (E is the inventory key), the player neither moves (W) nor
   * turns, the hotbar slot is kept (scroll), and the cursor is not grabbed although {@code setScreen(null)} ran after the focus gain
   * (vanilla grabs it there when the window is active). The 1.21.1 scenario interface has no cleanup step, so {@code close} releases
   * what was pressed and reports the real focus again.
   */
  static final class InputIsolationScenario implements UiTestScenario {
    private static final double PARK_X = 37, PARK_Y = 23;
    private double mouseX, mouseY;
    private float yRot, xRot;
    private Vec3 position = Vec3.ZERO;
    private int slot;
    private List<String> grabbedOnOpen = List.of();

    @Override
    public ResourceLocation id() {
      return Mantle.getResource("input_isolation");
    }

    @Override
    public void prepare(UiTestContext ctx) {
      ctx.mc().setScreen(null);
    }

    @Override
    public int prepareSettleTicks() {
      return 20;
    }

    @Override
    public void open(UiTestContext ctx) {
      Minecraft mc = ctx.mc();
      long window = mc.getWindow().getWindow();
      // vanilla grabs the cursor on setScreen(null) and on a click in the world, but only while the window is active
      focusCallback(window).invoke(window, true);
      mc.setScreen(null);
      // checked right away too: the E key below would open the inventory, which releases a grabbed cursor again
      grabbedOnOpen = cursorProblems(mc);
      ctx.moveMouse(PARK_X, PARK_Y);
      mouseX = mc.mouseHandler.xpos();
      mouseY = mc.mouseHandler.ypos();
      LocalPlayer player = ctx.player();
      yRot = player.getYRot();
      xRot = player.getXRot();
      position = player.position();
      slot = player.getInventory().selected;

      GLFWCursorPosCallback move = cursorCallback(window);
      move.invoke(window, mouseX + 300, mouseY + 200);
      move.invoke(window, mouseX + 500, mouseY + 350);
      mouseButtonCallback(window).invoke(window, GLFW.GLFW_MOUSE_BUTTON_LEFT, GLFW.GLFW_PRESS, 0);
      scrollCallback(window).invoke(window, 0, -3);
      GLFWKeyCallback key = keyCallback(window);
      key.invoke(window, GLFW.GLFW_KEY_W, GLFW.glfwGetKeyScancode(GLFW.GLFW_KEY_W), GLFW.GLFW_PRESS, 0);
      key.invoke(window, GLFW.GLFW_KEY_E, GLFW.glfwGetKeyScancode(GLFW.GLFW_KEY_E), GLFW.GLFW_PRESS, 0);
      charModsCallback(window).invoke(window, 'e', 0);
    }

    @Override
    public void close(UiTestContext ctx) {
      Minecraft mc = ctx.mc();
      LocalPlayer player = ctx.player();
      List<String> problems = new ArrayList<>();
      try {
        if (mc.screen != null) {
          problems.add("a screen opened: " + mc.screen.getClass().getSimpleName());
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
        if (player.getInventory().selected != slot) {
          problems.add("the hotbar slot changed from " + slot + " to " + player.getInventory().selected);
        }
        if (mc.options.keyUp.isDown() || mc.options.keyAttack.isDown()) {
          problems.add("a key mapping is down (forward " + mc.options.keyUp.isDown() + ", attack " + mc.options.keyAttack.isDown() + ")");
        }
        grabbedOnOpen.forEach(problem -> problems.add(problem + " after setScreen(null) on an active window"));
        problems.addAll(cursorProblems(mc));
      } finally {
        // release what was pressed, then report the real focus again
        long window = mc.getWindow().getWindow();
        mouseButtonCallback(window).invoke(window, GLFW.GLFW_MOUSE_BUTTON_LEFT, GLFW.GLFW_RELEASE, 0);
        GLFWKeyCallback key = keyCallback(window);
        key.invoke(window, GLFW.GLFW_KEY_W, GLFW.glfwGetKeyScancode(GLFW.GLFW_KEY_W), GLFW.GLFW_RELEASE, 0);
        key.invoke(window, GLFW.GLFW_KEY_E, GLFW.glfwGetKeyScancode(GLFW.GLFW_KEY_E), GLFW.GLFW_RELEASE, 0);
        focusCallback(window).invoke(window, GLFW.glfwGetWindowAttrib(window, GLFW.GLFW_FOCUSED) == GLFW.GLFW_TRUE);
        mc.setScreen(null);
      }
      if (!problems.isEmpty()) {
        throw new IllegalStateException("OS input reached the game: " + String.join("; ", problems));
      }
    }

    /** The cursor must stay free and visible: not grabbed by the mouse handler, normal GLFW cursor mode */
    private static List<String> cursorProblems(Minecraft mc) {
      List<String> problems = new ArrayList<>();
      if (mc.mouseHandler.isMouseGrabbed()) {
        problems.add("the mouse handler grabbed the cursor");
      }
      int mode = GLFW.glfwGetInputMode(mc.getWindow().getWindow(), GLFW.GLFW_CURSOR);
      if (mode != GLFW.GLFW_CURSOR_NORMAL) {
        problems.add("the cursor input mode is " + mode + ", not normal");
      }
      return problems;
    }
  }

  /**
   * The progress bar never reaches a capture: opens a screen filled with one color in {@code prepare}, then checks the left part of the
   * window, where the bar and its label are drawn. Control: the last frame before the suite starts hiding the bar, read in {@code open},
   * has the bar's fill color there. Checks, both read like the 1.21.1 scenarios do: the main render target in {@code close} (what pixel
   * asserts of a scenario's {@code close} see) and the PNG the suite wrote for this scenario have exactly the screen color there. Also
   * checks the progress title the suite last set on the window (1.21.1's GLFW cannot read the window title back).
   */
  static final class ProgressHiddenScenario implements UiTestScenario {
    /** Opaque fill of the screen, ARGB */
    private static final int COLOR = 0xFF3060A0;
    /** Width in GUI pixels of the checked strip on the left edge, covering the bar and its label */
    private static final int STRIP = 48;
    /** Per channel tolerance when looking for the bar's fill color */
    private static final int FILL_TOLERANCE = 8;

    @Override
    public ResourceLocation id() {
      return Mantle.getResource("progress_hidden");
    }

    @Override
    public void prepare(UiTestContext ctx) {
      ctx.mc().setScreen(new SolidScreen());
    }

    @Override
    public void open(UiTestContext ctx) {
      requireSolidScreen(ctx);
      // control: the frame before the capture wait shows the bar over this screen
      try (NativeImage image = Screenshot.takeScreenshot(ctx.mc().getMainRenderTarget())) {
        int[] fill = scanStrip(ctx, image, color -> isNear(color, UiTestProgress.FILL));
        if (fill[0] == 0) {
          throw new IllegalStateException("control: the uncaptured frame of the solid screen has no pixel of the progress bar fill #"
                                          + Integer.toHexString(UiTestProgress.FILL) + " in the left strip, so the capture check proves nothing");
        }
      }
    }

    @Override
    public void close(UiTestContext ctx) {
      try {
        requireSolidScreen(ctx);
        List<String> problems = new ArrayList<>();
        try (NativeImage image = Screenshot.takeScreenshot(ctx.mc().getMainRenderTarget())) {
          checkClean(ctx, image, "the main render target read in close()", problems);
        }
        File png = new File(ctx.mc().gameDirectory, "uitest-screenshots/" + id().getPath() + ".png");
        try (InputStream stream = Files.newInputStream(png.toPath()); NativeImage image = NativeImage.read(stream)) {
          checkClean(ctx, image, "the suite's PNG " + png.getName(), problems);
        } catch (IOException e) {
          problems.add("cannot read the suite's PNG " + png + ": " + e);
        }
        String title = UiTestProgress.title();
        if (!title.startsWith("uitest ") || !title.endsWith(" - " + id())) {
          problems.add("the window title '" + title + "' does not show the progress 'uitest n/N - " + id() + "'");
        }
        if (!problems.isEmpty()) {
          throw new IllegalStateException(String.join("; ", problems));
        }
      } finally {
        ctx.mc().setScreen(null);
      }
    }

    private static void requireSolidScreen(UiTestContext ctx) {
      if (!(ctx.mc().screen instanceof SolidScreen)) {
        throw new IllegalStateException("expected the solid screen, found " + ctx.mc().screen);
      }
    }

    /** Adds a problem when a pixel of the left strip of the frame is not the screen color */
    private static void checkClean(UiTestContext ctx, NativeImage image, String what, List<String> problems) {
      int[] wrong = scanStrip(ctx, image, color -> !isNear(color, COLOR, 0));
      if (wrong[0] > 0) {
        problems.add(wrong[0] + " pixel(s) of the left strip of " + what + " are not the screen color #" + Integer.toHexString(COLOR)
                     + " (first at " + wrong[1] + ", " + wrong[2] + ": ABGR #" + Integer.toHexString(wrong[3]) + "): the progress display is on the captured frame");
      }
    }

    /** Scans the left {@link #STRIP} GUI pixels of the frame: the count of pixels matching, then x, y and color (ABGR) of the first one */
    private static int[] scanStrip(UiTestContext ctx, NativeImage image, IntPredicate match) {
      double scale = (double) image.getWidth() / ctx.mc().getWindow().getGuiScaledWidth();
      int width = Math.min(image.getWidth(), (int) Math.ceil(STRIP * scale));
      int[] result = new int[4];
      for (int y = 0; y < image.getHeight(); y++) {
        for (int x = 0; x < width; x++) {
          int color = image.getPixelRGBA(x, y);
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

    private static boolean isNear(int abgr, int argb) {
      return isNear(abgr, argb, FILL_TOLERANCE);
    }

    /** Checks each color channel of the pixel (ABGR, as {@link NativeImage#getPixelRGBA} returns it) is within the tolerance of the ARGB color */
    private static boolean isNear(int abgr, int argb, int tolerance) {
      return Math.abs(FastColor.ABGR32.red(abgr) - FastColor.ARGB32.red(argb)) <= tolerance
        && Math.abs(FastColor.ABGR32.green(abgr) - FastColor.ARGB32.green(argb)) <= tolerance
        && Math.abs(FastColor.ABGR32.blue(abgr) - FastColor.ARGB32.blue(argb)) <= tolerance;
    }
  }

  /** Screen filling the whole window with {@link ProgressHiddenScenario#COLOR} */
  private static final class SolidScreen extends Screen {
    private SolidScreen() {
      super(Component.empty());
    }

    @Override
    public void render(GuiGraphics graphics, int mouseX, int mouseY, float partialTick) {
      super.render(graphics, mouseX, mouseY, partialTick);
      graphics.fill(0, 0, this.width, this.height, ProgressHiddenScenario.COLOR);
    }
  }

  /* The callbacks currently installed on the window: GLFW only returns them when swapping, so swap in nothing and put them back */

  private static GLFWCursorPosCallback cursorCallback(long window) {
    GLFWCursorPosCallback callback = GLFW.glfwSetCursorPosCallback(window, null);
    GLFW.glfwSetCursorPosCallback(window, callback);
    return Objects.requireNonNull(callback, "no cursor position callback");
  }

  private static GLFWMouseButtonCallback mouseButtonCallback(long window) {
    GLFWMouseButtonCallback callback = GLFW.glfwSetMouseButtonCallback(window, null);
    GLFW.glfwSetMouseButtonCallback(window, callback);
    return Objects.requireNonNull(callback, "no mouse button callback");
  }

  private static GLFWScrollCallback scrollCallback(long window) {
    GLFWScrollCallback callback = GLFW.glfwSetScrollCallback(window, null);
    GLFW.glfwSetScrollCallback(window, callback);
    return Objects.requireNonNull(callback, "no scroll callback");
  }

  private static GLFWKeyCallback keyCallback(long window) {
    GLFWKeyCallback callback = GLFW.glfwSetKeyCallback(window, null);
    GLFW.glfwSetKeyCallback(window, callback);
    return Objects.requireNonNull(callback, "no key callback");
  }

  private static GLFWCharModsCallback charModsCallback(long window) {
    GLFWCharModsCallback callback = GLFW.glfwSetCharModsCallback(window, null);
    GLFW.glfwSetCharModsCallback(window, callback);
    return Objects.requireNonNull(callback, "no char mods callback");
  }

  private static GLFWWindowFocusCallback focusCallback(long window) {
    GLFWWindowFocusCallback callback = GLFW.glfwSetWindowFocusCallback(window, null);
    GLFW.glfwSetWindowFocusCallback(window, callback);
    return Objects.requireNonNull(callback, "no window focus callback");
  }
}
