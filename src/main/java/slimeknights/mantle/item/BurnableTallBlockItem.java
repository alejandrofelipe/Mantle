package slimeknights.mantle.item;

import net.minecraft.resources.ResourceKey;
import net.minecraft.world.item.DoubleHighBlockItem;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.storage.loot.providers.number.ints.ContextIntProvider;

/** Tall block item that burns in a furnace. 26.3: the {@code minecraft:cooking_fuel} component, see {@link BurnableBlockItem} */
public class BurnableTallBlockItem extends DoubleHighBlockItem {
  public BurnableTallBlockItem(Block blockIn, Properties builder, ResourceKey<ContextIntProvider> burnTime) {
    super(blockIn, builder.cookingFuel(burnTime));
  }

  /** @deprecated a constant burn time is no longer halved in blast furnaces and smokers, use {@link #BurnableTallBlockItem(Block, Properties, ResourceKey)} */
  @Deprecated
  public BurnableTallBlockItem(Block blockIn, Properties builder, int burnTime) {
    super(blockIn, BurnableBlockItem.constantFuel(builder, burnTime));
  }
}