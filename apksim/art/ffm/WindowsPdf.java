package dev.apksim.art;

import java.awt.*;
import java.awt.geom.AffineTransform;
import java.awt.image.*;
import java.io.*;
import java.lang.foreign.*;
import java.lang.invoke.MethodHandle;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.locks.LockSupport;
import java.util.function.Supplier;
import java.util.regex.Pattern;
import javax.imageio.ImageIO;
import javax.imageio.stream.MemoryCacheImageInputStream;
import static java.lang.foreign.ValueLayout.*;

/** PdfPages on Win64. All COM references, including releases by the cleaner, stay on one MTA thread. */
final class WindowsPdf implements PdfPages.Backend {
  // The guest already retains the source bytes. WinRT keeps its own stream until the
  // document is released. Keep those copies bounded even for many tiny documents.
  private static final int MAX_FILE = 64 << 20, MAX_OPEN_BYTES = 256 << 20, MAX_DOCUMENTS = 256;
  private static final int MAX_SIDE = 8192, MAX_PIXELS = 16 << 20, MAX_ENCODED = 80 << 20;
  private static final int REQUIRES_PASSWORD = 1, LOADED = 2, PDF_ERROR = 3, FILE_ERROR = 4;
  private static final Executor WORKER = Executors.newSingleThreadExecutor(
      Thread.ofPlatform().daemon().name("apksim-win-pdf").inheritInheritableThreadLocals(false).factory());
  private record Document(MemorySegment ref, int bytes) {}
  private static final Map<Long, Document> documents = new HashMap<>();
  private static int openBytes;
  private static long next;
  private static final ThreadLocal<Boolean> initialized = ThreadLocal.withInitial(() -> {
    if (ADDRESS.byteSize() != 8) throw new UnsupportedOperationException("Win64 only");
    check(call(WindowsPdf.INIT, 1)); // RO_INIT_MULTITHREADED for this worker's lifetime
    return true;
  });

  WindowsPdf() {
    // A missing runtime or failed COM initialization makes this backend unavailable.
    run(() -> null);
  }

  private static <T> T run(Supplier<T> task) {
    return CompletableFuture.supplyAsync(() -> {
      initialized.get();
      return task.get();
    }, WORKER).join();
  }

  private static final Pattern LENGTH = Pattern.compile("/L\\s+(\\d+)");
  private static boolean linearized(byte[] file) {
    String head = new String(file, 0, Math.min(1024, file.length), StandardCharsets.ISO_8859_1);
    int start = head.indexOf("/Linearized");
    if (start < 0) return false;
    int end = head.indexOf(">>", start);
    var length = LENGTH.matcher(end < 0 ? head : head.substring(0, end));
    if (!length.find()) return false;
    try { return Long.parseLong(length.group(1)) == file.length; }
    catch (NumberFormatException e) { return false; }
  }

  @Override public int open(byte[] file, String password, long[] facts) {
    Arrays.fill(facts, 0);
    if (file == null || file.length > MAX_FILE) return FILE_ERROR;
    facts[2] = file.length;
    if (file.length == 0) return PDF_ERROR;
    return run(() -> {
      if (documents.size() >= MAX_DOCUMENTS || file.length > MAX_OPEN_BYTES - openBytes) return FILE_ERROR;
      try (Scope s = new Scope()) {
        MemorySegment stream = s.stream(s.memory(file));
        check(call(FACTORY, s.string("Windows.Data.Pdf.PdfDocument"), STATICS, s.out));
        MemorySegment factory = s.take();
        if (password == null) method(factory, 8, stream, s.out);
        else method(factory, 9, stream, s.string(password), s.out);
        MemorySegment op = s.take();
        s.await(op);
        method(op, 8, s.out); // IAsyncOperation<PdfDocument>.GetResults
        MemorySegment doc = s.take();
        method(doc, 7, s.out);
        facts[1] = s.out.get(JAVA_INT, 0);
        if (facts[1] < 0) return PDF_ERROR;
        facts[3] = linearized(file) ? 1 : 0;
        facts[0] = ++next;
        documents.put(next, new Document(doc, file.length));
        openBytes += file.length;
        s.refs.remove(doc); // transfer ownership to the registry
        return LOADED;
      } catch (Failure e) {
        return e.hr == 0x8007052b || e.hr == 0x80070056 ? REQUIRES_PASSWORD : PDF_ERROR;
      }
    });
  }

