#include "Bidi.h"
#include "BidiTables.h"
#include <stdlib.h>
#include <string.h>

enum { MAX_DEPTH = 125, NONE = -1 };
#define COUNT(a) (sizeof(a) / sizeof *(a))

static uint32_t char_at(const uint16_t *t, size_t i, size_t n) {
  if ((t[i] & 0xFC00) == 0xD800 && i + 1 < n && (t[i + 1] & 0xFC00) == 0xDC00)
    return 0x10000 + ((t[i] & 0x3FFu) << 10) + (t[i + 1] & 0x3FF);
  return t[i];
}
static bool is_low(const uint16_t *t, size_t i) {
  return i > 0 && (t[i] & 0xFC00) == 0xDC00 && (t[i - 1] & 0xFC00) == 0xD800;
}
static int class_of(uint32_t c) {
  size_t lo = 0, hi = COUNT(bidi_classes);
  while (hi - lo > 1) {
    size_t mid = (lo + hi) / 2;
    if (bidi_classes[mid] >> 8 <= c) lo = mid; else hi = mid;
  }
  return bidi_classes[lo] & 0xFF;
}

bool apx_bidi_needed(const uint16_t *t, size_t n) {
  for (size_t i = 0; i < n; i++) {
    uint16_t c = t[i];
    if (c < 0x590) continue;
    if (c < 0x900 || (c >= 0xFB1D && c < 0xFE00) || (c >= 0xFE70 && c < 0xFEFF)) return true;
    if (c == 0x200F || (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069)) return true;
    if ((c & 0xFC00) == 0xD800) {
      uint32_t whole = char_at(t, i, n);
      if ((whole >= 0x10800 && whole < 0x11000) || (whole >= 0x1E800 && whole < 0x1F000)) return true;
    }
  }
  return false;
}

static bool is_isolate(int k) { return k == LRI || k == RLI || k == FSI; }
static bool is_removed(int k) { return k == BN || k == LRE || k == RLE || k == LRO || k == RLO || k == PDF; }  // X9
static bool is_neutral(int k) { return k == B || k == S || k == WS || k == ON || is_isolate(k) || k == PDI; }
// The direction that N0 to N2 see in a class.
static int strong(int k) { return k == L ? L : k == R || k == AL || k == EN || k == AN ? R : NONE; }

// P2, P3: the level that the first letter outside isolates gives; of an isolate, up to the PDI that ends it.
static int first_level(const uint8_t *k, size_t n, bool isolate) {
  int depth = 0;
  for (size_t i = 0; i < n; i++) {
    if (is_isolate(k[i])) depth++;
    else if (k[i] == PDI) {
      if (!depth && isolate) return NONE;
      depth -= depth > 0;
    } else if (!depth && (k[i] == L || k[i] == R || k[i] == AL)) return k[i] != L;
  }
  return NONE;
}

// X1 to X8. kind gets the direction that an override forces on a character.
static void explicit_levels(const uint8_t *original, uint8_t *kind, uint8_t *level, size_t n, int base) {
  struct { int level, forced; bool isolate; } stack[MAX_DEPTH + 2] = {{base, NONE, false}}, *top = stack;
  int lost_isolates = 0, lost_embeddings = 0, isolates = 0;
  for (size_t i = 0; i < n; i++) {
    int k = original[i];
    switch (k) {
      case RLE: case LRE: case RLO: case LRO: case RLI: case LRI: case FSI: {
        bool isolate = is_isolate(k), rtl = k == RLE || k == RLO || k == RLI;
        level[i] = top->level;
        if (isolate && top->forced != NONE) kind[i] = top->forced;
        if (k == FSI) rtl = first_level(original + i + 1, n - i - 1, true) == 1;
        int next = rtl ? (top->level + 1) | 1 : (top->level + 2) & ~1;
        if (next <= MAX_DEPTH && !lost_isolates && !lost_embeddings) {
          isolates += isolate;
          *++top = (typeof(*top)){next, k == RLO ? R : k == LRO ? L : NONE, isolate};
        } else if (isolate) {
          lost_isolates++;
        } else if (!lost_isolates) {
          lost_embeddings++;
        }
        break;
      }
      case PDI:
        if (lost_isolates) {
          lost_isolates--;
        } else if (isolates) {
          lost_embeddings = 0;
          while (!top->isolate) top--;
          top--;
          isolates--;
        }
        level[i] = top->level;
        if (top->forced != NONE) kind[i] = top->forced;
        break;
      case PDF:
        level[i] = top->level;
        if (lost_isolates) break;
        if (lost_embeddings) lost_embeddings--;
        else if (!top->isolate && top > stack) top--;
        break;
      case B: level[i] = base; break;
      default:
        level[i] = top->level;
        if (top->forced != NONE && k != BN) kind[i] = top->forced;
    }
  }
}

