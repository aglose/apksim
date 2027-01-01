package dev.apksim.video;

import java.io.IOException;
import java.nio.charset.StandardCharsets;

/**
 * Vorbis packets to PCM, after the Vorbis I specification: {@link SoundReader} gives it an Ogg file's. In Java because no
 * library here has the codec: AudioToolbox has none, and the Linux image's libavcodec is built with AAC and MP3 alone.
 * Games keep their music and effects in it. Floor type 0, which no encoder has written since before 1.0, is refused.
 * JDK types only.
 */
final class Vorbis {
  final int channels, rate;
  /** The two block sizes: a packet is one or the other. */
  private final int[] blocks = new int[2];
  private Book[] books;
  private Floor[] floors;
  private Residue[] residues;
  private Mapping[] mappings;
  private boolean[] modeLong;
  private int[] modeMapping;

  private final Mdct[] mdct = new Mdct[2];
  private final float[][] slopes = new float[2][];  // the rising half of each block size's window

  private float[][] last;  // the block before, windowed
  private int lastSize;

  Vorbis(byte[] identification, byte[] setup) throws IOException {
    Bits b = new Bits(identification, 0);
    header(b, 1);
    if (b.read(32) != 0) throw new IOException("Vorbis: an unknown version");
    channels = b.read(8);
    rate = b.read(32);
    b.read(32);
    b.read(32);
    b.read(32);
    blocks[0] = 1 << b.read(4);
    blocks[1] = 1 << b.read(4);
    if (channels < 1 || rate < 1 || blocks[0] < 64 || blocks[1] > 8192 || blocks[0] > blocks[1]) {
      throw new IOException("Vorbis: a bad identification header");
    }
    for (int i = 0; i < 2; i++) {
      mdct[i] = new Mdct(blocks[i]);
      int half = blocks[i] / 2;
      slopes[i] = new float[half];
      for (int j = 0; j < half; j++) {
        double s = Math.sin((j + 0.5) / half * Math.PI / 2);
        slopes[i][j] = (float) Math.sin(Math.PI / 2 * s * s);
      }
    }
    b = new Bits(setup, 0);
    header(b, 5);
    try {
      setup(b);
    } catch (RuntimeException e) {
      throw new IOException("Vorbis: a bad setup header", e);
    }
  }

  private static void header(Bits b, int type) throws IOException {
    if (b.read(8) != type) throw new IOException("Vorbis: header " + type + " is missing");
    for (byte c : "vorbis".getBytes(StandardCharsets.ISO_8859_1)) if (b.read(8) != c) throw new IOException("not Vorbis");
  }

  /** Bits from the least significant up. Past the end it reads zeros and says so ({@link #over}). */
  private static final class Bits {
    final byte[] data;
    int at;  // in bits
    boolean over;

    Bits(byte[] data, int at) {
      this.data = data;
      this.at = at;
    }

    int read(int n) {
      int v = 0;
      for (int got = 0; got < n; ) {
        int i = at >> 3;
        if (i >= data.length) {
          over = true;
          at += n - got;
          return v;
        }
        int off = at & 7, take = Math.min(8 - off, n - got);
        v |= ((data[i] & 0xff) >> off & (1 << take) - 1) << got;
        got += take;
        at += take;
      }
      return v;
    }

    boolean flag() {
      return read(1) != 0;
    }
  }

  private static int ilog(int v) {
    return 32 - Integer.numberOfLeadingZeros(Math.max(v, 0));
  }

  private static final class Book {
    private static final int FAST = 9;
    final int dimensions, entries;
    /** The code tree: two children a node, an entry as its complement; 0 where no code goes. */
    private int[] tree = new int[64];
    private int nodes = 1;
    /** By the next {@link #FAST} bits: entry << 5 | its length, or 0 for a longer code. */
    private final int[] fast = new int[1 << FAST];
    /** An entry's vector, for a book that has them. */
    float[] values;

