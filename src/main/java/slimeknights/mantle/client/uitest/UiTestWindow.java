package slimeknights.mantle.client.uitest;

import net.minecraft.client.Minecraft;
import org.jspecify.annotations.Nullable;
import org.lwjgl.sdl.SDLHints;
import slimeknights.mantle.Mantle;

/**
 * Keeps the uitest window from taking the focus, so the suite can run while the user works in another window.
 * 26.3 (SDL3): the game creates its window hidden ({@code SDL_WINDOW_HIDDEN} in {@code Window#createWindow}) and NeoForge shows it with
 * {@code SDL_ShowWindow} right after creating it ({@code EarlyWindowHandoff#completeWindowHandoff}, in the {@code Minecraft} constructor). SDL
 * activates a window it shows unless the hint {@code SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN} is {@code "0"}. Hints are global and may be set before
 * the window exists, so the mod constructor sets it ({@code ClientHooks} events all fire after the show); no mixin needed.
 * <p>
 * This only works for a window the game creates: FML's early loading window is created and shown before any mod code runs, and the game takes it
 * over, so uitest runs go without it ({@code earlyWindowControl = false}, set by the Gradle task).
 */
public final class UiTestWindow {
  /** Value of the hint that keeps a shown window inactive */
  private static final String NOT_ACTIVATED = "0";
  /** Whether there was no game window yet when the hint was set, null if it was never set */
  private static @Nullable Boolean setBeforeWindow = null;

  private UiTestWindow() {}

  /** Sets {@code SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN} to {@code "0"}, to call before the game shows its window (mod construction) */
  public static void keepFromTakingFocus() {
    boolean beforeWindow = Minecraft.getInstance() == null;
    boolean set = SDLHints.SDL_SetHint(SDLHints.SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN, NOT_ACTIVATED);
    if (setBeforeWindow == null) {
      setBeforeWindow = beforeWindow;
    }
    Mantle.logger.info("uitest: window will not take the focus when shown (SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN=0 {}, {})",
                       set ? "set" : "NOT set", beforeWindow ? "before the window exists" : "window already created");
  }

  /** Problem with the window's focus behaviour for the setup check, null if none */
  static @Nullable String focusProblem() {
    return focusProblem(SDLHints.SDL_GetHint(SDLHints.SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN), setBeforeWindow);
  }

  /**
   * Problem with the window's focus behaviour, null if none.
   * @param hint             {@code SDL_GetHint(SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN)}
   * @param setBeforeWindow  whether {@link #keepFromTakingFocus} ran before the game window existed, null if it never ran
   */
  static @Nullable String focusProblem(@Nullable String hint, @Nullable Boolean setBeforeWindow) {
    if (setBeforeWindow == null) {
      return "SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN was never set, the window took the focus when shown";
    }
    if (!setBeforeWindow) {
      return "SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN was set after the game window was created (early loading window on?), it already took the focus";
    }
    if (!NOT_ACTIVATED.equals(hint)) {
      return "SDL_HINT_WINDOW_ACTIVATE_WHEN_SHOWN is " + hint + ", expected " + NOT_ACTIVATED;
    }
    return null;
  }
}
