// Driver for tests/stage.py: reads layers of OpenUSD with frameworks/System/SceneKit/Stage.c, looks at all that is in them, and does so with damaged ones.
//   show FILE...              what is in them, in one line each: parts, fields, numbers, words
//   fuzz SEED COUNT FILE...   damages the files in memory; ends with 1 if one breaks a promise of Stage.h or takes a second
#include "../frameworks/System/SceneKit/Stage.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static long parts, fields, numbers, words, refused;
static int bad;
static void look(ApxLayer *l, const ApxDatum *d, int depth) {  // touches all of it
  if (!d || depth > 6) return;
  static volatile double sum;
  if (d->kind == APX_NUMBERS) {
    if (d->count && !d->sides) bad = 1, puts("numbers without sides");
    for (size_t i = 0, n = (size_t)d->count * d->sides; i < n; i++) sum += d->numbers[i];
    numbers += (long)d->count * d->sides;
  } else if (d->kind == APX_WORDS) for (uint32_t i = 0; i < d->count; i++) words += strlen(d->words[i]) > 0;
  else if (d->kind == APX_ARCS) for (uint32_t i = 0; i < d->count; i++) words += strlen(d->arcs[i].file) + strlen(d->arcs[i].path) > 0;
  else if (d->kind == APX_SAMPLES) for (uint32_t i = 0; i < d->count; i++) sum += d->samples.times[i], look(l, apx_sample(l, d, i), depth + 1);
  else if (d->kind == APX_FIELDS) for (const ApxField *f = d->fields; f; f = f->next) look(l, apx_said(l, f), depth + 1);
}
static void walk(ApxLayer *l, const ApxSpec *s) {
  parts++;
  for (const ApxField *f = s->fields; f; f = f->next) fields++, look(l, apx_field(l, s, f->name), 0);
  for (const ApxSpec *c = s->first; c; c = c->next) {
    if (c->parent != s || apx_child(l, s, c->kind, c->name) != c) bad = 1, puts("a part is not where it belongs");
    walk(l, c);
  }
}
static double run(const uint8_t *data, size_t size, char why[160]) {
  uint8_t *own = malloc(size ? size : 1);  // of its own size, so that a step over its end is seen
  memcpy(own, data, size);
  clock_t from = clock();
  ApxLayer *l = apx_layer_new(own, size, why);
  if (l) walk(l, apx_layer_root(l)), apx_layer_free(l);
  else refused++;
  free(own);
  return (double)(clock() - from) / CLOCKS_PER_SEC;
}
static uint32_t state;
static uint32_t any(uint32_t n) { return state = state * 1664525 + 1013904223, (state >> 8) % n; }
static size_t damage_text(uint8_t *t, size_t n, size_t room) {
  static const char *const odd[] = {"()", "[]", "None", "-1", "nan", "1e300", "{}", "\"/\"", "</Nope>", "\"caf\xe9\"", "@a.usda@", "[()]", "[(), 1]", "\"\"", "[(), ()]", "(1, 2, 3, 4)", "[None]", "(", ")", "}", "{", ".timeSamples = { 0: () }", "(typeName = 5)",
                                    "\"\\x00\"", "prepend", "delete", "references = [@b@, @b@]", "'''", "#", "/*"};
  for (int k = 1 + (int)any(4); k; k--) {
    if (!n) break;
    size_t at = any((uint32_t)n), end;
    while (at && !strchr(" \n", t[at - 1])) at--;  // from the start of a word
    if (any(3)) { const uint8_t *e = memchr(t + at, '=', n - at); if (e && (size_t)(e - t) + 2 < n) at = (size_t)(e - t) + 2; }  // of a value
    for (end = at; end < n && !strchr(any(2) ? " \n" : "\n", t[end]);) end++;
    const char *w = odd[any(sizeof odd / sizeof *odd)];
    size_t more = strlen(w);
    if (!any(3)) end = at;  // put between
    if (n - (end - at) + more > room) break;
    memmove(t + at + more, t + end, n - end), memcpy(t + at, w, more), n = n - (end - at) + more;
  }
  return n;
}
static void damage_binary(uint8_t *t, size_t n) {
  for (int k = 1 + (int)any(4); k && n > 16; k--) {
    size_t at = any((uint32_t)n - 8);
    if (any(4)) at &= ~(size_t)3;
    int64_t v = any(4) ? (int64_t)any(48) - 24 : any(2) ? INT64_MAX >> any(40) : (int64_t)any((uint32_t)n);  // small steps back and on, much too much, another place
    switch (any(4)) {
      case 0: memcpy(t + at, &v, 8); break;
      case 1: memcpy(t + at, &v, 4); break;
      case 2: t[at] ^= (uint8_t)(1 << any(8)); break;
      default: { size_t from = any((uint32_t)n - 8); memmove(t + at, t + from, 8); }
    }
  }
}
int main(int argc, char **argv) {
  if (argc < 3) return 2;
  int fuzz = !strcmp(argv[1], "fuzz");
  state = fuzz ? (uint32_t)atoi(argv[2]) : 0;
  int count = fuzz ? atoi(argv[3]) : 0;
  char why[160];
  for (int i = fuzz ? 4 : 2; i < argc; i++) {
    FILE *f = fopen(argv[i], "rb");
    if (!f) return perror(argv[i]), 2;
    fseek(f, 0, SEEK_END);
    size_t n = (size_t)ftell(f), room = n + 4096;
    rewind(f);
    uint8_t *data = malloc(room), *t = malloc(room);
    n = fread(data, 1, n, f), fclose(f);
    if (!fuzz) {
      parts = fields = numbers = words = refused = 0;
      double took = run(data, n, why);
      if (refused) printf("%s: refused: %s", argv[i], why);
      else printf("%s: %ld parts, %ld fields, %ld numbers, %ld words", argv[i], parts, fields, numbers, words);
      puts(took > 1 ? ", slow" : "");
    }
    for (int k = 0; k < count && !bad; k++) {
      size_t m = any(16) ? n : any((uint32_t)n + 1);
      memcpy(t, data, n);
      uint32_t before = state;
      if (n > 8 && !memcmp(data, "PXR-USDC", 8)) damage_binary(t, m);
      else m = 9 + damage_text(t + 9, m > 9 ? m - 9 : 0, room - 9);  // its first line stays
      if (run(t, m, why) > 1) bad = 1, puts("took more than a second");
      if (bad) printf("%s: round %d, seed %u\n", argv[i], k, before);
    }
    free(data), free(t);
  }
  if (fuzz) printf("%ld refused, %ld parts read\n", refused, parts);
  return bad;
}