    /** @param room how many entries and values it may have, so that a small damaged header cannot ask for all memory */
    Book(Bits b, int room) throws IOException {
      if (b.read(24) != 0x564342) throw new IOException("Vorbis: not a codebook");
      dimensions = b.read(16);
      entries = b.read(24);
      if (entries > room) throw new IOException("Vorbis: a codebook of " + entries + " entries");
      byte[] lengths = new byte[entries];
      if (b.flag()) {  // ordered: how many there are of each length
        int length = b.read(5) + 1;
        for (int i = 0; i < entries; length++) {
          int n = b.read(ilog(entries - i));
          if (length > 32 || n > entries - i) throw new IOException("Vorbis: a bad codebook");
          for (int j = 0; j < n; j++) lengths[i++] = (byte) length;
        }
      } else {
        boolean sparse = b.flag();
        for (int i = 0; i < entries; i++) if (!sparse || b.flag()) lengths[i] = (byte) (b.read(5) + 1);
      }
      if (b.over) throw new IOException("Vorbis: a codebook is cut short");
      codes(lengths);
      int type = b.read(4);
      if (type == 0) return;
      if (type > 2 || dimensions == 0) throw new IOException("Vorbis: codebook lookup " + type);
      float min = number(b.read(32)), delta = number(b.read(32));
      int bits = b.read(4) + 1;
      boolean sequence = b.flag();
      long all = (long) entries * dimensions;
      if (all + entries > room) throw new IOException("Vorbis: a codebook of " + all + " values");
      int count = type == 1 ? lattice(entries, dimensions) : (int) all;
      float[] steps = new float[count];
      for (int i = 0; i < count; i++) steps[i] = (bits == 32 ? b.read(32) & 0xffffffffL : b.read(bits)) * delta + min;
      if (b.over) throw new IOException("Vorbis: a codebook is cut short");
      values = new float[(int) all];
      for (int e = 0; e < entries; e++) {
        float before = 0;
        int rest = e;
        for (int d = 0; d < dimensions; d++) {
          float v = before + (type == 1 ? steps[rest % count] : steps[e * dimensions + d]);
          rest /= count;
          values[e * dimensions + d] = v;
          if (sequence) before = v;
        }
      }
    }

    private static float number(int x) {
      float mantissa = x & 0x1fffff;
      return Math.scalb(x < 0 ? -mantissa : mantissa, (x >> 21 & 0x3ff) - 788);
    }

    /** The most values whose power by [dimensions] is not above [entries]. */
    private static int lattice(int entries, int dimensions) {
      int n = (int) Math.floor(Math.pow(entries, 1.0 / dimensions)) + 1;
      while (n > 1 && power(n, dimensions) > entries) n--;
      return n;
    }

    private static double power(int n, int dimensions) {
      return Math.pow(n, dimensions) - 0.5;  // whole numbers: 0.5 is well above the rounding
    }

    /** Gives each entry with a length the lowest code free, in order, as the specification has it. */
    private void codes(byte[] lengths) throws IOException {
      int[] free = new int[33];
      int used = 0, only = 0;
      for (int e = 0; e < lengths.length; e++) {
        int length = lengths[e];
        if (length == 0) continue;
        used++;
        only = e;
        int code = free[length];
        if (length < 32 && code >>> length != 0) throw new IOException("Vorbis: a codebook has more codes than fit");
        put(code, length, e);
        for (int j = length; j > 0; j--) {
          if ((free[j] & 1) != 0) {
            free[j] = j == 1 ? free[1] + 1 : free[j - 1] << 1;
            break;
          }
          free[j]++;
        }
        for (int j = length + 1; j < 33 && free[j] >>> 1 == code; j++) {
          code = free[j];
          free[j] = free[j - 1] << 1;
        }
      }
      if (used == 1) {  // a book of one entry: either bit is it
        tree[0] = tree[1] = ~only;
        for (int i = 0; i < fast.length; i++) fast[i] = only << 5 | 1;
      }
    }

