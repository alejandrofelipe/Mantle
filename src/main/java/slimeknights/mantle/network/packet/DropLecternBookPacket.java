package slimeknights.mantle.network.packet;

import net.minecraft.util.Prediction;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.network.RegistryFriendlyByteBuf;
import net.minecraft.network.codec.StreamCodec;
import net.minecraft.network.protocol.common.custom.CustomPacketPayload;
import net.minecraft.resources.Identifier;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.block.LecternBlock;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.entity.LecternBlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.redstone.ExperimentalRedstoneUtils;
import net.neoforged.neoforge.network.handling.IPayloadContext;
import slimeknights.mantle.Mantle;

/**
 * Packet to drop the book as item from lectern
 */
public record DropLecternBookPacket(BlockPos pos) implements IThreadsafePacket {
  public static final CustomPacketPayload.Type<DropLecternBookPacket> TYPE = new CustomPacketPayload.Type<>(Identifier.fromNamespaceAndPath(Mantle.modId, "drop_lectern_book"));
  public static final StreamCodec<RegistryFriendlyByteBuf, DropLecternBookPacket> STREAM_CODEC = StreamCodec.composite(
    BlockPos.STREAM_CODEC, DropLecternBookPacket::pos,
    DropLecternBookPacket::new);

  @Override
  public CustomPacketPayload.Type<DropLecternBookPacket> type() {
    return TYPE;
  }

  @SuppressWarnings("deprecation")
  @Override
  public void handleThreadsafe(IPayloadContext context) {
    if (!(context.player() instanceof ServerPlayer player)) {
      return;
    }

    ServerLevel world = player.level();
    if(!world.hasChunkAt(pos)) {
      return;
    }

    BlockState state = world.getBlockState(pos);

    if(state.getBlock() instanceof LecternBlock && state.getValue(LecternBlock.HAS_BOOK)) {
      BlockEntity te = world.getBlockEntity(pos);
      if(te instanceof LecternBlockEntity lecternTe) {
        ItemStack book = lecternTe.getBook().copy();
        if(!book.isEmpty()) {
          if(!player.addItem(book)) {
            // as before, no toss event: the old three-argument drop was LivingEntity's
            player.dropWithoutEvent(book, false, Prediction.SERVER_ONLY);
          }

          lecternTe.clearContent();

          // fix lectern state
          world.setBlock(pos, state.setValue(LecternBlock.POWERED, false).setValue(LecternBlock.HAS_BOOK, false), 3);
          // 1.21.5: updateNeighborsAt takes a redstone orientation, computed the same way as LecternBlock#updateBelow
          world.updateNeighborsAt(pos.below(), state.getBlock(), ExperimentalRedstoneUtils.initialOrientation(world, state.getValue(LecternBlock.FACING).getOpposite(), Direction.UP));
        }
      }
    }
  }
}
