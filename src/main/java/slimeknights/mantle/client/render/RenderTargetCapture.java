package slimeknights.mantle.client.render;

import com.mojang.renderpearl.api.GpuFormat;
import com.mojang.renderpearl.api.buffers.GpuBuffer;
import com.mojang.renderpearl.api.commands.GpuFence;
import com.mojang.renderpearl.api.buffers.GpuBufferSlice;
import com.mojang.blaze3d.pipeline.RenderTarget;
import com.mojang.blaze3d.platform.NativeImage;
import com.mojang.renderpearl.api.commands.CommandEncoder;
import com.mojang.renderpearl.api.device.GpuDevice;
import com.mojang.blaze3d.systems.RenderSystem;
import com.mojang.renderpearl.api.textures.GpuTexture;
import net.minecraft.client.Minecraft;
import org.lwjgl.opengl.GL;
import org.lwjgl.opengl.GL32C;
import org.lwjgl.opengl.GL44;
import org.lwjgl.opengl.GLCapabilities;

import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;

/**
 * Synchronous replacement for {@link net.minecraft.client.Screenshot#takeScreenshot(RenderTarget, java.util.function.Consumer)}.
 * 1.21.5+: vanilla reads the framebuffer back asynchronously, handing the image to a callback once a GPU fence passes on a later
 * frame, and forces every pixel opaque. Callers that must have the image right away (book export, uitest captures) use this instead.
 */
public class RenderTargetCapture {
  /** Upper bound on waiting for the GPU copy, so a lost fence fails the capture instead of hanging the client. */
  private static final long FENCE_TIMEOUT_NANOS = TimeUnit.SECONDS.toNanos(10);
  private static final long FENCE_POLL_NANOS = TimeUnit.MILLISECONDS.toNanos(100);
  /** {@link com.mojang.renderpearl.api.device.DeviceInfo#backendName()} of the OpenGL backend */
  private static final String OPENGL = "OpenGL";

  private RenderTargetCapture() {}

  /**
   * Reads the color texture of the given target into a new image, flipped so the top row comes first.
   * Must be called on the render thread, outside a render pass; on backends other than OpenGL also between frames (see {@link #requireBetweenFrames}).
   * @param target     Render target to read
   * @param keepAlpha  If true, keeps the alpha channel as rendered; if false, forces every pixel opaque like vanilla screenshots
   * @return  Image with the target contents, caller is responsible for closing it
   */
  public static NativeImage capture(RenderTarget target, boolean keepAlpha) {
    RenderSystem.assertOnRenderThread();
    return capture(target, keepAlpha, RenderSystem.getDevice(), () -> Minecraft.getInstance().windowSurface().isAcquired());
  }