    private void put(int code, int length, int entry) {
      int node = 0, reversed = 0;
      for (int i = length - 1; i >= 0; i--) {
        int bit = code >>> i & 1;
        reversed |= i < 32 && length - 1 - i < 32 ? bit << (length - 1 - i) : 0;
        int slot = node * 2 + bit;
        if (i == 0) {
          tree[slot] = ~entry;
        } else {
          if (tree[slot] <= 0) {
            tree[slot] = nodes++;
            if (nodes * 2 > tree.length) tree = java.util.Arrays.copyOf(tree, tree.length * 2);
          }
          node = tree[slot];
        }
      }
      if (length <= FAST) for (int i = reversed; i < fast.length; i += 1 << length) fast[i] = entry << 5 | length;
    }

    /** The next entry, or -1 when the packet ends or holds a code of no entry. */
    int next(Bits b) {
      int left = b.data.length * 8 - b.at;
      if (left <= 0) {
        b.over = true;
        return -1;
      }
      int i = b.at >> 3, off = b.at & 7;
      int peek = b.data[i] & 0xff;
      if (i + 1 < b.data.length) peek |= (b.data[i + 1] & 0xff) << 8;
      int hit = fast[peek >> off & fast.length - 1];
      if (hit != 0) {
        int length = hit & 31;
        if (length > left) {
          b.over = true;
          return -1;
        }
        b.at += length;
        return hit >>> 5;
      }
      for (int node = 0; ; ) {
        int child = tree[node * 2 + b.read(1)];
        if (b.over || child == 0) return -1;
        if (child < 0) return ~child;
        node = child;
      }
    }
  }

  private static final class Floor {
    final int[] partitionClass, classDimensions, classBits, classBook;
    final int[][] classBooks;
    final int multiplier;
    final int[] x;
    /** The points by place, and each one's nearest neighbours among those before it. */
    final int[] sorted, low, high;

    Floor(Bits b, int books) throws IOException {
      int type = b.read(16);
      if (type != 1) throw new IOException("Vorbis: floor type " + type);
      partitionClass = new int[b.read(5)];
      int classes = 0;
      for (int i = 0; i < partitionClass.length; i++) classes = Math.max(classes, (partitionClass[i] = b.read(4)) + 1);
      classDimensions = new int[classes];
      classBits = new int[classes];
      classBook = new int[classes];
      classBooks = new int[classes][];
      for (int i = 0; i < classes; i++) {
        classDimensions[i] = b.read(3) + 1;
        classBits[i] = b.read(2);
        if (classBits[i] > 0) classBook[i] = book(b.read(8), books);
        classBooks[i] = new int[1 << classBits[i]];
        for (int j = 0; j < classBooks[i].length; j++) {
          int n = b.read(8) - 1;
          classBooks[i][j] = n < 0 ? -1 : book(n, books);
        }
      }
      multiplier = b.read(2) + 1;
      int bits = b.read(4), n = 2;
      for (int c : partitionClass) n += classDimensions[c];
      x = new int[n];
      x[1] = 1 << bits;
      for (int i = 2; i < n; i++) x[i] = b.read(bits);
      Integer[] order = new Integer[n];
      for (int i = 0; i < n; i++) order[i] = i;
      java.util.Arrays.sort(order, (p, q) -> x[p] - x[q]);
      sorted = new int[n];
      for (int i = 0; i < n; i++) sorted[i] = order[i];
      low = new int[n];
      high = new int[n];
      for (int i = 2; i < n; i++) {
        high[i] = 1;
        for (int j = 0; j < i; j++) {
          if (x[j] < x[i] && x[j] > x[low[i]]) low[i] = j;
          if (x[j] > x[i] && x[j] < x[high[i]]) high[i] = j;
        }
      }
    }
  }

  private static int book(int n, int books) throws IOException {
    if (n >= books) throw new IOException("Vorbis: no codebook " + n);
    return n;
  }

  private static final class Residue {
    int type, begin, end, size, classes, classBook;
    int[][] books;
  }

  private static final class Mapping {
    int[] magnitude = {}, angle = {};
    int[] mux;
    int[] floor, residue;
  }

