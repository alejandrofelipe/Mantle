package slimeknights.mantle.client.uitest;

import com.google.gson.GsonBuilder;
import com.mojang.blaze3d.platform.NativeImage;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.screens.AccessibilityOnboardingScreen;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.client.tutorial.TutorialSteps;
import net.neoforged.neoforge.client.event.ClientTickEvent;
import net.neoforged.neoforge.common.NeoForge;
import org.apache.commons.io.FileUtils;
import slimeknights.mantle.Mantle;
import slimeknights.mantle.client.render.RenderTargetCapture;

import java.io.File;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Client-tick state machine driving registered {@link UiTestScenario}s:
 * waits for the quick-play world, then per scenario prepare -> open -> capture -> close,
 * finally writes uitest-results.json and stops the client. Active only with -Dmantle.uitest=true.
 */
public class UiTestSuite {
  private enum Phase { WAIT_WORLD, PREPARE_SETTLE, SETTLE, FINISH }

  /** Ticks with a player present before the suite starts (world/chunk warmup). */
  private static final int WORLD_WARMUP_TICKS = 100;
  /** Per-scenario hard ceiling; overruns record a fail and move on. */
  private static final int SCENARIO_TIMEOUT_TICKS = 20 * 60;
  /** Ticks a due capture waits for a frame rendered without the progress bar. */
  private static final int CLEAN_FRAME_TICKS = 10;
  /** Whole-suite ceiling; overruns finish (and report) whatever ran. */
  private static final int SUITE_TIMEOUT_TICKS = 20 * 60 * 10;

  private final Map<String, String> results = new LinkedHashMap<>();
  private Phase phase = Phase.WAIT_WORLD;
  private boolean finished = false;
  private int phaseTicks = 0;
  private int scenarioTicks = 0;
  private int suiteTicks = 0;
  /** Whether the first-launch accessibility onboarding screen was seen (logged once) */
  private boolean onboardingSkipped = false;
  /** Ticks of the current modifier key hold, and of all holds, see {@link #trackModifier} */
  private int heldTicks = 0;
  private int modifierTicks = 0;
  private int index = 0;
  private List<UiTestScenario> scenarios;
  private File outputDir;

  public static void init() {
    NeoForge.EVENT_BUS.addListener(new UiTestSuite()::onClientTick);
    // OS mouse and keyboard input can't reach the game while the suite runs, restored in finish()
    UiTestInput.isolate(Minecraft.getInstance());
    UiTestProgress.init();
    UiTestScenarios.register(new UiTestSelfChecks.InputIsolationScenario());
    UiTestScenarios.register(new UiTestSelfChecks.ProgressHiddenScenario());
    Mantle.logger.info("uitest: suite armed; {} scenario(s) registered so far (registry is snapshotted at world load)",
      UiTestScenarios.all().size());
  }

