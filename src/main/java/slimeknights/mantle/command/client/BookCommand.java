package slimeknights.mantle.command.client;

import com.mojang.blaze3d.pipeline.RenderTarget;
import com.mojang.blaze3d.platform.Lighting;
import com.mojang.blaze3d.platform.NativeImage;
import com.mojang.blaze3d.platform.Window;
import com.mojang.blaze3d.systems.RenderSystem;
import com.mojang.renderpearl.api.textures.GpuTexture;
import com.mojang.blaze3d.vertex.PoseStack;
import com.mojang.brigadier.arguments.IntegerArgumentType;
import com.mojang.brigadier.arguments.StringArgumentType;
import com.mojang.brigadier.builder.LiteralArgumentBuilder;
import com.mojang.brigadier.context.CommandContext;
import net.minecraft.ChatFormatting;
import net.minecraft.client.Minecraft;
import net.minecraft.client.Screenshot;
import net.minecraft.client.gui.GuiGraphicsExtractor;
import net.minecraft.client.renderer.state.gui.GuiRenderState;
import net.minecraft.client.player.AbstractClientPlayer;
import net.minecraft.client.renderer.GameRenderer;
import net.minecraft.commands.CommandSourceStack;
import net.minecraft.commands.Commands;
import net.minecraft.commands.arguments.IdentifierArgument;
import net.minecraft.network.chat.Component;
import net.minecraft.resources.Identifier;
import net.minecraft.world.entity.player.Player;
import net.neoforged.fml.ModContainer;
import net.neoforged.fml.ModList;
import org.apache.commons.lang3.text.WordUtils;
import org.joml.Vector4f;
import org.joml.Vector4fc;
import slimeknights.mantle.Mantle;
import slimeknights.mantle.client.book.BookLoader;
import slimeknights.mantle.client.book.data.BookData;
import slimeknights.mantle.client.render.RenderTargetCapture;
import slimeknights.mantle.client.screen.book.BookScreen;
import slimeknights.mantle.command.GeneratePackHelper;
import slimeknights.mantle.command.MantleCommand;

import org.jspecify.annotations.Nullable;
import java.io.BufferedWriter;
import java.io.File;
import java.io.FileWriter;
import java.io.IOException;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Objects;

/** A command for different book operations, currently open and export_images */
public class BookCommand {
  private static final String BOOK_NOT_FOUND = "command.mantle.book_test.not_found";

  private static final String EXPORT_SUCCESS = "command.mantle.book.export.success";
  private static final String EXPORT_SUCCESS_HTML = "command.mantle.book.export.html.success";
  private static final String EXPORT_FAIL = "command.mantle.book.export.error_generic";
  private static final String EXPORT_FAIL_IO = "command.mantle.book.export.error_io";

  private static final String DEFAULT_BOOK_VERSION = "20";
  private static final String VERSION_FULL = "1.20";
  private static final int DEFAULT_SCALE = 2;
  /** Clear color for the export, transparent so the exported image keeps its alpha */
  private static final Vector4fc TRANSPARENT = new Vector4f(0.0F);

  /**
   * Registers this sub command with the root command
   * @param subCommand  Command builder
   */
  public static void register(LiteralArgumentBuilder<CommandSourceStack> subCommand) {
    subCommand.requires(source -> MantleCommand.hasPermission(source, MantleCommand.PERMISSION_GAME_COMMANDS) && source.getEntity() instanceof AbstractClientPlayer)
      .then(Commands.literal("open")
        .then(Commands.argument("id", IdentifierArgument.id()).suggests(MantleClientCommand.REGISTERED_BOOKS)
          .executes(BookCommand::openBook)))

      .then(Commands.literal("export_images")
        // mantle book export_images <domain> [version]
        .then(Commands.argument("domain", StringArgumentType.word()).suggests(MantleClientCommand.REGISTERED_BOOK_DOMAINS)
          .then(Commands.argument("scale", IntegerArgumentType.integer(1, 16))
            .executes(context -> exportDomainImages(context, IntegerArgumentType.getInteger(context, "scale"))))
          .executes(context -> exportDomainImages(context, DEFAULT_SCALE)))
        // mantle book export_images <domain> [version]
        .then(Commands.argument("id", IdentifierArgument.id()).suggests(MantleClientCommand.REGISTERED_BOOKS)
          .then(Commands.argument("scale", IntegerArgumentType.integer(1, 16))
            .executes(context -> exportImages(context, IntegerArgumentType.getInteger(context, "scale"))))
          .executes(context -> exportImages(context, DEFAULT_SCALE))))

      .then(Commands.literal("export_html")
        // mantle book export_html <domain> [version]
        .then(Commands.argument("domain", StringArgumentType.word()).suggests(MantleClientCommand.REGISTERED_BOOK_DOMAINS)
          .then(Commands.argument("version", StringArgumentType.word())
            .executes(context -> exportDomainHtml(context, StringArgumentType.getString(context, "version"))))
          .executes(context -> exportDomainHtml(context, DEFAULT_BOOK_VERSION)))
        // mantle book export_html <id> [version]
        .then(Commands.argument("id", IdentifierArgument.id()).suggests(MantleClientCommand.REGISTERED_BOOKS)
          .then(Commands.argument("version", StringArgumentType.word())
            .executes(context -> exportHTML(context, StringArgumentType.getString(context, "version"))))
          .executes(context -> exportHTML(context, DEFAULT_BOOK_VERSION))));
  }