  private void setup(Bits b) throws IOException {
    books = new Book[b.read(8) + 1];
    int room = 1 << 22;
    for (int i = 0; i < books.length; i++) {
      books[i] = new Book(b, room);
      room -= books[i].entries + (books[i].values == null ? 0 : books[i].values.length);
    }
    for (int i = b.read(6) + 1; i > 0; i--) if (b.read(16) != 0) throw new IOException("Vorbis: a bad setup header");
    floors = new Floor[b.read(6) + 1];
    for (int i = 0; i < floors.length; i++) floors[i] = new Floor(b, books.length);
    residues = new Residue[b.read(6) + 1];
    for (int i = 0; i < residues.length; i++) {
      Residue r = residues[i] = new Residue();
      r.type = b.read(16);
      if (r.type > 2) throw new IOException("Vorbis: residue type " + r.type);
      r.begin = b.read(24);
      r.end = b.read(24);
      r.size = b.read(24) + 1;
      r.classes = b.read(6) + 1;
      r.classBook = book(b.read(8), books.length);
      if (books[r.classBook].dimensions == 0) throw new IOException("Vorbis: a bad residue");
      int[] cascade = new int[r.classes];
      for (int c = 0; c < r.classes; c++) {
        cascade[c] = b.read(3);
        if (b.flag()) cascade[c] |= b.read(5) << 3;
      }
      r.books = new int[r.classes][8];
      for (int c = 0; c < r.classes; c++) {
        for (int p = 0; p < 8; p++) {
          r.books[c][p] = (cascade[c] >> p & 1) == 0 ? -1 : book(b.read(8), books.length);
          if (r.books[c][p] >= 0 && books[r.books[c][p]].values == null) throw new IOException("Vorbis: a bad residue");
        }
      }
    }
    mappings = new Mapping[b.read(6) + 1];
    for (int i = 0; i < mappings.length; i++) {
      Mapping m = mappings[i] = new Mapping();
      if (b.read(16) != 0) throw new IOException("Vorbis: an unknown mapping");
      int submaps = b.flag() ? b.read(4) + 1 : 1;
      if (b.flag()) {
        int steps = b.read(8) + 1, bits = ilog(channels - 1);
        m.magnitude = new int[steps];
        m.angle = new int[steps];
        for (int s = 0; s < steps; s++) {
          m.magnitude[s] = b.read(bits);
          m.angle[s] = b.read(bits);
          if (m.magnitude[s] == m.angle[s] || m.magnitude[s] >= channels || m.angle[s] >= channels) throw new IOException("Vorbis: bad coupling");
        }
      }
      if (b.read(2) != 0) throw new IOException("Vorbis: a bad mapping");
      m.mux = new int[channels];
      if (submaps > 1) for (int c = 0; c < channels; c++) if ((m.mux[c] = b.read(4)) >= submaps) throw new IOException("Vorbis: a bad mapping");
      m.floor = new int[submaps];
      m.residue = new int[submaps];
      for (int s = 0; s < submaps; s++) {
        b.read(8);
        m.floor[s] = b.read(8);
        m.residue[s] = b.read(8);
        if (m.floor[s] >= floors.length || m.residue[s] >= residues.length) throw new IOException("Vorbis: a bad mapping");
      }
    }
    int modes = b.read(6) + 1;
    modeLong = new boolean[modes];
    modeMapping = new int[modes];
    for (int i = 0; i < modes; i++) {
      modeLong[i] = b.flag();
      b.read(32);
      modeMapping[i] = b.read(8);
      if (modeMapping[i] >= mappings.length) throw new IOException("Vorbis: a bad mode");
    }
    if (!b.flag() || b.over) throw new IOException("Vorbis: the setup header is cut short");
  }

  /** The block size of a packet, from its first bits, or 0 when it holds no sound. */
  int size(byte[] packet) {
    Bits b = new Bits(packet, 0);
    if (b.flag()) return 0;
    int mode = b.read(ilog(modeLong.length - 1));
    return b.over || mode >= modeLong.length ? 0 : blocks[modeLong[mode] ? 1 : 0];
  }

  /** Forgets the block before: the next packet gives nothing, as the first does. */
  void reset() {
    last = null;
  }

