// Reader of compiled asset catalogs (Assets.car). Plain C without UIKit, so that tests/resources.py can run it natively
// under sanitizers: the bytes come from an app and are not trusted.
#ifndef APX_CAR_H
#define APX_CAR_H
#include <stddef.h>
#include <stdint.h>

typedef struct ApxCar ApxCar;

// The bytes must outlive the catalog. NULL when they are not a catalog.
ApxCar *apx_car_open(const uint8_t *bytes, size_t size);
void apx_car_close(ApxCar *car);

// What the asset is chosen for. Zero means "any" except for scale.
typedef struct {
  int scale;                 // 1..3
  int idiom;                 // 1 phone, 2 pad
  int dark, high_contrast;
  int width_class, height_class;  // 1 compact, 2 regular
  int right_to_left;
  const char *const *languages;  // preferred first, NULL-terminated; may be NULL
} ApxCarTraits;

typedef enum {
  APX_CAR_NONE,
  APX_CAR_BITMAP,   // apx_car_pixels
  APX_CAR_ENCODED,  // a JPEG or HEIF file: apx_car_data
  APX_CAR_VECTOR,   // a PDF or SVG file: apx_car_data
  APX_CAR_COLOR,    // apx_car_color
  APX_CAR_DATA,     // apx_car_data
} ApxCarKind;

typedef enum { APX_CAR_WANT_IMAGE, APX_CAR_WANT_COLOR, APX_CAR_WANT_DATA } ApxCarWant;

typedef struct {
  ApxCarKind kind;
  uint32_t rendition;        // an index, for the functions below
  int width, height;         // pixels, 0 when only the file knows
  int scale;
  char format[5];            // the pixel format or file type: "ARGB", "GA8 ", "JPEG", "PDF "...
  int rendering_mode;        // 0 original, 1 template, 2 automatic
  int resizable, tile;       // the caps below are set; the middle repeats (1) or stretches (0)
  double cap_top, cap_left, cap_bottom, cap_right;           // pixels
  double align_top, align_left, align_bottom, align_right;   // pixels
  char file[129];            // the source file's name
  char uti[64];
} ApxCarAsset;

// Chooses the rendition of `name` as iOS does; 0 when the catalog has none.
int apx_car_find(const ApxCar *car, const char *name, ApxCarWant want, const ApxCarTraits *traits, ApxCarAsset *out);

// Premultiplied BGRA, width*height*4 bytes, for free(). NULL with *why (static text) for what cannot be decoded.
uint8_t *apx_car_pixels(ApxCar *car, const ApxCarAsset *asset, const char **why);

typedef struct {
  int space;  // 1 sRGB, 3 Display P3, 2 gray gamma 2.2, 4 extended sRGB, 5 extended linear sRGB, 6 extended gray
  int count;
  double components[5];  // the last one is alpha
  char system_name[64];  // "" or the system colour this stands for, such as "systemBackgroundColor"
} ApxCarColor;
int apx_car_color(const ApxCar *car, const ApxCarAsset *asset, ApxCarColor *out);

// The file's bytes. *owned is what to free() afterwards, or NULL when the result points into the catalog.
const uint8_t *apx_car_data(const ApxCar *car, const ApxCarAsset *asset, size_t *size, void **owned);

// All names, for tests and the `gaps` listing.
size_t apx_car_name_count(const ApxCar *car);
size_t apx_car_name(const ApxCar *car, size_t index, char *out, size_t size);
#endif