  /**
   * {@link #capture(RenderTarget, boolean)} with the device and the window surface state passed in, so a unit test can check that the
   * between-frames precondition runs before anything touches the target or the device.
   */
  static NativeImage capture(RenderTarget target, boolean keepAlpha, GpuDevice device, BooleanSupplier surfaceAcquired) {
    String backend = device.getDeviceInfo().backendName();
    // before anything is recorded: failing later would leave the copy recorded into the frame and close its buffer with the copy pending
    requireBetweenFrames(backend, surfaceAcquired);
    GpuTexture texture = target.getColorTexture();
    if (texture == null) {
      throw new IllegalStateException("Tried to capture an incomplete framebuffer");
    }
    int width = target.width;
    int height = target.height;
    // the copy below reads each pixel as a 4 byte little-endian int, i.e. ABGR for RGBA8 bytes (26.2: TextureFormat -> GpuFormat,
    // which has 4 byte formats in other channel orders too, so pin the exact format instead of the pixel size)
    if (texture.getFormat() != GpuFormat.RGBA8_UNORM) {
      throw new IllegalStateException("Can only capture RGBA8_UNORM framebuffers, got format " + texture.getFormat());
    }
    int pixelSize = GpuFormat.RGBA8_UNORM.blockSize();
    int alphaMask = keepAlpha ? 0 : 0xFF000000;
    CommandEncoder encoder = device.createCommandEncoder();
    try (GpuBuffer buffer = device.createBuffer(() -> "Mantle capture buffer", GpuBuffer.USAGE_COPY_DST | GpuBuffer.USAGE_MAP_READ, width * height * pixelSize)) {
      encoder.copyTextureToBuffer(texture, buffer, 0, () -> {}, 0);
      if (OPENGL.equals(backend)) {
        // the copy only queues a read into the buffer, and mapping does not wait for it: with GL_ARB_buffer_storage the buffer is
        // persistently mapped at creation and GpuBuffer#map just slices that pointer. Reading right away returns whatever the driver
        // left in that memory (often the previous capture, or black), so block until the GPU passes a fence placed after the copy
        awaitGpu();
      } else {
        // 26.2 Vulkan: commands are recorded into the current submit and its fence can only be waited on once submitted. Captures run
        // between frames (client tick, commands), where the previous frame is already submitted, so submit the copy on its own
        awaitSubmit(encoder);
      }
      try (GpuBufferSlice.MappedView view = buffer.map(true, false)) {
        NativeImage image = new NativeImage(width, height, false);
        try {
          for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++) {
              int abgr = view.data().getInt((x + y * width) * pixelSize);
              // GL rows start at the bottom
              image.setPixelABGR(x, height - y - 1, abgr | alphaMask);
            }
          }
          return image;
        } catch (RuntimeException | Error e) {
          // caller only owns the image once it is returned
          image.close();
          throw e;
        }
      }
    }
  }

  /**
   * Fails a capture inside a frame on any backend but OpenGL: there the copy is submitted on its own ({@link #awaitSubmit}), which inside a
   * frame (window surface acquired, between {@code acquireNextTexture} and {@code present}) would submit half a frame. Between frames is fine,
   * as {@code Minecraft#runTick} runs the client tick before {@code renderFrame} acquires the window surface. OpenGL waits on its own sync
   * ({@link #awaitGpu}), anywhere.
   * @param backend          {@link com.mojang.renderpearl.api.device.DeviceInfo#backendName()}
   * @param surfaceAcquired  Whether the window surface is acquired, only asked off OpenGL
   */
  static void requireBetweenFrames(String backend, BooleanSupplier surfaceAcquired) {
    if (!OPENGL.equals(backend) && surfaceAcquired.getAsBoolean()) {
      throw new IllegalStateException("Cannot capture a render target on " + backend
                                      + " inside a frame (window surface acquired); capture between frames, e.g. from a client tick");
    }
  }

  /**
   * Submits the commands recorded so far, including the copy, and blocks until the GPU finished them (any backend but OpenGL).
   * Precondition: called between frames, checked by {@link #requireBetweenFrames} before the copy is recorded.
   */
  private static void awaitSubmit(CommandEncoder encoder) {
    try (GpuFence fence = encoder.createFence()) {
      encoder.submit();
      if (!fence.awaitCompletion(FENCE_TIMEOUT_NANOS)) {
        throw new IllegalStateException("Timed out waiting for the GPU to finish copying the framebuffer");
      }
    }
  }

  /** Blocks until every GPU command queued so far, including the copy, has finished (OpenGL). */
  private static void awaitGpu() {
    // the persistent mapping is not GL_MAP_COHERENT_BIT, so per ARB_buffer_storage the GPU write only becomes visible to the
    // client pointer after this barrier followed by a fence wait (without buffer storage the map call itself synchronizes)
    GLCapabilities caps = GL.getCapabilities();
    if (caps.GL_ARB_buffer_storage && caps.glMemoryBarrier != 0) {
      GL44.glMemoryBarrier(GL44.GL_CLIENT_MAPPED_BUFFER_BARRIER_BIT);
    }
    // 26.2: GpuFence no longer places a GL sync; it waits for a whole frame submit, and waiting on the current submit throws
    // ("Cannot wait on a fence for the current submit"). Submitting mid-frame is not an option either, so place our own sync
    long sync = GL32C.glFenceSync(GL32C.GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
    if (sync == 0) {
      throw new IllegalStateException("Failed to create a GL fence for the framebuffer capture");
    }
    try {
      long deadline = System.nanoTime() + FENCE_TIMEOUT_NANOS;
      while (true) {
        // the flush bit submits the queued commands, else the sync may never signal
        int result = GL32C.glClientWaitSync(sync, GL32C.GL_SYNC_FLUSH_COMMANDS_BIT, FENCE_POLL_NANOS);
        if (result == GL32C.GL_ALREADY_SIGNALED || result == GL32C.GL_CONDITION_SATISFIED) {
          return;
        }
        if (result == GL32C.GL_WAIT_FAILED) {
          throw new IllegalStateException("Failed waiting for the GPU to finish copying the framebuffer");
        }
        if (System.nanoTime() - deadline > 0) {
          throw new IllegalStateException("Timed out waiting for the GPU to finish copying the framebuffer");
        }
      }
    } finally {
      GL32C.glDeleteSync(sync);
    }
  }
}
