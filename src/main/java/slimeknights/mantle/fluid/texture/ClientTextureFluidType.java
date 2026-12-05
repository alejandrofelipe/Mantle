package slimeknights.mantle.fluid.texture;

import lombok.RequiredArgsConstructor;
import net.minecraft.client.Camera;
import net.minecraft.client.Minecraft;
import net.minecraft.client.multiplayer.ClientLevel;
import net.minecraft.client.player.LocalPlayer;
import net.minecraft.client.renderer.block.FluidModel;
import net.minecraft.client.renderer.fog.FogData;
import net.minecraft.client.renderer.fog.environment.FogEnvironment;
import net.minecraft.client.renderer.state.level.PlayerRenderState;
import net.minecraft.client.resources.model.sprite.Material;
import net.minecraft.core.BlockPos;
import net.minecraft.resources.Identifier;
import net.minecraft.util.ARGB;
import net.neoforged.neoforge.client.extensions.common.IClientFluidTypeExtensions;
import net.neoforged.neoforge.client.fluid.FluidTintSource;
import net.neoforged.neoforge.fluids.FluidType;
import org.joml.Vector3f;
import org.joml.Vector4f;
import slimeknights.mantle.client.render.FluidRenderer;

import org.jspecify.annotations.Nullable;

/**
 * Implementation of {@link IClientFluidTypeExtensions} using {@link FluidTexture}.
 * <p>
 * 26.1: the still, flowing and overlay textures and the tint moved out of {@link IClientFluidTypeExtensions} into a {@link FluidModel},
 * which {@link MantleClientFluidTypes} registers for every fluid of the type from {@link #createFluidModel()}.
 */
@RequiredArgsConstructor
public class ClientTextureFluidType implements IClientFluidTypeExtensions {
  protected final FluidType type;
  private Vector3f fogColor;

  /**
   * Creates the fluid model for this type from its current {@link FluidTexture}: still, flowing and overlay textures, tinted by the texture color.
   * Called while the models bake, after the fluid textures of the reload are loaded.
   * Replaces the 1.21.11 {@code getStillTexture}, {@code getFlowingTexture}, {@code getOverlayTexture} and {@code getTintColor} overrides.
   */
  public FluidModel.Unbaked createFluidModel() {
    FluidTexture data = FluidTextureManager.getData(type);
    Identifier overlay = data.overlay();
    // the fluid model's render layer follows the textures' transparency, unless the fluid texture forces it translucent
    boolean translucent = data.forceTranslucent();
    return new FluidModel.Unbaked(new Material(data.still(), translucent), new Material(getWorldFlowingTexture(data.flowing()), translucent),
                                  overlay == null ? null : new Material(overlay, translucent), createTintSource());
  }

  /**
   * Gets the flowing texture of the fluid placed in the world
   * @param flowing  Flowing texture from the fluid texture, also used for fluid stacks
   */
  protected Identifier getWorldFlowingTexture(Identifier flowing) {
    return flowing;
  }

  /** Creates the tint for the fluid model, reading the color of the current fluid texture when the fluid is drawn */
  protected FluidTintSource createTintSource() {
    return state -> FluidTextureManager.getColor(type);
  }

  @Nullable
  @Override
  public Identifier getRenderOverlayTexture(Minecraft mc) {
    return FluidTextureManager.getCameraTexture(type);
  }

  /**
   * 26.3: the overlay is extracted into the player render state and submitted later ({@code renderOverlay} is gone): the camera texture is drawn by
   * a custom fluid overlay renderer, which replaces the water overlay like the 26.2 override did. No camera texture, no overlay, as before.
   */
  @Override
  public void extractOverlay(Minecraft mc, LocalPlayer player, PlayerRenderState state, BlockPos eyePos, float brightness) {
    FluidTexture data = FluidTextureManager.getData(type);
    Identifier camera = data.camera();
    if (camera != null) {
      float opacity = data.cameraOpacity();
      int color = data.color();
      state.customFluidOverlayRenderer = (playerState, cameraState, collector, poseStack, sprites, partialTick, hideGui) -> {
        FluidRenderer.submitCamera(mc, poseStack, collector, camera, opacity, color);
        return true;
      };
    }
  }

  @Override
  public void modifyFogColor(Camera camera, float partialTick, ClientLevel level, int renderDistance, float darkenWorldAmount, Vector4f fluidFogColor) {
    // nothing to do if fog color is white
    int fluidColor = FluidTextureManager.getData(type).fogColor();
    if (fluidColor != -1) {
      // cache the vector for fog color to reduce computation time
      if (fogColor == null) {
        fogColor = new Vector3f(ARGB.red(fluidColor) / 255f, ARGB.green(fluidColor) / 255f, ARGB.blue(fluidColor) / 255f);
      }
      // 26.1: the color is modified in place instead of returned
      fluidFogColor.x *= fogColor.x;
      fluidFogColor.y *= fogColor.y;
      fluidFogColor.z *= fogColor.z;
    }
  }

  @Override
  public void modifyFogRender(Camera camera, @Nullable FogEnvironment environment, float renderDistance, float partialTick, FogData fogData) {
    // 1.21.6: fog is a mutable FogData with separate environmental (spherical) and render distance (cylindrical) ranges, and no shape.
    // Our start/end map to the environmental range, like vanilla lava/water/powder snow. Only override when it would tighten the existing fog.
    FluidTexture data = FluidTextureManager.getData(type);
    if (!data.overrideFog()) {
      return;
    }
    fogData.environmentalStart = Math.min(data.fogStart(), fogData.environmentalStart);
    fogData.environmentalEnd = Math.min(data.fogEnd(), fogData.environmentalEnd);
    // vanilla fluid environments also end the sky and clouds at the environmental end, so they do not show through the fluid
    fogData.skyEnd = Math.min(fogData.skyEnd, fogData.environmentalEnd);
    fogData.cloudEnd = Math.min(fogData.cloudEnd, fogData.environmentalEnd);
  }
}
