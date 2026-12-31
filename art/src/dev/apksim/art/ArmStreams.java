package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/** stdio.h: FILE streams over guest descriptors. Writes go out at once, so there is nothing to lose in a crash. */
final class ArmStreams {
  static final int SIZE = 152; // Bionic's struct __sFILE
  private final ArmRuntime rt;
  private final ArmMemory mem;
  private final Map<Long, Stream> streams = new ConcurrentHashMap<>();
  /** The array __sF: stdin, stdout and stderr. */
  final long standard;

  private static final class Stream {
    final int fd;
    final boolean append;
    long buffer;
    int position, limit;
    int pushed = -1;
    int waitStatus = -1; // only popen streams have a child status
    boolean end, error;
    Stream(int fd, boolean append) { this.fd = fd; this.append = append; }
  }

  ArmStreams(ArmRuntime rt) {
    this.rt = rt;
    mem = rt.mem;
    standard = mem.allocate(3 * SIZE);
    for (int i = 0; i < 3; i++) streams.put(standard + i * SIZE, new Stream(i, false));
  }

  private boolean standard(long file) { return file >= standard && file < standard + 3 * SIZE; }

  private Stream stream(long file) {
    Stream s = streams.get(file);
    if (s == null) throw new IllegalArgumentException("invalid ARM64 FILE 0x" + Long.toHexString(file));
    return s;
  }

  private int fill(ArmCpu cpu, Stream s) {
    if (s.position < s.limit) return s.limit - s.position;
    if (s.buffer == 0) s.buffer = mem.allocate(8192);
    long n = rt.libc.read(cpu, s.fd, s.buffer, 8192);
    s.position = 0;
    s.limit = (int) Math.max(0, n);
    if (n == 0) s.end = true;
    if (n < 0) s.error = true;
    return s.limit;
  }

  private int get(ArmCpu cpu, Stream s) {
    if (s.pushed >= 0) { int c = s.pushed; s.pushed = -1; return c; }
    return fill(cpu, s) == 0 ? -1 : (int) mem.read(s.buffer + s.position++, 1);
  }

  private long read(ArmCpu cpu, Stream s, long to, long count) {
    long done = 0;
    if (count > 0 && s.pushed >= 0) { mem.write(to, 1, s.pushed); s.pushed = -1; done = 1; }
    while (done < count) {
      if (s.position == s.limit && count - done >= 8192 && s.fd > 2) { // straight into the caller's memory
        long n = rt.libc.read(cpu, s.fd, to + done, count - done);
        if (n <= 0) { if (n < 0) s.error = true; else s.end = true; break; }
        done += n;
        continue;
      }
      int n = (int) Math.min(count - done, fill(cpu, s));
      if (n == 0) break;
      mem.copy(to + done, s.buffer + s.position, n);
      s.position += n;
      done += n;
    }
    return done;
  }

  /** A write starts where the reader is, not where its buffer ends. */
  private void settle(ArmCpu cpu, Stream s) {
    int ahead = s.limit - s.position + (s.pushed >= 0 ? 1 : 0);
    s.position = s.limit = 0;
    s.pushed = -1;
    if (ahead != 0) rt.libc.seek(cpu, s.fd, -ahead, 1);
  }

  private long tell(ArmCpu cpu, Stream f) {
    long at = rt.libc.seek(cpu, f.fd, 0, f.append && f.limit == 0 ? 2 : 1);
    return at < 0 ? -1 : at - (f.limit - f.position) - (f.pushed >= 0 ? 1 : 0);
  }

  private long write(ArmCpu cpu, Stream s, long from, long count) {
    settle(cpu, s);
    long done = 0;
    while (done < count) {
      long n = rt.libc.write(cpu, s.fd, from + done, count - done);
      if (n <= 0) { s.error = true; break; }
      done += n;
    }
    return done;
  }

  private long write(ArmCpu cpu, long file, byte[] bytes) {
    if (bytes.length == 0) return 0;
    long at = mem.allocate(bytes.length);
    try {
      mem.put(at, bytes);
      return write(cpu, stream(file), at, bytes.length) == bytes.length ? bytes.length : -1;
    } finally { mem.free(at); }
  }

