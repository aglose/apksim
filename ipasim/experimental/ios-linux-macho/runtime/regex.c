// Regular expressions for NSRegularExpression, on PCRE2. Patterns are written in ICU's syntax; translate() turns what
// PCRE2 spells differently (\uhhhh, set operations such as [a-z&&[^aeiou]], long property names) into its own, and refuses
// what only PCRE2 knows. Known differences: a lookbehind of variable length (ICU allows a bounded one) and \N{NAME} do not
// compile; the inline flag (?w) is ignored.
#define PCRE2_CODE_UNIT_WIDTH 16
#include <pcre2.h>

#include "host.h"

struct ApxRegex { pcre2_code *code; uint32_t groups; };

typedef struct { uint16_t *p; size_t n, cap; } Out;
static void put(Out *o, uint32_t c) {
  if (o->n + 2 > o->cap) o->p = realloc(o->p, (o->cap = o->cap * 2 + 64) * 2);
  o->p[o->n++] = c;
}
static void puts16(Out *o, const char *s) { while (*s) put(o, (uint8_t)*s++); }
static void put_range(Out *o, const uint16_t *s, size_t from, size_t to) { while (from < to) put(o, s[from++]); }
static int hex(uint32_t c) { return c >= '0' && c <= '9' ? (int)c - '0' : c >= 'a' && c <= 'f' ? (int)c - 87 : c >= 'A' && c <= 'F' ? (int)c - 55 : -1; }

typedef struct { const uint16_t *s; size_t n, i; Out *o; } In;

