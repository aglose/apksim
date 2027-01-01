// The pixels of WebP pictures, by libwebp, which is found at run time: only pictures of this kind need it.
#include "apx.h"

#include <dlfcn.h>
#include <pthread.h>

static int (*get_info)(const uint8_t *, size_t, int *, int *);
static uint8_t *(*decode_into)(const uint8_t *, size_t, uint8_t *, size_t, int);
static void open_lib(void) {
  void *lib = dlopen("libwebp.so.7", RTLD_NOW | RTLD_LOCAL);
  if (!lib) return apx_gap("ImageIO: WebP pictures without libwebp.so.7 (install the package libwebp7)");
  get_info = (typeof(get_info))dlsym(lib, "WebPGetInfo");
  decode_into = (typeof(decode_into))dlsym(lib, "WebPDecodeBGRAInto");
}
// One picture, its chunks VP8 or VP8L and before it ALPH, as width x height pixels that are not premultiplied, blue first. 0: it is not of that size, or broken.
int apx_webp_read(const uint8_t *bytes, size_t len, int width, int height, uint8_t *bgra) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, open_lib);
  int w = 0, h = 0;
  if (!get_info || !decode_into || !get_info(bytes, len, &w, &h) || w != width || h != height) return 0;
  return decode_into(bytes, len, bgra, (size_t)w * (size_t)h * 4, w * 4) != NULL;
}
