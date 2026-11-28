package slimeknights.mantle.registration;

import com.mojang.brigadier.arguments.ArgumentType;
import lombok.AccessLevel;
import lombok.NoArgsConstructor;
import net.minecraft.core.DefaultedRegistry;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.state.properties.WoodType;
import slimeknights.mantle.util.RegistryHelper;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;
import java.util.function.Supplier;

@NoArgsConstructor(access = AccessLevel.PRIVATE)
public class RegistrationHelper {
  /** Wood types registered through Mantle. 26.2: signs are block models, so these are no longer injected into a sign atlas */
  private static final List<WoodType> WOOD_TYPES = new ArrayList<>();

  /** Properties for a standard bucket item */
  public static final Item.Properties BUCKET_PROPS = new Item.Properties().craftRemainder(Items.BUCKET).stacksTo(1);

  /**
   * Used to mark injected registry objects, as despite being set to null they will be nonnull at runtime.
   * @param <T>  Class type
   * @return  Null, its a lie
   */
  @SuppressWarnings("ConstantConditions")
  public static <T> T injected() {
    return null;
  }

  /**
   * Gets a holder for a registry object
   * @param registry  Registry instance
   * @param entry     Entry to fetch holder
   * @param <T>       Registry type
   * @param <R>       Return type, typically but not strictly registry type
   * @return  Supplier for the given registry casted to the requested type
   */
  @SuppressWarnings("unchecked")  // we know the entry is the given type
  public static <T, R extends T> Supplier<R> getCastedHolder(DefaultedRegistry<T> registry, T entry) {
    Supplier<T> holder = RegistryHelper.getHolder(registry, entry);
    return () -> (R) holder.get();
  }

  // TODO PORT (later stage): NeoForge 1.21 removed MissingMappingsEvent / registry remapping entirely
  // (no MissingMappingsEvent.java in net.neoforged.neoforge.registries on the 1.21.x branch). There is
  // currently no direct replacement for remapping legacy registry IDs, so the handleMissingMappings(...)
  // helper that previously lived here has been removed. Any caller that relied on it must be updated
  // (or the remapping feature dropped) once a NeoForge replacement is chosen.

  /**
   * Registers a wood type with {@link WoodType#register(WoodType)}.
   * 26.2: signs are block models (blockstate + {@code block/<wood>_sign_rot_*} models + {@code textures/block/<wood>_sign.png}), the mod supplies
   * those assets; there is no sign atlas to inject the wood type into anymore.
   */
  public static void registerWoodType(WoodType type) {
    synchronized (WOOD_TYPES) {
      WOOD_TYPES.add(type);
      WoodType.register(type);
    }
  }

  /** Runs the given consumer for each wood type registered */
  public static void forEachWoodType(Consumer<WoodType> consumer) {
    WOOD_TYPES.forEach(consumer);
  }

  /** Casts the class type to make it a valid argument type */
  @SuppressWarnings("unchecked")
  public static <T extends ArgumentType<?>> Class<T> genericArgumentType(Class<? super T> type) {
    return (Class<T>) type;
  }
}
