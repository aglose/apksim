// TIFF and BMP, whose pixels lie in the file as they are, or nearly so.
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef struct {
  uint32_t width, height;
  int turn;          // EXIF's, 1...8
  bool alpha, gray;  // has room for alpha; has no colours
} ApxFlat;
typedef enum { APX_FLAT_OK, APX_FLAT_BROKEN, APX_FLAT_OTHER } ApxFlatResult;  // OTHER: a sort that is not read here

int apx_tiff_pages(const uint8_t *file, size_t n);
// What is known of a page before its pixels are read, and then these, premultiplied, 0xAARRGGBB, width * height of them.
ApxFlatResult apx_tiff_info(const uint8_t *file, size_t n, int page, ApxFlat *f);
ApxFlatResult apx_tiff_read(const uint8_t *file, size_t n, int page, uint32_t *out);
ApxFlatResult apx_bmp_info(const uint8_t *file, size_t n, ApxFlat *f);
ApxFlatResult apx_bmp_read(const uint8_t *file, size_t n, uint32_t *out);

// One more page behind the *n bytes of a file; false without memory, or when the file gets longer than its numbers can tell.
bool apx_tiff_add(uint8_t **file, size_t *n, const uint32_t *pixels, const ApxFlat *f);
uint8_t *apx_bmp_make(const uint32_t *pixels, const ApxFlat *f, size_t *n);