  private long open(int fd, boolean append) {
    long file = mem.allocate(SIZE);
    streams.put(file, new Stream(fd, append));
    return file;
  }

  /** Run only the guest's literal sh subset. Its complete stdout fits one pipe, so no writer thread is needed. */
  private long popen(ArmCpu cpu) {
    String mode = mem.string(cpu.x[1], 16);
    if (!mode.equals("r") && !mode.equals("re")) {
      rt.libc.errno(cpu, mode.equals("w") || mode.equals("we") ? 13 : 22);
      return 0;
    }
    if (mem.find(cpu.x[0], 0, 4097) > 4096) { rt.libc.errno(cpu, 7); return 0; }
    GuestProgram.Result result;
    try { result = GuestProgram.shell(rt.vm, mem.string(cpu.x[0], 4097), rt.libc.files.walk.cwd, 65536); }
    catch (java.io.IOException refused) { rt.libc.errno(cpu, 13); return 0; }
    ArmLooper looper = rt.libc.looper;
    long pair = mem.allocate(8);
    try {
      synchronized (looper) {
        if (looper.call("pipe2", new long[]{pair, mode.equals("re") ? 0x80000 : 0, 0}, cpu.tls) < 0) return 0;
        int fd = (int) mem.read(pair, 4);
        looper.close((int) mem.read(pair + 4, 4));
        try {
          byte[] bytes = result.output();
          if (looper.pipe(fd).put(bytes, 0, bytes.length) != bytes.length) { rt.libc.errno(cpu, 7); return 0; }
          long file = open(fd, false);
          stream(file).waitStatus = result.status() << 8;
          fd = -1;
          return file;
        } finally { if (fd >= 0) looper.close(fd); }
      }
    } finally { mem.free(pair); }
  }

  static int flags(String mode) {
    boolean both = mode.contains("+");
    int flags = switch (mode.isEmpty() ? '?' : mode.charAt(0)) {
      case 'r' -> both ? 2 : 0;
      case 'w' -> (both ? 2 : 1) | 0x240;
      case 'a' -> (both ? 2 : 1) | 0x440;
      default -> -1;
    };
    return flags < 0 ? -1 : flags | (mode.contains("x") ? 0x80 : 0) | (mode.contains("e") ? 0x80000 : 0);
  }

  private long gets(ArmCpu cpu, long to, long size, long file) {
    Stream s = stream(file);
    long n = 0;
    while (n < size - 1) {
      int c = get(cpu, s);
      if (c < 0) break;
      mem.write(to + n++, 1, c);
      if (c == '\n') break;
    }
    if (n == 0) return 0;
    mem.write(to + n, 1, 0);
    return to;
  }

  private long line(ArmCpu cpu, long cell, long capacity, int delimiter, long file) { // getdelim
    Stream s = stream(file);
    var out = new java.io.ByteArrayOutputStream();
    for (int c; (c = get(cpu, s)) >= 0;) {
      out.write(c);
      if (c == delimiter) break;
    }
    if (out.size() == 0) return -1;
    long to = mem.read(cell, 8);
    if (to == 0 || mem.read(capacity, 8) <= out.size()) {
      to = rt.libc.realloc(to, out.size() + 1);
      mem.write(cell, 8, to);
      mem.write(capacity, 8, out.size() + 1);
    }
    mem.put(to, out.toByteArray());
    mem.write(to + out.size(), 1, 0);
    return out.size();
  }

  private ArmFormat.Input input(ArmCpu cpu, long file) {
    Stream s = stream(file);
    return new ArmFormat.Input() {
      public int peek() {
        if (s.pushed >= 0) return s.pushed;
        return fill(cpu, s) == 0 ? -1 : (int) mem.read(s.buffer + s.position, 1);
      }
      public void advance() { get(cpu, s); }
    };
  }

