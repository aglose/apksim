// Barcodes: Code 128 (ISO/IEC 15417), Aztec (ISO/IEC 24778) and PDF417 (ISO/IEC 15438). The tables of bars are those of the files that read them.
#include "Barcodes.h"
#include "Scan.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static void *room(size_t count, size_t size) {
  void *p = calloc(count ? count : 1, size);
  if (!p) abort();
  return p;
}
static bool digit(int c) { return c >= '0' && c <= '9'; }

// ---- Code 128 ----
enum { MOST_128 = 1000, FAR = 1 << 29 };
uint8_t *apx_code128_make(const uint8_t *data, size_t length, int *width) {
  if (!length || length > MOST_128) return NULL;
  int n = (int)length, (*cost)[3] = room((size_t)n + 1, sizeof *cost);
  uint8_t (*step)[3] = room((size_t)n + 1, sizeof *step), *words = room(length * 2 + 4, 1);  // step: 0 to 2 goes to that set first, 3 says it, 4 says it in the other one
  bool fine = true;
  for (int i = 0; i < n; i++) fine &= data[i] < 128;
  for (int i = n; i-- > 0;) {  // from the end: how many words the rest needs in each of the sets A, B and C
    bool in[2] = {data[i] < 96, data[i] >= 32};
    for (int s = 0; s < 3; s++) {
      cost[i][s] = FAR;
      if (s == 2 && i + 1 < n && digit(data[i]) && digit(data[i + 1])) cost[i][s] = 1 + cost[i + 2][s], step[i][s] = 3;
      if (s < 2 && in[s]) cost[i][s] = 1 + cost[i + 1][s], step[i][s] = 3;
      if (s < 2 && !in[s] && in[!s]) cost[i][s] = 2 + cost[i + 1][s], step[i][s] = 4;
    }
    int now[3] = {cost[i][0], cost[i][1], cost[i][2]};
    for (int s = 0; s < 3; s++)
      for (int t = 0; t < 3; t++) if (t != s && now[t] + 1 < cost[i][s]) cost[i][s] = now[t] + 1, step[i][s] = (uint8_t)t;
  }
  uint8_t *out = NULL;
  if (fine) {
    int set = 1, count = 0;
    if (cost[0][2] < cost[0][set]) set = 2;
    if (cost[0][0] < cost[0][set]) set = 0;
    if (step[0][set] < 3) set = step[0][set];
    words[count++] = (uint8_t)(103 + set);
    for (int i = 0; i < n;) {
      int how = step[i][set], c = data[i];
      if (how < 3) words[count++] = how == 2 ? 99 : how == 1 ? 100 : 101, set = how;
      else if (set == 2) words[count++] = (uint8_t)((c - '0') * 10 + data[i + 1] - '0'), i += 2;
      else {
        if (how == 4) words[count++] = 98;
        words[count++] = (uint8_t)(c < 32 ? c + 64 : c - 32), i++;
      }
    }
    int sum = words[0];
    for (int i = 1; i < count; i++) sum = (sum + words[i] * i) % 103;
    words[count++] = (uint8_t)sum, words[count++] = 106;
    *width = count * 11 + 2;
    out = room((size_t)*width, 1);
    int at = 0;
    for (int i = 0; i < count; i++)
      for (int k = 0; k < 6; k++)
        for (int m = apx_code128_widths[words[i]][k] - '0'; m > 0; m--) out[at++] = !(k & 1);
    out[at] = out[at + 1] = 1;
  }
  free(cost), free(step), free(words);
  return out;
}