  /** The samples a packet completes, for each channel: a quarter of its block and of the one before. Null for none. */
  float[][] decode(byte[] packet) {
    int n = size(packet);
    if (n == 0) return null;
    Bits b = new Bits(packet, 1);
    int mode = b.read(ilog(modeLong.length - 1));
    boolean isLong = modeLong[mode];
    boolean longBefore = isLong && b.flag(), longAfter = isLong && b.flag();
    Mapping m = mappings[modeMapping[mode]];
    int half = n / 2;
    int[][] curve = new int[channels][];
    boolean[] silent = new boolean[channels];
    for (int c = 0; c < channels; c++) {
      curve[c] = points(b, floors[m.floor[m.mux[c]]]);
      silent[c] = curve[c] == null;
    }
    boolean[] skip = silent.clone();
    for (int s = 0; s < m.magnitude.length; s++) {
      if (!skip[m.magnitude[s]] || !skip[m.angle[s]]) skip[m.magnitude[s]] = skip[m.angle[s]] = false;
    }
    float[][] spectrum = new float[channels][half];
    for (int s = 0; s < m.residue.length; s++) {
      int count = 0;
      float[][] of = new float[channels][];
      boolean[] ofSkip = new boolean[channels];
      for (int c = 0; c < channels; c++) {
        if (m.mux[c] != s) continue;
        ofSkip[count] = skip[c];
        of[count++] = spectrum[c];
      }
      if (count > 0) residue(b, residues[m.residue[s]], of, ofSkip, count, half);
    }
    for (int s = m.magnitude.length - 1; s >= 0; s--) {
      float[] mag = spectrum[m.magnitude[s]], ang = spectrum[m.angle[s]];
      for (int i = 0; i < half; i++) {
        float p = mag[i], q = ang[i];
        if (p > 0) {
          if (q > 0) ang[i] = p - q;
          else {
            ang[i] = p;
            mag[i] = p + q;
          }
        } else if (q > 0) {
          ang[i] = p + q;
        } else {
          ang[i] = p;
          mag[i] = p - q;
        }
      }
    }
    float[][] block = new float[channels][];
    for (int c = 0; c < channels; c++) {
      if (silent[c]) {
        block[c] = new float[n];
        continue;
      }
      apply(floors[m.floor[m.mux[c]]], curve[c], spectrum[c]);
      block[c] = mdct[isLong ? 1 : 0].inverse(spectrum[c]);
      window(block[c], n, isLong && !longBefore, isLong && !longAfter);
    }
    float[][] out = null;
    if (last != null) {
      int samples = lastSize / 4 + n / 4;
      out = new float[channels][samples];
      for (int c = 0; c < channels; c++) {
        float[] before = last[c], now = block[c], o = out[c];
        int shift = n / 4 - lastSize / 4;
        for (int i = 0; i < samples; i++) {
          float v = 0;
          if (lastSize / 2 + i < lastSize) v = before[lastSize / 2 + i];
          if (i + shift >= 0) v += now[i + shift];
          o[i] = v;
        }
      }
    }
    last = block;
    lastSize = n;
    return out;
  }

  /** A long block's slope towards a short one is the short one's, in the middle of the quarter it has. */
  private void window(float[] v, int n, boolean shortBefore, boolean shortAfter) {
    float[] full = slopes[n == blocks[0] ? 0 : 1], brief = slopes[0];
    int half = n / 2;
    if (!shortBefore) {
      for (int i = 0; i < half; i++) v[i] *= full[i];
    } else {
      int from = n / 4 - brief.length / 2;
      for (int i = 0; i < half; i++) v[i] *= i < from ? 0 : i < from + brief.length ? brief[i - from] : 1;
    }
    if (!shortAfter) {
      for (int i = 0; i < half; i++) v[n - 1 - i] *= full[i];
    } else {
      int from = n / 4 - brief.length / 2;
      for (int i = 0; i < half; i++) v[n - 1 - i] *= i < from ? 0 : i < from + brief.length ? brief[i - from] : 1;
    }
  }

  private static final int[] RANGE = {256, 128, 86, 64};

