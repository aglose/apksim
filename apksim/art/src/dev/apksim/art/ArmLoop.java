package dev.apksim.art;

/**
 * Interprets cold ARM64 code. What a tap or a new screen reaches runs once or a few times, too seldom to translate, so
 * most of its time is spent here. Every instruction is decoded once, into a number to switch on and its operands, which a
 * code page keeps until the app is idle. The loop goes on across branches until it meets translated code, a function
 * outside the images or the end of its call. Rare instructions are left to ArmCpu, by their original code.
 */
final class ArmLoop {
  private ArmLoop() {}

  /** Instructions between two looks at signals and the instruction limit, which are ArmCpu.go's. */
  private static final int BUDGET = 4096;
  static final int WORDS = 1024; // of a page of code
  // Registers beyond the CPU's 32: a zero that is never written, and a place for what goes to XZR.
  private static final int ZERO = 32, SINK = 33;

  // A decoded instruction: the operation in bits 0-7, registers d, n and m from 8, 14 and 20, e from 26, imm from 32.
  // For a 32-bit result e is 32: shifting left and back right by e clears the upper half.
  // Loads and stores have the offset in the low half of imm, and in the high half what is added to the base afterwards.
  private static final int NEW = 0, OTHER = 1, FLAGS = 2, END = 3, NOP = 4, ADR = 5, MOVZ = 6, MOVU = 7, MOVK = 8,
      ADDI = 9, ADDSI = 10, SUBSI = 11, ANDI = 12, ORRI = 13, EORI = 14, ANDSI = 15, ADD = 16, SUB = 17, ADDS = 18, SUBS = 19,
      AND = 20, ORR = 21, EOR = 22, ANDS = 23, BIC = 24, ORN = 25, ADDUW = 26, ADDSW = 27, UBFM = 28, SBFM = 29, CSEL = 30,
      CCMP = 31, MADD = 32, TLS = 33, LDR1 = 34, LDR2 = 35, LDR4 = 36, LDR8 = 37, LDRSW = 38, LDRQ = 39, LDRD = 40,
      STR1 = 41, STR2 = 42, STR4 = 43, STR8 = 44, STRQ = 45, STRD = 46, LDP8 = 47, STP8 = 48, LDPQ = 49, STPQ = 50,
      LDX = 51, STX = 52, B = 53, BL = 54, BCOND = 55, CBZ = 56, CBNZ = 57, TBZ = 58, TBNZ = 59, BR = 60, BLR = 61, RET = 62,
      LSR = 63, ASR = 64, LSL = 65, SHIFTED = 66, UMULH = 67, BFM = 68, REV = 69, LDP4 = 70, STP4 = 71, LDAR = 72, STLR = 73,
      LDXV = 74, STXV = 75, VCONST = 76, VMOV = 77, FPU2 = 78, FCMP = 79, FMOV = 80, FTOX = 81, XTOF = 82, SCVTF = 83, V4S = 84,
      FMLA = 85, DUP = 86, LD1R = 87,
      SUBSIB = 88, SUBSB = 89, ANDSIB = 90; // and the B.cond after it, which spares a jump that the host guesses badly

