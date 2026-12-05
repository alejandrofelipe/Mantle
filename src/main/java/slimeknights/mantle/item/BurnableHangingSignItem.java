package slimeknights.mantle.item;

import net.minecraft.resources.ResourceKey;
import net.minecraft.world.item.HangingSignItem;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.storage.loot.providers.number.ints.ContextIntProvider;

/** Hanging sign item that burns in a furnace. 26.3: the {@code minecraft:cooking_fuel} component, see {@link BurnableBlockItem} */
public class BurnableHangingSignItem extends HangingSignItem {
  public BurnableHangingSignItem(Properties propertiesIn, Block hangingBlock, Block wallBlock, ResourceKey<ContextIntProvider> burnTime) {
    super(hangingBlock, wallBlock, propertiesIn.cookingFuel(burnTime));
  }

  /** @deprecated a constant burn time is no longer halved in blast furnaces and smokers, use {@link #BurnableHangingSignItem(Properties, Block, Block, ResourceKey)} */
  @Deprecated
  public BurnableHangingSignItem(Properties propertiesIn, Block hangingBlock, Block wallBlock, int burnTime) {
    super(hangingBlock, wallBlock, BurnableBlockItem.constantFuel(propertiesIn, burnTime));
  }
}