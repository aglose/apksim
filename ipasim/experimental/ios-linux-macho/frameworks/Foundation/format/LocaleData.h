// Locale data: strings under short keys, per locale, with inheritance (generated: LocaleData.c). No pointers inside, so it
// costs nothing at launch.
#ifndef APX_LOCALE_DATA_H
#define APX_LOCALE_DATA_H
#include <stdint.h>
typedef struct {
  char name[12];
  int16_t parent;  // index in apx_locales, or -1
  uint32_t start, count;  // its items in apx_loc_item_*, sorted by key
} ApxLocaleEntry;
extern const char apx_loc_pool[];
extern const uint32_t apx_loc_keys[], apx_loc_item_value[];  // offsets into the pool
extern const uint16_t apx_loc_item_key[];
extern const int apx_loc_key_count, apx_locale_count;
extern const ApxLocaleEntry apx_locales[];
// CLDR plural rules. Operands as in UTS 35: n absolute value, i integer part, v and w digits of the fraction with and
// without trailing zeros, f and t those digits. Returns 0..5: zero one two few many other.
int apx_plural_cardinal(const char *lang, double n, long i, int v, int w, long f, long t);
int apx_plural_ordinal(const char *lang, double n, long i, int v, int w, long f, long t);
#endif