  // Keep a complete UTF-8 character in the read buffer until scanf accepts it. A
  // delimiter can straddle two reads, and still belongs to the next call.
  private ArmFormat.Input wideInput(ArmCpu cpu, long file) {
    Stream s = stream(file);
    return new ArmFormat.Input() {
      int length;
      private int invalid() { s.error = true; rt.libc.errno(cpu, 84); return -1; }
      public int peek() {
        if (s.pushed >= 0) return s.pushed;
        if (fill(cpu, s) == 0) return -1;
        int first = (int) mem.read(s.buffer + s.position, 1);
        length = ArmStrings.utf8Length(first);
        if (length == 1) return first;
        while (s.limit - s.position < length) {
          s.limit -= s.position;
          mem.copy(s.buffer, s.buffer + s.position, s.limit);
          s.position = 0;
          long n = rt.libc.read(cpu, s.fd, s.buffer + s.limit, 8192 - s.limit);
          if (n == 0) return invalid();
          if (n < 0) { s.error = true; return -1; }
          s.limit += (int) n;
        }
        int cp = ArmStrings.utf8Scalar(mem, s.buffer + s.position, first, length);
        return cp < 0 ? invalid() : cp;
      }
      public void advance() { if (s.pushed >= 0) s.pushed = -1; else s.position += length; }
    };
  }

  private ArmFormat.Input input(long text, int step) {
    return new ArmFormat.Input() {
      long at = text;
      public int peek() { int c = (int) mem.read(at, step); return c == 0 ? -1 : c; }
      public void advance() { at += step; }
    };
  }

  private byte[] format(ArmCpu cpu, long format, ArmArgs args) { return ArmFormat.print(mem, format, args, (int) mem.read(cpu.tls + 96, 4)); }

  // The format follows zero (stdout), one (FILE*) or two (buffer, capacity) fixed arguments.
  private long widePrint(ArmCpu cpu, long file, int index, boolean list) {
    ArmArgs args = list ? new ArmArgs(mem, cpu.x[index + 1]) : new ArmArgs(cpu, index + 1);
    byte[] text = ArmFormat.print(mem, cpu.x[index], args, (int) mem.read(cpu.tls + 96, 4), true);
    if (text == null) { rt.libc.errno(cpu, 84); return -1; }
    int count = ArmFormat.characters(text);
    if (index != 2) return write(cpu, file, text) < 0 ? -1 : count;
    if (Long.compareUnsigned(count, cpu.x[1]) >= 0) return -1;
    String value = new String(text, StandardCharsets.UTF_8);
    long at = cpu.x[0];
    for (int i = 0; i < value.length(); at += 4) {
      int cp = value.codePointAt(i);
      mem.write(at, 4, cp);
      i += Character.charCount(cp);
    }
    mem.write(at, 4, 0);
    return count;
  }

  /** snprintf. The size is unbounded for sprintf. */
  private long into(long to, long size, byte[] text) {
    if (size != 0) {
      int n = (int) Math.min(text.length, size < 0 ? Long.MAX_VALUE : size - 1);
      mem.put(to, text, 0, n);
      mem.write(to + n, 1, 0);
    }
    return text.length;
  }

  private long allocated(long cell, byte[] text) {
    long to = mem.allocate(text.length + 1);
    mem.put(to, text);
    mem.write(cell, 8, to);
    return text.length;
  }