  private void onClientTick(ClientTickEvent.Post event) {
    if (finished) {
      return; // client is stopping; ignore the few catch-up ticks the dying frame still delivers
    }
    Minecraft mc = Minecraft.getInstance();
    // Keep the framebuffer clean for captures: every in-world tick drop any queued/visible toasts
    // (e.g. the movement tutorial) and command feedback in chat (the scenarios' /tp). Doing this here
    // rather than inside capture() matters — a toast rendered on the previous frame would otherwise
    // still be on screen when the screenshot is taken.
    if (mc.level != null) {
      mc.getToastManager().clear();
      if (mc.gui != null) { // gui can be null very early in startup
        mc.gui.getChat().clearMessages(false);
      }
    }
    suiteTicks++;
    // Shift, Ctrl and Alt are polled from the GLFW key state (Screen#hasShiftDown...), out of reach of the input isolation: while one is
    // held over the window the scenario clock stops, so a scenario neither opens nor captures with it (the suite timeout still runs)
    boolean held = (phase == Phase.PREPARE_SETTLE || phase == Phase.SETTLE) && (Screen.hasShiftDown() || Screen.hasControlDown() || Screen.hasAltDown());
    trackModifier(held);
    if (!held) {
      phaseTicks++;
      scenarioTicks++;
    }
    if (suiteTicks > SUITE_TIMEOUT_TICKS && phase != Phase.FINISH) {
      results.put("suite", suiteTimeoutResult(modifierTicks));
      enter(Phase.FINISH);
    } else if (held) {
      if (phase == Phase.SETTLE) {
        phaseTicks = heldPhaseTicks(phaseTicks, current().settleTicks());
      }
      // the bar on the held frames makes the capture wait for a frame rendered after the release (UiTestProgress#lastFrameClean)
      UiTestProgress.setHidden(false);
      return;
    }

    switch (phase) {
      case WAIT_WORLD -> {
        if (mc.level != null && mc.player != null && mc.screen == null) {
          if (phaseTicks >= WORLD_WARMUP_TICKS) {
            mc.getTutorial().setStep(TutorialSteps.NONE); // stop the movement tutorial toast at the source (also clears the active step)
            scenarios = filtered(UiTestScenarios.all());
            outputDir = new File(mc.gameDirectory, "uitest-screenshots");
            try {
              FileUtils.deleteDirectory(outputDir);
            } catch (Exception ignored) {}
            outputDir.mkdirs();
            startScenario(mc);
          }
        } else {
          phaseTicks = 0; // only count ticks while actually in-world at the title-free screen
          // a fresh run dir (options.txt without onboardAccessibility:false) opens the first-launch accessibility screen
          // before quick play; its Continue button is onClose(): mark onboarding finished and go on to the world, closing the screen in the same call
          if (mc.screen instanceof AccessibilityOnboardingScreen onboardingScreen) {
            if (!onboardingSkipped) {
              onboardingSkipped = true;
              Mantle.logger.info("uitest: skipping the first-launch accessibility onboarding screen");
            }
            onboardingScreen.onClose();
          }
        }
      }
      case PREPARE_SETTLE -> {
        if (scenarioTimedOut(mc)) return;
        if (phaseTicks >= current().prepareSettleTicks()) {
          if (runGuarded(mc, "open", () -> current().open(new UiTestContext(mc)))) {
            enter(Phase.SETTLE);
          }
        }
      }
      case SETTLE -> {
        if (scenarioTimedOut(mc)) return;
        int settle = current().settleTicks();
        // the progress bar is hidden from the tick before; wait for a frame rendered without it (several ticks can run per frame),
        // past the wait the capture itself fails if the bar is still on the frame
        if (phaseTicks >= settle && (UiTestProgress.lastFrameClean() || phaseTicks >= settle + CLEAN_FRAME_TICKS)) {
          capture(mc);
        }
      }
      case FINISH -> finish(mc);
    }
    if (!finished) {
      // hide the bar for the frames before a capture: the scenarios read the captured frame again in close()
      UiTestProgress.setHidden(phase == Phase.SETTLE && phaseTicks >= current().settleTicks() - 1);
    }
  }

  /**
   * Applies the optional {@code -Dmantle.uitest.only=<tokens>} filter: keeps scenarios whose id path
   * contains any of the comma-separated (substring) tokens, so {@code station_} keeps every
   * {@code station_*} scenario. Unset/blank runs everything (default). An empty result is logged and
   * lets the suite finish gracefully rather than crash.
   */
  private static List<UiTestScenario> filtered(List<UiTestScenario> all) {
    String only = System.getProperty("mantle.uitest.only");
    if (only == null || only.isBlank()) {
      return all;
    }
    List<String> tokens = Arrays.stream(only.split(","))
      .map(String::trim).filter(s -> !s.isEmpty()).toList();
    List<UiTestScenario> kept = all.stream()
      .filter(s -> tokens.stream().anyMatch(t -> s.id().getPath().contains(t)))
      .toList();
    Mantle.logger.info("uitest: filtered to {} of {} scenario(s) via mantle.uitest.only={}",
      kept.size(), all.size(), only);
    if (kept.isEmpty()) {
      Mantle.logger.warn("uitest: mantle.uitest.only={} matched no scenarios; the suite will finish immediately", only);
    }
    return kept;
  }

  /** Logs a modifier key hold once when it starts and once when it ends, and counts the held ticks for the suite timeout */
  private void trackModifier(boolean held) {
    if (held) {
      if (heldTicks == 0) {
        Mantle.logger.warn("uitest: Shift, Ctrl or Alt is held over the window; {} waits until it is released", current().id());
      }
      heldTicks++;
      modifierTicks++;
    } else if (heldTicks > 0) {
      Mantle.logger.info("uitest: modifier key released after {} tick(s)", heldTicks);
      heldTicks = 0;
    }
  }

