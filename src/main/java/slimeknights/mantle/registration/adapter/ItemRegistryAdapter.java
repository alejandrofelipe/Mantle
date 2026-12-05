package slimeknights.mantle.registration.adapter;

import com.mojang.datafixers.util.Function3;
import net.minecraft.core.Direction;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.core.registries.Registries;
import net.minecraft.resources.ResourceKey;
import net.minecraft.world.entity.EntityType;
import net.minecraft.world.entity.Mob;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.BucketItem;
import net.minecraft.world.item.DoubleHighBlockItem;
import net.minecraft.world.item.HangingSignItem;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.Item.Properties;
import net.minecraft.world.item.StandingAndWallBlockItem;
import net.minecraft.world.item.SpawnEggItem;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.material.Fluid;
import net.minecraft.world.level.storage.loot.providers.number.ints.ContextIntProvider;
import net.minecraft.world.level.storage.loot.providers.number.ints.ContextIntProviders;
import net.minecraft.core.Registry;
import slimeknights.mantle.item.BlockTooltipItem;
import slimeknights.mantle.item.BurnableBlockItem;
import slimeknights.mantle.item.BurnableHangingSignItem;
import slimeknights.mantle.item.BurnableSignItem;
import slimeknights.mantle.item.BurnableTallBlockItem;
import slimeknights.mantle.item.TooltipItem;
import slimeknights.mantle.registration.RegistrationHelper;
import slimeknights.mantle.registration.object.BuildingBlockObject;
import slimeknights.mantle.registration.object.EnumObject;
import slimeknights.mantle.registration.object.FenceBuildingBlockObject;
import slimeknights.mantle.registration.object.WallBuildingBlockObject;
import slimeknights.mantle.registration.object.WoodBlockObject;

import org.jspecify.annotations.Nullable;
import java.util.Objects;
import java.util.function.BiFunction;
import java.util.function.Function;
import java.util.function.Supplier;

/**
 * Provides utility registration methods when registering itemblocks.
 */
@SuppressWarnings({"unused", "WeakerAccess", "UnusedReturnValue"})
public class ItemRegistryAdapter extends EnumRegistryAdapter<Item> {
  private final Item.Properties defaultProps;

  /**
   * Registers a new item registry adapter with default mod ID and item properties
   * @param registry  Item registry instance
   */
  public ItemRegistryAdapter(Registry<Item> registry) {
    this(registry, null);
  }

  /**
   * Registers a new item registry adapter with default mod ID
   * @param registry      Item registry instance
   * @param defaultProps  Default item properties
   */
  public ItemRegistryAdapter(Registry<Item> registry, Item.@Nullable Properties defaultProps) {
    super(registry);
    this.defaultProps = Objects.requireNonNullElseGet(defaultProps, Properties::new);
  }

  /**
   * Registers a new item registry adapter with a specific mod ID
   * @param registry      Item registry instance
   * @param modid         Mod ID override
   * @param defaultProps  Default item properties
   */
  public ItemRegistryAdapter(Registry<Item> registry, String modid, Item.@Nullable Properties defaultProps) {
    super(registry, modid);
    this.defaultProps = Objects.requireNonNullElseGet(defaultProps, Properties::new);
  }

  /* Item helpers */

  /**
   * Registers a generic tooltip item using the default props
   * @param name  Item name
   * @return  Registered item
   */
  public TooltipItem registerDefault(String name) {
    return register(defaultProps, name);
  }

  /**
   * Registers a generic tooltip item from the given props
   * @param props  Item properties
   * @param name   Item name
   * @return  Registered item
   */
  public TooltipItem register(Item.Properties props, String name) {
    return register(new TooltipItem(props), name);
  }

  /**
   * Registers an item with the default properties
   * @param constructor  Item constructor
   * @param name         Item name
   * @param <T>          Item type
   * @return  Registered item
   */
  public <T extends Item> T registerDefault(Function<Properties,T> constructor, String name) {
    return register(constructor.apply(defaultProps), name);
  }


  /* Standard block items */

  /** Registers a block item using the passed block as the name */
  protected  <I extends BlockItem> I register(I entry, Block name) {
    return this.register(entry, Objects.requireNonNull(BuiltInRegistries.BLOCK.getKey(name)));
  }

