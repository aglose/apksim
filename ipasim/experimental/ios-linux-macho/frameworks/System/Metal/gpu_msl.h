// The Metal Shading Language, translated at run time into the programs of gpu.h (gpu_msl.c, from Apple's published specification).
#ifndef APX_GPU_MSL_H
#define APX_GPU_MSL_H
#include "gpu.h"
#pragma GCC visibility push(hidden)
typedef enum { MT_VOID, MT_BOOL, MT_CHAR, MT_UCHAR, MT_SHORT, MT_USHORT, MT_INT, MT_UINT, MT_LONG, MT_ULONG, MT_HALF, MT_FLOAT,  // in the order of the usual conversions
               MT_VECTOR, MT_MATRIX, MT_ARRAY, MT_STRUCT, MT_POINTER, MT_TEXTURE, MT_SAMPLER, MT_ATOMIC } MtKind;
typedef struct MtType MtType;
typedef struct {
  char name[48];
  MtType *type;
  uint32_t offset;
  char role[40];          // the attribute that says what it is for: "position", "user", "attribute", "color", "id", "buffer", ...
  int index;              // the number in it, or -1
  char text[48];          // the name in user(name)
  uint8_t interpolation, at;
  bool constant;          // what it leads to is only read
} MtMember;
struct MtType {
  MtKind kind;
  uint8_t n, rows;        // of a vector, or the columns of a matrix
  uint8_t nesting;        // how many types lie within each other
  bool holds_array;       // of a struct: an array or an atomic is somewhere in it
  bool open;              // of a struct: its members are still being read
  bool packed, constant, depth, multisample, reference;
  uint8_t space;          // of a pointer: 0 thread, 1 device, 2 constant, 3 threadgroup
  uint8_t access;         // of a texture: 0 sample, 1 read, 2 write, 3 read and write
  uint8_t dims;           // of a texture: GxTextureType
  uint32_t count, size, align;
  MtType *of;
  char name[48];          // of a struct
  MtMember *members;
  int nmembers;
  int nflat;              // the scalars in it, one after the other
  struct { MtType *type; uint32_t offset; } *flat;
};
typedef struct { char name[48]; MtType *type; int index; bool required; } MtConstant;  // of a function
typedef struct { int index; const char *name; uint32_t bits[4]; } MtValue;              // for one; name NULL: by index
typedef struct {
  char name[64];
  int stage;              // MTLFunctionType: 1 vertex, 2 fragment, 3 kernel
  MtMember *arguments;    // buffers, textures and samplers, with their role and index
  int narguments;
  MtMember *inputs;       // [[stage_in]]
  int ninputs;
  bool early, translated;
  int numbers;            // that a visible function takes, one for each scalar, pointer and texture
  uint32_t total_threads; // [[max_total_threads_per_threadgroup]], or 0
} MtFunction;
typedef struct MtLibrary MtLibrary;
MtLibrary *apxm_compile(const char *source, const char *const *macros, int nmacros, char **why);  // macros: name, value, name, value, ...
void apxm_retain(MtLibrary *l);
void apxm_release(MtLibrary *l);
int apxm_functions(const MtLibrary *l, const MtFunction **out);
int apxm_constants(const MtLibrary *l, const MtConstant **out);
GxProgram *apxm_program(MtLibrary *l, const char *name, const MtValue *values, int nvalues, char **why);
// A function of the language's library by itself, for compiled shaders, which call the same ones: false when there is none of that name, with `why`
// when it does not take these arguments. Each argument is `n` numbers of one kind; the result comes back likewise.
typedef struct { MtKind kind; int n, r[4]; } MtNumbers;
bool apxm_library_function(GxProgram *p, const char *name, const MtNumbers *arguments, int n, MtKind *kind, int *result, int nresult, char **why);
#pragma GCC visibility pop
#endif