// One isolating run sequence: the characters at[0..n) are all of one level.
typedef struct {
  const uint16_t *text;
  const uint8_t *original;
  uint8_t *kind;
  size_t *at, n, length;
  int level, before, after;  // sos and eos
} Sequence;

static void weak(Sequence *s) {  // W1 to W7
  uint8_t *k = s->kind;
  size_t n = s->n, *at = s->at;
  int last = s->before, letter = s->before;
  for (size_t i = 0; i < n; i++) {
    uint8_t *p = &k[at[i]];
    if (*p == NSM) *p = last;
    last = is_isolate(*p) || *p == PDI ? ON : *p;
    if (*p == L || *p == R || *p == AL) letter = *p;
    if (*p == EN && letter == AL) *p = AN;
  }
  for (size_t i = 0; i < n; i++)
    if (k[at[i]] == AL) k[at[i]] = R;
  for (size_t i = 1; i + 1 < n; i++) {
    int left = k[at[i - 1]], right = k[at[i + 1]];
    if (left == right && ((left == EN && (k[at[i]] == ES || k[at[i]] == CS)) || (left == AN && k[at[i]] == CS)))
      k[at[i]] = left;
  }
  for (size_t i = 0; i < n;) {
    if (k[at[i]] != ET) {
      i++;
      continue;
    }
    size_t j = i;
    while (j < n && k[at[j]] == ET) j++;
    if ((i > 0 && k[at[i - 1]] == EN) || (j < n && k[at[j]] == EN))
      for (size_t m = i; m < j; m++) k[at[m]] = EN;
    i = j;
  }
  letter = s->before;
  for (size_t i = 0; i < n; i++) {
    uint8_t *p = &k[at[i]];
    if (*p == ES || *p == ET || *p == CS) *p = ON;
    if (*p == L || *p == R) letter = *p;
    if (*p == EN && letter == L) *p = L;
  }
}

// Two pairs are canonically equal.
static uint16_t same_bracket(uint16_t c) { return c == 0x2329 ? 0x3008 : c == 0x232A ? 0x3009 : c; }
static uint16_t closing_of(uint16_t c) {  // 0 when c does not open
  size_t lo = 0, hi = COUNT(bidi_brackets);
  while (lo < hi) {
    size_t mid = (lo + hi) / 2;
    if (bidi_brackets[mid][0] < c) lo = mid + 1; else hi = mid;
  }
  return lo < COUNT(bidi_brackets) && bidi_brackets[lo][0] == c ? bidi_brackets[lo][1] : 0;
}
static bool closes(uint16_t c) {
  for (size_t i = 0; i < COUNT(bidi_brackets); i++)
    if (bidi_brackets[i][1] == c) return true;
  return false;
}

