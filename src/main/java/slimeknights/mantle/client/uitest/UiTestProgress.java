package slimeknights.mantle.client.uitest;

import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.GuiGraphics;
import net.neoforged.neoforge.client.event.RenderFrameEvent;
import net.neoforged.neoforge.client.event.RenderGuiEvent;
import net.neoforged.neoforge.client.event.ScreenEvent;
import net.neoforged.neoforge.common.NeoForge;

import javax.annotation.Nullable;

/**
 * Shows the suite's progress while it runs: a thin vertical bar on the left edge of the window, colored like the XP bar and filling up
 * as scenarios finish, with an {@code n/N} label, plus the window title {@code uitest n/N - <scenario id>}.
 * <p>
 * The bar must never reach a capture. Captures read the main render target, which holds the last rendered frame, so the suite
 * {@linkplain #setHidden hides} the bar shortly before each capture and only captures once a frame was rendered without it
 * ({@link #lastFrameClean()}); the capture fails if the frame it reads still had the bar ({@link #checkCapture()}). A scenario's
 * {@code close} runs in the same client tick as the capture, before any other frame is rendered, so its render target reads see the
 * same clean frame. The bar is drawn as the last GUI element: after the HUD layers ({@link RenderGuiEvent.Post}) with no screen open,
 * else after the screen ({@link ScreenEvent.Render.Post}), lifted above blur and tooltips by its depth ({@link #Z}).
 */
final class UiTestProgress {
  /** XP bar colors: the bright green of the filled part and of the level number (also the self-check's control), a dark track, a black outline */
  static final int FILL = 0xFF80FF20;
  private static final int TRACK = 0xFF2A2A2A;
  private static final int OUTLINE = 0xFF000000;
  /** Bar geometry in GUI pixels: left edge, width including the outline, top and bottom margins */
  private static final int LEFT = 1, WIDTH = 4, TOP = 12, BOTTOM = 4;
  /** GUI depth of the bar, above tooltips (z 400) and within the GUI projection's depth range */
  private static final float Z = 1000;
  /** Frames between title refreshes: vanilla resets the title on screen changes ({@code Minecraft#updateTitle}) and this line's GLFW cannot read it back */
  private static final int TITLE_REFRESH_FRAMES = 20;

  private static boolean active = false;
  private static boolean hidden = false;
  private static int current = 0;
  private static int total = 0;
  private static String scenario = "";
  /** Whether the frame being drawn got the bar, and whether the last fully rendered frame had it */
  private static boolean barThisFrame = false;
  private static boolean barLastFrame = false;
  /** Title last set on the window, and frames since */
  private static String title = "";
  private static int titleFrames = 0;
  private static boolean listening = false;

  private UiTestProgress() {}

  /** Registers the render listeners, once */
  static void init() {
    if (!listening) {
      listening = true;
      NeoForge.EVENT_BUS.addListener(UiTestProgress::onRenderGui);
      NeoForge.EVENT_BUS.addListener(UiTestProgress::onRenderScreen);
      NeoForge.EVENT_BUS.addListener(UiTestProgress::onFramePre);
      NeoForge.EVENT_BUS.addListener(UiTestProgress::onFramePost);
    }
  }

  /** Shows scenario {@code index + 1} of {@code total} */
  static void update(int index, int count, @Nullable String id) {
    active = count > 0;
    current = index;
    total = count;
    scenario = id == null ? "" : id;
  }

  /** Requests the bar hidden (capture coming) or shown again */
  static void setHidden(boolean value) {
    hidden = value;
  }

  /** Stops the display and gives the window its vanilla title back */
  static void stop(Minecraft mc) {
    active = false;
    title = "";
    mc.updateTitle();
  }

  /** True if the last rendered frame, the one the main render target holds, was drawn without the bar */
  static boolean lastFrameClean() {
    return !barLastFrame;
  }

  /** The progress title last set on the window, empty when the display is stopped */
  static String title() {
    return title;
  }

  /** Throws if the frame in the main render target has the bar, call before reading its pixels */
  static void checkCapture() {
    if (barLastFrame) {
      throw new IllegalStateException("uitest: the progress bar is on the frame being captured");
    }
  }

  private static void onRenderGui(RenderGuiEvent.Post event) {
    // with a screen open the HUD is drawn below it, so the screen event draws the bar instead
    if (Minecraft.getInstance().screen == null) {
      draw(event.getGuiGraphics());
    }
  }

  private static void onRenderScreen(ScreenEvent.Render.Post event) {
    draw(event.getGuiGraphics());
  }

  private static void draw(GuiGraphics graphics) {
    if (!active || hidden) {
      return;
    }
    // this line draws the GUI immediately with depth testing: lift the bar above everything a screen draws (tooltips sit at z 400)
    graphics.pose().pushPose();
    graphics.pose().translate(0, 0, Z);
    int bottom = graphics.guiHeight() - BOTTOM;
    graphics.fill(LEFT, TOP, LEFT + WIDTH, bottom, OUTLINE);
    graphics.fill(LEFT + 1, TOP + 1, LEFT + WIDTH - 1, bottom - 1, TRACK);
    int inner = bottom - 1 - (TOP + 1);
    int filled = inner * current / total;
    graphics.fill(LEFT + 1, bottom - 1 - filled, LEFT + WIDTH - 1, bottom - 1, FILL);
    graphics.drawString(Minecraft.getInstance().font, (current + 1) + "/" + total, LEFT, 2, FILL, true);
    graphics.pose().popPose();
    barThisFrame = true;
  }

  /** Sets the progress title when it changes, and every few frames since screens reset it */
  private static void onFramePre(RenderFrameEvent.Pre event) {
    if (active) {
      String next = "uitest " + (current + 1) + "/" + total + " - " + scenario;
      if (!next.equals(title) || ++titleFrames >= TITLE_REFRESH_FRAMES) {
        title = next;
        titleFrames = 0;
        Minecraft.getInstance().getWindow().setTitle(next);
      }
    }
  }

  private static void onFramePost(RenderFrameEvent.Post event) {
    barLastFrame = barThisFrame;
    barThisFrame = false;
  }
}