  /**
   * Registers a generic item block for a block.
   * If your block does not have its own item, just use this method to make it available as an item.
   * The item uses the same name as the block for registration.
   * The registered BlockItem has tooltip support by default, see {@link BlockTooltipItem}
   * It will be added to the creative itemgroup passed in in the constructor. If you want a different one, use the method with a ItemGroup parameter.
   *
   * @param block The block you want to have an item for
   * @return The registered item for the block
   */
  public BlockItem registerDefaultBlockItem(Block block) {
    return registerBlockItem(block, defaultProps);
  }

  /**
   * Registers a block item with default properties using the given constructor
   * @param block        Block instance
   * @param constructor  Constructor
   * @param <T>          Result block item type
   * @return  Registered block item
   */
  public <T extends BlockItem> T registerBlockItem(Block block, BiFunction<Block,Properties,T> constructor) {
    return register(constructor.apply(block, defaultProps), block);
  }

  /**
   * Same as the variant without ItemGroup, but registers it for the given itemgroup.
   * @param block  The block you want to have an item for
   * @param props  Item properties for the block
   */
  public BlockItem registerBlockItem(Block block, Item.Properties props) {
    return register(new BlockTooltipItem(block, props), block);
  }

  /**
   * Shortcut method to register your own BlockItem, registering with the same name as the block it represents.
   * @param blockItem Item block instance to register
   * @return Registered item block, should be the same as teh one passed in.
   */
  public <T extends BlockItem> T registerBlockItem(T blockItem) {
    return register(blockItem, blockItem.getBlock());
  }

  /* Block wrappers */

  /**
   * Registers block items for all entries in a building block object
   * @param object  Building block object instance
   */
  public void registerDefaultBlockItem(BuildingBlockObject object) {
    registerDefaultBlockItem(object.get());
    registerDefaultBlockItem(object.getSlab());
    registerDefaultBlockItem(object.getStairs());
  }

  /**
   * Registers block items for all entries in a wall building block object
   * @param object  Building block object instance
   */
  public void registerDefaultBlockItem(WallBuildingBlockObject object) {
    registerDefaultBlockItem((BuildingBlockObject)object);
    registerDefaultBlockItem(object.getWall());
  }

  /**
   * Registers block items for all entries in a fence building block object
   * @param object  Building block object instance
   */
  public void registerDefaultBlockItem(FenceBuildingBlockObject object) {
    registerDefaultBlockItem((BuildingBlockObject)object);
    registerDefaultBlockItem(object.getFence());
  }

