// Shaders that Xcode compiled (.metallib): the container and what it adds to LLVM, over gpu_llvm.c, as the programs of gpu.h (gpu_air.c).
// Learnt from files that Xcode made of our own shaders (swift/fixtures), and from nothing else: DESIGN.md.
#ifndef APX_GPU_AIR_H
#define APX_GPU_AIR_H
#include "gpu_msl.h"
#pragma GCC visibility push(hidden)
enum { AIR_VISIBLE = 5 };  // the stage of [[visible]] and [[stitchable]] functions: MTLFunctionTypeVisible
typedef struct AirLibrary AirLibrary;
AirLibrary *apxa_open(const void *bytes, size_t length, char **why);  // with a copy of them
void apxa_retain(AirLibrary *l);
void apxa_release(AirLibrary *l);
int apxa_functions(const AirLibrary *l);
const char *apxa_name(const AirLibrary *l, int k);
// What a function is: known once somebody asked, as its module is only read then. NULL: `why`.
const MtFunction *apxa_function(AirLibrary *l, const char *name, char **why);
int apxa_constants(AirLibrary *l, const char *name, const MtConstant **out);  // of one function
GxProgram *apxa_program(AirLibrary *l, const char *name, const MtValue *values, int nvalues, char **why);
// Of a visible function: what each argument takes. A text such as "float4", "texture2d<half, sample>".
int apxa_arguments(AirLibrary *l, const char *name, const char *const **types);
// Runs a visible function on lanes that `fill` gives its numbers to, and `take` gets them from: n is the number among all arguments, or in the result.
typedef void (*AirFill)(void *context, int n, GxClass cls, uint32_t *column, uint64_t *wide, int from, int count);
const char *apxa_call(const GxProgram *p, int lanes, AirFill fill, AirFill take, void *context);  // what went wrong, or NULL
#pragma GCC visibility pop
#endif