  @Override public void close(long handle) {
    run(() -> {
      Document doc = documents.remove(handle);
      if (doc != null) {
        openBytes -= doc.bytes;
        release(doc.ref);
      }
      return null;
    });
  }

  @Override public long pageSize(long handle, int index) {
    return run(() -> {
      try (Scope s = new Scope()) {
        return s.size(s.page(handle, index));
      } catch (Failure e) { return 0L; }
    });
  }

  // Windows.Data.Pdf exposes neither viewer preferences nor the form dictionary.
  @Override public boolean scaleForPrinting(long handle) { return true; }
  @Override public int formType(long handle) { return 0; }

  // WinRT controls annotation visibility. Draw the transparent raster over ART's premultiplied pixels.
  @Override public boolean render(long handle, int index, int[] pixels, int width, int height,
      int left, int top, int right, int bottom, float[] m, int mode, int annotations, boolean fields) {
    if (width <= 0 || height <= 0 || pixels.length / width < height || left < 0 || top < 0 ||
        right > width || bottom > height || right <= left || bottom <= top || m.length < 6) return false;
    for (int i = 0; i < 6; i++) if (!Float.isFinite(m[i])) return false;
    return run(() -> {
      try (Scope s = new Scope()) {
        MemorySegment page = s.page(handle, index);
        long size = s.size(page);
        int w = (int) (size >>> 32), h = (int) size;
        if (w <= 0 || h <= 0) return false;
        AffineTransform transform = new AffineTransform(m[0], m[3], m[1], m[4], m[2], m[5]);
        double x = Math.ceil(w * Math.hypot(m[0], m[3])), y = Math.ceil(h * Math.hypot(m[1], m[4]));
        if (!(x > 0 && y > 0 && Double.isFinite(x * y))) return false;
        // Bound the intermediate even for a tiny clip on a highly magnified page.
        double scale = Math.min(1, Math.min(MAX_SIDE / Math.max(x, y), Math.sqrt(MAX_PIXELS / (x * y))));
        BufferedImage raster = s.render(page, Math.max(1, (int) (x * scale)), Math.max(1, (int) (y * scale)));
        transform.scale((double) w / raster.getWidth(), (double) h / raster.getHeight());
        DirectColorModel model = (DirectColorModel) new BufferedImage(1, 1, BufferedImage.TYPE_INT_ARGB_PRE).getColorModel();
        WritableRaster target = Raster.createPackedRaster(new DataBufferInt(pixels, width * height),
            width, height, width, model.getMasks(), null);
        Graphics2D g = new BufferedImage(model, target, true, null).createGraphics();
        try {
          g.clipRect(left, top, right - left, bottom - top);
          g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
          return g.drawImage(raster, transform, null);
        } finally { g.dispose(); }
      } catch (IOException | Failure e) { return false; }
    });
  }

  private static final class Scope implements AutoCloseable {
    MemorySegment pageClose;
    final Arena arena = Arena.ofConfined();
    final MemorySegment out = arena.allocate(16, 8);
    final ArrayDeque<MemorySegment> refs = new ArrayDeque<>();
    final ArrayDeque<MemorySegment> strings = new ArrayDeque<>();

    MemorySegment take() {
      MemorySegment p = out.get(ADDRESS, 0);
      if (p.address() == 0) throw new Failure(0x80004003);
      refs.push(p);
      return p;
    }

    MemorySegment string(String value) {
      MemorySegment chars = arena.allocateFrom(value, StandardCharsets.UTF_16LE);
      check(call(STRING, chars, value.length(), out));
      MemorySegment h = out.get(ADDRESS, 0);
      strings.push(h);
      return h;
    }

    MemorySegment memory(byte[] bytes) {
      MemorySegment p = (MemorySegment) invoke(MEMORY, ADDRESS,
          bytes == null ? MemorySegment.NULL : arena.allocateFrom(JAVA_BYTE, bytes), bytes == null ? 0 : bytes.length);
      if (p.address() == 0) throw new OutOfMemoryError("SHCreateMemStream");
      refs.push(p);
      return p;
    }

