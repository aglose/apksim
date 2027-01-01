// The sensor's values out of a digital negative (Adobe's DNG specification, on top of TIFF 6.0): without compression, or in the lossless
// JPEG of ITU-T T.81. Not there: the lossy JPEG and JPEG XL of later versions, floats, and the files of the cameras' makers.
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef struct {
  uint32_t width, height, planes;  // 1: one colour for each place, which `pattern` tells; 3: all of them
  uint16_t *samples;               // malloc'd
  uint32_t across, down;           // of the pattern
  uint8_t pattern[64];             // 0 red, 1 green, 2 blue
  uint32_t black_across, black_down;
  float black[64][3], white[3];
  uint32_t left, top;              // where the light begins, and the patterns
  uint32_t wide, high;             // how far it goes: the places beyond are covered, for the black
  uint32_t crop[4];                // x, y, width, height of what is to be shown, from there
  float neutral[3];                // what the camera saw of something white
  float matrix[9];                 // from XYZ to what the camera sees, for daylight
  bool has_matrix;
  float baseline;                  // exposure, in stops
  int turn;                        // EXIF's, 1...8
  char make[64], model[64];
  size_t preview, preview_size;    // a JPEG file inside of this one
} ApxRaw;
typedef enum { APX_RAW_OK, APX_RAW_NONE, APX_RAW_BROKEN, APX_RAW_OTHER } ApxRawResult;  // NONE: not such a file; OTHER: of a sort that is not read
ApxRawResult apx_raw_read(const uint8_t *file, size_t n, ApxRaw *out, bool pixels);
// The three colours at a place of the crop, from the camera's black 0 to its white 1; those that the sensor has not there from their neighbours.
void apx_raw_at(const ApxRaw *r, long x, long y, float out[3]);