  /**
   * Opens the specified book
   * @param context  Command context
   * @return  Integer return
   */
  private static int openBook(CommandContext<CommandSourceStack> context) {
    Identifier book = IdentifierArgument.getId(context, "id");

    BookData bookData = BookLoader.getBook(book);
    if(bookData != null) {
      // Delay execution to ensure chat window is closed
      Minecraft.getInstance().execute(() ->
        bookData.openGui(Component.literal("Book"), "", null, null)
      );
    } else {
      bookNotFound(book);
      return 1;
    }

    return 0;
  }

  /**
   * Renders all images in the book to files
   * @param context  Command context
   * @return  Integer return
   */
  private static int exportImages(CommandContext<CommandSourceStack> context, int scale) {
    Identifier book = IdentifierArgument.getId(context, "id");
    return doExport(book, scale, false, DEFAULT_BOOK_VERSION);
  }

  /**
   * Renders all images in the books in the given domain to files
   * @param context  Command context
   * @return  Integer return
   */
  private static int exportDomainImages(CommandContext<CommandSourceStack> context, int scale) {
    String domain = StringArgumentType.getString(context, "domain");
    for (Identifier book : BookLoader.getAllBooks()) {
      if (domain.equals(book.getNamespace())) {
        int code = doExport(book, scale, false, DEFAULT_BOOK_VERSION);
        if (code != 0) return code;
      }
    }
    return 0;
  }

  /**
   * Exports all pages in the book to HTML and png
   * @param context Command context
   * @return Integer return
   */
  private static int exportHTML(CommandContext<CommandSourceStack> context, String version) {
    Identifier book = IdentifierArgument.getId(context, "id");
    return doExport(book, 2, true, version);
  }

  /**
   * Exports all pages in all books to HTML and png
   * @param context Command context
   * @return Integer return
   */
  private static int exportDomainHtml(CommandContext<CommandSourceStack> context, String version) {
    String domain = StringArgumentType.getString(context, "domain");
    for (Identifier book : BookLoader.getAllBooks()) {
      if (domain.equals(book.getNamespace())) {
        int code = doExport(book, 2, true, version);
        if (code != 0) return code;
      }
    }
    return 0;
  }