    MemorySegment stream(MemorySegment memory) {
      check(call(STREAM, memory, 0, RANDOM_ACCESS, out));
      return take();
    }

    void await(MemorySegment op) {
      method(op, 0, ASYNC_INFO, out); // QueryInterface(IAsyncInfo)
      MemorySegment info = take();
      long start = System.nanoTime();
      do {
        method(info, 7, out); // Status
        if (out.get(JAVA_INT, 0) != 0) return; // GetResults reports errors and cancellation
        if (System.nanoTime() - start > 60_000_000_000L) {
          method(info, 9); // Cancel
          throw new Failure(0x800705b4);
        }
        LockSupport.parkNanos(1_000_000);
      } while (true);
    }

    MemorySegment page(long handle, int index) {
      Document doc = documents.get(handle);
      if (doc == null) throw new IllegalStateException("Document already closed");
      method(doc.ref, 6, index, out);
      MemorySegment page = take();
      method(page, 0, CLOSABLE, out);
      pageClose = take();
      return page;
    }

    long size(MemorySegment page) {
      // Windows can report a positive size for a crop entirely outside the media box.
      method(page, 11, out);
      MemorySegment dimensions = take();
      method(dimensions, 6, out); // MediaBox
      float x = out.get(JAVA_FLOAT, 0), y = out.get(JAVA_FLOAT, 4);
      float mw = out.get(JAVA_FLOAT, 8), mh = out.get(JAVA_FLOAT, 12);
      method(dimensions, 7, out); // CropBox
      float cx = out.get(JAVA_FLOAT, 0), cy = out.get(JAVA_FLOAT, 4);
      float cw = out.get(JAVA_FLOAT, 8), ch = out.get(JAVA_FLOAT, 12);
      if (mw > 0 && mh > 0 && cw > 0 && ch > 0 &&
          (cx >= x + mw || cy >= y + mh || cx + cw <= x || cy + ch <= y)) return 0;
      method(page, 10, out); // Size in DIPs, after cropping and rotation
      int w = (int) (out.get(JAVA_FLOAT, 0) * .75f);
      int h = (int) (out.get(JAVA_FLOAT, 4) * .75f);
      return w <= 0 || h <= 0 ? 0 : ((long) w << 32) | h;
    }

    BufferedImage render(MemorySegment page, int w, int h) throws IOException {
      check(call(ACTIVATE, string("Windows.Data.Pdf.PdfPageRenderOptions"), out));
      MemorySegment options = take();
      method(options, 9, w);
      method(options, 11, h);
      method(options, 13, 0); // Color {A,R,G,B}, transparent
      method(options, 15, (byte) 1); // ignore system high contrast
      MemorySegment memory = memory(null);
      method(page, 7, stream(memory), options, out);
      MemorySegment action = take();
      await(action);
      method(action, 8); // IAsyncAction.GetResults
      method(memory, 5, 0L, 2, out); // IStream.Seek(END)
      long encoded = out.get(JAVA_LONG, 0);
      if (encoded <= 0 || encoded > MAX_ENCODED) throw new IOException("Invalid PDF raster size");
      int length = (int) encoded;
      method(memory, 5, 0L, 0, out);
      MemorySegment bytes = arena.allocate(length);
      method(memory, 3, bytes, length, out);
      if (out.get(JAVA_INT, 0) != length) throw new EOFException();
      try (var in = new MemoryCacheImageInputStream(new ByteArrayInputStream(bytes.toArray(JAVA_BYTE)))) {
        var readers = ImageIO.getImageReaders(in);
        if (!readers.hasNext()) throw new IOException("Unknown PDF raster encoding");
        var reader = readers.next();
        try {
          reader.setInput(in, true, true);
          int width = reader.getWidth(0), height = reader.getHeight(0);
          if (width <= 0 || height <= 0 || width > MAX_SIDE || height > MAX_SIDE || width > MAX_PIXELS / height)
            throw new IOException("Invalid PDF raster dimensions");
          return reader.read(0);
        } finally { reader.dispose(); }
      }
    }