  /** A floor's points, a negative one (its complement) being on the line between its neighbours; null for silence. */
  private int[] points(Bits b, Floor f) {
    if (!b.flag()) return null;
    int range = RANGE[f.multiplier - 1], bits = ilog(range - 1);
    int[] y = new int[f.x.length];
    y[0] = b.read(bits);
    y[1] = b.read(bits);
    int at = 2;
    for (int c : f.partitionClass) {
      int value = 0;
      if (f.classBits[c] > 0 && (value = books[f.classBook[c]].next(b)) < 0) return null;
      for (int d = 0; d < f.classDimensions[c]; d++) {
        int book = f.classBooks[c][value & (1 << f.classBits[c]) - 1];
        value >>= f.classBits[c];
        if (book >= 0 && (y[at] = books[book].next(b)) < 0) return null;
        at++;
      }
    }
    if (b.over) return null;
    int[] out = new int[y.length];
    boolean[] used = new boolean[y.length];
    out[0] = y[0];
    out[1] = y[1];
    used[0] = used[1] = true;
    for (int i = 2; i < y.length; i++) {
      int lo = f.low[i], hi = f.high[i];
      int predicted = line(f.x[lo], out[lo], f.x[hi], out[hi], f.x[i]);
      int above = range - predicted, room = Math.min(above, predicted) * 2, v = y[i];
      if (v == 0) {
        out[i] = predicted;
        continue;
      }
      used[lo] = used[hi] = used[i] = true;
      if (v >= room) out[i] = above > predicted ? v : predicted - v + above - 1;
      else out[i] = (v & 1) != 0 ? predicted - (v + 1) / 2 : predicted + v / 2;
      out[i] = Math.max(0, Math.min(range - 1, out[i]));
    }
    for (int i = 2; i < out.length; i++) if (!used[i]) out[i] = ~out[i];
    return out;
  }

  private static int line(int x0, int y0, int x1, int y1, int x) {
    int dy = y1 - y0, off = Math.abs(dy) * (x - x0) / (x1 - x0);
    return dy < 0 ? y0 - off : y0 + off;
  }

  /** The specification's table of 256 steps from -140 dB to 0. */
  private static final float[] LEVELS = new float[256];

  static {
    for (int i = 0; i < 256; i++) LEVELS[i] = (float) Math.exp(Math.log(1.0649863e-07) * (255 - i) / 255);
  }

  private static void apply(Floor f, int[] y, float[] spectrum) {
    int n = spectrum.length;
    int x0 = 0, y0 = y[f.sorted[0]] * f.multiplier;
    for (int s = 1; s < f.sorted.length && x0 < n; s++) {
      int i = f.sorted[s];
      if (y[i] < 0) continue;
      int x1 = f.x[i], y1 = y[i] * f.multiplier;
      if (x1 == x0) continue;
      int dy = y1 - y0, dx = x1 - x0, base = dy / dx, step = dy < 0 ? base - 1 : base + 1;
      int rest = Math.abs(dy) - Math.abs(base) * dx, error = 0, v = y0;
      for (int x = x0; x < x1 && x < n; x++) {
        if (x > x0) {
          error += rest;
          if (error >= dx) {
            error -= dx;
            v += step;
          } else {
            v += base;
          }
        }
        spectrum[x] *= LEVELS[Math.max(0, Math.min(255, v))];
      }
      x0 = x1;
      y0 = y1;
    }
    float level = LEVELS[Math.max(0, Math.min(255, y0))];
    for (int x = x0; x < n; x++) spectrum[x] *= level;
  }

  private void residue(Bits b, Residue r, float[][] of, boolean[] skip, int count, int half) {
    int width = half;
    int vectors = count;
    if (r.type == 2) {  // all channels in one, sample by sample
      boolean all = true;
      for (int c = 0; c < count; c++) all &= skip[c];
      if (all) return;
      width = half * count;
      vectors = 1;
      skip = new boolean[1];
    }
    int begin = Math.min(r.begin, width), end = Math.min(r.end, width);
    int parts = (end - begin) / r.size;
    if (parts <= 0) return;
    Book classes = books[r.classBook];
    int group = classes.dimensions;
    int[][] of2 = new int[vectors][parts + group];
    for (int pass = 0; pass < 8; pass++) {
      for (int p = 0; p < parts; ) {
        if (pass == 0) {
          for (int v = 0; v < vectors; v++) {
            if (skip[v]) continue;
            int word = classes.next(b);
            if (word < 0) return;
            for (int i = group - 1; i >= 0; i--) {
              of2[v][p + i] = word % r.classes;
              word /= r.classes;
            }
          }
        }
        for (int i = 0; i < group && p < parts; i++, p++) {
          for (int v = 0; v < vectors; v++) {
            if (skip[v]) continue;
            int book = r.books[of2[v][p]][pass];
            if (book < 0) continue;
            if (!part(b, books[book], r, r.type == 2 ? of : new float[][] {of[v]}, r.type == 2 ? count : 1, begin + p * r.size)) return;
          }
        }
      }
    }
  }