  /** Run from {@code at}, which has been counted, to a place where ArmCpu.go has to look around. */
  static long run(ArmCpu c, ArmBlocks.Page page, long[] ops, long at, long ret, long top) {
    final long[] x = c.x, v = c.v, hi = c.hi;
    final ArmMemory mem = c.mem;
    final ArmBlocks blocks = mem.blocks;
    final byte[][] rd = mem.rd, wr = mem.wr;
    long base = at & -4096, fa = c.fa, fb = c.fb;
    int k = (int) at >>> 2 & WORDS - 1, kind = c.kind, count = -k; // count + k: how many instructions have ended
    c.exact = true;
    try {
      while (true) {
        long to;
        go: while (true) {
          long o = ops[k & WORDS - 1];
          int d = (int) (o >>> 8) & 63, n = (int) (o >>> 14) & 63, m = (int) (o >>> 20) & 63, e = (int) o >>> 26;
          switch ((int) o & 127) {
            case NEW -> { decode(mem, base, ops, k); continue; }
            case OTHER -> { c.at(base + 4L * k); c.interpret((int) (o >>> 32)); }
            case FLAGS -> {
              c.flags = ArmOps.nzcv(kind, fa, fb);
              c.interpret((int) (o >>> 32));
              kind = ArmOps.RAW;
              fa = c.flags;
            }
            case END -> {
              c.flags = ArmOps.nzcv(kind, fa, fb);
              c.at(base + 4L * k++);
              long next = c.leave((int) (o >>> 32));
              kind = ArmOps.RAW;
              fa = c.flags;
              return next;
            }
            case NOP -> {}
            case ADR -> x[d] = base + ((o >> 32) << e);
            case MOVZ -> x[d] = (o >>> 32) << e;
            case MOVU -> x[d] = o >>> 32;
            case MOVK -> x[d] = (x[d] & ~(65535L << e) | (o >>> 32) << e) << n >>> n; // here n is e
            case ADDI -> x[d] = x[n] + (o >> 32) << e >>> e;
            case ADDSI -> { fa = x[n] << e >>> e; fb = o >>> 32; kind = ArmOps.ADD64 - (e >>> 5); x[d] = fa + fb << e >>> e; }
            case SUBSI -> { fa = x[n] << e >>> e; fb = o >>> 32; kind = ArmOps.SUB64 - (e >>> 5); x[d] = fa - fb << e >>> e; }
            case ANDI -> x[d] = (x[n] & o >> 32) << e >>> e;
            case ORRI -> x[d] = (x[n] | o >> 32) << e >>> e;
            case EORI -> x[d] = (x[n] ^ o >> 32) << e >>> e;
            case ANDSI -> { fa = (x[n] & o >> 32) << e >>> e; kind = ArmOps.LOGIC64 - (e >>> 5); x[d] = fa; }
            case ADD -> x[d] = x[n] + (x[m] << (int) (o >>> 32)) << e >>> e;
            case SUB -> x[d] = x[n] - (x[m] << (int) (o >>> 32)) << e >>> e;
            case ADDS -> { fa = x[n] << e >>> e; fb = x[m] << (int) (o >>> 32) << e >>> e; kind = ArmOps.ADD64 - (e >>> 5); x[d] = fa + fb << e >>> e; }
            case SUBS -> { fa = x[n] << e >>> e; fb = x[m] << (int) (o >>> 32) << e >>> e; kind = ArmOps.SUB64 - (e >>> 5); x[d] = fa - fb << e >>> e; }
            case AND -> x[d] = (x[n] & x[m] << (int) (o >>> 32)) << e >>> e;
            case ORR -> x[d] = (x[n] | x[m] << (int) (o >>> 32)) << e >>> e;
            case EOR -> x[d] = (x[n] ^ x[m] << (int) (o >>> 32)) << e >>> e;
            case ANDS -> { fa = (x[n] & x[m] << (int) (o >>> 32)) << e >>> e; kind = ArmOps.LOGIC64 - (e >>> 5); x[d] = fa; }
            case BIC -> x[d] = (x[n] & ~(x[m] << (int) (o >>> 32))) << e >>> e;
            case ORN -> x[d] = (x[n] | ~(x[m] << (int) (o >>> 32))) << e >>> e;
            case ADDUW -> x[d] = x[n] + ((x[m] & 0xffffffffL) << (int) (o >>> 32)) << e >>> e;
            case ADDSW -> x[d] = x[n] + ((long) (int) x[m] << (int) (o >>> 32)) << e >>> e;
            case UBFM -> x[d] = x[n] << (int) (o >>> 32) >>> (int) (o >>> 40);
            case SBFM -> x[d] = x[n] << (int) (o >>> 32) >> (int) (o >>> 40) << e >>> e;
            case CSEL -> {
              int how = (int) (o >>> 32);
              long r;
              if (ArmOps.holds(how, ArmOps.nzcv(kind, fa, fb))) r = x[n];
              else {
                r = x[m];
                if ((how & 128) != 0) r = ~r;
                r += how >>> 6 & 1;
              }
              x[d] = r << e >>> e;
            }
            case CCMP -> { // d: the flags if the condition fails. imm: the condition, and 16 with an immediate operand above it
              int how = (int) (o >>> 32);
              if (ArmOps.holds(how, ArmOps.nzcv(kind, fa, fb))) {
                fb = (how & 16) != 0 ? how >>> 5 : x[m] << e >>> e;
                fa = x[n] << e >>> e;
                kind = ArmOps.SUB64 - (e >>> 5);
              } else { kind = ArmOps.RAW; fa = d; }
            }
            case MADD -> x[d] = x[(int) (o >>> 32) & 63] + x[n] * x[m] << e >>> e;
            case TLS -> x[d] = c.tls;
            case LSR -> x[d] = (x[n] << e >>> e) >>> (x[m] & 63 - e);
            case ASR -> x[d] = (e == 0 ? x[n] >> x[m] : (int) x[n] >> x[m]) << e >>> e;
            case LSL -> x[d] = x[n] << (x[m] & 63 - e) << e >>> e;
            case SHIFTED -> {
              int how = (int) (o >>> 32);
              long b = (how & 64) == 0 ? (x[m] << e >>> e) >>> how : (e == 0 ? x[m] : (int) x[m]) >> how, a = x[n];
              if ((how & 1 << 10) != 0) { // with flags
                fa = a << e >>> e;
                fb = b << e >>> e;
                kind = ((how & 1 << 9) != 0 ? ArmOps.LOGIC64 : (how & 1 << 8) != 0 ? ArmOps.SUB64 : ArmOps.ADD64) - (e >>> 5);
                if ((how & 1 << 9) != 0) fa &= fb;
              }
              x[d] = combine(how >>> 8 & 3 | how >>> 9 & 4, a, b) << e >>> e;
            }
            case UMULH -> x[d] = ArmOps.umulh(x[n], x[m]);
            case BFM -> { // imm: where the field starts, where it goes and its length less one
              long mask = -1L >>> 63 - (int) (o >>> 48);
              x[d] = x[d] & ~(mask << (int) (o >>> 40)) << e >>> e | (x[n] >>> (int) (o >>> 32) & mask) << (int) (o >>> 40);
            }
            case REV -> x[d] = Long.reverseBytes(x[n]) >>> e;

            case LDR1 -> { long a = x[n]; x[d] = ArmMemory.r1(mem, rd, a + (short) (o >>> 32)); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case LDR2 -> { long a = x[n]; x[d] = ArmMemory.r2(mem, rd, a + (short) (o >>> 32)); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case LDR4 -> { long a = x[n]; x[d] = ArmMemory.r4(mem, rd, a + (short) (o >>> 32)); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case LDR8 -> { long a = x[n]; x[d] = ArmMemory.r8(mem, rd, a + (short) (o >>> 32)); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case LDRSW -> { long a = x[n]; x[d] = (int) ArmMemory.r4(mem, rd, a + (short) (o >>> 32)); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case LDRD -> { // e: how many bytes
              long a = x[n], from = a + (short) (o >>> 32);
              v[d & 31] = e == 8 ? ArmMemory.r8(mem, rd, from) : mem.read(from, e);
              hi[d & 31] = 0;
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case LDRQ -> {
              long a = x[n], from = a + (short) (o >>> 32), low = ArmMemory.r8(mem, rd, from);
              hi[d & 31] = ArmMemory.r8(mem, rd, from + 8);
              v[d & 31] = low;
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case STR1 -> { long a = x[n]; ArmMemory.w1(mem, wr, a + (short) (o >>> 32), x[d]); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case STR2 -> { long a = x[n]; ArmMemory.w2(mem, wr, a + (short) (o >>> 32), x[d]); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case STR4 -> { long a = x[n]; ArmMemory.w4(mem, wr, a + (short) (o >>> 32), x[d]); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case STR8 -> { long a = x[n]; ArmMemory.w8(mem, wr, a + (short) (o >>> 32), x[d]); if (o >> 48 != 0) x[n] = a + (o >> 48); }
            case STRD -> {
              long a = x[n], where = a + (short) (o >>> 32);
              if (e == 8) ArmMemory.w8(mem, wr, where, v[d & 31]); else mem.write(where, e, v[d & 31]);
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case STRQ -> {
              long a = x[n], where = a + (short) (o >>> 32);
              ArmMemory.w8(mem, wr, where, v[d & 31]);
              ArmMemory.w8(mem, wr, where + 8, hi[d & 31]);
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case LDP8 -> {
              long a = x[n], from = a + (short) (o >>> 32);
              x[d] = ArmMemory.r8(mem, rd, from);
              x[m] = ArmMemory.r8(mem, rd, from + 8);
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case STP8 -> {
              long a = x[n], where = a + (short) (o >>> 32);
              ArmMemory.w8(mem, wr, where, x[d]);
              ArmMemory.w8(mem, wr, where + 8, x[m]);
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case LDP4 -> {
              long a = x[n], from = a + (short) (o >>> 32);
              x[d] = ArmMemory.r4(mem, rd, from);
              x[m] = ArmMemory.r4(mem, rd, from + 4);
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case STP4 -> {
              long a = x[n], where = a + (short) (o >>> 32);
              ArmMemory.w4(mem, wr, where, x[d]);
              ArmMemory.w4(mem, wr, where + 4, x[m]);
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case LDAR -> x[d] = mem.acquire(x[n], e);
            case STLR -> mem.release(x[n], e, x[d]);
            case LDPQ -> { // e: how many bytes each
              long a = x[n], from = a + (short) (o >>> 32);
              v[d & 31] = mem.read(from, e & 15 | e >>> 1 & 8);
              hi[d & 31] = e == 16 ? mem.read(from + 8, 8) : 0;
              v[m & 31] = mem.read(from + e, e & 15 | e >>> 1 & 8);
              hi[m & 31] = e == 16 ? mem.read(from + 24, 8) : 0;
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case STPQ -> {
              long a = x[n], where = a + (short) (o >>> 32);
              mem.write(where, e & 15 | e >>> 1 & 8, v[d & 31]);
              if (e == 16) mem.write(where + 8, 8, hi[d & 31]);
              mem.write(where + e, e & 15 | e >>> 1 & 8, v[m & 31]);
              if (e == 16) mem.write(where + 24, 8, hi[m & 31]);
              if (o >> 48 != 0) x[n] = a + (o >> 48);
            }
            case LDX -> { // e: how many bytes. imm: 1 if the index is a W register, 2 if it is signed, and its shift from bit 2
              int how = (int) (o >>> 32);
              long index = (how & 1) == 0 ? x[m] : (how & 2) != 0 ? (int) x[m] : x[m] & 0xffffffffL;
              x[d] = mem.read(x[n] + (index << (how >>> 2)), e);
            }
            case STX -> {
              int how = (int) (o >>> 32);
              long index = (how & 1) == 0 ? x[m] : (how & 2) != 0 ? (int) x[m] : x[m] & 0xffffffffL;
              mem.write(x[n] + (index << (how >>> 2)), e, x[d]);
            }
            case LDXV -> {
              int how = (int) (o >>> 32);
              long index = (how & 1) == 0 ? x[m] : (how & 2) != 0 ? (int) x[m] : x[m] & 0xffffffffL, from = x[n] + (index << (how >>> 2));
              long low = mem.read(from, e & 15 | e >>> 1 & 8);
              hi[d & 31] = e == 16 ? mem.read(from + 8, 8) : 0;
              v[d & 31] = low;
            }
            case STXV -> {
              int how = (int) (o >>> 32);
              long index = (how & 1) == 0 ? x[m] : (how & 2) != 0 ? (int) x[m] : x[m] & 0xffffffffL, where = x[n] + (index << (how >>> 2));
              mem.write(where, e & 15 | e >>> 1 & 8, v[d & 31]);
              if (e == 16) mem.write(where + 8, 8, hi[d & 31]);
            }
            case VCONST -> { long value = ArmOps.dup32(o >>> 32); v[d & 31] = value; hi[d & 31] = m == 0 ? 0 : value; }
            case VMOV -> { v[d & 31] = v[n & 31]; hi[d & 31] = m == 0 ? 0 : hi[n & 31]; }
            case FPU2 -> { v[d & 31] = scalar((int) (o >>> 32), v[n & 31], v[m & 31]); hi[d & 31] = 0; }
            case FCMP -> { fa = v[n & 31] << e >>> e; fb = (o >>> 32) != 0 ? 0 : v[m & 31] << e >>> e; kind = ArmOps.FCMP64 - (e >>> 5); }
            case FMOV -> { v[d & 31] = v[n & 31] << e >>> e; hi[d & 31] = 0; }
            case FTOX -> x[d] = v[n & 31] << e >>> e;
            case XTOF -> { v[d & 31] = x[n] << e >>> e; hi[d & 31] = 0; }
            case SCVTF -> { // e of the integer. imm: to double precision
              long value = e == 0 ? x[n] : (int) x[n];
              v[d & 31] = o >>> 32 != 0 ? Double.doubleToRawLongBits((double) value) : Float.floatToRawIntBits((float) value) & 0xffffffffL;
              hi[d & 31] = 0;
            }
            case V4S -> {
              int how = (int) (o >>> 32);
              long low = lanes(how, v[n & 31], v[m & 31]);
              hi[d & 31] = e == 0 ? 0 : lanes(how, hi[n & 31], hi[m & 31]);
              v[d & 31] = low;
            }
            case FMLA -> {
              long low = ArmOps.fmla2(v[d & 31], v[n & 31], v[m & 31]);
              hi[d & 31] = e == 0 ? 0 : ArmOps.fmla2(hi[d & 31], hi[n & 31], hi[m & 31]);
              v[d & 31] = low;
            }
            case DUP -> { long value = ArmOps.dup32(x[n]); v[d & 31] = value; hi[d & 31] = m == 0 ? 0 : value; }
            case LD1R -> {
              long a = x[n], value = ArmOps.dup32(ArmMemory.r4(mem, rd, a));
              v[d & 31] = value;
              hi[d & 31] = m == 0 ? 0 : value;
              x[n] = a + (o >>> 32);
            }

            // Branches. imm counts from the start of the page.
            case B -> { to = base + 4L * (int) (o >>> 32); break go; }
            case BL -> { x[30] = base + 4L * (k + 1); to = base + 4L * (int) (o >>> 32); break go; }
            case BCOND -> { to = base + 4L * (ArmOps.holds(d, ArmOps.nzcv(kind, fa, fb)) ? (int) (o >>> 32) : k + 1); break go; }
            case SUBSIB, SUBSB -> {
              fa = x[n] << e >>> e;
              fb = ((int) o & 127) == SUBSIB ? o >>> 32 : x[m] << (int) (o >>> 32) << e >>> e;
              kind = ArmOps.SUB64 - (e >>> 5);
              x[d] = fa - fb << e >>> e;
              long branch = ops[++k & WORDS - 1];
              to = base + 4L * (ArmOps.holds((int) (branch >>> 8), ArmOps.sub(fa, fb, 64 - e)) ? (int) (branch >>> 32) : k + 1);
              break go;
            }
            case ANDSIB -> {
              fa = (x[n] & o >> 32) << e >>> e;
              kind = ArmOps.LOGIC64 - (e >>> 5);
              x[d] = fa;
              long branch = ops[++k & WORDS - 1];
              to = base + 4L * (ArmOps.holds((int) (branch >>> 8), ArmOps.nz(fa, 64 - e)) ? (int) (branch >>> 32) : k + 1);
              break go;
            }
            case CBZ -> { to = base + 4L * (x[n] << e == 0 ? (int) (o >>> 32) : k + 1); break go; }
            case CBNZ -> { to = base + 4L * (x[n] << e != 0 ? (int) (o >>> 32) : k + 1); break go; }
            case TBZ -> { to = base + 4L * ((x[n] >>> d & 1) == 0 ? (int) (o >>> 32) : k + 1); break go; }
            case TBNZ -> { to = base + 4L * ((x[n] >>> d & 1) != 0 ? (int) (o >>> 32) : k + 1); break go; }
            case BR, RET -> { to = x[n]; break go; }
            case BLR -> { to = x[n]; x[30] = base + 4L * (k + 1); break go; }
            default -> throw new IllegalStateException();
          }
          if (++k == WORDS) { // fall into the next page
            count += WORDS;
            k = 0;
            base += 4096;
            ArmBlocks.Page next = blocks.known(base);
            long[] other = next == null ? null : next.ops;
            if (other == null) return base;
            page = next;
            ops = other;
          }
        }
        // The same checks as in ArmCpu.go, which does the rest.
        count += ++k;
        if (count > BUDGET || to == ret || x[31] > top || (to & 3) != 0) { k = 0; return to; }
        k = 0;
        if ((to & -4096) != base) {
          ArmBlocks.Page next = blocks.known(to);
          if (next == null) return to;
          long[] other = next.ops;
          if (other == null) return to;
          page = next;
          ops = other;
          base = to & -4096;
        }
        int index = (int) to >>> 2 & WORDS - 1;
        int hits = page.hits(index);
        if (hits == ArmBlocks.STOP || hits == ArmBlocks.CODE) return to;
        page.increment(index, hits);
        k = index;
        count -= index;
      }
    } catch (Throwable t) {
      if (c.exact) c.at(base + 4L * k);
      throw t;
    } finally {
      c.kind = kind;
      c.fa = fa;
      c.fb = fb;
      c.instructions += count + k;
    }
  }

  private static long combine(int how, long a, long b) {
    return switch (how) {
      case 0 -> a + b;
      case 1 -> a - b;
      case 2 -> a & b;
      case 3 -> a | b;
      default -> a ^ b;
    };
  }

  /** Scalar arithmetic by the four bits that select it, and 16 for double precision. */
  private static long scalar(int how, long a, long b) {
    if (how >= 16) {
      double x = Double.longBitsToDouble(a), y = Double.longBitsToDouble(b);
      return Double.doubleToRawLongBits(switch (how & 15) {
        case 0 -> x * y;
        case 1 -> x / y;
        case 2 -> x + y;
        case 3 -> x - y;
        case 4 -> Math.max(x, y);
        default -> Math.min(x, y);
      });
    }
    float x = Float.intBitsToFloat((int) a), y = Float.intBitsToFloat((int) b);
    return Float.floatToRawIntBits(switch (how) {
      case 0 -> x * y;
      case 1 -> x / y;
      case 2 -> x + y;
      case 3 -> x - y;
      case 4 -> Math.max(x, y);
      default -> Math.min(x, y);
    }) & 0xffffffffL;
  }

  private static final int FMUL = 0, FDIV = 1, FADD = 2, FSUB = 3, FMAX = 4, FMIN = 5;
  private static long lanes(int how, long a, long b) {
    return switch (how) {
      case FMUL -> ArmOps.fmul2(a, b);
      case FDIV -> ArmOps.fdiv2(a, b);
      case FADD -> ArmOps.fadd2(a, b);
      case FSUB -> ArmOps.fsub2(a, b);
      case FMAX -> ArmOps.fmax2(a, b);
      default -> ArmOps.fmin2(a, b);
    };
  }

  private static int field(int i, int at) { return i >>> at & 31; }
  private static int zr(int r) { return r == 31 ? ZERO : r; }
  private static int to(int r) { return r == 31 ? SINK : r; }
  private static long op(int op, int d, int n, int m, int e, long imm) {
    return op | (long) d << 8 | (long) n << 14 | (long) m << 20 | (long) e << 26 | imm << 32;
  }

  private static void decode(ArmMemory mem, long base, long[] ops, int k) {
    long o = decode(mem.fetch(base + 4L * k), k);
    int op = (int) o & 127, both = op == SUBSI ? SUBSIB : op == SUBS ? SUBSB : op == ANDSI ? ANDSIB : 0;
    if (both != 0 && k + 1 < WORDS) {
      long next = decode(mem.fetch(base + 4L * k + 4), k + 1);
      if (((int) next & 127) == BCOND) {
        ops[k + 1] = next; // before the one that relies on it
        o += both - op;
      }
    }
    ops[k] = o;
  }

  /** The instruction at word {@code k} of its page. Everything not named here is left to ArmCpu. */
  static long decode(int i, int k) {
    int d = i & 31, n = field(i, 5), m = field(i, 16), a = field(i, 10), narrow = i < 0 ? 0 : 32;
    long other = op(OTHER, 0, 0, 0, 0, i), flags = op(FLAGS, 0, 0, 0, 0, i);
    return switch (i >>> 25 & 15) {
      case 8, 9 -> immediate(i, k, d, n, narrow, other, flags);
      case 5, 13 -> register(i, d, n, m, a, narrow, flags);
      case 4, 6, 12, 14 -> memory(i, d, n, m, a, other);
      case 7, 15 -> vector(i, d, n, m, narrow, other, flags);
      case 10, 11 -> branch(i, k, d, n);
      default -> op(END, 0, 0, 0, 0, i);
    };
  }

  private static long vector(int i, int d, int n, int m, int narrow, long other, long flags) {
    if ((i & 0x5e000000) == 0x1e000000) {
      boolean wide = (i & 1 << 22) != 0;
      if ((i & 0xffa00c00) == 0x1e200800 && (i >>> 12 & 15) < 6) return op(FPU2, d, n, m, 0, i >>> 12 & 15 | (wide ? 16 : 0));
      if ((i & 0xffa0fc07) == 0x1e202000) return op(FCMP, 0, n, m, wide ? 0 : 32, i & 8);
      if ((i & 0xffbffc00) == 0x1e204000) return op(FMOV, d, n, 0, wide ? 0 : 32, 0);
      if ((i & 0x7fbffc00) == 0x1e220000) return op(SCVTF, d, zr(n), 0, narrow, wide ? 1 : 0);
      if ((i & 0xfffffc00) == 0x1e260000 || (i & 0xfffffc00) == 0x9e660000) return op(FTOX, to(d), n, 0, narrow, 0);
      if ((i & 0xfffffc00) == 0x1e270000 || (i & 0xfffffc00) == 0x9e670000) return op(XTOF, d, zr(n), 0, narrow, 0);
      return flags;
    }
    int full = i >>> 30 & 1;
    if ((i & 0x9ff80c00) == 0x0f000400) {
      int mode = i >>> 12 & 15;
      long value = ArmSimd.modified(i);
      return mode < 12 && (mode & 1) != 0 || (int) value != (int) (value >>> 32) ? other : op(VCONST, d, 0, full, 0, value);
    }
    if ((i & 0xbfe0fc00) == 0x0ea01c00 && n == m) return op(VMOV, d, n, full, 0, 0);
    if ((i & 0xbfe0fc00) == 0x0e20cc00) return op(FMLA, d, n, m, full, 0);
    int four = switch (i & 0xbfe0fc00) {
      case 0x2e20dc00 -> FMUL;
      case 0x2e20fc00 -> FDIV;
      case 0x0e20d400 -> FADD;
      case 0x0ea0d400 -> FSUB;
      case 0x0e20f400 -> FMAX;
      case 0x0ea0f400 -> FMIN;
      default -> -1;
    };
    if (four >= 0) return op(V4S, d, n, m, full, four);
    if ((i & 0xbfe7fc00) == 0x0e040c00 && (m & 7) == 4) return op(DUP, d, zr(n), full, 0, 0);
    return other;
  }

  private static long branch(int i, int k, int d, int n) {
    if ((i & 0x7c000000) == 0x14000000) return op(i < 0 ? BL : B, 0, 0, 0, 0, k + (i << 6 >> 6));
    if ((i & 0xff000010) == 0x54000000) return op(BCOND, i & 15, 0, 0, 0, k + (i << 8 >> 13));
    if ((i & 0x7e000000) == 0x34000000) return op((i & 1 << 24) != 0 ? CBNZ : CBZ, 0, zr(d), 0, i < 0 ? 0 : 32, k + (i << 8 >> 13));
    if ((i & 0x7e000000) == 0x36000000)
      return op((i & 1 << 24) != 0 ? TBNZ : TBZ, i >>> 26 & 32 | i >>> 19 & 31, zr(d), 0, 0, k + (i << 13 >> 18));
    if ((i & 0xfffffc1f) == 0xd61f0000) return op(BR, 0, zr(n), 0, 0, 0);
    if ((i & 0xfffffc1f) == 0xd65f0000) return op(RET, 0, zr(n), 0, 0, 0);
    if ((i & 0xfffffc1f) == 0xd63f0000) return op(BLR, 0, zr(n), 0, 0, 0);
    if ((i & 0xfffff01f) == 0xd503201f) return op(NOP, 0, 0, 0, 0, 0);
    if ((i & ~31) == 0xd53bd040) return op(TLS, to(d), 0, 0, 0, 0);
    return op(END, 0, 0, 0, 0, i);
  }

  private static long immediate(int i, int k, int d, int n, int narrow, long other, long flags) {
    int bits = i < 0 ? 64 : 32, how = i >>> 29 & 3, r = i >>> 16 & 63, s = i >>> 10 & 63, high = i >>> 22 & 1;
    switch (i >>> 23 & 7) {
      case 0, 1 -> {
        int delta = i << 8 >> 13 << 2 | how;
        return i < 0 ? op(ADR, to(d), 0, 0, 12, delta) : op(ADR, to(d), 0, 0, 0, delta + 4 * k);
      }
      case 2 -> {
        long value = (long) (i >>> 10 & 4095) << 12 * high;
        return switch (how) {
          case 0 -> op(ADDI, d, n, 0, narrow, value);
          case 1 -> op(ADDSI, to(d), n, 0, narrow, value);
          case 2 -> op(ADDI, d, n, 0, narrow, -value);
          default -> op(SUBSI, to(d), n, 0, narrow, value);
        };
      }
      case 4 -> {
        long value = ArmCpu.bitmask(high, r, s, bits);
        if (value == 0) return other;
        if (value == 0xffffffffL && bits == 64 && how == 0) return op(UBFM, d, zr(n), 0, 0, 32 | 32 << 8);
        if (bits == 32) value = (int) value;
        if (value != (int) value) return how == 3 ? flags : other;
        return op(how == 0 ? ANDI : how == 1 ? ORRI : how == 2 ? EORI : ANDSI, how == 3 ? to(d) : d, zr(n), 0, narrow, value);
      }
      case 5 -> {
        int shift = (i >>> 21 & 3) * 16, value = i >>> 5 & 65535;
        if (shift >= bits || how == 1) return other;
        if (how == 2) return op(MOVZ, to(d), 0, 0, shift, value);
        if (how == 3) return d == 31 ? op(NOP, 0, 0, 0, 0, 0) : op(MOVK, d, narrow, 0, shift, value);
        long all = ~((long) value << shift);
        return bits == 32 ? op(MOVU, to(d), 0, 0, 0, all) : all == (int) all ? op(ORRI, to(d), ZERO, 0, 0, all) : other;
      }
      case 6 -> {
        if (how == 3 || high != i >>> 31 || r >= bits || s >= bits) return other;
        if (how == 1) return d == 31 ? op(NOP, 0, 0, 0, 0, 0)
            : s < r ? op(BFM, d, zr(n), 0, narrow, bits - r << 8 | s << 16) : op(BFM, d, zr(n), 0, narrow, r | s - r << 16);
        int left = 63 - s, right = s < r ? left - (bits - r) : left + r;
        return op(how == 0 ? SBFM : UBFM, to(d), zr(n), 0, narrow, left | right << 8);
      }
      default -> { return other; }
    }
  }

  private static long register(int i, int d, int n, int m, int a, int narrow, long flags) {
    int bits = i < 0 ? 64 : 32, how = i >>> 29 & 3, type = i >>> 22 & 3, amount = i >>> 10 & 63;
    if ((i & 0x10000000) == 0) {
      boolean sum = (i & 1 << 24) != 0, extra = (i & 1 << 21) != 0;
      if (sum && extra) {
        int shift = amount & 7, from = amount >>> 3;
        if (type != 0 || shift > 4 || how != 0 || from != 2 && from != 3 && from != 6 && from != 7) return flags;
        return op(from == 2 ? ADDUW : from == 6 ? ADDSW : ADD, d, n, zr(m), narrow, shift);
      }
      if (amount >= bits || type == 3) return flags;
      if (type != 0) {
        int kind = sum ? how & 2 : how == 1 ? 3 : how == 2 ? 4 : 2; // see combine
        if (extra) return flags;
        if (sum) kind >>= 1;
        boolean test = sum ? (how & 1) != 0 : how == 3;
        return op(SHIFTED, to(d), zr(n), zr(m), narrow, amount | (type == 2 ? 64 : 0) | (kind & 3) << 8 | (kind & 4) << 9 | (test ? 1 << 10 : 0));
      }
      int op = sum ? switch (how) { case 0 -> ADD; case 1 -> ADDS; case 2 -> SUB; default -> SUBS; }
          : switch (how) { case 0 -> extra ? BIC : AND; case 1 -> extra ? ORN : ORR; case 2 -> extra ? -1 : EOR; default -> extra ? -1 : ANDS; };
      return op < 0 ? flags : op(op, to(d), zr(n), zr(m), narrow, amount);
    }
    if ((i & 0x3fe00800) == 0x1a800000) { // CSEL, CSINC, CSINV, CSNEG
      boolean invert = (i & 1 << 30) != 0, more = (i & 1024) != 0;
      return op(CSEL, to(d), zr(n), zr(m), narrow, i >>> 12 & 15 | (invert ? 128 : 0) | (more ? 64 : 0));
    }
    if ((i & 0x7fe00410) == 0x7a400000)
      return op(CCMP, i & 15, zr(n), (i & 2048) != 0 ? 0 : zr(m), narrow, i >>> 12 & 15 | ((i & 2048) != 0 ? 16 | m << 5 : 0));
    if ((i & 0x7fe08000) == 0x1b000000) return op(MADD, to(d), zr(n), zr(m), narrow, zr(a));
    if ((i & 0x7fe0fc00) == 0x1ac02400) return op(LSR, to(d), zr(n), zr(m), narrow, 0);
    if ((i & 0x7fe0fc00) == 0x1ac02800) return op(ASR, to(d), zr(n), zr(m), narrow, 0);
    if ((i & 0x7fe0fc00) == 0x1ac02000) return op(LSL, to(d), zr(n), zr(m), narrow, 0);
    if ((i & 0xffe0fc00) == 0x9bc07c00) return op(UMULH, to(d), zr(n), zr(m), 0, 0);
    if ((i & 0xfffffc00) == 0x5ac00800 || (i & 0xfffffc00) == 0xdac00c00) return op(REV, to(d), zr(n), 0, narrow, 0);
    return flags;
  }

  private static long memory(int i, int d, int n, int m, int a, long other) {
    int size = i >>> 30, op = i >>> 22 & 3;
    boolean vector = (i & 1 << 26) != 0;
    if ((i & 0x3a000000) == 0x28000000) { // pairs
      int mode = i >>> 23 & 3;
      boolean load = (op & 1) != 0;
      if (size == 3 || !vector && size == 1) return other;
      int bytes = vector ? 4 << size : size == 2 ? 8 : 4, delta = (i << 10 >> 25) * bytes;
      if (delta != (short) delta) return other;
      long imm = place(mode, delta);
      return vector ? op(load ? LDPQ : STPQ, d, n, a, bytes, imm)
          : load ? op(size == 2 ? LDP8 : LDP4, to(d), n, to(a), 0, imm) : op(size == 2 ? STP8 : STP4, zr(d), n, zr(a), 0, imm);
    }
    if ((i & 0x3ffffc00) == 0x08dffc00) return op(LDAR, to(d), n, 0, 1 << size, 0);
    if ((i & 0x3ffffc00) == 0x089ffc00) return op(STLR, zr(d), n, 0, 1 << size, 0);
    if ((i & 0xbffffc00) == 0x0d40c800) return op(LD1R, d, n, i >>> 30 & 1, 0, 0);
    if ((i & 0xbffffc00) == 0x0ddfc800) return op(LD1R, d, n, i >>> 30 & 1, 0, 4);
    if ((i & 0x3f000000) == 0x08000000 || (i & 0x3a000000) != 0x38000000) return other;
    if ((i & 0x3f200c00) == 0x38200000) return other;
    if (!vector && size == 3 && op == 2) return op(NOP, 0, 0, 0, 0, 0); // PRFM
    int bytes = 1 << size;
    boolean load = (op & 1) != 0;
    if (vector) {
      if (op >= 2) {
        if (size != 0) return other;
        bytes = 16;
      }
    } else if (op >= 2 && !(op == 2 && size == 2)) return other;
    if ((i & 1 << 24) == 0 && (i & 1 << 21) != 0) { // by a register
      int type = i >>> 13 & 7;
      if (!vector && op >= 2 || (i & 3072) != 2048 || (type & 2) == 0) return other;
      int shift = (i & 4096) != 0 ? Integer.numberOfTrailingZeros(bytes) : 0;
      return op(vector ? load ? LDXV : STXV : load ? LDX : STX, vector ? d : load ? to(d) : zr(d), n, zr(m), bytes,
          type & 1 ^ 1 | (type >>> 2) << 1 | shift << 2);
    }
    int offset = (i & 1 << 24) != 0 ? (i >>> 10 & 4095) * bytes : i << 11 >> 23;
    if (offset != (short) offset) return other;
    long imm = (i & 1 << 24) != 0 ? offset : place(i >>> 10 & 3, offset);
    if (vector) return bytes == 16 ? op(load ? LDRQ : STRQ, d, n, 0, 0, imm) : op(load ? LDRD : STRD, d, n, 0, bytes, imm);
    if (op == 2) return op(LDRSW, to(d), n, 0, 0, imm);
    return load ? op(LDR1 + size, to(d), n, 0, 0, imm) : op(STR1 + size, zr(d), n, 0, 0, imm);
  }

  /** Offset of the access and change of the base. Mode 1 adds after the access, 3 before it, 0 and 2 leave the base alone. */
  private static long place(int mode, int delta) {
    return (mode == 1 ? 0 : delta & 65535) | ((mode & 1) != 0 ? delta : 0) << 16;
  }
}