// ---- Aztec: the message ----
typedef struct { uint8_t *bit; int count, most; } Bits;
static void put(Bits *b, int value, int bits) {
  if (b->count + bits > b->most) {
    b->most = b->most * 2 + 1024;
    b->bit = realloc(b->bit, (size_t)b->most);
    if (!b->bit) abort();
  }
  while (bits-- > 0) b->bit[b->count++] = value >> bits & 1;
}
enum { UPPER, LOWER, MIXED, DIGIT, PUNCT, BYTES, SETS = BYTES + 3, MOST_AZTEC = 4000 };  // BYTES + s: among bytes that began in the set s
static int in_set(int s, const uint8_t *d, int left, int *taken) {  // the code of what comes next, 0: it has none
  static const char MIX[28] = {0, ' ', 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 27, 28, 29, 30, 31, '@', '\\', '^', '_', '`', '|', '~', 127};
  static const char MARKS[] = "!\"#$%&'()*+,-./:;<=>?[]{}";
  int c = d[0];
  *taken = 1;
  if (s == PUNCT) {
    static const char pairs[4][3] = {"\r\n", ". ", ", ", ": "};
    for (int i = 0; i < 4 && left > 1; i++) if (!memcmp(d, pairs[i], 2)) return *taken = 2, i + 2;
    const char *at = c ? strchr(MARKS, c) : NULL;
    return c == '\r' ? 1 : at ? (int)(at - MARKS) + 6 : 0;
  }
  if (s == DIGIT) return digit(c) ? c - '0' + 2 : c == ' ' ? 1 : c == ',' ? 12 : c == '.' ? 13 : 0;
  if (s == MIXED) {
    for (int i = 1; i < 28; i++) if (MIX[i] == c) return i;
    return 0;
  }
  int first = s == UPPER ? 'A' : 'a';
  return c == ' ' ? 1 : c >= first && c < first + 26 ? c - first + 2 : 0;
}
static int bits_of(int set) { return set == DIGIT ? 4 : 5; }
// From one set to the next: the code that leads there, one after the other. 0: not at once.
static const uint8_t LATCH[5][5] = {{0, 28, 29, 30, 0}, {0, 0, 29, 30, 0}, {29, 28, 0, 0, 30}, {14, 0, 0, 0, 0}, {31, 0, 0, 0, 0}};
typedef struct { uint8_t how, to, code, taken; } Move;  // how: 1 a latch, 2 said in this set, 3 said in the set `to` after a shift, 4 bytes begin, 5 a byte, 6 bytes end
static void message_bits(const uint8_t *d, int n, Bits *out) {
  int (*cost)[SETS] = room((size_t)n + 1, sizeof *cost);
  Move (*move)[SETS] = room((size_t)n + 1, sizeof *move);
  for (int i = n - 1; i >= 0; i--) {
    for (int s = 0; s < SETS; s++) {
      cost[i][s] = FAR;
      if (s >= BYTES) {
        cost[i][s] = 8 + cost[i + 1][s], move[i][s] = (Move){5, (uint8_t)s, 0, 1};
        continue;
      }
      int taken, code = in_set(s, d + i, n - i, &taken);
      if (code) cost[i][s] = bits_of(s) + cost[i + taken][s], move[i][s] = (Move){2, (uint8_t)s, (uint8_t)code, (uint8_t)taken};
      for (int t = UPPER; t <= PUNCT; t += PUNCT) {  // a shift is for one character
        if (s == t || s == PUNCT || (t == UPPER && s != LOWER && s != DIGIT) || !(code = in_set(t, d + i, n - i, &taken))) continue;
        int all = bits_of(s) + 5 + cost[i + taken][s];
        if (all < cost[i][s]) cost[i][s] = all, move[i][s] = (Move){3, (uint8_t)t, (uint8_t)code, (uint8_t)taken};
      }
    }
    for (int round = 0; round < 5; round++)
      for (int s = 0; s < SETS; s++) {
        if (s >= BYTES) {
          int back = cost[i][s - BYTES];
          if (back < cost[i][s]) cost[i][s] = back, move[i][s] = (Move){6, (uint8_t)(s - BYTES), 0, 0};
          continue;
        }
        for (int t = 0; t < 5; t++)
          if (LATCH[s][t] && bits_of(s) + cost[i][t] < cost[i][s]) cost[i][s] = bits_of(s) + cost[i][t], move[i][s] = (Move){1, (uint8_t)t, LATCH[s][t], 0};
        // The head of the bytes costs 10 bits; that a long run has a longer one hardly matters.
        if (s <= MIXED && 18 + cost[i + 1][BYTES + s] < cost[i][s]) cost[i][s] = 18 + cost[i + 1][BYTES + s], move[i][s] = (Move){4, (uint8_t)(BYTES + s), 0, 0};
      }
  }
  for (int i = 0, s = UPPER; i < n;) {
    Move m = move[i][s];
    if (m.how == 1) put(out, m.code, bits_of(s)), s = m.to;
    else if (m.how == 2) put(out, m.code, bits_of(s)), i += m.taken;
    else if (m.how == 3) put(out, m.to == PUNCT ? 0 : s == DIGIT ? 15 : 28, bits_of(s)), put(out, m.code, 5), i += m.taken;
    else {
      int in = m.to, count = 1;  // the first one is said in any case, so that this ends
      while (i + count < n && move[i + count][in].how == 5) count++;
      for (int left = count; left > 0;) {
        int part = left > 62 ? (left > 2047 + 31 ? 2047 + 31 : left) : left > 31 ? 31 : left;
        put(out, 31, 5);
        if (part > 31) put(out, 0, 5), put(out, part - 31, 11);
        else put(out, part, 5);
        for (int k = 0; k < part; k++) put(out, d[i + k], 8);
        i += part, left -= part;
      }
      s = in - BYTES;
    }
  }
  free(cost), free(move);
}

