package slimeknights.mantle.client.uitest;

import net.minecraft.resources.Identifier;
import org.jspecify.annotations.Nullable;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;

/** Static scenario registry; consumers register during client setup when {@link #isActive()}. */
public final class UiTestScenarios {
  private static final List<UiTestScenario> SCENARIOS = new ArrayList<>();
  private static final Map<Identifier, Supplier<@Nullable String>> FINAL_CHECKS = new LinkedHashMap<>();
  private UiTestScenarios() {}

  /** True only when the suite was requested on the command line via -Dmantle.uitest=true (JVM system property, not an env var). */
  public static boolean isActive() {
    return Boolean.getBoolean("mantle.uitest");
  }

  public static synchronized void register(UiTestScenario scenario) {
    SCENARIOS.add(scenario);
  }

  /**
   * Registers a check the suite runs once after the last scenario, for problems no scenario can be blamed for (e.g. a failure logged while
   * no scenario was looking for it). The check returns null when fine, else the problem, which the suite records as {@code fail: <problem>}
   * under the id; a check that throws fails too. Nothing is recorded for a passing check, so it adds no result to a green run.
   */
  public static synchronized void registerFinalCheck(Identifier id, Supplier<@Nullable String> check) {
    FINAL_CHECKS.put(id, check);
  }

  static synchronized List<UiTestScenario> all() {
    return List.copyOf(SCENARIOS);
  }

  static synchronized Map<Identifier, Supplier<@Nullable String>> finalChecks() {
    return new LinkedHashMap<>(FINAL_CHECKS);
  }
}