static void resolve_pair(Sequence *s, size_t open, size_t close) {
  uint8_t *k = s->kind;
  int along = s->level & 1 ? R : L, found = NONE;
  for (size_t i = open + 1; i < close && found != along; i++) {
    int d = strong(k[s->at[i]]);
    if (d != NONE) found = d;
  }
  if (found == NONE) return;
  if (found != along) {  // only the other direction inside: it counts when it was the direction before as well
    int before = NONE;
    for (size_t i = open; i-- > 0 && before == NONE;) before = strong(k[s->at[i]]);
    if (before == NONE) before = s->before;
    if (before != found) found = along;
  }
  size_t both[] = {open, close};
  for (int b = 0; b < 2; b++) {
    k[s->at[both[b]]] = found;
    for (size_t i = both[b] + 1; i < s->n && s->original[s->at[i]] == NSM; i++) k[s->at[i]] = found;
  }
}
static void brackets(Sequence *s) {  // N0
  struct { uint16_t close; size_t at; } stack[63];
  int depth = 0;
  size_t *partner = NULL;  // of an opening bracket in the sequence, 0 for none
  for (size_t i = 0; i < s->n; i++) {
    uint16_t c = s->text[s->at[i]];
    if (s->kind[s->at[i]] != ON || (c > 0x7D && c < 0xF3A)) continue;
    uint16_t close = closing_of(c);
    if (close) {
      if (depth == 63) break;
      stack[depth].close = same_bracket(close);
      stack[depth++].at = i;
    } else if (depth && closes(c)) {
      for (int d = depth - 1; d >= 0; d--) {
        if (stack[d].close != same_bracket(c)) continue;
        if (!partner && !(partner = calloc(s->n, sizeof *partner))) abort();
        partner[stack[d].at] = i;
        depth = d;
        break;
      }
    }
  }
  if (!partner) return;
  for (size_t i = 0; i < s->n; i++)
    if (partner[i]) resolve_pair(s, i, partner[i]);
  free(partner);
}

static void neutral(Sequence *s) {  // N1, N2
  uint8_t *k = s->kind;
  for (size_t i = 0; i < s->n;) {
    if (!is_neutral(k[s->at[i]])) {
      i++;
      continue;
    }
    size_t j = i;
    while (j < s->n && is_neutral(k[s->at[j]])) j++;
    int left = i ? strong(k[s->at[i - 1]]) : s->before, right = j < s->n ? strong(k[s->at[j]]) : s->after;
    int d = left == right ? left : s->level & 1 ? R : L;
    for (; i < j; i++) k[s->at[i]] = d;
  }
}

static void sequences(Sequence *s, uint8_t *level, int base) {  // X10
  const uint8_t *original = s->original;
  size_t n = s->length, *partner = malloc(n * sizeof *partner), *open = malloc(n * sizeof *open), depth = 0;
  s->at = malloc(n * sizeof *s->at);
  if (!partner || !open || !s->at) abort();
  for (size_t i = 0; i < n; i++) {
    partner[i] = n;
    if (is_isolate(original[i])) {
      open[depth++] = i;
    } else if (original[i] == PDI && depth) {
      partner[i] = open[--depth];
      partner[open[depth]] = i;
    }
  }
  uint8_t *levels = malloc(n);  // of the explicit rules: level gets the results
  if (!levels) abort();
  memcpy(levels, level, n);
  size_t last = n;  // the character before the run, without what X9 removes
  for (size_t start = 0; start < n; start++) {
    if (is_removed(original[start])) continue;
    bool begins = last == n || levels[last] != levels[start];
    size_t before = last;
    last = start;
    if (!begins || (original[start] == PDI && partner[start] < n)) continue;
    s->level = levels[start];
    s->n = 0;
    size_t end = start, i = start, final = start;
    for (;;) {
      for (end = n; i < n; i++) {
        if (is_removed(original[i])) continue;
        if (levels[i] != s->level) {
          end = i;
          break;
        }
        s->at[s->n++] = final = i;
      }
      if (!is_isolate(original[final]) || partner[final] == n) break;
      i = partner[final];
    }
    int above = before < n ? levels[before] : base;
    int below = end < n && !is_isolate(original[final]) ? levels[end] : base;
    s->before = (above > s->level ? above : s->level) & 1 ? R : L;
    s->after = (below > s->level ? below : s->level) & 1 ? R : L;
    weak(s);
    brackets(s);
    neutral(s);
    for (size_t j = 0; j < s->n; j++) {  // I1, I2
      int k = s->kind[s->at[j]];
      level[s->at[j]] += s->level & 1 ? k != R : k == R ? 1 : k == L ? 0 : 2;
    }
  }
  free(partner), free(open), free(levels), free(s->at);
}

