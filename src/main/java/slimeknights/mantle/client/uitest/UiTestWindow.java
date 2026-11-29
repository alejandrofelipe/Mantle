package slimeknights.mantle.client.uitest;

import com.mojang.blaze3d.platform.Window;
import org.jspecify.annotations.Nullable;
import org.lwjgl.glfw.GLFW;
import slimeknights.mantle.Mantle;

/**
 * Keeps the uitest window from taking the focus, so the suite can run while the user works in another window. Vanilla creates the window
 * hidden ({@code GLFW_VISIBLE} false in {@code Window#createGlfwWindow}) and shows it with {@code glfwShowWindow} near the end of the
 * {@code Minecraft} constructor; GLFW then focuses it unless its {@code GLFW_FOCUS_ON_SHOW} attribute is false (on Windows the window itself is
 * shown with {@code SW_SHOWNA}, which does not activate it). The attribute is set on the hidden window from
 * {@code AddClientReloadListenersEvent}, which {@code ClientHooks#initClientHooks} fires right before that show: no mixin needed, and
 * {@code glfwDefaultWindowHints} before the window creation would reset a creation hint set from mod code anyway.
 * <p>
 * This only works for a window vanilla creates: FML's early loading window is created and shown before any mod code runs, and the game
 * takes it over, so uitest runs go without it ({@code earlyWindowControl = false}, set by the Gradle task).
 */
public final class UiTestWindow {
  /** Whether the window was still hidden when the attribute was set, null if it was never set */
  private static @Nullable Boolean setWhileHidden = null;

  private UiTestWindow() {}

  /** Turns {@code GLFW_FOCUS_ON_SHOW} off on the window, to call before vanilla shows it */
  public static void keepFromTakingFocus(Window window) {
    long handle = window.handle();
    boolean hidden = GLFW.glfwGetWindowAttrib(handle, GLFW.GLFW_VISIBLE) == GLFW.GLFW_FALSE;
    GLFW.glfwSetWindowAttrib(handle, GLFW.GLFW_FOCUS_ON_SHOW, GLFW.GLFW_FALSE);
    if (setWhileHidden == null) {
      setWhileHidden = hidden;
    }
    Mantle.logger.info("uitest: window will not take the focus when shown (GLFW_FOCUS_ON_SHOW off, window {})", hidden ? "still hidden" : "already shown");
  }

  /** Problem with the window's focus behaviour for the setup check, null if none */
  static @Nullable String focusProblem(long handle) {
    return focusProblem(GLFW.glfwGetWindowAttrib(handle, GLFW.GLFW_FOCUS_ON_SHOW), setWhileHidden);
  }

  /**
   * Problem with the window's focus behaviour, null if none.
   * @param focusOnShow     {@code glfwGetWindowAttrib(window, GLFW_FOCUS_ON_SHOW)}
   * @param setWhileHidden  whether {@link #keepFromTakingFocus} ran while the window was hidden, null if it never ran
   */
  static @Nullable String focusProblem(int focusOnShow, @Nullable Boolean setWhileHidden) {
    if (setWhileHidden == null) {
      return "the window's GLFW_FOCUS_ON_SHOW was never turned off, it took the focus when shown";
    }
    if (!setWhileHidden) {
      return "GLFW_FOCUS_ON_SHOW was turned off after the window was shown (early loading window on?), it already took the focus";
    }
    if (focusOnShow != GLFW.GLFW_FALSE) {
      return "the window's GLFW_FOCUS_ON_SHOW is " + focusOnShow + ", expected GLFW_FALSE";
    }
    return null;
  }
}