  /**
   * Renders all images in the book to files
   * @param book  Book to export
   * @param scale  Scale to export at
   * @param html  Include HTML
   * @param version  version in each files header
   * @return  Integer return
   */
  private static int doExport(Identifier book, int scale, boolean html, String version) {
    BookData bookData = BookLoader.getBook(book);

    Path gameDirectory = Minecraft.getInstance().gameDirectory.toPath();
    // images go in screenshots
    Path screenshotDir = Paths.get(gameDirectory.toString(), Screenshot.SCREENSHOT_DIR, "mantle_book", book.getNamespace(), book.getPath());
    // html goes in root folder
    Path htmlDir = html ? Paths.get(gameDirectory.toString(), "mantle_book", book.getNamespace(), book.getPath().replace('_', '-')) : null;
    if (bookData != null) {
      // ensure outputs exist
      if (!screenshotDir.toFile().mkdirs() && !screenshotDir.toFile().exists()) {
        throw new RuntimeException(Component.translatable(EXPORT_FAIL_IO, screenshotDir.toString()).getString());
      }
      if (htmlDir != null && !htmlDir.toFile().mkdirs() && !htmlDir.toFile().exists()) {
        throw new RuntimeException(Component.translatable(EXPORT_FAIL_IO, htmlDir.toString()).getString());
      }

      int width = BookScreen.PAGE_WIDTH_UNSCALED * 2 * scale;
      int height = BookScreen.PAGE_HEIGHT_UNSCALED * scale;

      bookData.load();
      BookScreen screen = new BookScreen(Component.literal("Book"), bookData, "", null, null);
      // 1.21.11: init(Minecraft, int, int) became init(int, int); the screen takes the Minecraft instance in its constructor
      screen.init(width / scale, height / scale);
      screen.drawArrows = false;
      screen.mouseInput = false;
      screen.drawText = !html;
      screen.enableAnimations = false;
      screen.drawScreenBackground = false;

      // 1.21.5: render targets can no longer be bound for writing; GUI render types always draw into the main target.
      // Resize the main target to the export size for the duration of the export, and restore the window size after.
      // 1.21.8: GuiGraphicsExtractor only records render states, the game's GuiRenderer draws them into the main target. It takes the projection, scissor
      // and picture-in-picture resolution from the window, so the window framebuffer size and GUI scale are swapped to the export ones too.
      Minecraft minecraft = Minecraft.getInstance();
      GameRenderer gameRenderer = minecraft.gameRenderer;
      Window window = minecraft.getWindow();
      int windowWidth = window.getWidth();
      int windowHeight = window.getHeight();
      int windowGuiScale = window.getGuiScale();
      RenderTarget target = minecraft.gameRenderer.mainRenderTarget();

      // swap inside the try so a failure partway (e.g. running out of memory resizing at a large scale) still restores the window
      try {
        window.setWidth(width);
        window.setHeight(height);
        window.setGuiScale(scale);
        target.resize(width, height);

        String bookKey = book.getPath() + "_" + version;
        // title goes export title -> regular title -> path
        String exportTitle = bookData.appearance.exportTitle;
        if (exportTitle.isEmpty()) {
          exportTitle = bookData.appearance.title;
          if (exportTitle.isEmpty()) {
            exportTitle = WordUtils.capitalize(book.getPath().replace('_', ' '));
          }
        }

        // fetch mod display name if possible
        ModContainer mod = ModList.get().getModContainerById(book.getNamespace()).orElse(null);
        String modName = mod == null ? book.getNamespace() : mod.getModInfo().getDisplayName();

        do {
          // clear to transparent so the exported image keeps its alpha
          // 26.2: depth is reverse-Z (far = 0), so the depth clear uses the game's default clear value instead of 1.0
          GpuTexture depth = target.getDepthTexture();
          if (depth != null) {
            RenderSystem.getDevice().createCommandEncoder().clearColorAndDepthTextures(Objects.requireNonNull(target.getColorTexture()), TRANSPARENT, depth, RenderSystem.DEFAULT_DEPTH_CLEAR_VALUE);
          } else {
            RenderSystem.getDevice().createCommandEncoder().clearColorTexture(Objects.requireNonNull(target.getColorTexture()), TRANSPARENT);
          }

          screen.tick();

          // PORT 1.21.5: the export used to force blendFuncSeparate(SRC_ALPHA, ONE_MINUS_SRC_ALPHA, ONE, ONE) so alpha accumulates
          // onto the transparent background; blending now comes from the GUI pipelines (BlendFunction.TRANSLUCENT, alpha ONE,
          // ONE_MINUS_SRC_ALPHA), which still composites alpha correctly but can leave overlapping translucent pixels slightly
          // more transparent than before. Check an exported page if transparency looks off.

          int page = screen.getPage_();
          // draw text on the cover; we just want it as an image
          if (html) {
            screen.drawText = page < 0;
          }

          // mirror the GUI part of GameRenderer#render: record the screen into the game's GUI state, then draw it with the game's GUI renderer
          gameRenderer.lighting().setupFor(Lighting.Entry.ITEMS_3D);
          GuiRenderState renderState = gameRenderer.gameRenderState().guiRenderState;
          renderState.reset();
          // 1.21.11: GuiGraphicsExtractor tracks the mouse for text hover effects; -1/-1 lies outside the export so nothing is hovered
          GuiGraphicsExtractor graphics = new GuiGraphicsExtractor(minecraft, renderState, -1, -1);
          // the book content is drawn in extractBackground, which Screen#extractRenderState no longer runs (since 1.21.6 the game calls
          // it separately); drawScreenBackground is off, so it only draws the book
          screen.extractBackground(graphics, 0, 0, 0);
          screen.extractRenderState(graphics, 0, 0, 0);
          // render resets the state once drawn
          gameRenderer.guiRenderer.render();
          // each page is a frame for the GUI renderer, so animated items in the item atlas redraw for the next page
          gameRenderer.guiRenderer.endFrame();

          try (NativeImage image = RenderTargetCapture.capture(target, true)) {
            String pageFormat = page < 0 ? "cover" :  (html ? "clean_" : "page_") + page;
            Path path = Paths.get(screenshotDir.toString(), pageFormat + ".png");

            if (page == -1) { // the cover is half the width
              try (NativeImage scaled = new NativeImage(image.format(), width / 2, height, false)) {
                image.copyRect(scaled, image.getWidth() / 2 - width / 4, 0, 0, 0,
                  width / 2, height, false, false);
                scaled.writeToFile(path);
              } catch (Exception e) {
                Mantle.logger.error("Failed to save screenshot", e);
                throw new RuntimeException(Component.translatable(EXPORT_FAIL).getString());
              }
            } else {
              image.writeToFile(path);
            }
          } catch (Exception e) {
            Mantle.logger.error("Failed to save screenshot", e);
            throw new RuntimeException(Component.translatable(EXPORT_FAIL).getString());
          }

          if (html) {
            File file = Paths.get(htmlDir.toString(), page < 0 ? "index.html" : "page-" + page + ".html").toFile();
            try (BufferedWriter writer = new BufferedWriter(new FileWriter(file))) {
              writer.write(page < 0 ? screen.coverToHtml(bookKey, exportTitle, VERSION_FULL, modName) : screen.pageToHtml(bookKey, exportTitle, VERSION_FULL, modName));
            } catch (IOException e) {
              Mantle.logger.error("Failed to export HTML", e);
              throw new RuntimeException(Component.translatable(EXPORT_FAIL).getString());
            }
          }
        } while (screen.nextPage());

        // add gallery page
        if (html) {
          File file = Paths.get(htmlDir.toString(), "gallery.html").toFile();
          try (BufferedWriter writer = new BufferedWriter(new FileWriter(file))) {
            writer.write(galleryHtml(bookKey, exportTitle, modName));
          } catch (IOException e) {
            Mantle.logger.error("Failed to export HTML", e);
            throw new RuntimeException(Component.translatable(EXPORT_FAIL).getString());
          }
        }
      } finally {
        // drop anything recorded by a page that failed to draw, the next frame starts from a clean state anyways
        gameRenderer.gameRenderState().guiRenderState.reset();
        // restore the window and main target size, the next frame redraws its contents
        window.setWidth(windowWidth);
        window.setHeight(windowHeight);
        window.setGuiScale(windowGuiScale);
        target.resize(windowWidth, windowHeight);
      }
    } else {
      bookNotFound(book);
      return 1;
    }

    sendFileMessage(screenshotDir, htmlDir);
    return 0;
  }


