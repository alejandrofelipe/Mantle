package slimeknights.mantle;

import net.minecraft.util.Util;
import net.minecraft.commands.synchronization.ArgumentTypeInfos;
import net.minecraft.core.HolderLookup;
import net.minecraft.core.Registry;
import net.minecraft.core.registries.Registries;
import net.minecraft.data.PackOutput;
import net.minecraft.network.chat.Component;
import net.minecraft.network.chat.MutableComponent;
import net.minecraft.resources.ResourceKey;
import net.minecraft.resources.Identifier;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.entity.BlockEntityType;
import net.neoforged.api.distmarker.Dist;
import net.neoforged.neoforge.common.NeoForge;
import net.neoforged.neoforge.capabilities.RegisterCapabilitiesEvent;
import net.neoforged.neoforge.data.event.GatherDataEvent;
import net.neoforged.neoforge.event.entity.player.PlayerInteractEvent;
import net.neoforged.neoforge.network.event.RegisterPayloadHandlersEvent;
import net.neoforged.bus.api.EventPriority;
import net.neoforged.bus.api.IEventBus;
import net.neoforged.fml.ModContainer;
import net.neoforged.fml.common.Mod;
import net.neoforged.fml.config.ModConfig;
import net.neoforged.fml.event.lifecycle.FMLCommonSetupEvent;
import net.neoforged.fml.loading.FMLEnvironment;
import net.neoforged.neoforge.registries.RegisterEvent;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;
import slimeknights.mantle.block.entity.MantleHangingSignBlockEntity;
import slimeknights.mantle.block.entity.MantleSignBlockEntity;
import slimeknights.mantle.client.ClientEvents;
import slimeknights.mantle.command.MantleCommand;
import slimeknights.mantle.command.argument.ResourceOrTagKeyArgument;
import slimeknights.mantle.config.Config;
import slimeknights.mantle.data.DatagenCacheKeeper;
import slimeknights.mantle.data.predicate.block.BlockPredicate;
import slimeknights.mantle.data.predicate.block.BlockPropertiesPredicate;
import slimeknights.mantle.data.predicate.damage.DamageSourcePredicate;
import slimeknights.mantle.data.predicate.damage.DamageTypePredicate;
import slimeknights.mantle.data.predicate.damage.SourceAttackerPredicate;
import slimeknights.mantle.data.predicate.damage.SourceMessagePredicate;
import slimeknights.mantle.data.predicate.entity.BlockAtEntityPredicate;
import slimeknights.mantle.data.predicate.entity.HasEnchantmentEntityPredicate;
import slimeknights.mantle.data.predicate.entity.HasMobEffectPredicate;
import slimeknights.mantle.data.predicate.entity.LivingEntityPredicate;
import slimeknights.mantle.data.predicate.entity.MobTypePredicate;
import slimeknights.mantle.data.predicate.fluid.FluidPredicate;
import slimeknights.mantle.data.predicate.fluid.FluidTypePredicate;
import slimeknights.mantle.data.predicate.item.ItemPredicate;
import slimeknights.mantle.datagen.MantleBlockTagProvider;
import slimeknights.mantle.datagen.MantleFluidTagProvider;
import slimeknights.mantle.datagen.MantleFluidTooltipProvider;
import slimeknights.mantle.datagen.MantleFluidTransferProvider;
import slimeknights.mantle.datagen.MantleMenuTagProvider;
import slimeknights.mantle.datagen.MantleTags;
import slimeknights.mantle.fluid.transfer.EmptyFluidContainerTransfer;
import slimeknights.mantle.fluid.transfer.EmptyPotionTransfer;
import slimeknights.mantle.fluid.transfer.FillFluidContainerTransfer;
import slimeknights.mantle.fluid.transfer.FillFluidWithNBTTransfer;
import slimeknights.mantle.fluid.transfer.FluidContainerTransferManager;
import slimeknights.mantle.item.LecternBookItem;
import slimeknights.mantle.loot.LootTableInjector;
import slimeknights.mantle.loot.MantleLoot;
import slimeknights.mantle.network.MantleNetwork;
import slimeknights.mantle.recipe.MantleRecipes;
import slimeknights.mantle.recipe.condition.MantleConditions;
import slimeknights.mantle.recipe.helper.TagPreference;
import slimeknights.mantle.recipe.ingredient.MantleIngredients;
import slimeknights.mantle.registration.MantleRegistrations;
import slimeknights.mantle.registration.RegistrationHelper;
import slimeknights.mantle.registration.adapter.BlockEntityTypeRegistryAdapter;
import slimeknights.mantle.util.OffhandCooldownTracker;
import slimeknights.mantle.util.RetexturedHelper;

import java.util.Set;
import java.util.concurrent.CompletableFuture;

