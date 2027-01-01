// How Chinese names are filed, by ICU's collation data, which is found at run time: only UILocalizedIndexedCollation in Chinese needs it.
#include "apx.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>

static void *collator;
static int (*compare)(const void *, const uint16_t *, int32_t, const uint16_t *, int32_t);
static void open_lib(void) {
  char name[32];
  for (int version = 90; version >= 60; version--) {  // its functions end in the version
    snprintf(name, sizeof name, "libicui18n.so.%d", version);
    void *lib = dlopen(name, RTLD_NOW | RTLD_LOCAL);
    if (!lib) continue;
    snprintf(name, sizeof name, "ucol_open_%d", version);
    void *(*open)(const char *, int *) = (typeof(open))dlsym(lib, name);
    snprintf(name, sizeof name, "ucol_strcoll_%d", version);
    compare = (typeof(compare))dlsym(lib, name);
    int error = 0;
    if (open && compare) collator = open("zh", &error);
    if (collator && error <= 0) return;
    collator = NULL;
  }
  apx_gap("UILocalizedIndexedCollation: the sections of Chinese names without ICU (install the package libicu74 or a newer one)");
}
// -1, 0 or 1, as pinyin has them; 2: there is no ICU.
int apx_chinese_compare(const uint16_t *a, int an, const uint16_t *b, int bn) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, open_lib);
  return collator ? compare(collator, a, an, b, bn) : 2;
}
