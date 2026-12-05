package slimeknights.mantle.item;

import net.minecraft.core.Direction;
import net.minecraft.resources.ResourceKey;
import net.minecraft.world.item.StandingAndWallBlockItem;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.storage.loot.providers.number.ints.ContextIntProvider;

/**
 * Sign item that burns in a furnace.
 * 26.3: {@code SignItem} is gone; vanilla signs are a {@link StandingAndWallBlockItem} hanging down, whose properties carry
 * {@code Properties#signText()} (the sign block opens the editor on placement). Fuel: the {@code minecraft:cooking_fuel} component, see {@link BurnableBlockItem}.
 */
public class BurnableSignItem extends StandingAndWallBlockItem {
  public BurnableSignItem(Properties propertiesIn, Block floorBlockIn, Block wallBlockIn, ResourceKey<ContextIntProvider> burnTime) {
    super(floorBlockIn, wallBlockIn, Direction.DOWN, propertiesIn.cookingFuel(burnTime));
  }

  /** @deprecated a constant burn time is no longer halved in blast furnaces and smokers, use {@link #BurnableSignItem(Properties, Block, Block, ResourceKey)} */
  @Deprecated
  public BurnableSignItem(Properties propertiesIn, Block floorBlockIn, Block wallBlockIn, int burnTime) {
    super(floorBlockIn, wallBlockIn, Direction.DOWN, BurnableBlockItem.constantFuel(propertiesIn, burnTime));
  }
}