package slimeknights.mantle.block;

import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.RotatedPillarBlock;

import java.util.function.Supplier;

/**
 * Log block that can be stripped.
 * 26.3: axes strip through the {@code minecraft:axe} block transformer, which NeoForge extends from the {@code neoforge:transformables} block
 * data map; {@code ItemAbilities.AXE_STRIP} and the axe call to {@code getToolModifiedState} are gone. The block can no longer strip itself:
 * the mod's datagen writes {@code Transformable.stripping(log, getStripped())} for each log and wood.
 */
public class StrippableLogBlock extends RotatedPillarBlock {
  private final Supplier<? extends Block> stripped;
  public StrippableLogBlock(Supplier<? extends Block> stripped, Properties properties) {
    super(properties);
    this.stripped = stripped;
  }

  /** Block this log turns into when stripped, for the {@code neoforge:transformables} data map */
  public Block getStripped() {
    return stripped.get();
  }
}