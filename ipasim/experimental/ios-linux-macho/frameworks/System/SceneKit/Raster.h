// The software renderer of SceneKit: triangles, lines and points in 3D with lights, textures and shadows, drawn into memory.
// It knows nothing of nodes: SCNRender.m turns a scene into the lists below for every picture.
#ifndef APX_RASTER_H
#define APX_RASTER_H
#include <simd/simd.h>
#include <stddef.h>
#include <stdint.h>
typedef simd_float2 V2;
typedef simd_float3 V3;
typedef simd_float4 V4;
typedef simd_float4x4 M4;
typedef simd_float3x3 M3;

// A picture with its smaller copies: rows from the top, red, green, blue and alpha of one byte each, the color not multiplied by the alpha.
enum { APX_IMAGE_LEVELS = 15 };
typedef struct { int width, height, levels, opaque; uint8_t *level[APX_IMAGE_LEVELS]; } ApxImage;
int apx_image_make(ApxImage *image, int width, int height, uint8_t *rgba);  // takes over `rgba` (from malloc); 0 if there is no memory
void apx_image_free(ApxImage *image);

// What surrounds the scene: six pictures (+X, -X, +Y, -Y, +Z, -Z) or one of the whole sphere.
typedef struct { const ApxImage *face[6], *sphere; float intensity; V3 light[9]; } ApxSurroundings;  // `light`: its light by direction, for diffuse surfaces
void apx_surroundings_light(ApxSurroundings *s);

enum { APX_CLAMP, APX_REPEAT, APX_BORDER, APX_MIRROR };
enum { APX_NEAREST = 1, APX_LINEAR = 2 };
typedef struct {
  const ApxImage *image;  // NULL: `color`
  V4 color;               // linear, multiplied by its alpha
  V4 border;
  float intensity, u[3], v[3];  // the coordinates in the picture: u[0] * x + u[1] * y + u[2]
  uint8_t wrap_s, wrap_t, magnify, minify, mip, channel, raw, component;  // raw: numbers, not colors; component: 1 to 4 if only one is read
} ApxMap;

enum { APX_CONSTANT, APX_LAMBERT, APX_PHONG, APX_BLINN, APX_PHYSICAL, APX_SHADOW_ONLY };
enum { APX_ALPHA, APX_ADD, APX_SUBTRACT, APX_MULTIPLY, APX_SCREEN, APX_REPLACE, APX_MAX };
typedef struct {
  ApxMap diffuse, ambient, specular, emission, transparent, multiply, reflective, normal, metalness, roughness, occlusion, self, coat, coat_roughness, coat_normal;
  const ApxSurroundings *reflected;
  float shininess, fresnel, transparency;
  uint8_t model, blend, ambient_is_diffuse, has_reflective, has_normal, has_self, has_coat, has_coat_normal, rgb_zero, reads_depth, writes_depth, mask;
} ApxMaterial;

V4 apx_map_at(const ApxMap *map, V2 uv0, V2 uv1);         // its value at a place, linear, multiplied by the alpha
float apx_map_number(const ApxMap *map, V2 uv0, V2 uv1);  // the component that is read, or how bright it is

enum { APX_OMNI, APX_DIRECTIONAL, APX_SPOT, APX_AREA };
typedef struct {
  uint8_t type, casts;
  V3 color, position, direction, right, up;  // direction: where it shines
  float start, end, falloff, inner, outer;   // distances of the attenuation; cosines of half the cone's angles
  float width, height;                       // of an area
  const ApxMap *gobo;
  const float *profile;                      // how bright it is by direction: for profile_round steps around `direction`, from `right` to `up`, the profile_high angles from it to its opposite; or NULL
  int profile_high, profile_round;
  // the shadow: how near to the light the first surface is, for every place of a square map
  const float *map;
  int map_width, map_height, samples;
  M4 to_map;
  float bias, spread;
  V4 shadow;  // its color, not multiplied by the alpha
} ApxLight;

// What shaders of an app see and change, laid out as the same structures are in Metal. Positions and directions are those of the camera there; colors are not multiplied by their alpha.
typedef struct {
  V3 view, position, normal, tangent, bitangent;
  V4 ambient; V2 ambientTexcoord;
  V4 diffuse; V2 diffuseTexcoord;  // the alpha has the opacity
  V4 specular; V2 specularTexcoord;
  V4 emission; V2 emissionTexcoord;
  V4 multiply; V2 multiplyTexcoord;
  V4 transparent; V2 transparentTexcoord;
  V4 reflective, selfIllumination;
  float shininess, fresnel, metalness, roughness, ambientOcclusion;
} ApxSurface;
typedef struct { V3 ambient, diffuse, specular; } ApxContribution;
typedef struct { V4 intensity; V3 direction; } ApxShaderLight;
typedef struct {
  ApxSurface *surface;
  ApxContribution *light;
  const ApxShaderLight *lights;  // light_count for each of count
  uint32_t light_count, count, *gone;
  V4 *color;  // multiplied by the alpha
  const struct ApxFrame *frame;
  const struct ApxItem *item;
} ApxBatch;
enum { APX_STAGE_SURFACE = 1, APX_STAGE_LIGHTING = 2, APX_STAGE_FRAGMENT = 4 };

