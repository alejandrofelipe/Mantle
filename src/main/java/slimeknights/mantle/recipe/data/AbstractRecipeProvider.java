package slimeknights.mantle.recipe.data;

import net.minecraft.advancements.Advancement;
import net.minecraft.core.HolderGetter;
import net.minecraft.core.Registry;
import net.minecraft.data.recipes.RecipeOutput;
import net.minecraft.data.recipes.RecipeProvider;
import net.minecraft.data.worldgen.BootstrapContext;
import net.minecraft.resources.ResourceKey;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.crafting.Recipe;
import net.neoforged.neoforge.common.conditions.ICondition;
import org.jspecify.annotations.Nullable;

import java.util.Optional;

/**
 * Datagen adapter for recipe providers. 26.3: {@link RecipeProvider} is built from the recipe and advancement registry bootstraps
 * ({@code RecipeProvider.asBootstrap(factory)}, registered in {@code GatherDataRegistryEntriesEvent}) instead of a resolved
 * {@code HolderLookup.Provider} and a {@link RecipeOutput}. This base keeps the pre-26.3 protected surface so provider bodies stay:
 * {@link #registries} answers {@code lookupOrThrow} from the bootstrap context, {@link #buildRecipes(RecipeOutput)} receives the output
 * and {@link #itemLookup()} returns the item lookup used by the recipe helper interfaces.
 */
public abstract class AbstractRecipeProvider extends RecipeProvider {
  /** Registry lookups of the recipe bootstrap, replacing the {@code HolderLookup.Provider} field removed from {@link RecipeProvider} */
  protected final HolderGetter.Provider registries;

  protected AbstractRecipeProvider(BootstrapContext<Recipe<?>> recipes, BootstrapContext<Advancement> advancements) {
    this(recipes, advancements, null);
  }

  /**
   * @param defaultModId  Namespace for recipes saved without one, see NeoForge's {@link RecipeProvider} constructor
   * @param conditions    Conditions applied to every recipe
   */
  protected AbstractRecipeProvider(BootstrapContext<Recipe<?>> recipes, BootstrapContext<Advancement> advancements, @Nullable String defaultModId, ICondition... conditions) {
    super(recipes, advancements, defaultModId, conditions);
    this.registries = new HolderGetter.Provider() {
      @Override
      public <T> Optional<? extends HolderGetter<T>> lookup(ResourceKey<? extends Registry<? extends T>> key) {
        return Optional.of(recipes.lookup(key));
      }
    };
  }

  @Override
  protected final void buildRecipes() {
    buildRecipes(this.output);
  }

  /** Builds all recipes, mirroring the pre-1.21.4 {@code buildRecipes(RecipeOutput)} signature */
  protected abstract void buildRecipes(RecipeOutput consumer);

  /** Item registry lookup, required by the recipe and criterion builders */
  public HolderGetter<Item> itemLookup() {
    return this.items;
  }
}
