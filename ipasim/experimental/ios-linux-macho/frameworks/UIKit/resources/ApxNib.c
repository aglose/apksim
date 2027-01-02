#include "ApxNib.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
  uint32_t name, first, count;
} Object;

typedef struct {
  char *name;
  uint32_t fallback, fallback_count;  // in `fallbacks`
} Class;

struct ApxNib {
  Object *objects;
  char **keys;
  ApxNibValue *values;
  Class *classes;
  uint32_t *fallbacks;
  uint32_t object_count, key_count, value_count, class_count, fallback_total;
};

typedef struct {
  const uint8_t *p, *end;
  int bad;
} In;

static uint32_t le32(const uint8_t *p) {
  return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static const uint8_t *take(In *in, size_t n) {
  if (in->bad || n > (size_t)(in->end - in->p)) {
    in->bad = 1;
    return NULL;
  }
  in->p += n;
  return in->p - n;
}

// Seven bits a byte, low first; the last byte has the top bit set.
static uint32_t number(In *in) {
  uint32_t v = 0;
  for (int shift = 0; shift < 32; shift += 7) {
    const uint8_t *p = take(in, 1);
    if (!p) return 0;
    v |= (uint32_t)(*p & 127) << shift;
    if (*p & 128) return v;
  }
  in->bad = 1;
  return 0;
}

static char *text(In *in, size_t n) {
  const uint8_t *p = take(in, n);
  char *s = p ? malloc(n + 1) : NULL;
  if (!s) {
    in->bad = 1;
    return NULL;
  }
  memcpy(s, p, n);
  s[n] = 0;
  return s;
}

static uint64_t little(const uint8_t *p, int n) {
  uint64_t v = 0;
  while (n--) v = v << 8 | p[n];
  return v;
}

static void value(In *in, ApxNibValue *v, uint32_t keys, uint32_t objects) {
  v->key = number(in);
  const uint8_t *t = take(in, 1), *p;
  if (!t || v->key >= keys || *t > APX_NIB_OBJECT) {
    in->bad = 1;
    return;
  }
  v->type = (ApxNibType)*t;
  switch (v->type) {
    case APX_NIB_INT8:
      if ((p = take(in, 1))) v->integer = (int8_t)*p;
      break;
    case APX_NIB_INT16:
      if ((p = take(in, 2))) v->integer = (int16_t)little(p, 2);
      break;
    case APX_NIB_INT32:
      if ((p = take(in, 4))) v->integer = (int32_t)little(p, 4);
      break;
    case APX_NIB_INT64:
      if ((p = take(in, 8))) v->integer = (int64_t)little(p, 8);
      break;
    case APX_NIB_FALSE: break;
    case APX_NIB_TRUE: v->integer = 1; break;
    case APX_NIB_FLOAT:
      if ((p = take(in, 4))) {
        uint32_t u = le32(p);
        float f;
        memcpy(&f, &u, 4);
        v->real = f;
      }
      break;
    case APX_NIB_DOUBLE:
      if ((p = take(in, 8))) {
        uint64_t u = little(p, 8);
        memcpy(&v->real, &u, 8);
      }
      break;
    case APX_NIB_DATA: {
      uint32_t n = number(in);
      if ((v->data = take(in, n))) v->size = n;
      break;
    }
    case APX_NIB_NIL: break;
    case APX_NIB_OBJECT:
      if ((p = take(in, 4))) v->object = le32(p);
      if (v->object >= objects) in->bad = 1;
      break;
  }
  if (v->type == APX_NIB_FLOAT || v->type == APX_NIB_DOUBLE) {
    // Out of range is undefined in C; what an app sees for a float read as an integer does not matter beyond that.
    v->integer = v->real > -9e15 && v->real < 9e15 ? (int64_t)v->real : 0;
  } else {
    v->real = (double)v->integer;
  }
}

ApxNib *apx_nib_open(const uint8_t *b, size_t n) {
  if (n < 50 || memcmp(b, "NIBArchive", 10)) return NULL;
  uint32_t h[8];  // count and offset of objects, keys, values, class names
  for (int i = 0; i < 8; i++) h[i] = le32(b + 18 + 4 * i);
  for (int i = 0; i < 4; i++) {
    // Each entry takes a byte at least, so counts are bounded by the file.
    if (h[2 * i + 1] > n || h[2 * i] > n - h[2 * i + 1]) return NULL;
  }
  ApxNib *x = calloc(1, sizeof *x);
  if (!x) return NULL;
  x->object_count = h[0];
  x->key_count = h[2];
  x->value_count = h[4];
  x->class_count = h[6];
  x->objects = calloc((size_t)h[0] + 1, sizeof *x->objects);
  x->keys = calloc((size_t)h[2] + 1, sizeof *x->keys);
  x->values = calloc((size_t)h[4] + 1, sizeof *x->values);
  x->classes = calloc((size_t)h[6] + 1, sizeof *x->classes);
  x->fallbacks = calloc(n / 4 + 1, sizeof *x->fallbacks);
  int bad = !x->objects || !x->keys || !x->values || !x->classes || !x->fallbacks;

  In in = {b + h[1], b + n, bad};
  for (uint32_t i = 0; i < h[0] && !in.bad; i++) {
    Object *o = &x->objects[i];
    o->name = number(&in);
    o->first = number(&in);
    o->count = number(&in);
    if (o->name >= h[6] || o->first > h[4] || o->count > h[4] - o->first) in.bad = 1;
  }
  bad |= in.bad;
  in = (In){b + h[3], b + n, bad};
  for (uint32_t i = 0; i < h[2] && !in.bad; i++) x->keys[i] = text(&in, number(&in));
  bad |= in.bad;
  in = (In){b + h[5], b + n, bad};
  for (uint32_t i = 0; i < h[4] && !in.bad; i++) value(&in, &x->values[i], h[2], h[0]);
  bad |= in.bad;
  in = (In){b + h[7], b + n, bad};
  for (uint32_t i = 0; i < h[6] && !in.bad; i++) {
    uint32_t length = number(&in), more = number(&in);
    const uint8_t *p = more <= n / 4 - x->fallback_total ? take(&in, 4 * (size_t)more) : NULL;
    if (!p) {
      in.bad = 1;
      break;
    }
    x->classes[i].fallback = x->fallback_total;
    x->classes[i].fallback_count = more;
    for (uint32_t k = 0; k < more; k++) {
      uint32_t c = le32(p + 4 * k);
      if (c >= h[6]) in.bad = 1;
      x->fallbacks[x->fallback_total++] = c;
    }
    x->classes[i].name = text(&in, length);
  }
  if (bad | in.bad) {
    apx_nib_close(x);
    return NULL;
  }
  return x;
}

void apx_nib_close(ApxNib *x) {
  if (!x) return;
  for (uint32_t i = 0; x->keys && i < x->key_count; i++) free(x->keys[i]);
  for (uint32_t i = 0; x->classes && i < x->class_count; i++) free(x->classes[i].name);
  free(x->objects);
  free(x->keys);
  free(x->values);
  free(x->classes);
  free(x->fallbacks);
  free(x);
}

uint32_t apx_nib_object_count(const ApxNib *x) { return x->object_count; }

const char *apx_nib_object(const ApxNib *x, uint32_t i, uint32_t *first, uint32_t *count) {
  *first = *count = 0;
  if (i >= x->object_count) return "";
  *first = x->objects[i].first;
  *count = x->objects[i].count;
  return x->classes[x->objects[i].name].name;
}

const char *apx_nib_fallback(const ApxNib *x, uint32_t i, uint32_t index) {
  if (i >= x->object_count) return NULL;
  const Class *c = &x->classes[x->objects[i].name];
  return index < c->fallback_count ? x->classes[x->fallbacks[c->fallback + index]].name : NULL;
}

int apx_nib_value(const ApxNib *x, uint32_t i, ApxNibValue *out) {
  if (i >= x->value_count) return 0;
  *out = x->values[i];
  return 1;
}

const char *apx_nib_key(const ApxNib *x, uint32_t i) { return i < x->key_count ? x->keys[i] : ""; }
uint32_t apx_nib_key_count(const ApxNib *x) { return x->key_count; }