static bool same_name(const uint16_t *s, size_t n, const char *name) {  // as Unicode compares them: case, _, - and spaces aside
  size_t k = 0;
  for (size_t i = 0; i < n; i++) {
    if (s[i] == '_' || s[i] == '-' || s[i] == ' ') continue;
    if ((s[i] | 32) != name[k]) return false;
    k++;
  }
  return !name[k];
}
// One escape, at the backslash. False when it is wrong.
static bool escape(In *p) {
  const uint16_t *s = p->s;
  if (p->i + 1 >= p->n) return false;
  uint32_t c = s[p->i + 1];
  if (c == 'u' || c == 'U') {
    int digits = c == 'u' ? 4 : 8;
    uint32_t v = 0;
    for (int k = 0; k < digits; k++) {
      int h = p->i + 2 + k < p->n ? hex(s[p->i + 2 + k]) : -1;
      if (h < 0) return false;
      v = v << 4 | h;
    }
    p->i += 2 + digits;
    if (c == 'u' && v >= 0xd800 && v < 0xdc00 && p->i + 5 < p->n && s[p->i] == '\\' && s[p->i + 1] == 'u') {
      uint32_t low = 0;
      for (int k = 0; k < 4; k++) low = low << 4 | (hex(s[p->i + 2 + k]) & 15);
      if (low >= 0xdc00 && low < 0xe000) v = 0x10000 + ((v - 0xd800) << 10) + (low - 0xdc00), p->i += 6;
    }
    if (v > 0x10ffff || (v >= 0xd800 && v < 0xe000)) return false;
    char text[16];
    snprintf(text, sizeof text, "\\x{%x}", v);
    puts16(p->o, text);
    return true;
  }
  if (c == '0') {
    uint32_t v = 0;
    size_t i = p->i + 2;
    for (int k = 0; k < 3 && i < p->n && s[i] >= '0' && s[i] <= '7' && v * 8 + s[i] - '0' <= 0377; k++) v = v * 8 + s[i++] - '0';
    if (i == p->i + 2) return false;
    p->i = i;
    char text[16];
    snprintf(text, sizeof text, "\\x{%x}", v);
    puts16(p->o, text);
    return true;
  }
  if ((c == 'p' || c == 'P') && p->i + 2 < p->n && s[p->i + 2] == '{') {
    size_t from = p->i + 3, end = from;
    while (end < p->n && s[end] != '}') end++;
    if (end == p->n) return false;
    bool negated = c == 'P';
    if (from < end && s[from] == '^') negated = !negated, from++;
    size_t eq = from;
    while (eq < end && s[eq] != '=') eq++;
    if (eq < end && (same_name(s + from, eq - from, "gc") || same_name(s + from, eq - from, "generalcategory"))) from = eq + 1;
    else if (eq < end && !same_name(s + from, eq - from, "sc") && !same_name(s + from, eq - from, "script") &&
             !same_name(s + from, eq - from, "scx") && !same_name(s + from, eq - from, "scriptextensions")) return false;
    else if (eq < end) from = eq + 1;
    static const char *const names[][2] = {{"letter", "L"}, {"uppercaseletter", "Lu"}, {"lowercaseletter", "Ll"}, {"titlecaseletter", "Lt"},
        {"casedletter", "L&"}, {"lc", "L&"}, {"modifierletter", "Lm"}, {"otherletter", "Lo"}, {"mark", "M"}, {"nonspacingmark", "Mn"},
        {"spacingmark", "Mc"}, {"enclosingmark", "Me"}, {"number", "N"}, {"decimalnumber", "Nd"}, {"letternumber", "Nl"}, {"othernumber", "No"},
        {"punctuation", "P"}, {"punct", "P"}, {"connectorpunctuation", "Pc"}, {"dashpunctuation", "Pd"}, {"openpunctuation", "Ps"},
        {"closepunctuation", "Pe"}, {"initialpunctuation", "Pi"}, {"finalpunctuation", "Pf"}, {"otherpunctuation", "Po"}, {"symbol", "S"},
        {"mathsymbol", "Sm"}, {"currencysymbol", "Sc"}, {"modifiersymbol", "Sk"}, {"othersymbol", "So"}, {"separator", "Z"},
        {"spaceseparator", "Zs"}, {"lineseparator", "Zl"}, {"paragraphseparator", "Zp"}, {"other", "C"}, {"control", "Cc"}, {"format", "Cf"},
        {"surrogate", "Cs"}, {"privateuse", "Co"}, {"unassigned", "Cn"}, {"digit", "Nd"}};
    puts16(p->o, negated ? "\\P{" : "\\p{");
    size_t k = 0, count = sizeof names / sizeof *names;
    while (k < count && !same_name(s + from, end - from, names[k][0])) k++;
    if (k < count) puts16(p->o, names[k][1]);
    else put_range(p->o, s, from, end);
    put(p->o, '}');
    p->i = end + 1;
    return true;
  }
  if (c == 'N' || c == 'g' || c == 'K' || c == 'C' || c == 'o') return false;  // PCRE2's own, or a gap
  put_range(p->o, s, p->i, p->i + 2);
  p->i += 2;
  return true;
}

