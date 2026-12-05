package slimeknights.mantle.client.uitest;

import com.mojang.blaze3d.platform.Window;
import net.minecraft.client.KeyMapping;
import net.minecraft.client.Minecraft;
import net.minecraft.client.MouseHandler;
import net.neoforged.neoforge.client.event.ClientTickEvent;
import net.neoforged.neoforge.client.event.RenderFrameEvent;
import net.neoforged.neoforge.common.NeoForge;
import org.jspecify.annotations.Nullable;
import org.lwjgl.sdl.SDLEvents;
import org.lwjgl.sdl.SDLMouse;
import org.lwjgl.sdl.SDLVideo;
import slimeknights.mantle.Mantle;

import java.lang.reflect.Field;
import java.util.function.Consumer;

/**
 * Keeps OS mouse and keyboard input away from the game while the suite runs, so moving the mouse over the window or typing into it
 * can't change a capture. 26.3 (SDL3): there are no input callbacks any more; {@code SDLEventHandler#pollEvents} takes every event from the SDL
 * queue and calls {@code KeyboardHandler} / {@code MouseHandler} directly. The suite turns the input event types off with
 * {@code SDL_SetEventEnabled}: SDL then drops those OS events before they are queued (SDL's own senders check the state; measured on Windows with
 * messages posted to the window: dropped while off, delivered while on). Events pushed with {@code SDL_PushEvent} bypass the state, so the
 * scenarios keep driving the game directly ({@link UiTestContext#parkMouse()}, synthetic screen events, {@code setScreen}) as before.
 * <p>
 * SDL keeps tracking the keyboard and mouse state for dropped events, and 26.3 reads the OS cursor directly whenever a screen opens or closes or
 * the window resizes ({@code MouseHandler#resyncMousePosition}, from {@code Gui#setScreen} and {@code Minecraft#resizeGui}). So the mouse position
 * the suite set last is pinned: put back right after the suite's own {@code setScreen} and before every tick and frame.
 * <p>
 * The cursor stays free and visible: vanilla grabs it ({@code MouseHandler#grabMouse}, relative mouse mode) on {@code setScreen(null)} or a click
 * in the world, but only while the window is focused ({@code Minecraft#isWindowActive}). The focus events are turned off too, keeping the window
 * unfocused for the game, as during an unattended run in the background; pausing on lost focus is turned off meanwhile, since it would open the
 * pause menu over in-world captures.
 */
final class UiTestInput {
  /** OS input event types dropped while the suite runs: keyboard, text and IME, mouse, file drop, window focus */
  static final int[] ISOLATED_EVENTS = {
    SDLEvents.SDL_EVENT_KEY_DOWN, SDLEvents.SDL_EVENT_KEY_UP, SDLEvents.SDL_EVENT_TEXT_EDITING, SDLEvents.SDL_EVENT_TEXT_INPUT,
    SDLEvents.SDL_EVENT_TEXT_EDITING_CANDIDATES,
    SDLEvents.SDL_EVENT_MOUSE_MOTION, SDLEvents.SDL_EVENT_MOUSE_BUTTON_DOWN, SDLEvents.SDL_EVENT_MOUSE_BUTTON_UP, SDLEvents.SDL_EVENT_MOUSE_WHEEL,
    SDLEvents.SDL_EVENT_DROP_FILE, SDLEvents.SDL_EVENT_DROP_TEXT, SDLEvents.SDL_EVENT_DROP_BEGIN, SDLEvents.SDL_EVENT_DROP_COMPLETE,
    SDLEvents.SDL_EVENT_DROP_POSITION,
    SDLEvents.SDL_EVENT_WINDOW_FOCUS_GAINED, SDLEvents.SDL_EVENT_WINDOW_FOCUS_LOST
  };

  private static @Nullable Saved saved = null;
  /** Mouse position the suite set last, in window pixels */
  private static double pinnedX, pinnedY;

  private UiTestInput() {}

  /** Previous event states and settings, restored by {@link #restore} */
  private record Saved(boolean[] enabled, boolean pauseOnLostFocus) {}

  private static final Consumer<ClientTickEvent.Pre> TICK_PIN = event -> reapplyMouse(Minecraft.getInstance());
  private static final Consumer<RenderFrameEvent.Pre> FRAME_PIN = event -> reapplyMouse(Minecraft.getInstance());

