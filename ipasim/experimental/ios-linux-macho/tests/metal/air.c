// Shaders that Xcode compiled from texts of ours: swift/fixtures. The files are not in the repository; XCODE_FIXTURES is a folder that has them in
// packages, of which tests/metal/run.sh takes them as NAME-*.metallib. Without it this part says that it did not run.
#include <dirent.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpu_air.h"
#include "test.h"
typedef struct { int n; float in[64][16]; uint64_t wide[16]; float out[64][8]; } Lanes;
static void fill(void *context, int n, GxClass cls, uint32_t *column, uint64_t *wide, int from, int count) {
  Lanes *l = context;
  (void)cls;
  for (int k = 0; k < count; k++) if (wide) wide[k] = l->wide[n]; else memcpy(&column[k], &l->in[from + k][n], 4);
}
static void take(void *context, int n, GxClass cls, uint32_t *column, uint64_t *wide, int from, int count) {
  Lanes *l = context;
  (void)cls, (void)wide;
  for (int k = 0; k < count; k++) memcpy(&l->out[from + k][n], &column[k], 4);
}
static bool near(float a, float b) { return fabsf(a - b) <= 2e-3f * (1 + fabsf(b)); }
void effects(const void *bytes, size_t n) {  // CheckEffects: against the same sums in C
  char *why = NULL;
  AirLibrary *l = apxa_open(bytes, n, &why);
  check(l != NULL, "CheckEffects: %s", why ? why : "");
  if (!l) return;
  static const struct { const char *name, *types; } want[] = {{"swapped", "float2,half4"}, {"striped", "float2,half4,float,half4"}, {"shifted", "float2,float4,float"}, {"mosaic", "float2,texture2d<half, sample>,float2,float"},
      {"ramp", "float2,float4,float,int"}};
  check(apxa_functions(l) == 5, "CheckEffects: %d functions", apxa_functions(l));
  float *stops = shared(5 * sizeof *stops);
  for (int k = 0; k < 5; k++) stops[k] = (float[]){0, 1, 0.25f, 0.75f, 0.5f}[k];
  for (size_t f = 0; f < 5; f++) {
    const char *const *types;
    char all[200] = "";
    int count = apxa_arguments(l, want[f].name, &types);
    for (int k = 0; k < count; k++) { strcat(all, k ? "," : ""); strcat(all, types[k]); }
    check(!strcmp(all, want[f].types), "%s takes %s", want[f].name, all);
    GxProgram *p = apxa_program(l, want[f].name, NULL, 0, &why);
    check(p != NULL, "%s: %s", want[f].name, why ? why : "");
    free(why), why = NULL;
    if (!p) continue;
    if (getenv("DUMP") && !strcmp(getenv("DUMP"), want[f].name)) { char *d = apxg_dump(p); puts(d); free(d); }
    Lanes *r = calloc(1, sizeof *r);
    for (int k = 0; k < 64; k++) {
      float x = (float)k * 1.5f, y = (float)(k % 7) * 3;
      float in[5][16] = {{x, y, 0.1f, 0.2f, 0.3f, 0.5f}, {x, y, 0.1f, 0.2f, 0.3f, 0.5f, 5, 1, 0.5f, 0.25f, 1}, {x, y, 0, 0, 100, 80, 20}, {0}, {x, y, 0, 0, 100, 80}};
      memcpy(r->in[k], in[f], sizeof in[f]);
      if (f == 4) { int32_t five = 5; memcpy(&r->in[k][7], &five, 4); }
    }
    r->wide[6] = (uint64_t)(uintptr_t)stops;
    if (f == 3) {  // a picture of 32 by 32 whose red says the column, seen as 96 by 96 points
      static uint8_t pixels[32][32][4];
      for (int y = 0; y < 32; y++) for (int x = 0; x < 32; x++) pixels[y][x][0] = (uint8_t)(x * 8), pixels[y][x][1] = (uint8_t)(y * 8), pixels[y][x][2] = 0, pixels[y][x][3] = 255;
      GxTexture t = {.format = apxg_format(70), .type = GX_2D, .levels = 1, .samples = 1, .width = 32, .height = 32, .depth = 1, .slices = 1};
      t.level[0].data = &pixels[0][0][0], t.level[0].row = 32 * 4, t.level[0].image = sizeof pixels;
      uint64_t handle = apxg_handle(&t);
      r->wide[2] = handle;
      for (int k = 0; k < 64; k++) memcpy(&r->in[k][3], (float[]){1 / 96.0f, 0, 0, 1 / 96.0f, 0, 0, 0.5f / 32, 0.5f / 32, 31.5f / 32, 31.5f / 32, 12}, 44);
      const char *failed = apxa_call(p, 64, fill, take, r);
      check(!failed, "mosaic: %s", failed ? failed : "");
      for (int k = 0; k < 64; k++) {
        float x = (floorf(r->in[k][0] / 12) + 0.5f) * 12, y = (floorf(r->in[k][1] / 12) + 0.5f) * 12;
        float u = fminf(fmaxf(x / 3 - 0.5f, 0), 31) * 8 / 255, v = fminf(fmaxf(y / 3 - 0.5f, 0), 31) * 8 / 255;
        check(near(r->out[k][0], u) && near(r->out[k][1], v) && r->out[k][3] == 1, "mosaic: lane %d: %g %g, not %g %g", k, r->out[k][0], r->out[k][1], u, v);
      }
      apxg_handle_free(handle);
    } else {
      const char *failed = apxa_call(p, 64, fill, take, r);
      check(!failed, "%s: %s", want[f].name, failed ? failed : "");
      for (int k = 0; k < 64; k++) {
        float x = (float)k * 1.5f, y = (float)(k % 7) * 3, w[4], t = x / 100 * 4;
        int s = t > 3 ? 3 : (int)t, comps = f == 2 ? 2 : 4;
        float mixed = stops[s] + (stops[s + 1] - stops[s]) * (t - (float)s);
        float expected[5][4] = {{0.3f, 0.2f, 0.1f, 0.5f}, {0.5f, 0.25f, 0.125f, 0.5f}, {x + sinf(y / 80 * 3.14159265f) * 20, y}, {0}, {mixed, mixed, mixed, 1}};
        memcpy(w, expected[f], sizeof w);
        if (f == 1 && fmodf(y, 10) < 5) memcpy(w, &r->in[k][2], sizeof w);
        for (int c = 0; c < comps; c++) if (!near(r->out[k][c], w[c])) { check(false, "%s: lane %d, %d: %g, not %g", want[f].name, k, c, r->out[k][c], w[c]); k = 64; break; }
      }
      check(true, "%s", want[f].name);
    }
    free(r);
    apxg_program_free(p);
  }
  unshared(stops);
  apxa_release(l);
}
static char *bytes_of(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  *n = (size_t)ftell(f);
  rewind(f);
  char *b = calloc(1, *n + 1);
  *n = fread(b, 1, *n, f);
  fclose(f);
  return b;
}
static void damaged(const char *b, size_t n, int rounds) {  // cut off and damaged ones end in an answer
  unsigned seed = 1;
  for (int round = 0; round < rounds; round++) {
    char *bad = malloc(n);
    size_t length = round % 3 ? n : (size_t)rand_r(&seed) % n;
    memcpy(bad, b, n);
    for (int k = 0; k < 1 + round % 20; k++) bad[(size_t)rand_r(&seed) % (round % 2 ? 0x400 : n)] ^= (char)(1 << rand_r(&seed) % 8);
    char *why = NULL;
    AirLibrary *l = apxa_open(bad, length, &why);
    int count = l ? apxa_functions(l) : 0;
    for (int j = 0; j < count && j < 12; j++) { int k = count <= 12 ? j : rand_r(&seed) % count; char *no = NULL; GxProgram *p = apxa_program(l, apxa_name(l, k), NULL, 0, &no); apxg_program_free(p); free(no); }
    apxa_release(l);
    free(why); free(bad);
  }
}
void air(const char *folder) {
  DIR *d = folder ? opendir(folder) : NULL;
  int found = 0;
  for (struct dirent *e; d && (e = readdir(d));) {
    char path[700], name[64], text[200] = "";
    size_t length = strlen(e->d_name), n, m;
    if (length < 10 || strcmp(e->d_name + length - 9, ".metallib")) continue;
    snprintf(path, sizeof path, "%s/%s", folder, e->d_name);
    char *b = bytes_of(path, &n), *source;
    snprintf(name, sizeof name, "%.*s", (int)strcspn(e->d_name, "-."), e->d_name);
    if (!b || !n) { free(b); continue; }
    found++;
    if (!strcmp(name, "CheckEffects")) effects(b, n);
    else {
      snprintf(path, sizeof path, "swift/fixtures/%s", name);
      DIR *of = opendir(path);
      for (struct dirent *q; of && (q = readdir(of));) if (strstr(q->d_name, ".metal")) snprintf(text, sizeof text, "swift/fixtures/%.60s/%.60s", name, q->d_name);
      if (of) closedir(of);
      if ((source = bytes_of(text, &m))) compiled(b, n, source, e->d_name);
      free(source);
    }
    damaged(b, n, getenv("DAMAGED") ? atoi(getenv("DAMAGED")) : 100);
    free(b);
  }
  if (d) closedir(d);
  if (!found) puts("there are no .metallib files: what Xcode compiled was not tested");
}
