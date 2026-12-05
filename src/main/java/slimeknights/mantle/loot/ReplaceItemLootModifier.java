package slimeknights.mantle.loot;

import com.mojang.serialization.MapCodec;
import com.mojang.serialization.codecs.RecordCodecBuilder;
import it.unimi.dsi.fastutil.objects.ObjectArrayList;
import lombok.AccessLevel;
import lombok.RequiredArgsConstructor;
import net.minecraft.core.Holder;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.crafting.Ingredient;
import net.minecraft.world.level.storage.loot.LootContext;
import net.minecraft.world.level.storage.loot.functions.FunctionUserBuilder;
import net.minecraft.world.level.storage.loot.functions.LootItemFunction;
import net.minecraft.world.level.storage.loot.functions.LootItemFunctions;
import net.minecraft.world.level.storage.loot.predicates.LootItemCondition;
import net.neoforged.neoforge.common.loot.IGlobalLootModifier;
import net.neoforged.neoforge.common.loot.LootModifier;
import slimeknights.mantle.recipe.helper.ItemOutput;

import java.util.ArrayList;
import java.util.List;
import java.util.ListIterator;
import java.util.Optional;

/** Loot modifier to replace an item with another */
public class ReplaceItemLootModifier extends LootModifier {
  /** 26.3: rejects the 26.2 {@code conditions} / {@code functions} keys, see {@link LegacyLootKeys} */
  public static final MapCodec<ReplaceItemLootModifier> CODEC = LegacyLootKeys.rejecting(RecordCodecBuilder.mapCodec(inst -> codecStart(inst).and(
    inst.group(
      Ingredient.CODEC.fieldOf("original").forGetter(m -> m.original),
      ItemOutput.REQUIRED_STACK_CODEC.fieldOf("replacement").forGetter(m -> m.replacement),
      LootItemFunctions.CODEC.optionalFieldOf("modifier").forGetter(m -> m.modifier)
    )).apply(inst, ReplaceItemLootModifier::new)));

  /** Ingredient to test for the original item */
  private final Ingredient original;
  /** Item for the replacement */
  private final ItemOutput replacement;
  /** Function to apply to the replacement. 26.3: one optional {@code modifier} as in vanilla (was a {@code functions} list); several become a {@code sequence}. */
  private final Optional<Holder<LootItemFunction>> modifier;

  protected ReplaceItemLootModifier(Optional<Holder<LootItemCondition>> condition, int priority, Ingredient original, ItemOutput replacement, Optional<Holder<LootItemFunction>> modifier) {
    super(condition, priority);
    this.original = original;
    this.replacement = replacement;
    this.modifier = modifier;
  }

  /** Creates a builder to create a loot modifier */
  public static Builder builder(Ingredient original, ItemOutput replacement) {
    return new Builder(original, replacement);
  }

  @Override
  protected ObjectArrayList<ItemStack> doApply(ObjectArrayList<ItemStack> generatedLoot, LootContext context) {
    ListIterator<ItemStack> iterator = generatedLoot.listIterator();
    while (iterator.hasNext()) {
      ItemStack stack = iterator.next();
      if (original.test(stack)) {
        ItemStack replacement = this.replacement.get();
        ItemStack scaled = replacement.copyWithCount(replacement.getCount() * stack.getCount());
        iterator.set(modifier.isPresent() ? modifier.get().value().apply(scaled, context) : scaled);
      }
    }
    return generatedLoot;
  }

  @Override
  public MapCodec<? extends IGlobalLootModifier> codec() {
    return CODEC;
  }

  /** Logic to build this modifier for datagen */
  @RequiredArgsConstructor(access = AccessLevel.PRIVATE)
  public static class Builder extends AbstractLootModifierBuilder<Builder> {
    private final Ingredient input;
    private final ItemOutput replacement;
    private final List<Holder<LootItemFunction>> functions = new ArrayList<>();

    /**
     * Adds a loot function to the builder
     */
    public Builder addFunction(LootItemFunction function) {
      functions.add(Holder.direct(function));
      return this;
    }

    /** Builds the final modifier */
    public ReplaceItemLootModifier build() {
      return new ReplaceItemLootModifier(getCondition(), getPriority(), input, replacement, FunctionUserBuilder.buildFunction(List.copyOf(functions)));
    }
  }
}