  /** One partition's vectors added; false at the packet's end. [count] channels are interleaved in it. */
  private static boolean part(Bits b, Book book, Residue r, float[][] of, int count, int at) {
    int d = book.dimensions;
    float[] values = book.values;
    if (r.type == 0) {
      int step = r.size / d;
      for (int i = 0; i < step; i++) {
        int e = book.next(b);
        if (e < 0) return false;
        for (int j = 0; j < d; j++) of[0][at + i + j * step] += values[e * d + j];
      }
      return true;
    }
    int c = at % count, x = at / count;
    for (int i = 0; i < r.size; ) {
      int e = book.next(b);
      if (e < 0) return false;
      for (int j = 0; j < d && i < r.size; j++, i++) {
        of[c][x] += values[e * d + j];
        if (++c == count) {
          c = 0;
          x++;
        }
      }
    }
    return true;
  }

  /** The inverse MDCT of one block size, by a type IV cosine transform on a complex FFT of a quarter of it. */
  static final class Mdct {
    private final int n, m, q;
    private final float[] twistCos, twistSin, fftCos, fftSin, re, im;
    private final int[] reverse;

    Mdct(int n) {
      this.n = n;
      m = n / 2;
      q = n / 4;
      twistCos = new float[q];
      twistSin = new float[q];
      fftCos = new float[q / 2];
      fftSin = new float[q / 2];
      re = new float[q];
      im = new float[q];
      reverse = new int[q];
      for (int i = 0; i < q; i++) {
        double a = -Math.PI * (8 * i + 1) / (8 * m);
        twistCos[i] = (float) Math.cos(a);
        twistSin[i] = (float) Math.sin(a);
        reverse[i] = Integer.reverse(i) >>> 32 - Integer.numberOfTrailingZeros(q);
      }
      for (int i = 0; i < q / 2; i++) {
        fftCos[i] = (float) Math.cos(-2 * Math.PI * i / q);
        fftSin[i] = (float) Math.sin(-2 * Math.PI * i / q);
      }
    }

    float[] inverse(float[] spectrum) {
      for (int k = 0; k < q; k++) {
        float a = spectrum[2 * k], b = spectrum[m - 1 - 2 * k];
        int at = reverse[k];
        re[at] = a * twistCos[k] - b * twistSin[k];
        im[at] = a * twistSin[k] + b * twistCos[k];
      }
      for (int size = 2; size <= q; size *= 2) {
        int half = size / 2, stride = q / size;
        for (int from = 0; from < q; from += size) {
          for (int i = 0; i < half; i++) {
            int p = from + i, r = p + half;
            float c = fftCos[i * stride], s = fftSin[i * stride];
            float x = re[r] * c - im[r] * s, y = re[r] * s + im[r] * c;
            re[r] = re[p] - x;
            im[r] = im[p] - y;
            re[p] += x;
            im[p] += y;
          }
        }
      }
      float[] u = new float[m];
      for (int k = 0; k < q; k++) {
        u[2 * k] = re[k] * twistCos[k] - im[k] * twistSin[k];
        u[m - 1 - 2 * k] = -(re[k] * twistSin[k] + im[k] * twistCos[k]);
      }
      float[] out = new float[n];
      for (int i = 0; i < n; i++) {
        int at = i + q;
        out[i] = at < m ? u[at] : at < 2 * m ? -u[2 * m - 1 - at] : -u[at - 2 * m];
      }
      return out;
    }
  }
}
