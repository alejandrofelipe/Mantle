package slimeknights.mantle.client.uitest;

import net.minecraft.client.KeyMapping;
import net.minecraft.client.Minecraft;
import net.minecraft.client.MouseHandler;
import org.jspecify.annotations.Nullable;
import org.lwjgl.glfw.GLFW;
import org.lwjgl.glfw.GLFWCharModsCallback;
import org.lwjgl.glfw.GLFWCursorPosCallback;
import org.lwjgl.glfw.GLFWDropCallback;
import org.lwjgl.glfw.GLFWKeyCallback;
import org.lwjgl.glfw.GLFWMouseButtonCallback;
import org.lwjgl.glfw.GLFWScrollCallback;
import org.lwjgl.glfw.GLFWWindowFocusCallback;
import org.lwjgl.system.Callback;
import slimeknights.mantle.Mantle;

import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.List;

/**
 * Keeps OS mouse and keyboard input away from the game while the suite runs, so moving the mouse over the window or typing into it
 * can't change a capture: the GLFW input callbacks vanilla installs ({@code MouseHandler#setup}, {@code KeyboardHandler#setup}, through
 * {@code InputConstants#setupMouseCallbacks} / {@code setupKeyboardCallbacks}) are swapped for ones that drop the events, and restored
 * when the suite ends. Scenarios keep driving the game directly (block use, {@code setScreen}, screen methods), which never goes through
 * these callbacks.
 * <p>
 * The cursor stays free and visible: vanilla grabs it ({@code MouseHandler#grabMouse}, disabled cursor warped to the window center)
 * on {@code setScreen(null)} or a click in the world, but only while the window is active ({@code Minecraft#isWindowActive}). The
 * focus callback is swapped too, keeping the window inactive for the game, as during an unattended run in the background; pausing on
 * lost focus is turned off meanwhile, since it would open the pause menu over in-world captures.
 */
final class UiTestInput {
  private static @Nullable Saved saved = null;

  private UiTestInput() {}

  /** Previous callbacks and settings, restored by {@link #restore} */
  private record Saved(long window, List<Runnable> restores, List<Callback> dropping, boolean pauseOnLostFocus) {}

  /** Swaps the input callbacks for dropping ones, releases a grabbed cursor without moving it, and keeps the window inactive for the game. */
  static void isolate(Minecraft mc) {
    if (saved != null) {
      return;
    }
    long handle = mc.getWindow().handle();
    List<Runnable> restores = new ArrayList<>();
    List<Callback> dropping = new ArrayList<>();
    // mouse: move, buttons, scroll, file drop
    GLFWCursorPosCallback move = keep(dropping, GLFWCursorPosCallback.create((w, x, y) -> {}));
    GLFWCursorPosCallback oldMove = GLFW.glfwSetCursorPosCallback(handle, move);
    restores.add(() -> GLFW.glfwSetCursorPosCallback(handle, oldMove));
    GLFWMouseButtonCallback button = keep(dropping, GLFWMouseButtonCallback.create((w, b, action, mods) -> {}));
    GLFWMouseButtonCallback oldButton = GLFW.glfwSetMouseButtonCallback(handle, button);
    restores.add(() -> GLFW.glfwSetMouseButtonCallback(handle, oldButton));
    GLFWScrollCallback scroll = keep(dropping, GLFWScrollCallback.create((w, x, y) -> {}));
    GLFWScrollCallback oldScroll = GLFW.glfwSetScrollCallback(handle, scroll);
    restores.add(() -> GLFW.glfwSetScrollCallback(handle, oldScroll));
    GLFWDropCallback drop = keep(dropping, GLFWDropCallback.create((w, count, names) -> {}));
    GLFWDropCallback oldDrop = GLFW.glfwSetDropCallback(handle, drop);
    restores.add(() -> GLFW.glfwSetDropCallback(handle, oldDrop));
    // keyboard: keys and characters (this line reads characters through the char mods callback; LWJGL 3.3.3 has no preedit callback)
    GLFWKeyCallback key = keep(dropping, GLFWKeyCallback.create((w, k, scancode, action, mods) -> {}));
    GLFWKeyCallback oldKey = GLFW.glfwSetKeyCallback(handle, key);
    restores.add(() -> GLFW.glfwSetKeyCallback(handle, oldKey));
    GLFWCharModsCallback character = keep(dropping, GLFWCharModsCallback.create((w, codepoint, mods) -> {}));
    GLFWCharModsCallback oldChar = GLFW.glfwSetCharModsCallback(handle, character);
    restores.add(() -> GLFW.glfwSetCharModsCallback(handle, oldChar));
    // focus: dropped too, the game keeps seeing an inactive window (restore reads the real focus from GLFW)
    GLFWWindowFocusCallback focus = keep(dropping, GLFWWindowFocusCallback.create((w, focused) -> {}));
    GLFWWindowFocusCallback oldFocus = GLFW.glfwSetWindowFocusCallback(handle, focus);
    restores.add(() -> GLFW.glfwSetWindowFocusCallback(handle, oldFocus));
    mc.setWindowActive(false);

    // already grabbed (e.g. the world loaded with the window focused): release in place, MouseHandler#releaseMouse would warp the cursor
    if (mc.mouseHandler.isMouseGrabbed()) {
      setField(MOUSE_GRABBED, mc.mouseHandler, false);
      GLFW.glfwSetInputMode(handle, GLFW.GLFW_CURSOR, GLFW.GLFW_CURSOR_NORMAL);
    }
    KeyMapping.releaseAll();
    boolean pause = mc.options.pauseOnLostFocus;
    mc.options.pauseOnLostFocus = false;
    saved = new Saved(handle, restores, dropping, pause);
    Mantle.logger.info("uitest: OS mouse and keyboard input isolated until the suite ends; the cursor stays free");
  }

  /** Puts the vanilla callbacks, the real window focus and the pause setting back. */
  static void restore(Minecraft mc) {
    Saved current = saved;
    if (current == null) {
      return;
    }
    saved = null;
    current.restores.forEach(Runnable::run);
    current.dropping.forEach(Callback::free);
    mc.setWindowActive(GLFW.glfwGetWindowAttrib(current.window, GLFW.GLFW_FOCUSED) == GLFW.GLFW_TRUE);
    mc.options.pauseOnLostFocus = current.pauseOnLostFocus;
    Mantle.logger.info("uitest: OS input restored");
  }

  private static <T extends Callback> T keep(List<Callback> list, T callback) {
    list.add(callback);
    return callback;
  }

  private static final Field MOUSE_GRABBED = UiTestContext.field(MouseHandler.class, "mouseGrabbed");

  private static void setField(Field field, Object owner, boolean value) {
    try {
      field.setBoolean(owner, value);
    } catch (IllegalAccessException e) {
      throw new IllegalStateException("uitest: cannot set " + field, e);
    }
  }
}