// A set, at its '['. One that only lists characters is copied; one with sets inside becomes a group of alternatives and
// lookaheads that matches one character.
static bool set(In *p, int depth) {
  const uint16_t *s = p->s;
  if (depth > 50) return false;
  Out *out = p->o, plain = {0}, others = {0}, before = {0};
  int members = 0;
  bool negated = false, ok = false, operators = false;
  size_t i = p->i + 1;
  if (i < p->n && s[i] == '^') negated = true, i++;
  p->i = i;
  bool first = true;
  while (p->i < p->n) {
    uint32_t c = s[p->i];
    if (c == ']' && !first) { ok = true; p->i++; break; }
    uint32_t next = p->i + 1 < p->n ? s[p->i + 1] : 0;
    if (c == '[' && next == ':') {  // [:alpha:]
      size_t e = p->i + 2;
      while (e + 1 < p->n && !(s[e] == ':' && s[e + 1] == ']') && s[e] != ']') e++;
      if (e + 1 < p->n && s[e] == ':' && s[e + 1] == ']') {
        put_range(&plain, s, p->i, e + 2);
        p->i = e + 2;
        members++, first = false;
        continue;
      }
    }
    bool and = c == '&' && next == '&', minus = c == '-' && next == '-';
    if ((and || minus) && !first) {
      // So far "A"; the rest, B, limits it: (?=A)B, or A without B.
      operators = true;
      Out left = {0};
      puts16(&left, "(?:");
      if (plain.n) put(&left, '['), put_range(&left, plain.p, 0, plain.n), put(&left, ']');
      if (plain.n && others.n) put(&left, '|');
      if (others.n) put_range(&left, others.p, 0, others.n);
      put(&left, ')');
      plain.n = others.n = 0;
      Out joined = {0};
      put_range(&joined, before.p, 0, before.n);
      puts16(&joined, "(?=");
      put_range(&joined, left.p, 0, left.n);
      put(&joined, ')');
      free(left.p);
      free(before.p);
      before = joined;
      p->i += 2;
      if (minus) {
        // The set after it is taken away.
        if (p->i >= p->n || s[p->i] != '[') break;
        puts16(&before, "(?!");
        p->o = &before;
        bool good = set(p, depth + 1);
        p->o = out;
        if (!good) break;
        put(&before, ')');
        puts16(&others, "(?s:.)");
      }
      continue;
    }
    first = false;
    members++;
    if (c == '[') {
      if (others.n) put(&others, '|');
      p->o = &others;
      bool good = set(p, depth + 1);
      p->o = out;
      if (!good) break;
      continue;
    }
    if (c == '\\') {
      p->o = &plain;
      bool good = escape(p);
      p->o = out;
      if (!good) break;
      continue;
    }
    put(&plain, c);
    p->i++;
  }
  if (ok && !operators && !others.n) {
    put(out, '[');
    if (negated) put(out, '^');
    put_range(out, plain.p, 0, plain.n);
    put(out, ']');
  } else if (ok) {
    puts16(out, negated ? "(?:(?!" : "(?:");
    put_range(out, before.p, 0, before.n);
    puts16(out, "(?:");
    if (plain.n) put(out, '['), put_range(out, plain.p, 0, plain.n), put(out, ']');
    if (plain.n && others.n) put(out, '|');
    put_range(out, others.p, 0, others.n);
    if (!plain.n && !others.n) ok = false;
    puts16(out, negated ? "))(?s:.))" : "))");
  }
  free(plain.p);
  free(others.p);
  free(before.p);
  return ok && members;
}

static bool translate(In *p) {
  const uint16_t *s = p->s;
  while (p->i < p->n) {
    uint32_t c = s[p->i], next = p->i + 1 < p->n ? s[p->i + 1] : 0;
    if (c == '\\') {
      if (next == 'Q') {
        size_t e = p->i + 2;
        while (e < p->n && !(s[e] == '\\' && e + 1 < p->n && s[e + 1] == 'E')) e++;
        e = e < p->n ? e + 2 : e;
        put_range(p->o, s, p->i, e);
        p->i = e;
      } else if (!escape(p)) return false;
      continue;
    }
    if (c == '[') {
      if (!set(p, 0)) return false;
      continue;
    }
    if (c == '{') {  // an interval, or an error
      size_t e = p->i + 1;
      while (e < p->n && s[e] >= '0' && s[e] <= '9') e++;
      if (e == p->i + 1) return false;
      if (e < p->n && s[e] == ',') for (e++; e < p->n && s[e] >= '0' && s[e] <= '9'; e++) {}
      if (e >= p->n || s[e] != '}') return false;
      put_range(p->o, s, p->i, e + 1);
      p->i = e + 1;
      continue;
    }
    if (c == '(' && next == '*') return false;
    if (c == '(' && next == '?') {
      uint32_t k = p->i + 2 < p->n ? s[p->i + 2] : 0;
      if (!k || (k < 128 && strchr("PRC&|'(+0123456789", k))) return false;
      if (k == '#' || k == '<' || k == '=' || k == '!' || k == '>' || k == ':') {
        put_range(p->o, s, p->i, p->i + 3);
        p->i += 3;
        if (k == '#') for (; p->i < p->n && s[p->i] != ')'; p->i++) put(p->o, s[p->i]);
        continue;
      }
      puts16(p->o, "(?");
      for (p->i += 2; p->i < p->n && s[p->i] != ')' && s[p->i] != ':'; p->i++) {
        if (s[p->i] >= 128 || !strchr("imsxw-", s[p->i])) return false;
        if (s[p->i] != 'w') put(p->o, s[p->i]);
      }
      continue;
    }
    put(p->o, c);
    p->i++;
  }
  return true;
}

