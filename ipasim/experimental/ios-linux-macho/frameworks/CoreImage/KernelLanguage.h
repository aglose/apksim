#pragma once
// The Core Image Kernel Language: expressions and statements of GLSL without matrices, structures and arrays. A program is read into a tree of
// checked nodes, which run once for each pixel.
#include <stdbool.h>
#include <stddef.h>
typedef float F4 __attribute__((ext_vector_type(4)));
typedef enum { K_VOID, K_FLOAT, K_VEC2, K_VEC3, K_VEC4, K_INT, K_BOOL, K_SAMPLER, K_COLOR, K_PIXEL, K_MAT2, K_MAT3, K_MAT4, K_IVEC2, K_IVEC3, K_IVEC4 } ApxKernelType;  // PIXEL: __sample
enum { APX_KERNEL_ARGUMENTS = 32 };
typedef struct {
  const char *name;
  ApxKernelType gives, takes[APX_KERNEL_ARGUMENTS];
  int count;
  bool tables[APX_KERNEL_ARGUMENTS];  // __table before a sampler
} ApxKernelInfo;
typedef struct {
  void *context;
  F4 (*sample)(void *context, int argument, float x, float y);
  F4 (*place)(void *context, int argument, float x, float y);  // from the working space to that of the sampler
  F4 (*extent)(void *context, int argument);
} ApxKernelWorld;
typedef struct ApxKernels ApxKernels;
// NULL and a message when the text is not a program.
ApxKernels *apx_kernels_read(const char *text, size_t length, char message[200]);
void apx_kernels_free(ApxKernels *k);
int apx_kernels_count(const ApxKernels *k);
const ApxKernelInfo *apx_kernels_info(const ApxKernels *k, int i);
// One number is in all four lanes of an argument. x, y: the middle of the pixel.
F4 apx_kernel_run(const ApxKernels *k, int i, const F4 *arguments, const ApxKernelWorld *world, float x, float y);

// ---- Fragment shaders: GLSL ES 1.00. The same tree, and matrices, structures, arrays, the operators of whole numbers and names that all functions share. ----
typedef struct {
  const char *name;
  ApxKernelType type;
  bool set;  // the shader may change it
} ApxShaderName;
typedef enum { APX_SHADER_DRAWN, APX_SHADER_GONE /* discarded */, APX_SHADER_LONG /* it did not come to its end */ } ApxShaderEnd;
// The text without its lines for the preprocessor, and with what they say done. `names`: "NAME VALUE" each, NULL at the end. To be freed; NULL and a message on failure.
char *apx_shader_text(const char *text, size_t length, const char *const *names, size_t *after, char message[200]);
// Each name given takes apx_shader_slots() of its type in `shared`, one after the other: a matrix its columns, a sampler the number that world->sample gets.
ApxKernels *apx_shader_read(const char *text, size_t length, const ApxShaderName *given, int count, char message[200]);
int apx_shader_slots(ApxKernelType type);
int apx_shader_start(const ApxKernels *k, F4 *shared);  // fills in the shader's own names; returns how many slots there are, for NULL, too
ApxShaderEnd apx_shader_run(const ApxKernels *k, F4 *shared, const ApxKernelWorld *world, long *steps);  // adds to `steps`