// ---- Aztec: the picture ----
static int word_bits(int layers) { return layers <= 2 ? 6 : layers <= 8 ? 8 : layers <= 22 ? 10 : 12; }
static int all_bits(int layers, bool compact) { return ((compact ? 88 : 112) + 16 * layers) * layers; }
// No word may be all light or all dark: such a one gets another bit at its end, and what would have been there goes into the next. Returns how many.
static int stuff(const Bits *b, int size, uint16_t *out) {
  int n = 0, ones = (1 << size) - 1;
  for (int at = 0; at < b->count; n++) {
    int v = 0;
    for (int k = 0; k < size; k++) v = v << 1 | (at + k < b->count ? b->bit[at + k] : 1);
    if (v >> 1 == 0 || v >> 1 == ones >> 1) v = v >> 1 ? ones - 1 : 1, at += size - 1;
    else at += size;
    if (out) out[n] = (uint16_t)v;
  }
  return n;
}
static uint8_t *aztec(const uint16_t *message, int data, int layers, bool compact, int *side) {
  int size = word_bits(layers), poly = size == 6 ? 0x43 : size == 8 ? 0x12D : size == 10 ? 0x409 : 0x1069, total = all_bits(layers, compact), count = total / size;
  if (data < 1 || data >= count || data > (compact ? 64 : 2048)) return NULL;
  uint16_t *words = room((size_t)count, sizeof *words);
  memcpy(words, message, (size_t)data * sizeof *words);
  apx_rs_append(words, count, count - data, size, poly);
  int half = compact ? 5 + 2 * layers : 7 + 2 * layers + (2 * layers + 6) / 15, w = 2 * half + 1, base = (compact ? 11 : 14) + layers * 4, place[160];
  uint8_t *dark = room((size_t)(w * w), 1);
#define AT(x, y) dark[(half + (y)) * w + half + (x)]
  for (int i = 0; i < base; i++) {  // as ScanAztec.c has it: every sixteenth line of a full code is only there for the alignment
    int middle = base / 2, k = i < middle ? middle - 1 - i : i - middle, off = k + k / 15 + 1;
    place[i] = compact ? i - middle : i < middle ? -off : off;
  }
  if (!compact)
    for (int line = -(half / 16) * 16; line <= half; line += 16)
      for (int k = -half; k <= half; k++) AT(k, line) = AT(line, k) = !(k & 1);
  for (int layer = 0, at = 0; layer < layers; layer++) {
    int row = (layers - layer) * 4 + (compact ? 9 : 12), low = layer * 2, high = base - 1 - low;
#define BIT(i) ((i) < total % size ? 0 : words[((i) - total % size) / size] >> (size - 1 - ((i) - total % size) % size) & 1)
    for (int j = 0; j < row; j++)
      for (int k = 0; k < 2; k++) {
        int i = at + j * 2 + k;
        AT(place[low + k], place[low + j]) = BIT(i);
        AT(place[low + j], place[high - k]) = BIT(i + row * 2);
        AT(place[high - k], place[high - j]) = BIT(i + row * 4);
        AT(place[high - j], place[low + k]) = BIT(i + row * 6);
      }
    at += row * 8;
  }
  int r = compact ? 5 : 7;
  for (int y = 1 - r; y < r; y++)
    for (int x = 1 - r; x < r; x++) AT(x, y) = !((abs(x) > abs(y) ? abs(x) : abs(y)) & 1);
  // The line around the rings: which way is up, how many layers, and how many words the message has.
  for (int k = -r; k <= r; k++) AT(k, -r) = AT(k, r) = AT(-r, k) = AT(r, k) = 0;
  static const int8_t corner[6][2] = {{-1, -1}, {-2, -1}, {-1, -2}, {1, -1}, {1, -2}, {1, 2}};  // 2: one step from the corner
  for (int i = 0; i < 6; i++) {
    int x = corner[i][0], y = corner[i][1];
    AT(abs(x) == 2 ? x / 2 * (r - 1) : x * r, abs(y) == 2 ? y / 2 * (r - 1) : y * r) = 1;
  }
  uint16_t mode[10] = {0};
  int part = compact ? 7 : 10, first = compact ? 2 : 4, v = compact ? (layers - 1) << 6 | (data - 1) : (layers - 1) << 11 | (data - 1);
  for (int i = 0; i < first; i++) mode[i] = (uint16_t)(v >> 4 * (first - 1 - i) & 15);
  apx_rs_append(mode, part, part - first, 4, 0x13);
  for (int n = 0; n < 4 * part; n++) {
    int i = n % part, o = compact ? i - 3 : i - 5 + i / 5, bit = mode[n / 4] >> (3 - n % 4) & 1;
    const int x[4] = {o, r, -o, -r}, y[4] = {-r, o, r, -o};
    AT(x[n / part], y[n / part]) = (uint8_t)bit;
  }
#undef BIT
#undef AT
  free(words);
  *side = w;
  return dark;
}
uint8_t *apx_aztec_make(const uint8_t *data, size_t length, int percent, int layers, int compact, int *side) {
  if (!length || length > MOST_AZTEC || percent < 0 || percent > 99 || layers < 0 || layers > 32) return NULL;
  Bits bits = {0};
  message_bits(data, (int)length, &bits);
  uint8_t *out = NULL;
  for (int full = compact == 0; full < (compact == 1 ? 1 : 2) && !out; full++)
    for (int l = layers ? layers : 1; l <= (layers ? layers : full ? 32 : 4) && (full || l <= 4) && !out; l++) {
      int size = word_bits(l), count = all_bits(l, !full) / size, needs = stuff(&bits, size, NULL);
      if (needs > (full ? 2048 : 64) || needs + 3 + (count * percent + 99) / 100 > count) continue;  // three words more than the part of the code, as the standard has it
      uint16_t *words = room((size_t)needs, sizeof *words);
      stuff(&bits, size, words);
      out = aztec(words, needs, l, !full, side);
      free(words);
    }
  free(bits.bit);
  return out;
}
uint8_t *apx_aztec_words(const uint8_t *packed, size_t bytes, int count, int layers, bool compact, int *side) {
  if (layers < 1 || layers > (compact ? 4 : 32) || count < 1 || count > 2048) return NULL;
  int size = word_bits(layers);
  if (bytes < ((size_t)(count * size) + 7) / 8) return NULL;
  uint16_t words[2048] = {0};
  for (int i = 0; i < count * size; i++) words[i / size] = (uint16_t)(words[i / size] << 1 | (packed[i / 8] >> (7 - i % 8) & 1));
  return aztec(words, count, layers, compact, side);
}