/**
 * Mantle
 *
 * Central mod object for Mantle
 *
 * @author Sunstrike <sun@sunstrike.io>
 */
@Mod(Mantle.modId)
public class Mantle {
  public static final String modId = "mantle";
  public static final Logger logger = LogManager.getLogger("Mantle");
  /** Namespace for common tags, migrated from "forge" to the "c" standard on 1.21 */
  public static final String COMMON = "c";

  /* Instance of this mod, used for grabbing prototype fields */
  public static Mantle instance;

  public Mantle(IEventBus bus, ModContainer container) {
    instance = this;

    // config (was ModLoadingContext in Forge; now registered on the mod container)
    container.registerConfig(ModConfig.Type.CLIENT, Config.CLIENT_SPEC);
    // 26.3: SERVER is now SYNCED, so the file is mantle-synced.toml (mantle-server.toml is no longer read)
    container.registerConfig(ModConfig.Type.SYNCED, Config.SERVER_SPEC);

    FluidContainerTransferManager.INSTANCE.init();
    MantleTags.init();
    // Populate the in-memory GSON-dispatch loaders (fluid-container transfers + predicates) synchronously
    // during construction so they are available for datagen, which runs before commonSetup's enqueueWork.
    registerLoadables();

    // mod-bus lifecycle listeners
    bus.addListener(EventPriority.NORMAL, false, FMLCommonSetupEvent.class, this::commonSetup);
    bus.addListener(EventPriority.NORMAL, false, RegisterCapabilitiesEvent.class, this::registerCapabilities);
    // 1.21.4: GatherDataEvent split into nested Server/Client events (one fired per side); register a listener for each
    bus.addListener(EventPriority.NORMAL, false, GatherDataEvent.Server.class, this::gatherDataServer);
    bus.addListener(EventPriority.NORMAL, false, GatherDataEvent.Client.class, this::gatherDataClient);
    // both runs write to one folder, keep the other run's outputs (after every provider is registered)
    bus.addListener(EventPriority.LOWEST, false, GatherDataEvent.Server.class, DatagenCacheKeeper::keepOtherRunOutputs);
    bus.addListener(EventPriority.LOWEST, false, GatherDataEvent.Client.class, DatagenCacheKeeper::keepOtherRunOutputs);
    bus.addListener(EventPriority.NORMAL, false, RegisterEvent.class, this::register);

    // network payloads (replaces the old commonSetup MantleNetwork.registerPackets())
    bus.addListener(RegisterPayloadHandlersEvent.class, MantleNetwork::registerPayloads);

    // deferred registers: each .register(bus) attaches its internal handlers to the mod bus
    MantleConditions.init(bus);            // data load condition codecs (tag_empty/tag_filled/tag_combination_filled)
    MantleIngredients.init(bus);           // custom ingredient types (potion/potion_display/fluid_container)
    MantleRecipes.init(bus);               // recipe serializers (crafting + cooking)
    MantleLoot.init(bus);                  // loot conditions/functions/entries + global loot modifiers
    RetexturedHelper.COMPONENTS.register(bus); // data component for the retextured-block texture id

    // game-bus listeners
    NeoForge.EVENT_BUS.addListener(EventPriority.NORMAL, false, PlayerInteractEvent.RightClickBlock.class, LecternBookItem::interactWithBlock);

    if (FMLEnvironment.getDist() == Dist.CLIENT) {
      ClientEvents.onConstruct();
    }
  }

  private void registerCapabilities(RegisterCapabilitiesEvent event) {
    // entity capability: per-player offhand cooldown tracker (registered for EntityType.PLAYER)
    OffhandCooldownTracker.register(event);
    // NOTE (item Fluid.ITEM caps): ContainerFoodItem.FluidContainerFoodItem and ConstantFluidContainerWrapper
    // expose fluid handlers, but Mantle itself instantiates no concrete fluid-container item, so there is nothing to
    // register here. Downstream mods (e.g. Tinkers) register their own items via
    // event.registerItem(Capabilities.Fluid.ITEM, (stack, access) -> new ConstantFluidContainerWrapper(fluid, access), item).
    // NOTE (block-entity item handler): InventoryBlockEntity is abstract and Mantle registers no concrete BlockEntityType
    // for it, so there is no Capabilities.Item.BLOCK registration to perform here; subclasses register
    // InventoryBlockEntity#getItemHandler(Direction). The sign block entity types (MantleRegistrations.SIGN/HANGING_SIGN)
    // expose no handlers either.
  }

  private void commonSetup(final FMLCommonSetupEvent event) {
    MantleCommand.init();
    OffhandCooldownTracker.init();
    TagPreference.init();
    LootTableInjector.init();
  }

