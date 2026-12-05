package slimeknights.mantle.loot;

import com.mojang.datafixers.util.Pair;
import com.mojang.serialization.Codec;
import com.mojang.serialization.DataResult;
import com.mojang.serialization.DynamicOps;
import com.mojang.serialization.MapCodec;
import com.mojang.serialization.MapLike;
import com.mojang.serialization.RecordBuilder;
import org.jspecify.annotations.Nullable;

import java.util.List;
import java.util.stream.Stream;

/**
 * 26.3 renamed the loot keys: a list of {@code conditions} became one optional {@code condition} (several in {@code minecraft:all_of}) and a list of
 * {@code functions} one optional {@code modifier} (several in {@code minecraft:sequence}). Optional-field codecs ignore unknown keys, so a file
 * written for 26.2 would still load with its conditions and functions dropped, making the drops unconditional. Mantle's loot formats reject the old
 * keys instead, with a message naming the new one.
 */
public final class LegacyLootKeys {
  private LegacyLootKeys() {}

  /** Problem with a map holding a 26.2 key, null if it holds none */
  static @Nullable String problem(String key) {
    return switch (key) {
      case "conditions" -> "'conditions' is the 26.2 loot key, ignored since 26.3: use 'condition' (one condition, several in minecraft:all_of)";
      case "functions" -> "'functions' is the 26.2 loot key, ignored since 26.3: use 'modifier' (one function, several in minecraft:sequence)";
      default -> null;
    };
  }

  private static final List<String> KEYS = List.of("conditions", "functions");

  /** First 26.2 key in the map, null if none */
  private static <T> @Nullable String findInMap(MapLike<T> map) {
    for (String key : KEYS) {
      if (map.get(key) != null) {
        return problem(key);
      }
    }
    return null;
  }

  /** First 26.2 key in a loot entry or the entries nested in its {@code children}, null if none */
  static <T> @Nullable String findInEntry(DynamicOps<T> ops, T input) {
    MapLike<T> map = ops.getMap(input).result().orElse(null);
    if (map == null) {
      return null;
    }
    String problem = findInMap(map);
    if (problem != null) {
      return problem;
    }
    T children = map.get("children");
    if (children != null) {
      Stream<T> stream = ops.getStream(children).result().orElse(Stream.empty());
      for (T child : (Iterable<T>) stream::iterator) {
        problem = findInEntry(ops, child);
        if (problem != null) {
          return "children: " + problem;
        }
      }
    }
    return null;
  }

  /** Wraps a loot modifier codec to reject the 26.2 keys at its top level */
  public static <A> MapCodec<A> rejecting(MapCodec<A> codec) {
    return new MapCodec<>() {
      @Override
      public <T> Stream<T> keys(DynamicOps<T> ops) {
        return codec.keys(ops);
      }

      @Override
      public <T> DataResult<A> decode(DynamicOps<T> ops, MapLike<T> input) {
        String problem = findInMap(input);
        return problem != null ? DataResult.error(() -> problem) : codec.decode(ops, input);
      }

      @Override
      public <T> RecordBuilder<T> encode(A input, DynamicOps<T> ops, RecordBuilder<T> prefix) {
        return codec.encode(input, ops, prefix);
      }

      @Override
      public String toString() {
        return "LegacyLootKeys[" + codec + "]";
      }
    };
  }

  /** Wraps a loot entry codec to reject the 26.2 keys in the entry and in its nested {@code children} */
  public static <A> Codec<A> rejectingEntry(Codec<A> codec) {
    return new Codec<>() {
      @Override
      public <T> DataResult<Pair<A, T>> decode(DynamicOps<T> ops, T input) {
        String problem = findInEntry(ops, input);
        return problem != null ? DataResult.error(() -> problem) : codec.decode(ops, input);
      }

      @Override
      public <T> DataResult<T> encode(A input, DynamicOps<T> ops, T prefix) {
        return codec.encode(input, ops, prefix);
      }

      @Override
      public String toString() {
        return "LegacyLootKeys[" + codec + "]";
      }
    };
  }
}