enum { APX_TRIANGLES, APX_LINES, APX_POINTS };
typedef struct ApxItem {
  const V3 *position, *normal;
  const V2 *uv[2];
  const V4 *color;
  const uint32_t *index;
  uint32_t vertices, indices;
  uint8_t kind, faces, transparent, mirror;  // faces: 1 front, 2 back, 3 both; mirror: shows what `reflection` of the frame has
  float point_size, point_least, point_most, reflectivity, mirror_start, mirror_end;
  M4 model;
  const ApxMaterial *material;
  float opacity;
  uint64_t lights;  // a bit for each light that shines on it
  const ApxSurroundings *probes, *mirrored;  // the diffuse light that light probes give it, and what its surface mirrors, or NULL
  uint8_t probes_replace;                    // instead of the light of the surroundings, not besides it
  uint8_t stages;                            // at which `modify` is called, by several threads
  uint8_t quads;                             // it gets each place with its neighbors: itself, the one to the right, the one below and the one below that to the right
  void (*modify)(void *context, int stage, ApxBatch *batch);
  void *modifies;
} ApxItem;

// What a camera does to the finished picture (Effects.c).
enum { APX_LENS = 1, APX_RANGE };
typedef struct {
  int focus;  // APX_LENS: a place d away is blurred by focus_scale * |d - focus_at| / d pixels; APX_RANGE: by up to focus_most, from focus_range around focus_at over the distance focus_soft
  float focus_at, focus_scale, focus_range, focus_soft, focus_most;
  int focus_samples, blades;
  const V2 *motion;  // how many pixels each place of the picture moved, or NULL
  int motion_width, motion_height;
  float fringe, fringe_strength, grain, grain_scale;
  uint32_t seed;
  uint8_t grain_colored, balances;
  V3 balance;
  const V4 *grading;  // a color for each step of red, then of green, then of blue
  int grading_size;
  // the exposure that follows the picture: a power of two, NAN before the first; kept by who draws
  float *exposure, exposure_least, exposure_most, brightens, darkens;  // the last two: how much of the way it goes in this picture
  int follows_up, follows_down;  // whether it goes that way at all
  int *adapting;
} ApxEffects;
typedef struct { float intensity, radius, bias, threshold, soft; } ApxOcclusion;

typedef struct ApxFrame {
  int width, height, samples_x, samples_y;
  M4 view, projection;
  V3 eye;
  int perspective;
  const ApxItem *items;  // in the order to draw them
  uint32_t item_count;
  const ApxLight *lights;  // 64 at most
  uint32_t light_count;
  V3 ambient;
  const ApxSurroundings *surroundings;  // what lights physically based materials
  V4 background;                        // linear, multiplied by its alpha
  const ApxMap *background_map;         // stretched over the picture, or
  const ApxSurroundings *background_sphere;
  float fog_start, fog_end, fog_exponent;
  V3 fog;
  const float *reflection;  // a picture of the same shape, four numbers for each pixel
  int reflection_width, reflection_height;
  // after the drawing
  float exposure, white, contrast, saturation, vignette, vignette_power, bloom, bloom_threshold, bloom_radius;
  int develops;  // if any of these has an effect
  const ApxEffects *effects;  // or NULL
  const V4 *screen;           // what each place mirrors of the picture itself, and how much of that is known: a map of any size over the picture, or NULL
  int screen_width, screen_height;
  const float *occlusion;     // how much of the light from all around each place gets, a map of any size over the picture, or NULL
  int occlusion_width, occlusion_height;
  // A picture that is drawn in parts: a color and a distance for every sample, (width * samples_x) * (height * samples_y) of each, or NULL for buffers of its own.
  V4 *samples;
  float *depths;  // 1 / w with perspective, else -z of the clip space; -FLT_MAX: nothing is there
  int goes_on;    // they have a picture already; else they begin with the background
} ApxFrame;
// One of the three, or none if the samples are kept: a picture of blue, green, red and alpha (multiplied, sRGB), one of four linear numbers, or only the distances. 0 if there is no memory.
int apx_raster(const ApxFrame *frame, uint8_t *bgra, size_t bytes_per_row, float *linear, float *depth);

// Of Effects.c. The picture may end up in the spare one.
int apx_effects(const ApxFrame *frame, V4 **picture, V4 **spare, const float *depth);
float apx_exposure(const ApxEffects *effects, const V4 *picture, size_t count);
V4 apx_graded(const ApxFrame *frame, V4 color, float x, float y);
int apx_occlude(const ApxFrame *frame, const float *depth, const ApxOcclusion *how, float *out);  // for a frame with one sample for each pixel
typedef struct { float furthest, stride; int samples; } ApxTrace;  // the way of a ray: in the scene's units, in pixels
int apx_trace(const ApxFrame *frame, const float *depth, const V4 *picture, const V4 *normals, const ApxTrace *how, V4 *out);  // for ApxFrame.screen, of a frame with one sample for each pixel
float apx_away(const ApxFrame *frame, float depth);

float apx_linear(float srgb);
float apx_srgb(float linear);
#endif
