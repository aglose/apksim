// Rule-based number formats (RBNF, UTS 35 part 3): numbers in words and ordinals, from CLDR's rules.
#import "Format_Private.h"

typedef struct {
  double base;
  double divisor;
  const char *body;
  char kind;
} Rule;  // kind: 0 a number, '-' -x, '.' x.x, 'I' Inf, 'N' NaN
typedef struct { char name[64]; Rule *rules; int count; } RuleSet;
typedef struct { RuleSet *sets; int count; int loc; } Rules;

static const Rules *load_rules(int loc, const char *key) {
  loc &= 0xFFFF;  // without a choice of digits
  static Rules *cache[2];  // of each locale, read once and kept: other threads may be spelling with them
  @synchronized([NSNumberFormatter class]) {
    Rules **kind = &cache[key[2] == 'o'];
    if (!*kind) *kind = calloc(apx_locale_count, sizeof(Rules));
    Rules *r = &(*kind)[loc];
    if (r->count) return r;
    const char *source = APXLoc(loc, key);
    if (!source) return NULL;
    r->loc = loc;
    char *text = strdup(source);  // the bodies point into it
    for (char *line = strtok(text, "\n"); line; line = strtok(NULL, "\n")) {
      if (*line == '%') {
        r->sets = realloc(r->sets, (r->count + 1) * sizeof(RuleSet));
        r->sets[r->count] = (RuleSet){{0}, NULL, 0};
        strlcpy(r->sets[r->count++].name, line, 64);
        continue;
      }
      RuleSet *set = &r->sets[r->count - 1];
      char *body = strchr(line, '\t');
      if (!body) continue;
      *body++ = 0;
      Rule rule = {0, 1, *body == '\'' ? body + 1 : body, 0};
      if (!strcmp(line, "-x")) rule.kind = '-';
      else if (!strcmp(line, "Inf")) rule.kind = 'I';
      else if (!strcmp(line, "NaN")) rule.kind = 'N';
      else if (strchr(line, 'x')) rule.kind = !strcmp(line, "x.x") || !strcmp(line, "x,x") ? '.' : '?';
      else {
        char *end;
        rule.base = strtod(line, &end);
        double radix = *end == '/' ? strtod(end + 1, &end) : 10;
        while (rule.base && rule.divisor * radix <= rule.base) rule.divisor *= radix;
        for (; *end == '>'; end++) rule.divisor /= radix;
      }
      set->rules = realloc(set->rules, (set->count + 1) * sizeof(Rule));
      set->rules[set->count++] = rule;
    }
    return r;
  }
}

static void spell(const Rules *r, const RuleSet *set, double v, APXBuf *out, int depth);

static const RuleSet *find_set(const Rules *r, const char *name, size_t n) {
  for (int i = 0; i < r->count; i++)
    if (strlen(r->sets[i].name) == n && !strncmp(r->sets[i].name, name, n)) return &r->sets[i];
  return NULL;
}
static void put_decimal(const Rules *r, double v, const char *pattern, size_t n, APXBuf *out) {
  char s[340];
  BOOL group = memchr(pattern, ',', n) != NULL;
  const char *separator = APXLoc(r->loc, "n.grp");
  int length = snprintf(s, sizeof s, "%.0f", v);
  const char *least = APXLoc(r->loc, "n.mgd");
  if (length < 3 + (least ? atoi(least) : 1)) group = NO;
  unichar zero = APXZeroDigit(r->loc);
  for (int i = 0; i < length; i++) {
    APXBufChar(out, s[i] >= '0' && s[i] <= '9' ? zero + s[i] - '0' : s[i]);
    if (group && i + 1 < length && (length - 1 - i) % 3 == 0) APXBufUTF8(out, separator, strlen(separator));
  }
}

#define LEFT "\xe2\x86\x90"   // ←
#define RIGHT "\xe2\x86\x92"  // →