ApxRegex *apx_regex_compile(const uint16_t *pattern, size_t n, int options) {
  uint32_t flags = PCRE2_UTF | PCRE2_UCP | PCRE2_MATCH_INVALID_UTF;
  if (options & APX_REGEX_CASELESS) flags |= PCRE2_CASELESS;
  if (options & APX_REGEX_DOTALL) flags |= PCRE2_DOTALL;
  if (options & APX_REGEX_MULTILINE) flags |= PCRE2_MULTILINE;
  if (options & APX_REGEX_COMMENTS) flags |= PCRE2_EXTENDED;
  Out o = {0};
  put(&o, 0);
  o.n = 0;
  if (options & APX_REGEX_LITERAL) {
    flags = PCRE2_UTF | PCRE2_MATCH_INVALID_UTF | PCRE2_LITERAL | (options & APX_REGEX_CASELESS ? PCRE2_CASELESS : 0);
    put_range(&o, pattern, 0, n);
  } else if (!translate(&(In){pattern, n, 0, &o})) {
    free(o.p);
    return NULL;
  }
  pcre2_compile_context *cc = pcre2_compile_context_create(NULL);
  pcre2_set_newline(cc, options & APX_REGEX_UNIX_LINES ? PCRE2_NEWLINE_LF : PCRE2_NEWLINE_ANY);
  int error;
  size_t at;
  pcre2_code *code = pcre2_compile(o.p, o.n, flags, &error, &at, cc);
  pcre2_compile_context_free(cc);
  free(o.p);
  if (!code) return NULL;
  pcre2_jit_compile(code, PCRE2_JIT_COMPLETE);  // without it, matches are only slower
  ApxRegex *r = malloc(sizeof *r);
  r->code = code;
  pcre2_pattern_info(code, PCRE2_INFO_CAPTURECOUNT, &r->groups);
  return r;
}
void apx_regex_free(ApxRegex *r) {
  if (r) pcre2_code_free(r->code);
  free(r);
}
int apx_regex_groups(const ApxRegex *r) { return r->groups; }
int apx_regex_group_number(const ApxRegex *r, const uint16_t *name, size_t n) {
  uint16_t z[128];
  if (n >= 128) return -1;
  memcpy(z, name, n * 2);
  z[n] = 0;
  int number = pcre2_substring_number_from_name(r->code, z);
  return number > 0 ? number : -1;
}

int apx_regex_match(const ApxRegex *r, const uint16_t *s, size_t len, size_t from, size_t to, size_t at, int options, size_t *ranges) {
  uint32_t flags = options & APX_REGEX_ANCHORED ? PCRE2_ANCHORED : 0;
  size_t base = from;
  if (options & (APX_REGEX_NO_ANCHORING_BOUNDS | APX_REGEX_TRANSPARENT)) base = 0;
  if (options & APX_REGEX_NO_ANCHORING_BOUNDS && to < len) flags |= PCRE2_NOTEOL;
  pcre2_match_data *data = pcre2_match_data_create_from_pattern(r->code, NULL);
  static const uint16_t none[1];
  const uint16_t *subject = s ? s + base : none;
  int n = pcre2_match(r->code, subject, to - base, at - base, flags, data, NULL);
  if (n == PCRE2_ERROR_JIT_STACKLIMIT) n = pcre2_match(r->code, subject, to - base, at - base, flags | PCRE2_NO_JIT, data, NULL);
  if (n > 0) {
    const size_t *v = pcre2_get_ovector_pointer(data);
    for (uint32_t i = 0; i < 2 * (r->groups + 1); i++) ranges[i] = i / 2 < (uint32_t)n && v[i] != PCRE2_UNSET ? v[i] + base : SIZE_MAX;
  }
  pcre2_match_data_free(data);
  return n > 0 ? 1 : n == PCRE2_ERROR_NOMATCH ? 0 : -1;
}