  ArmImport bind(String name) {
    ArmMemory m = mem;
    return switch (name) {
      case "swprintf", "vswprintf" -> (cpu, s) -> widePrint(cpu, 0, 2, name.startsWith("v"));
      case "fwprintf", "vfwprintf" -> (cpu, s) -> widePrint(cpu, cpu.x[0], 1, name.startsWith("v"));
      case "wprintf", "vwprintf" -> (cpu, s) -> widePrint(cpu, standard + SIZE, 0, name.startsWith("v"));
      case "swscanf", "vswscanf" -> (cpu, s) -> ArmFormat.scan(m, input(cpu.x[0], 4), cpu.x[1],
          name.startsWith("v") ? new ArmArgs(m, cpu.x[2]) : new ArmArgs(cpu, 2), true);
      case "fwscanf", "vfwscanf" -> (cpu, s) -> ArmFormat.scan(m, wideInput(cpu, cpu.x[0]), cpu.x[1],
          name.startsWith("v") ? new ArmArgs(m, cpu.x[2]) : new ArmArgs(cpu, 2), true);
      case "wscanf", "vwscanf" -> (cpu, s) -> ArmFormat.scan(m, wideInput(cpu, standard), cpu.x[0],
          name.startsWith("v") ? new ArmArgs(m, cpu.x[1]) : new ArmArgs(cpu, 1), true);
      case "printf" -> (cpu, s) -> write(cpu, standard + SIZE, format(cpu, cpu.x[0], new ArmArgs(cpu, 1)));
      case "vprintf" -> (cpu, s) -> write(cpu, standard + SIZE, format(cpu, cpu.x[0], new ArmArgs(m, cpu.x[1])));
      case "fprintf" -> (cpu, s) -> write(cpu, cpu.x[0], format(cpu, cpu.x[1], new ArmArgs(cpu, 2)));
      case "vfprintf" -> (cpu, s) -> write(cpu, cpu.x[0], format(cpu, cpu.x[1], new ArmArgs(m, cpu.x[2])));
      case "dprintf", "vdprintf" -> (cpu, s) -> {
        byte[] text = format(cpu, cpu.x[1], name.startsWith("v") ? new ArmArgs(m, cpu.x[2]) : new ArmArgs(cpu, 2));
        long at = m.allocate(text.length + 1);
        try { m.put(at, text); return rt.libc.write(cpu, (int) cpu.x[0], at, text.length); }
        finally { m.free(at); }
      };
      case "sprintf" -> (cpu, s) -> into(cpu.x[0], -1, format(cpu, cpu.x[1], new ArmArgs(cpu, 2)));
      case "vsprintf" -> (cpu, s) -> into(cpu.x[0], -1, format(cpu, cpu.x[1], new ArmArgs(m, cpu.x[2])));
      case "snprintf" -> (cpu, s) -> into(cpu.x[0], cpu.x[1], format(cpu, cpu.x[2], new ArmArgs(cpu, 3)));
      case "vsnprintf" -> (cpu, s) -> into(cpu.x[0], cpu.x[1], format(cpu, cpu.x[2], new ArmArgs(m, cpu.x[3])));
      case "__sprintf_chk" -> (cpu, s) -> into(cpu.x[0], cpu.x[2], format(cpu, cpu.x[3], new ArmArgs(cpu, 4)));
      case "__vsprintf_chk" -> (cpu, s) -> into(cpu.x[0], cpu.x[2], format(cpu, cpu.x[3], new ArmArgs(m, cpu.x[4])));
      case "__snprintf_chk" -> (cpu, s) -> into(cpu.x[0], cpu.x[1], format(cpu, cpu.x[4], new ArmArgs(cpu, 5)));
      case "__vsnprintf_chk" -> (cpu, s) -> into(cpu.x[0], cpu.x[1], format(cpu, cpu.x[4], new ArmArgs(m, cpu.x[5])));
      case "asprintf" -> (cpu, s) -> allocated(cpu.x[0], format(cpu, cpu.x[1], new ArmArgs(cpu, 2)));
      case "vasprintf" -> (cpu, s) -> allocated(cpu.x[0], format(cpu, cpu.x[1], new ArmArgs(m, cpu.x[2])));
      case "sscanf" -> (cpu, s) -> ArmFormat.scan(m, input(cpu.x[0], 1), cpu.x[1], new ArmArgs(cpu, 2));
      case "vsscanf" -> (cpu, s) -> ArmFormat.scan(m, input(cpu.x[0], 1), cpu.x[1], new ArmArgs(m, cpu.x[2]));
      case "fscanf" -> (cpu, s) -> ArmFormat.scan(m, input(cpu, cpu.x[0]), cpu.x[1], new ArmArgs(cpu, 2));
      case "vfscanf" -> (cpu, s) -> ArmFormat.scan(m, input(cpu, cpu.x[0]), cpu.x[1], new ArmArgs(m, cpu.x[2]));

      case "fopen", "fopen64" -> (cpu, s) -> {
        String mode = m.string(cpu.x[1], 16);
        int flags = flags(mode);
        if (flags < 0) { rt.libc.errno(cpu, 22); return 0; }
        long fd = rt.libc.open(cpu, cpu.x[0], flags);
        return fd < 0 ? 0 : open((int) fd, mode.startsWith("a"));
      };
      case "fdopen" -> (cpu, s) -> open((int) cpu.x[0], m.string(cpu.x[1], 16).startsWith("a"));
      case "freopen", "freopen64" -> (cpu, s) -> {
        long file = cpu.x[2];
        Stream old = stream(file);
        if (cpu.x[0] == 0) { rt.libc.errno(cpu, 22); return 0; }
        String mode = m.string(cpu.x[1], 16);
        int flags = flags(mode);
        if (old.buffer != 0) m.free(old.buffer);
        rt.libc.close(cpu, old.fd);
        long fd = flags < 0 ? -1 : rt.libc.open(cpu, cpu.x[0], flags);
        if (fd < 0) {
          if (flags < 0) rt.libc.errno(cpu, 22);
          streams.remove(file);
          if (!standard(file)) m.free(file);
          return 0;
        }
        streams.put(file, new Stream((int) fd, mode.startsWith("a")));
        return file;
      };
      case "tmpfile" -> (cpu, s) -> { rt.libc.errno(cpu, 13); return 0; }; // an app cannot write to /tmp
      case "popen" -> (cpu, s) -> popen(cpu);
      case "pclose", "fclose" -> (cpu, s) -> {
        boolean wait = name.equals("pclose");
        Stream f = streams.get(cpu.x[0]);
        if (wait && (f == null || f.waitStatus < 0)) { rt.libc.errno(cpu, 10); return -1; }
        if (f == null || !streams.remove(cpu.x[0], f)) { rt.libc.errno(cpu, 9); return -1; }
        if (f.buffer != 0) m.free(f.buffer);
        if (!standard(cpu.x[0])) m.free(cpu.x[0]);
        long closed = rt.libc.close(cpu, f.fd);
        return wait && closed == 0 ? f.waitStatus : closed;
      };
      case "fread", "fread_unlocked" -> (cpu, s) -> {
        long size = cpu.x[1], count = cpu.x[2];
        return size == 0 || count == 0 ? 0 : read(cpu, stream(cpu.x[3]), cpu.x[0], Math.multiplyExact(size, count)) / size;
      };
      case "__fread_chk" -> (cpu, s) -> {
        long bytes = Math.multiplyExact(cpu.x[1], cpu.x[2]);
        if (Long.compareUnsigned(bytes, cpu.x[4]) > 0) throw new IllegalArgumentException("ARM64 FORTIFY: fread would write past its buffer");
        return bytes == 0 ? 0 : read(cpu, stream(cpu.x[3]), cpu.x[0], bytes) / cpu.x[1];
      };
      case "fwrite", "fwrite_unlocked", "__fwrite_chk" -> (cpu, s) -> {
        long size = cpu.x[1], count = cpu.x[2];
        return size == 0 || count == 0 ? 0 : write(cpu, stream(cpu.x[3]), cpu.x[0], Math.multiplyExact(size, count)) / size;
      };
      case "fgetc", "getc", "getc_unlocked" -> (cpu, s) -> get(cpu, stream(cpu.x[0]));
      case "getchar" -> (cpu, s) -> -1;
      case "ungetc" -> (cpu, s) -> {
        if ((int) cpu.x[0] == -1) return -1;
        Stream f = stream(cpu.x[1]);
        f.end = false;
        return f.pushed = (int) cpu.x[0] & 255;
      };
      case "fgets", "__fgets_chk" -> (cpu, s) -> gets(cpu, cpu.x[0], (int) cpu.x[1], cpu.x[2]);
      case "getline" -> (cpu, s) -> line(cpu, cpu.x[0], cpu.x[1], '\n', cpu.x[2]);
      case "getdelim" -> (cpu, s) -> line(cpu, cpu.x[0], cpu.x[1], (int) cpu.x[2], cpu.x[3]);
      case "fputs", "fputs_unlocked" -> (cpu, s) -> { write(cpu, stream(cpu.x[1]), cpu.x[0], m.find(cpu.x[0], 0, Long.MAX_VALUE)); return 1; };
      case "puts" -> (cpu, s) -> { return write(cpu, standard + SIZE, (m.string(cpu.x[0]) + "\n").getBytes(StandardCharsets.UTF_8)) < 0 ? -1 : 1; };
      case "fputc", "putc", "putc_unlocked" -> (cpu, s) -> write(cpu, cpu.x[1], new byte[]{(byte) cpu.x[0]}) < 0 ? -1 : cpu.x[0] & 255;
      case "putchar" -> (cpu, s) -> { return write(cpu, standard + SIZE, new byte[]{(byte) cpu.x[0]}) < 0 ? -1 : cpu.x[0] & 255; };
      case "fputwc", "putwc" -> (cpu, s) -> {
        write(cpu, cpu.x[1], Character.toString((int) cpu.x[0]).getBytes(StandardCharsets.UTF_8));
        return cpu.x[0];
      };
      case "getwc", "fgetwc" -> (cpu, s) -> {
        ArmFormat.Input in = wideInput(cpu, cpu.x[0]);
        int c = in.peek();
        if (c >= 0) in.advance();
        return c;
      };
      case "ungetwc" -> (cpu, s) -> {
        if ((int) cpu.x[0] >= 128) throw new UnsupportedOperationException("ARM64 ungetwc above ASCII");
        return (int) cpu.x[0] < 0 ? -1 : (stream(cpu.x[1]).pushed = (int) cpu.x[0]);
      };
      case "perror" -> (cpu, s) -> {
        String text = cpu.x[0] == 0 ? "" : m.string(cpu.x[0]) + ": ";
        write(cpu, standard + 2 * SIZE, (text + ArmLibc.errorText((int) m.read(cpu.tls + 96, 4)) + "\n").getBytes(StandardCharsets.UTF_8));
        return 0;
      };
      case "fseek", "fseeko", "fseeko64" -> (cpu, s) -> {
        Stream f = stream(cpu.x[0]);
        settle(cpu, f);
        f.end = false;
        return rt.libc.seek(cpu, f.fd, cpu.x[1], (int) cpu.x[2]) < 0 ? -1 : 0;
      };
      case "ftell", "ftello", "ftello64" -> (cpu, s) -> tell(cpu, stream(cpu.x[0]));
      case "fgetpos", "fgetpos64" -> (cpu, s) -> {
        long at = tell(cpu, stream(cpu.x[0]));
        if (at < 0) return -1;
        m.write(cpu.x[1], 8, at); // Both Bionic position types hold one off_t.
        return 0;
      };
      case "fsetpos", "fsetpos64" -> (cpu, s) -> {
        Stream f = stream(cpu.x[0]);
        if (rt.libc.seek(cpu, f.fd, m.read(cpu.x[1], 8), 0) < 0) return -1;
        f.end = false;
        f.position = f.limit = 0;
        f.pushed = -1;
        return 0;
      };
      case "rewind" -> (cpu, s) -> {
        Stream f = stream(cpu.x[0]);
        settle(cpu, f);
        f.end = f.error = false;
        rt.libc.seek(cpu, f.fd, 0, 0);
        return 0;
      };
      case "feof", "feof_unlocked" -> (cpu, s) -> stream(cpu.x[0]).end ? 1 : 0;
      case "ferror", "ferror_unlocked" -> (cpu, s) -> stream(cpu.x[0]).error ? 1 : 0;
      case "clearerr" -> (cpu, s) -> { Stream f = stream(cpu.x[0]); f.end = f.error = false; return 0; };
      case "fileno" -> (cpu, s) -> stream(cpu.x[0]).fd;
      // Nothing is buffered on the way out, so these have nothing to do.
      case "fflush", "setvbuf", "setbuf", "setlinebuf", "flockfile", "funlockfile" -> (cpu, s) -> 0;
      default -> null;
    };
  }
}