  /** Turns the OS input events off, releases a grabbed cursor without moving it, pins the mouse and keeps the window unfocused for the game. */
  static void isolate(Minecraft mc) {
    if (saved != null) {
      return;
    }
    Window window = mc.getWindow();
    boolean[] enabled = new boolean[ISOLATED_EVENTS.length];
    for (int i = 0; i < ISOLATED_EVENTS.length; i++) {
      enabled[i] = SDLEvents.SDL_EventEnabled(ISOLATED_EVENTS[i]);
      SDLEvents.SDL_SetEventEnabled(ISOLATED_EVENTS[i], false);
    }
    setField(WINDOW_FOCUSED, window, false);

    // already grabbed (e.g. the world loaded with the window focused): release in place, MouseHandler#releaseMouse would warp the cursor
    if (mc.mouseHandler.isMouseGrabbed()) {
      setField(MOUSE_GRABBED, mc.mouseHandler, false);
      SDLMouse.SDL_SetWindowRelativeMouseMode(window.handle(), false);
    }
    pinMouse(mc.mouseHandler.xpos(), mc.mouseHandler.ypos());
    NeoForge.EVENT_BUS.addListener(ClientTickEvent.Pre.class, TICK_PIN);
    NeoForge.EVENT_BUS.addListener(RenderFrameEvent.Pre.class, FRAME_PIN);
    KeyMapping.releaseAll();
    boolean pause = mc.options.pauseOnLostFocus;
    mc.options.pauseOnLostFocus = false;
    saved = new Saved(enabled, pause);
    Mantle.logger.info("uitest: OS mouse and keyboard input isolated until the suite ends ({} SDL event types off); the cursor stays free", ISOLATED_EVENTS.length);
  }

  /** Puts the event states, the real window focus and the pause setting back. */
  static void restore(Minecraft mc) {
    Saved current = saved;
    if (current == null) {
      return;
    }
    saved = null;
    NeoForge.EVENT_BUS.unregister(TICK_PIN);
    NeoForge.EVENT_BUS.unregister(FRAME_PIN);
    for (int i = 0; i < ISOLATED_EVENTS.length; i++) {
      SDLEvents.SDL_SetEventEnabled(ISOLATED_EVENTS[i], current.enabled[i]);
    }
    setField(WINDOW_FOCUSED, mc.getWindow(), (SDLVideo.SDL_GetWindowFlags(mc.getWindow().handle()) & SDLVideo.SDL_WINDOW_INPUT_FOCUS) != 0);
    mc.options.pauseOnLostFocus = current.pauseOnLostFocus;
    Mantle.logger.info("uitest: OS input restored");
  }

  /** Whether the input is isolated right now */
  static boolean isIsolated() {
    return saved != null;
  }

  /** Records the mouse position the suite set, kept while the input is isolated */
  static void pinMouse(double x, double y) {
    pinnedX = x;
    pinnedY = y;
  }

  /** Puts the pinned mouse position back, after vanilla read the OS cursor ({@code MouseHandler#resyncMousePosition}) */
  static void reapplyMouse(Minecraft mc) {
    if (saved != null && (mc.mouseHandler.xpos() != pinnedX || mc.mouseHandler.ypos() != pinnedY)) {
      setDouble(MOUSE_X, mc.mouseHandler, pinnedX);
      setDouble(MOUSE_Y, mc.mouseHandler, pinnedY);
    }
  }

  /** Sets the focus the game sees, as vanilla's focus event handler ({@code Window#onFocus}) does; the focus events are dropped while the input is isolated */
  static void setWindowFocused(Window window, boolean focused) {
    setField(WINDOW_FOCUSED, window, focused);
  }

  private static final Field WINDOW_FOCUSED = field(Window.class, "focused");
  private static final Field MOUSE_GRABBED = field(MouseHandler.class, "mouseGrabbed");
  static final Field MOUSE_X = field(MouseHandler.class, "xpos");
  static final Field MOUSE_Y = field(MouseHandler.class, "ypos");

  private static Field field(Class<?> owner, String name) {
    try {
      Field field = owner.getDeclaredField(name);
      field.setAccessible(true);
      return field;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException("uitest: " + owner.getSimpleName() + " has no field " + name, e);
    }
  }

  private static void setField(Field field, Object owner, boolean value) {
    try {
      field.setBoolean(owner, value);
    } catch (IllegalAccessException e) {
      throw new IllegalStateException("uitest: cannot set " + field, e);
    }
  }

  static void setDouble(Field field, Object owner, double value) {
    try {
      field.setDouble(owner, value);
    } catch (IllegalAccessException e) {
      throw new IllegalStateException("uitest: cannot set " + field, e);
    }
  }
}