  /**
   * Registers all in-memory GSON-dispatch loaders (predicates, fluid-container transfers). These are plain mutable
   * registries rather than game registries, so they are populated once during common setup. Previously these lived in
   * the {@code Registries.RECIPE_SERIALIZER} branch of the Forge {@code RegisterEvent}; Forge's
   * {@code CraftingHelper.register(...)} ingredient/condition registrations from that branch are now handled by the
   * {@link MantleConditions} and {@link MantleIngredients} deferred registers wired in the constructor.
   */
  private void registerLoadables() {
    // fluid container transfer
    FluidContainerTransferManager.TRANSFER_LOADERS.registerDeserializer(EmptyFluidContainerTransfer.ID, EmptyFluidContainerTransfer.DESERIALIZER);
    FluidContainerTransferManager.TRANSFER_LOADERS.registerDeserializer(FillFluidContainerTransfer.ID, FillFluidContainerTransfer.DESERIALIZER);
    FluidContainerTransferManager.TRANSFER_LOADERS.registerDeserializer(FillFluidWithNBTTransfer.ID, FillFluidWithNBTTransfer.DESERIALIZER);
    FluidContainerTransferManager.TRANSFER_LOADERS.registerDeserializer(EmptyPotionTransfer.ID, EmptyPotionTransfer.DESERIALIZER);

    // predicates
    // block predicates
    BlockPredicate.LOADER.register(getResource("requires_tool"), BlockPredicate.REQUIRES_TOOL.getLoader());
    BlockPredicate.LOADER.register(getResource("blocks_motion"), BlockPredicate.BLOCKS_MOTION.getLoader());
    BlockPredicate.LOADER.register(getResource("can_be_replaced"), BlockPredicate.CAN_BE_REPLACED.getLoader());
    BlockPredicate.LOADER.register(getResource("block_properties"), BlockPropertiesPredicate.LOADER);

    // item predicates
    ItemPredicate.LOADER.register(getResource("has_container"), ItemPredicate.HAS_CONTAINER.getLoader());
    ItemPredicate.LOADER.register(getResource("may_have_transfer"), ItemPredicate.MAY_HAVE_TRANSFER.getLoader());

    // fluid predicates
    FluidPredicate.LOADER.register(getResource("fluid_type"), FluidTypePredicate.LOADER);
    FluidPredicate.LOADER.register(getResource("is_source"), FluidPredicate.SOURCE.getLoader());
    FluidPredicate.LOADER.register(getResource("has_bucket"), FluidPredicate.HAS_BUCKET.getLoader());
    FluidPredicate.LOADER.register(getResource("lighter_than_air"), FluidPredicate.LIGHTER_THAN_AIR.getLoader());

    // entity predicates
    // simple
    LivingEntityPredicate.LOADER.register(getResource("fire_immune"), LivingEntityPredicate.FIRE_IMMUNE.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("can_freeze"), LivingEntityPredicate.CAN_FREEZE.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("water_sensitive"), LivingEntityPredicate.WATER_SENSITIVE.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("on_fire"), LivingEntityPredicate.ON_FIRE.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("is_freezing"), LivingEntityPredicate.IS_FREEZING.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("is_in_powdered_snow"), LivingEntityPredicate.IS_IN_POWDERED_SNOW.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("on_ground"), LivingEntityPredicate.ON_GROUND.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("crouching"), LivingEntityPredicate.CROUCHING.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("sprinting"), LivingEntityPredicate.SPRINTING.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("blocking"), LivingEntityPredicate.BLOCKING.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("elytra_flying"), LivingEntityPredicate.ELYTRA_FLYING.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("has_effect"), HasMobEffectPredicate.LOADER);
    LivingEntityPredicate.LOADER.register(getResource("block_at_entity"), BlockAtEntityPredicate.LOADER);
    LivingEntityPredicate.LOADER.register(getResource("eyes_in_water"), LivingEntityPredicate.EYES_IN_WATER.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("feet_in_water"), LivingEntityPredicate.FEET_IN_WATER.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("underwater"), LivingEntityPredicate.UNDERWATER.getLoader());
    LivingEntityPredicate.LOADER.register(getResource("raining_at"), LivingEntityPredicate.RAINING.getLoader());
    // property
    // 1.21: MobType was removed; MobTypePredicate now matches an entity type tag (e.g. minecraft:undead) instead
    LivingEntityPredicate.LOADER.register(getResource("mob_type"), MobTypePredicate.LOADER);
    LivingEntityPredicate.LOADER.register(getResource("has_enchantment"), HasEnchantmentEntityPredicate.LOADER);

    // damage predicates
    // simple
    DamageSourcePredicate.LOADER.register(getResource("has_entity"), DamageSourcePredicate.HAS_ENTITY.getLoader());
    DamageSourcePredicate.LOADER.register(getResource("is_indirect"), DamageSourcePredicate.IS_INDIRECT.getLoader());
    DamageSourcePredicate.LOADER.register(getResource("can_protect"), DamageSourcePredicate.CAN_PROTECT.getLoader());
    // fields
    DamageSourcePredicate.LOADER.register(getResource("damage_type"), DamageTypePredicate.LOADER);
    DamageSourcePredicate.LOADER.register(getResource("message"), SourceMessagePredicate.LOADER);
    DamageSourcePredicate.LOADER.register(getResource("attacker"), SourceAttackerPredicate.LOADER);
  }