static void apply(const Rules *r, const RuleSet *set, const Rule *rule, double v, APXBuf *out, int depth) {
  double whole = rule->kind == 0 ? floor(v / rule->divisor) : floor(v),
         rest = rule->kind == 0 ? fmod(v, rule->divisor) : v;
  const char *p = rule->body;
  while (*p) {
    if (*p == '[') {  // left out for an even multiple
      if (rule->kind == 0 && rest == 0) p = strchr(p, ']') + 1;
      else p++;
      continue;
    }
    if (*p == ']') { p++; continue; }
    if (!strncmp(p, "$(", 2)) {  // $(ordinal,one{st}other{th})$
      BOOL ordinal = p[2] == 'o';
      const char *end = strstr(p, ")$");
      int c = ordinal ? apx_plural_ordinal(APXLangOfData(r->loc), whole, (long)fmod(whole, 1e15), 0, 0, 0, 0)
                      : apx_plural_cardinal(APXPluralLang(r->loc), whole, (long)fmod(whole, 1e15), 0, 0, 0, 0);
      for (int pass = 0; pass < 2; pass++) {
        char want[16];
        int n = snprintf(want, sizeof want, "%s{", pass ? "other" : APXPluralNames[c]);
        const char *at = strstr(p, want);
        if (!at || at > end) continue;
        APXBufUTF8(out, at + n, strcspn(at + n, "}"));
        break;
      }
      p = end + 2;
      continue;
    }
    const char *mark = !strncmp(p, LEFT, 3) ? LEFT : !strncmp(p, RIGHT, 3) ? RIGHT : *p == '=' ? "=" : NULL;
    if (!mark) {
      size_t n = 1;
      while ((p[n] & 0xc0) == 0x80) n++;
      APXBufUTF8(out, p, n);
      p += n;
      continue;
    }
    size_t m = strlen(mark);
    const char *name = p + m, *end = strstr(name, mark);
    if (!end) return;
    size_t n = end - name;
    p = end + m;
    double value = mark[0] == '=' ? v : !strcmp(mark, LEFT) ? whole : rest;
    BOOL right = !strcmp(mark, RIGHT);
    if (rule->kind == '-' && right) value = -v;
    if (right && !n && !strncmp(p, RIGHT, 3)) {  // →→→: by the rule before this one
      p += 3;
      if (rule > set->rules) apply(r, set, rule - 1, value, out, depth + 1);
      continue;
    }
    const RuleSet *target = n && *name == '%' ? find_set(r, name, n) : set;
    if (rule->kind == '.' && right) {  // the fraction, digit by digit
      const char *digits = APXDoubleString(v - floor(v) == 0 ? 0.0 : v).UTF8String, *dot = strchr(digits, '.');
      for (const char *d = dot ? dot + 1 : ""; isdigit(*d); d++) {
        if (d != dot + 1) APXBufAscii(out, " ", 1);
        spell(r, target, *d - '0', out, depth + 1);
      }
      continue;
    }
    if (n && *name != '%') put_decimal(r, value, name, n, out);
    else if (target) spell(r, target, value, out, depth + 1);
  }
}

static void spell(const Rules *r, const RuleSet *set, double v, APXBuf *out, int depth) {
  if (depth > 40) return;
  char kind = v != v ? 'N' : isinf(v) ? 'I' : v < 0 ? '-' : v != floor(v) ? '.' : 0;
  const Rule *found = NULL;
  for (int i = 0; i < set->count; i++) {
    const Rule *rule = &set->rules[i];
    if (kind ? rule->kind == kind : rule->kind == 0 && rule->base <= v) found = rule;
    if (kind && found) break;
  }
  if (!found && kind == '.') {  // by the rule for the nearest integer, which may hand the fraction on
    for (int i = 0; i < set->count; i++)
      if (set->rules[i].kind == 0 && set->rules[i].base <= floor(v + 0.5)) found = &set->rules[i];
  }
  if (!found && kind == '-') {
    APXBufAscii(out, "-", 1);
    return spell(r, set, -v, out, depth + 1);
  }
  if (!found) return;
  // "one hundred", not "ten hundred-zero": an even multiple goes by the rule before, when this one's base is not one.
  if (!kind && found > set->rules && fmod(v, found->divisor) == 0 && fmod(found->base, found->divisor) != 0 &&
      strstr(found->body, RIGHT) && found[-1].kind == 0)
    found--;
  apply(r, set, found, v, out, depth);
}

NSString *APXSpell(int loc, const char *key, NSNumber *number) {
  const Rules *r = load_rules(loc, key);
  if (!r) return nil;
  double v = number.doubleValue;
  if (key[2] == 'o' || fabs(v) >= 1e15) v = rint(v);
  APXBuf b = {0};
  spell(r, &r->sets[0], v, &b, 0);
  return APXBufString(&b);
}
