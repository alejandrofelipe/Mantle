package slimeknights.mantle.item;

import net.minecraft.core.component.DataComponents;
import net.minecraft.resources.ResourceKey;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.component.CookingFuel;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.storage.loot.providers.number.floats.ContextFloatProviders;
import net.minecraft.world.level.storage.loot.providers.number.floats.ResolvableFloat;
import net.minecraft.world.level.storage.loot.providers.number.ints.ContextIntProvider;
import net.minecraft.world.level.storage.loot.providers.number.ints.ResolvableInt;

/**
 * Block item that burns in a furnace.
 * 26.3: fuel is the {@code minecraft:cooking_fuel} component set on the properties (the {@code getBurnTime} override is gone). A burn time key
 * such as {@code ContextIntProviders.COOKING_TIME_WOOD_BLOCKS} also halves the time in blast furnaces and smokers, as before; a constant does not.
 * <p>
 * The constructors of this class, {@link BurnableTallBlockItem}, {@link BurnableSignItem} and {@link BurnableHangingSignItem} set the component on
 * the {@link Properties} passed in, which are mutable: an instance shared with another item makes that item burn too. Pass a fresh instance.
 */
public class BurnableBlockItem extends BlockItem {
  public BurnableBlockItem(Block blockIn, Properties builder, ResourceKey<ContextIntProvider> burnTime) {
    super(blockIn, builder.cookingFuel(burnTime));
  }

  /** @deprecated a constant burn time is no longer halved in blast furnaces and smokers, use {@link #BurnableBlockItem(Block, Properties, ResourceKey)} */
  @Deprecated
  public BurnableBlockItem(Block blockIn, Properties builder, int burnTime) {
    super(blockIn, constantFuel(builder, burnTime));
  }

  /** Sets a constant burn time on the given properties (mutated and returned), which unlike the vanilla burn time keys is the same in every furnace */
  public static Properties constantFuel(Properties properties, int burnTime) {
    return properties.component(DataComponents.COOKING_FUEL, new CookingFuel(new ResolvableInt.Constant(burnTime), ResolvableFloat.fromKey(ContextFloatProviders.COOKING_DEFAULT_SPEED_MULTIPLIER)));
  }
}