// ---- PDF417 ----
enum { P = 929, MOST_WORDS = 928 };
typedef struct { int word[MOST_WORDS + 1], count; } Words;
static void say(Words *w, int word) {
  if (w->count <= MOST_WORDS) w->word[w->count++] = word;
}
static bool texty(int c) { return (c >= 32 && c < 127) || c == '\t' || c == '\r' || c == '\n'; }
static void say_text(Words *w, const uint8_t *d, int n) {
  static const char MIXES[] = "0123456789&\r\t,:#-.$/+%*=^", MARKS[] = ";<>@[\\]_`~!\r\t,:\n-.$/\"|*()?{}'";
  enum { ALPHA, LOWER, MIX, MARK };
  int set = ALPHA, half = -1;
#define HALF(v) ({ int v_ = (v); if (half < 0) half = v_; else say(w, half * 30 + v_), half = -1; })
  for (int i = 0; i < n; i++) {
    int c = d[i], next = i + 1 < n ? d[i + 1] : 0;
    bool upper = c >= 'A' && c <= 'Z', lower = c >= 'a' && c <= 'z';
    const char *mix = strchr(MIXES, c), *mark = strchr(MARKS, c);
    if (set == MARK && !mark) HALF(29), set = ALPHA;
    if (c == ' ' && set != MARK) HALF(26);
    else if (upper) {
      if (set == LOWER && !(next >= 'A' && next <= 'Z')) HALF(27);
      else if (set == LOWER) HALF(28), HALF(28), set = ALPHA;
      else if (set == MIX) HALF(28), set = ALPHA;
      HALF(c - 'A');
    } else if (lower) {
      if (set != LOWER) HALF(27), set = LOWER;
      HALF(c - 'a');
    } else if (mix && set != MARK) {
      if (set != MIX && mark && !strchr(MIXES, next)) HALF(29), HALF((int)(mark - MARKS));  // one alone
      else {
        if (set != MIX) HALF(28), set = MIX;
        HALF((int)(mix - MIXES));
      }
    } else {  // a mark
      if (set != MARK) HALF(29);
      HALF((int)(mark - MARKS));
    }
  }
  if (half >= 0) HALF(29);
#undef HALF
}
static void say_digits(Words *w, const uint8_t *d, int n) {  // up to 44 after a 1, as one number to the base of 900
  for (int from = 0; from < n; from += 44) {
    int part = n - from < 44 ? n - from : 44, out[16], count = 0;
    uint8_t number[45] = {1};
    for (int i = 0; i < part; i++) number[i + 1] = (uint8_t)(d[from + i] - '0');
    for (bool more = true; more && count < 16;) {
      int rest = 0;
      more = false;
      for (int i = 0; i <= part; i++) rest = rest * 10 + number[i], number[i] = (uint8_t)(rest / 900), rest %= 900, more |= number[i] > 0;
      out[count++] = rest;
    }
    while (count) say(w, out[--count]);
  }
}
static void say_bytes(Words *w, const uint8_t *d, int n) {
  say(w, n % 6 ? 901 : 924);
  int i = 0;
  for (; n - i >= 6; i += 6) {
    uint64_t all = 0;
    int out[5];
    for (int k = 0; k < 6; k++) all = all << 8 | d[i + k];
    for (int k = 4; k >= 0; k--) out[k] = (int)(all % 900), all /= 900;
    for (int k = 0; k < 5; k++) say(w, out[k]);
  }
  for (; i < n; i++) say(w, d[i]);
}
// Annex P has the lengths: from 13 digits on their own mode is shorter, and less than 5 characters are not worth leaving the bytes for.
static bool stacked_message(Words *w, const uint8_t *d, int n, int mode, bool tell) {
  bool text = true;  // which mode it is in
  if (mode) {
    for (int i = 0; i < n; i++) if (mode == 1 ? !digit(d[i]) : mode == 2 && !texty(d[i])) return false;
    if (mode == 1) say(w, 902), say_digits(w, d, n);
    if (mode == 2 && tell) say(w, 900);
    if (mode == 2) say_text(w, d, n);
    if (mode == 3) say_bytes(w, d, n);
    return true;
  }
  if (tell && texty(d[0])) say(w, 900);
  for (int i = 0; i < n;) {
    int digits = 0, letters = 0, bytes = 0;
    while (i + digits < n && digit(d[i + digits])) digits++;
    if (digits >= 13) {
      say(w, 902), say_digits(w, d + i, digits);
      i += digits, text = false;
      continue;
    }
    for (int run = 0; i + letters < n && texty(d[i + letters]); letters++) {  // up to where many digits begin
      run = digit(d[i + letters]) ? run + 1 : 0;
      if (run == 13) { letters -= 12; break; }
    }
    if (letters >= 5 || (letters && i + letters == n) || (letters && text && i + letters < n && texty(d[i + letters]))) {
      if (!text) say(w, 900);
      say_text(w, d + i, letters);
      i += letters, text = true;
      continue;
    }
    for (int run = 0; i + bytes < n && run < 5; bytes++) run = texty(d[i + bytes]) ? run + 1 : 0;
    if (i + bytes <= n && bytes >= 5) {
      int run = 0;
      while (run < 5 && texty(d[i + bytes - 1 - run])) run++;
      if (run == 5) bytes -= 5;
    }
    if (bytes < 1) bytes = 1;
    say_bytes(w, d + i, bytes);
    i += bytes, text = false;
  }
  return true;
}
static void line(uint8_t *out, int *at, int bits, int count) {
  while (count-- > 0) out[(*at)++] = bits >> count & 1;
}
uint8_t *apx_stacked_words(const int *message, int count, int rows, int columns, bool compact, int *width) {
  int total = rows * columns, checks = total - count, level = 0;
  if (rows < 3 || rows > 90 || columns < 1 || columns > 30 || total > MOST_WORDS || count < 1) return NULL;
  while (level < 8 && 2 << level < checks) level++;
  if (2 << level != checks) return NULL;
  int word[MOST_WORDS], by[513] = {1}, rest[513] = {0};
  for (int i = 0; i < count; i++) if ((word[i] = message[i]) < 0 || word[i] >= P) return NULL;
  for (int i = 1, x = 3; i <= checks; i++, x = x * 3 % P)  // the product of (x - 3^1) to (x - 3^checks), the highest power first
    for (int k = i; k > 0; k--) by[k] = (by[k] + (P - x) * by[k - 1]) % P;
  for (int i = 0; i < count; i++) {
    int top = (word[i] + rest[0]) % P;
    memmove(rest, rest + 1, (size_t)checks * sizeof *rest);
    for (int k = 0; k < checks; k++) rest[k] = (rest[k] + top * (P - by[k + 1])) % P;
    rest[checks] = 0;
  }
  for (int i = 0; i < checks; i++) word[count + i] = (P - rest[i]) % P;  // so that nothing remains
  *width = 17 * (columns + (compact ? 2 : 4)) + 1;
  uint8_t *out = room((size_t)(*width * rows), 1);
  for (int r = 0; r < rows; r++) {
    int at = r * *width, third = r / 3 * 30, about[3] = {(rows - 1) / 3, level * 3 + (rows - 1) % 3, columns - 1};
    line(out, &at, 0x1FEA8, 17);  // 8 dark, and then 1 1 1 1 1 1 3
#define WORD(v) do { out[at++] = 1; line(out, &at, apx_stacked_bars(r, v), 15); out[at++] = 0; } while (0)
    WORD(third + about[r % 3]);
    for (int c = 0; c < columns; c++) WORD(word[r * columns + c]);
    if (!compact) WORD(third + about[(r + 2) % 3]);
    if (compact) out[at++] = 1;
    else line(out, &at, 0x3FA29, 18);  // 7 1 1 3 1 1 1 2 1
#undef WORD
  }
  return out;
}
uint8_t *apx_stacked_make(const uint8_t *data, size_t length, const ApxStackedRules *rules, int *width, int *rows) {
  if (!length || length > 3000 || rules->level > 8 || rules->rows < 0 || rules->columns < 0) return NULL;
  Words w = {.count = 1};
  if (!stacked_message(&w, data, (int)length, rules->mode, rules->tell) || w.count > MOST_WORDS) return NULL;
  int level = rules->level >= 0 ? rules->level : w.count <= 40 ? 2 : w.count <= 160 ? 3 : w.count <= 320 ? 4 : 5, checks = 2 << level;
  int best_rows = 0, best_columns = 0;
  double best = INFINITY;
  for (int free = 0; free < 2 && !best_rows; free++)
    for (int c = rules->columns ? rules->columns : 1; c <= (rules->columns ? rules->columns : 30); c++)
      for (int r = rules->rows ? rules->rows : 3; r <= (rules->rows ? rules->rows : 90); r++) {
        int wide = 17 * c, tall = r * rules->tall;
        if (c * r < w.count + checks || c * r > MOST_WORDS) continue;
        if (!free && ((rules->most_width && wide > rules->most_width) || (rules->most_height && tall > rules->most_height) || wide < rules->least_width || tall < rules->least_height)) continue;
        double off = fabs(log((double)wide / tall / rules->ratio)) + 0.02 * (c * r - w.count - checks) / c;  // of two that are alike the one with less filling
        if (off < best) best = off, best_rows = r, best_columns = c;
        if (free || (!rules->least_height && !rules->rows)) break;  // more rows would only be filled
      }
  if (!best_rows) return NULL;
  while (w.count < best_rows * best_columns - checks) say(&w, 900);
  w.word[0] = w.count;
  *rows = best_rows;
  return apx_stacked_words(w.word, w.count, best_rows, best_columns, rules->compact, width);
}