  /** Creates the gallery HTML page */
  private static String galleryHtml(String bookName, String title, String mod) {
    return "---\n" +
      "layout: book-gallery\n" +
      "title: " + title + " (" + VERSION_FULL + ") - Gallery" + '\n' +
      "breadcrumb: Gallery\n" +
      "description: Gallery of all pages for " + title + " from " + mod + " in Minecraft " + VERSION_FULL + ".\n" +
      "book: " + bookName + '\n' +
      "link_prefix: ../\n" +
      "link_suffix: /gallery\n" +
      "---\n\n";
  }

  /** Send a message to the player linking the directory */
  private static void sendFileMessage(Path screenshotDir, @Nullable Path htmlDir) {
    Player player = Minecraft.getInstance().player;
    if (player != null) {
      Component fileComponent = GeneratePackHelper.getOutputComponent(screenshotDir);
      if (htmlDir != null) {
        player.sendSystemMessage(Component.translatable(EXPORT_SUCCESS_HTML, fileComponent, GeneratePackHelper.getOutputComponent(htmlDir)));
      } else {
        player.sendSystemMessage(Component.translatable(EXPORT_SUCCESS, fileComponent));
      }
    }
  }

  public static void bookNotFound(Identifier book) {
    Player player = Minecraft.getInstance().player;
    if (player != null) {
      player.sendSystemMessage(Component.translatable(BOOK_NOT_FOUND, book.toString()).withStyle(ChatFormatting.RED));
    }
  }
}