  /**
   * Phase ticks in SETTLE after a tick with a modifier key held, which doesn't advance them: back to {@code settle - 1} at most, the tick
   * before the capture, so the capture comes again only after the release and, as the held frames show the progress bar, on a frame
   * rendered after it.
   */
  static int heldPhaseTicks(int phaseTicks, int settleTicks) {
    return Math.min(phaseTicks, settleTicks - 1);
  }

  /** The {@code suite} result of a suite timeout, naming the ticks a modifier key held the scenarios back */
  static String suiteTimeoutResult(int modifierTicks) {
    return "fail: suite timeout" + (modifierTicks > 0 ? " (Shift, Ctrl or Alt was held over the window for " + modifierTicks + " tick(s), pausing the scenarios)" : "");
  }

  private UiTestScenario current() {
    return scenarios.get(index);
  }

  private void startScenario(Minecraft mc) {
    if (scenarios.isEmpty() || index >= scenarios.size()) {
      enter(Phase.FINISH);
      return;
    }
    scenarioTicks = 0;
    Mantle.logger.info("uitest: [{}/{}] {}", index + 1, scenarios.size(), current().id());
    UiTestProgress.update(index, scenarios.size(), current().id().toString());
    // each scenario starts with the cursor centered, where vanilla put it when grabbing and releasing it before OS input was isolated
    new UiTestContext(mc).centerMouse();
    if (runGuarded(mc, "prepare", () -> current().prepare(new UiTestContext(mc)))) {
      enter(Phase.PREPARE_SETTLE);
    }
  }

  private void capture(Minecraft mc) {
    if (!runGuarded(mc, "capture", () -> {
      // fails if the frame still shows the progress bar (scenario close() reads in this same tick see this frame too)
      UiTestProgress.checkCapture();
      // 1.21.5: Screenshot.takeScreenshot reads back asynchronously (callback on a later frame); capture synchronously so the
      // PNG is on disk before the scenario closes, and so the final scenario's file exists before finish() stops the client
      NativeImage image = RenderTargetCapture.capture(mc.getMainRenderTarget(), false);
      try (image) {
        image.writeToFile(new File(outputDir, current().id().getPath() + ".png"));
      } catch (IOException e) {
        throw new UncheckedIOException(e);
      }
      results.putIfAbsent(current().id().toString(), "ok");
    })) {
      return;
    }
    if (!runGuarded(mc, "close", () -> current().close(new UiTestContext(mc)))) {
      return;
    }
    index++;
    startScenario(mc);
  }

  /**
   * Runs a scenario phase, converting any throwable into a fail result and advancing to the next scenario.
   * Returns false when it failed (and already advanced) so the caller can bail out instead of also advancing
   * or acting on the now-stale {@link #current()} scenario.
   */
  private boolean runGuarded(Minecraft mc, String stage, Runnable work) {
    try {
      work.run();
      return true;
    } catch (Throwable t) {
      Mantle.logger.error("uitest: {} failed during {}", current().id(), stage, t);
      results.put(current().id().toString(), "fail: " + stage + ": " + t);
      index++;
      startScenario(mc);
      return false;
    }
  }

  private boolean scenarioTimedOut(Minecraft mc) {
    if (scenarioTicks > SCENARIO_TIMEOUT_TICKS) {
      results.put(current().id().toString(), "fail: timeout");
      index++;
      startScenario(mc);
      return true;
    }
    return false;
  }

  private void enter(Phase next) {
    phase = next;
    phaseTicks = 0;
  }

  private void finish(Minecraft mc) {
    try {
      File resultFile = new File(mc.gameDirectory, "uitest-results.json");
      Files.writeString(resultFile.toPath(),
        new GsonBuilder().setPrettyPrinting().create().toJson(results), StandardCharsets.UTF_8);
      Mantle.logger.info("uitest: done — {} result(s) written to {}", results.size(), resultFile);
    } catch (Exception e) {
      Mantle.logger.error("uitest: failed to write results", e);
    }
    // every way out of the suite (done, suite timeout) ends here
    UiTestInput.restore(mc);
    UiTestProgress.stop(mc);
    finished = true;
    mc.stop();
  }
}