  /**
   * Registers block items for all entries in a fence building block object
   * @param object  Building block object instance
   */
  public void registerDefaultBlockItem(WoodBlockObject object, boolean isBurnable) {
    // many of these are already burnable via tags, but simplier to set them all here
    BiFunction<? super Block, ResourceKey<ContextIntProvider>, ? extends BlockItem> burnableItem;
    Function<? super Block, ? extends BlockItem> burnableTallItem;
    Function3<Item.Properties, ? super Block, ? super Block, ? extends BlockItem> burnableSignItem;
    Function3<Item.Properties, ? super Block, ? super Block, ? extends BlockItem> burnableHangingSignItem;
    if (isBurnable) {
      // 26.3: fuel is a component on the properties, so each burnable item gets fresh properties (the shared defaults would keep the fuel)
      burnableItem     = (block, burnTime) -> new BurnableBlockItem(block, new Item.Properties(), burnTime);
      burnableTallItem = (block) -> new BurnableTallBlockItem(block, new Item.Properties(), ContextIntProviders.COOKING_TIME_WOOD_ITEMS_LARGE);
      burnableSignItem = (props, standing, wall) -> new BurnableSignItem(props, standing, wall, ContextIntProviders.COOKING_TIME_WOOD_ITEMS_LARGE);
      burnableHangingSignItem = (props, standing, wall) -> new BurnableHangingSignItem(props, standing, wall, ContextIntProviders.COOKING_TIME_WOOD_ITEMS_LARGE);
    } else {
      burnableItem = (block, burnTime) -> new BlockItem(block, defaultProps);
      burnableTallItem = (block) -> new DoubleHighBlockItem(block, defaultProps);
      burnableSignItem = (props, standing, wall) -> new StandingAndWallBlockItem(standing, wall, Direction.DOWN, props);
      burnableHangingSignItem = (props, ceiling, wall) -> new HangingSignItem(ceiling, wall, props);
    }

    // planks
    BlockItem planks = registerBlockItem(burnableItem.apply(object.get(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    registerBlockItem(burnableItem.apply(object.getSlab(), ContextIntProviders.COOKING_TIME_WOOD_SLABS));
    registerBlockItem(burnableItem.apply(object.getStairs(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    registerBlockItem(burnableItem.apply(object.getFence(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    // logs and wood
    registerBlockItem(burnableItem.apply(object.getLog(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    registerBlockItem(burnableItem.apply(object.getWood(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    registerBlockItem(burnableItem.apply(object.getStrippedLog(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    registerBlockItem(burnableItem.apply(object.getStrippedWood(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    // doors
    registerBlockItem(burnableTallItem.apply(object.getDoor()));
    registerBlockItem(burnableItem.apply(object.getTrapdoor(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    registerBlockItem(burnableItem.apply(object.getFenceGate(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    // redstone
    registerBlockItem(burnableItem.apply(object.getPressurePlate(), ContextIntProviders.COOKING_TIME_WOOD_BLOCKS));
    registerBlockItem(burnableItem.apply(object.getButton(), ContextIntProviders.COOKING_TIME_WOOD_ITEMS_EXTRA_SMALL));
    // sign
    registerBlockItem(burnableSignItem.apply(new Item.Properties().stacksTo(16).signText(), object.getSign(), object.getWallSign()));
    registerBlockItem(burnableHangingSignItem.apply(new Item.Properties().stacksTo(16).signText(), object.getHangingSign(), object.getWallHangingSign()));
  }

  /**
   * Registers block items for an enum object
   * @param enumObject  Enum object instance
   */
  public void registerDefaultBlockItem(EnumObject<?, ? extends Block> enumObject) {
    enumObject.values().forEach(this::registerDefaultBlockItem);
  }

  /**
   * Registers block items for an enum object
   * @param enumObject  Enum object instance
   * @param props       Item properties to use
   */
  public <B extends Block> void registerBlockItem(EnumObject<?, B> enumObject, Item.Properties props) {
    enumObject.values().forEach(block -> this.registerBlockItem(block, props));
  }

  /**
   * Registers block items for an enum object
   * @param enumObject  Enum object instance
   * @param blockItem   Block item constructor
   */
  public <B extends Block> void registerBlockItem(EnumObject<?, B> enumObject, Function<B,? extends BlockItem> blockItem) {
    enumObject.values().forEach(block -> this.registerBlockItem(blockItem.apply(block)));
  }


  /* Misc */

  /**
   * Registers the bucket for a fluid
   * @param fluid     Fluid supplier
   * @param baseName  Fluid name, unfortunately cannot be fetched from the fluid as it does not exist yet
   * @return  Bucket instance
   */
  public BucketItem registerBucket(Supplier<? extends Fluid> fluid, String baseName) {
    return register(new BucketItem(fluid.get(), RegistrationHelper.BUCKET_PROPS), baseName + "_bucket");
  }

  /**
   * Registers a spawn egg for the entity type, named {@code <baseName>_spawn_egg}.
   * Since 1.21.5 its look comes from its own item model and texture, there are no egg colors.
   * @param type       Entity type supplier
   * @param baseName   Entity name, as it may or may not be present in the entity type
   * @return  Spawn egg item instance
   */
  public SpawnEggItem registerSpawnEgg(Supplier<? extends EntityType<? extends Mob>> type, String baseName) {
    // 1.21.4 dropped DeferredSpawnEggItem and spawn-egg colors; 1.21.9 moved the entity type onto the ENTITY_DATA component (Properties#spawnEgg)
    return register(new SpawnEggItem(new Properties().spawnEgg(type.get()).setId(ResourceKey.create(Registries.ITEM, getResource(baseName + "_spawn_egg")))), baseName + "_spawn_egg");
  }

  /**
   * Registers a spawn egg for the entity type
   * @param type       Entity type supplier
   * @param primary    Ignored, spawn eggs have no colors since 1.21.5
   * @param secondary  Ignored, spawn eggs have no colors since 1.21.5
   * @param baseName   Entity name, as it may or may not be present in the entity type
   * @return  Spawn egg item instance
   * @deprecated the colors are unused since 1.21.5 (eggs have their own textures), use {@link #registerSpawnEgg(Supplier, String)}
   */
  @Deprecated(forRemoval = true)
  public SpawnEggItem registerSpawnEgg(Supplier<? extends EntityType<? extends Mob>> type, int primary, int secondary, String baseName) {
    return registerSpawnEgg(type, baseName);
  }
}
