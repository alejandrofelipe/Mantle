package slimeknights.mantle.loot;

import lombok.RequiredArgsConstructor;
import net.minecraft.core.Holder;
import net.minecraft.world.level.storage.loot.predicates.ConditionUserBuilder;
import net.minecraft.world.level.storage.loot.predicates.LootItemCondition;
import net.neoforged.neoforge.common.data.GlobalLootModifierProvider;
import net.neoforged.neoforge.common.loot.IGlobalLootModifier;
import net.neoforged.neoforge.common.loot.LootModifier;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.function.BiFunction;

/** Base builder for a global loot modifier during datagen, intended to be used with {@link GlobalLootModifierProvider} */
public abstract class AbstractLootModifierBuilder<B extends AbstractLootModifierBuilder<B>> {
  private final List<Holder<LootItemCondition>> conditions = new ArrayList<>();
  private int priority = IGlobalLootModifier.DEFAULT_PRIORITY;

  /** Adds a condition to the builder */
  public B addCondition(LootItemCondition condition) {
    return addCondition(Holder.direct(condition));
  }

  /** Adds a condition to the builder, possibly a reference to a {@code predicate} registry entry */
  @SuppressWarnings("unchecked")
  public B addCondition(Holder<LootItemCondition> condition) {
    conditions.add(condition);
    return (B) this;
  }

  /**
   * Sets the priority of the modifier. 26.1: NeoForge applies the modifiers sorted by priority, highest first; modifiers of the same priority run
   * in no fixed order, since the {@code global_loot_modifiers.json} index that ordered them is gone.
   */
  @SuppressWarnings("unchecked")
  public B priority(int priority) {
    this.priority = priority;
    return (B) this;
  }

  /**
   * Gets the built condition. 26.3: a loot modifier holds one optional {@code condition} (NeoForge {@link LootModifier}); several conditions are
   * merged into an {@code all_of}, as vanilla's {@link ConditionUserBuilder#buildCondition(List)} does for pools and entries.
   */
  protected Optional<Holder<LootItemCondition>> getCondition() {
    return ConditionUserBuilder.buildCondition(List.copyOf(conditions));
  }

  /** Gets the priority, {@link IGlobalLootModifier#DEFAULT_PRIORITY} unless set */
  protected int getPriority() {
    return priority;
  }

  /** Generic builder for a modifier that just takes conditions and the priority */
  @RequiredArgsConstructor
  public static class GenericLootModifierBuilder<M extends LootModifier> extends AbstractLootModifierBuilder<GenericLootModifierBuilder<M>> {
    private final BiFunction<Optional<Holder<LootItemCondition>>,Integer,M> constructor;

    /** Builds the final instance */
    public M build() {
      return constructor.apply(getCondition(), getPriority());
    }
  }
}