int apx_bidi_levels(const uint16_t *text, size_t n, int base, uint8_t *levels) {
  if (!n) return base > 0;
  uint8_t *original = malloc(2 * n), *kind = original + n;
  if (!original) abort();
  for (size_t i = 0; i < n; i++) original[i] = is_low(text, i) ? BN : class_of(char_at(text, i, n));
  if (base < 0) base = first_level(original, n, false) == 1;
  memcpy(kind, original, n);
  explicit_levels(original, kind, levels, n, base);
  Sequence s = {.text = text, .original = original, .kind = kind, .length = n};
  sequences(&s, levels, base);
  // L1, for the paragraph's end and separators; what X9 removed goes with the character before it.
  int previous = base;
  for (size_t i = 0; i < n; i++) {
    if (is_removed(original[i])) levels[i] = previous;
    previous = levels[i];
  }
  bool trailing = true;
  for (size_t i = n; i-- > 0;) {
    int k = original[i];
    if (k == S || k == B) trailing = true;
    else if (k != WS && !is_isolate(k) && k != PDI && !is_removed(k)) trailing = false;
    else if (is_low(text, i)) continue;
    if (trailing) levels[i] = base;
  }
  free(original);
  return base;
}

uint16_t apx_bidi_mirror(uint16_t c) {
  if (c < '(' || (c > '}' && c < 0xAB)) return c;
  uint16_t close = closing_of(c);
  if (close) return close;
  for (size_t i = 0; i < COUNT(bidi_brackets); i++)
    if (bidi_brackets[i][1] == c) return bidi_brackets[i][0];
  for (size_t i = 0; i < COUNT(bidi_mirrors); i++)
    for (int k = 0; k < 2; k++)
      if (bidi_mirrors[i][k] == c) return bidi_mirrors[i][!k];
  return c;
}

// ---- Arabic ----

static const uint16_t *shapes_of(uint16_t c) {
  size_t lo = 0, hi = COUNT(arabic_shapes);
  while (lo < hi) {
    size_t mid = (lo + hi) / 2;
    if (arabic_shapes[mid][0] < c) lo = mid + 1; else hi = mid;
  }
  return lo < COUNT(arabic_shapes) && arabic_shapes[lo][0] == c ? arabic_shapes[lo] : NULL;
}
static bool is_vowel_sign(uint16_t c) {  // between letters that join all the same
  return (c >= 0x610 && c <= 0x61A) || (c >= 0x64B && c <= 0x65F) || c == 0x670 || (c >= 0x6D6 && c <= 0x6DC) ||
         (c >= 0x6DF && c <= 0x6E4) || c == 0x6E7 || c == 0x6E8 || (c >= 0x6EA && c <= 0x6ED);
}
enum { ISOLATED = 1, FINAL, INITIAL, MEDIAL };
static bool reaches_back(uint16_t c) {
  const uint16_t *s = shapes_of(c);
  return c == 0x640 || c == 0x200D || (s && s[FINAL]);
}
static bool reaches_on(uint16_t c) {
  const uint16_t *s = shapes_of(c);
  return c == 0x640 || c == 0x200D || (s && s[INITIAL]);
}

void apx_arabic_shapes(const uint16_t *text, size_t n, uint16_t *out) {
  bool joined = false;  // the letter before reaches this one
  for (size_t i = 0; i < n; i++) {
    uint16_t c = text[i];
    out[i] = c;
    if (is_vowel_sign(c)) continue;
    const uint16_t *s = c >= 0x621 && c < 0x700 ? shapes_of(c) : NULL;
    if (!s) {
      joined = reaches_on(c);
      continue;
    }
    size_t next = i + 1;
    while (next < n && is_vowel_sign(text[next])) next++;
    uint16_t after = next < n ? text[next] : 0;
    bool from = joined && s[FINAL];
    if (c == 0x644 && (after == 0x622 || after == 0x623 || after == 0x625 || after == 0x627)) {
      // Lam and alef are always one sign.
      out[i] = (after == 0x622 ? 0xFEF5 : after == 0x623 ? 0xFEF7 : after == 0x625 ? 0xFEF9 : 0xFEFB) + from;
      for (size_t k = i + 1; k < next; k++) out[k] = text[k];
      out[next] = 0x200B;
      i = next;
      joined = false;
      continue;
    }
    bool on = s[INITIAL] && after && reaches_back(after);
    out[i] = s[from ? (on ? MEDIAL : FINAL) : on ? INITIAL : ISOLATED];
    joined = on;
  }
}