  /** Vanilla/NeoForge {@link RegisterEvent} handler for registries Mantle still populates imperatively. */
  private void register(RegisterEvent event) {
    ResourceKey<?> key = event.getRegistryKey();
    if (key == Registries.BLOCK_ENTITY_TYPE) {
      Registry<BlockEntityType<?>> registry = event.getRegistry(Registries.BLOCK_ENTITY_TYPE);
      if (registry != null) {
        BlockEntityTypeRegistryAdapter adapter = new BlockEntityTypeRegistryAdapter(registry, modId);
        Set<Block> signs = MantleSignBlockEntity.buildSignBlocks();
        if (!signs.isEmpty()) {
          // capture the registered type and assign the @ObjectHolder-replacement field (was injected by Forge)
          MantleRegistrations.SIGN = adapter.register(MantleSignBlockEntity::new, signs, "sign");
        }
        signs = MantleHangingSignBlockEntity.buildSignBlocks();
        if (!signs.isEmpty()) {
          MantleRegistrations.HANGING_SIGN = adapter.register(MantleHangingSignBlockEntity::new, signs, "hanging_sign");
        }
      }
    }
    else if (key == Registries.COMMAND_ARGUMENT_TYPE) {
      // ForgeRegistries.COMMAND_ARGUMENT_TYPES is gone; register through RegisterEvent against the vanilla registry key
      ResourceOrTagKeyArgument.Info<?> info = new ResourceOrTagKeyArgument.Info<>();
      event.register(Registries.COMMAND_ARGUMENT_TYPE, getResource("resource_or_tag_key"), () -> info);
      ArgumentTypeInfos.registerByClass(RegistrationHelper.genericArgumentType(ResourceOrTagKeyArgument.class), info);
    }
    // global loot modifiers are now a DeferredRegister (MantleLoot.init), no longer registered here
  }

  /** Server-side data providers (tags, fluid-container transfers). ExistingFileHelper was removed in 1.21.4. */
  private void gatherDataServer(final GatherDataEvent.Server event) {
    PackOutput packOutput = event.getGenerator().getPackOutput();
    CompletableFuture<HolderLookup.Provider> lookupProvider = event.getWorldLookupProvider();
    event.addProvider(new MantleBlockTagProvider(packOutput, lookupProvider));
    event.addProvider(new MantleFluidTagProvider(packOutput, lookupProvider));
    event.addProvider(new MantleMenuTagProvider(packOutput, lookupProvider));
    event.addProvider(new MantleFluidTransferProvider(packOutput, lookupProvider));
  }

  /** Client-side (asset) data providers (fluid tooltips). */
  private void gatherDataClient(final GatherDataEvent.Client event) {
    PackOutput packOutput = event.getGenerator().getPackOutput();
    event.addProvider(new MantleFluidTooltipProvider(packOutput));
  }

  /**
   * Gets a resource location for Mantle
   * @param name  Name
   * @return  Resource location instance
   */
  public static Identifier getResource(String name) {
    return Identifier.fromNamespaceAndPath(modId, name);
  }

  /**
   * Gets a resource location for the common namespace. Was "forge" on 1.20, is "c" on 1.21.
   * @param name  Name
   * @return  Resource location instance
   */
  public static Identifier commonResource(String name) {
    return Identifier.fromNamespaceAndPath(COMMON, name);
  }

  /**
   * Makes a translation key for the given name
   * @param base  Base name, such as "block" or "gui"
   * @param name  Object name
   * @return  Translation key
   */
  public static String makeDescriptionId(String base, String name) {
    return Util.makeDescriptionId(base, getResource(name));
  }

  /**
   * Makes a translation text component for the given name
   * @param base  Base name, such as "block" or "gui"
   * @param name  Object name
   * @return  Translation key
   */
  public static MutableComponent makeComponent(String base, String name) {
    return Component.translatable(makeDescriptionId(base, name));
  }

  /**
   * Makes a translation text component for the given name
   * @param base  Base name, such as "block" or "gui"
   * @param name  Object name
   * @param args  Additional arguments to format strings
   * @return  Translation key
   */
  public static MutableComponent makeComponent(String base, String name, Object... args) {
    return Component.translatable(makeDescriptionId(base, name), args);
  }
}