    public void close() {
      if (pageClose != null) call(slot(pageClose, 6), pageClose); // IClosable.Close
      while (!refs.isEmpty()) release(refs.pop());
      while (!strings.isEmpty()) call(DELETE, strings.pop());
      arena.close();
    }
  }

  private static final class Failure extends RuntimeException {
    final int hr;
    Failure(int hr) { super("HRESULT 0x" + Integer.toHexString(hr)); this.hr = hr; }
  }

  private static void check(int hr) { if (hr < 0) throw new Failure(hr); }

  private static MemorySegment guid(String value) {
    UUID id = UUID.fromString(value);
    long hi = id.getMostSignificantBits();
    MemorySegment g = Arena.global().allocate(16, 8);
    g.set(JAVA_INT, 0, (int) (hi >>> 32));
    g.set(JAVA_SHORT, 4, (short) (hi >>> 16));
    g.set(JAVA_SHORT, 6, (short) hi);
    g.set(JAVA_LONG.withOrder(java.nio.ByteOrder.BIG_ENDIAN), 8, id.getLeastSignificantBits());
    return g;
  }

  private static final MemorySegment STATICS = guid("433A0B5F-C007-4788-90F2-08143D922599"),
      CLOSABLE = guid("30D5A829-7FA4-4026-83BB-D75BAE4EA99E"),
      ASYNC_INFO = guid("00000036-0000-0000-C000-000000000046"),
      RANDOM_ACCESS = guid("905A0FE1-BC53-11DF-8C49-001E4FC686DA");

  private static SymbolLookup system(String dll) {
    return SymbolLookup.libraryLookup(Path.of(System.getenv("SystemRoot"), "System32", dll), Arena.global());
  }

  private static final SymbolLookup COM = system("combase.dll");
  private static final MemorySegment INIT = COM.find("RoInitialize").orElseThrow(),
      FACTORY = COM.find("RoGetActivationFactory").orElseThrow(),
      ACTIVATE = COM.find("RoActivateInstance").orElseThrow(),
      STRING = COM.find("WindowsCreateString").orElseThrow(),
      DELETE = COM.find("WindowsDeleteString").orElseThrow(),
      MEMORY = system("shlwapi.dll").find("SHCreateMemStream").orElseThrow(),
      STREAM = system("shcore.dll").find("CreateRandomAccessStreamOverStream").orElseThrow();

  private static final Linker LINKER = Linker.nativeLinker();
  private static final Map<FunctionDescriptor, MethodHandle> calls = new HashMap<>();

  private static Object invoke(MemorySegment fn, MemoryLayout result, Object... args) {
    MemoryLayout[] layouts = new MemoryLayout[args.length];
    Object[] input = new Object[args.length + 1];
    input[0] = fn;
    for (int i = 0; i < args.length; i++) {
      input[i + 1] = args[i];
      layouts[i] = switch (args[i]) {
        case MemorySegment p -> ADDRESS;
        case Integer n -> JAVA_INT;
        case Long n -> JAVA_LONG;
        case Byte n -> JAVA_BYTE;
        default -> throw new IllegalArgumentException();
      };
    }
    var descriptor = FunctionDescriptor.of(result, layouts);
    try { return calls.computeIfAbsent(descriptor, LINKER::downcallHandle).invokeWithArguments(input); }
    catch (RuntimeException | Error e) { throw e; }
    catch (Throwable e) { throw new AssertionError(e); }
  }

  private static int call(MemorySegment fn, Object... args) { return (int) invoke(fn, JAVA_INT, args); }

  private static MemorySegment slot(MemorySegment p, int index) {
    return p.reinterpret(8).get(ADDRESS, 0).reinterpret((index + 1L) * 8).getAtIndex(ADDRESS, index);
  }

  private static void method(MemorySegment p, int index, Object... args) {
    Object[] input = new Object[args.length + 1];
    input[0] = p;
    System.arraycopy(args, 0, input, 1, args.length);
    check(call(slot(p, index), input));
  }

  private static void release(MemorySegment p) { call(slot(p, 2), p); }
}
