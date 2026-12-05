package slimeknights.mantle.recipe.data;

import net.minecraft.advancements.Advancement;
import net.minecraft.core.Holder;
import net.minecraft.core.HolderGetter;
import net.minecraft.core.HolderLookup;
import net.minecraft.core.Registry;
import net.minecraft.data.recipes.RecipeOutput;
import net.minecraft.resources.ResourceKey;

import java.util.Optional;
import java.util.stream.Stream;

/**
 * Recipe output wrapping another one, forwarding everything but {@code accept}.
 * 26.3: {@link RecipeOutput} is a {@code BootstrapContextAccess} (registry lookups of the recipe bootstrap) and {@code includeRootAdvancement}
 * is gone, so a wrapper has to forward the lookups too.
 */
public interface DelegatingRecipeOutput extends RecipeOutput {
  /** Wrapped output */
  RecipeOutput delegate();

  @Override
  default Advancement.Builder advancement() {
    return delegate().advancement();
  }

  @Override
  default <S> HolderGetter<S> lookup(ResourceKey<? extends Registry<? extends S>> key) {
    return delegate().lookup(key);
  }

  @Deprecated
  @Override
  default <S> Stream<Holder.Reference<S>> listContextElements(ResourceKey<? extends Registry<? extends S>> key) {
    return delegate().listContextElements(key);
  }

  @Override
  default <S> Optional<HolderLookup<S>> holderLookup(ResourceKey<? extends Registry<? extends S>> key) {
    return delegate().holderLookup(key);
  }
}