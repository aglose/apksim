// LLVM bitcode, which compiled shaders consist of: read, and translated into the programs of gpu.h (gpu_llvm.c, from LLVM's published
// description of the format). What a shader adds to LLVM is not in here: whoever uses this gives a function its arguments and says what the
// functions do that a module only declares.
#ifndef APX_GPU_LLVM_H
#define APX_GPU_LLVM_H
#include "gpu.h"
#pragma GCC visibility push(hidden)
typedef struct LlModule LlModule;
// The `n`th module in these bytes, wherever it stands in them; NULL when there are fewer. `why` is set when there is one that cannot be read.
LlModule *apxl_open(const void *bytes, size_t length, int n, char **why);
void apxl_close(LlModule *m);
// The functions: those with a body, and those that they want from outside.
int apxl_functions(const LlModule *m);
const char *apxl_function(const LlModule *m, int k, bool *defined);
// Metadata: a named list's nodes; a node's parts. A part is a number for the next call, or -1 for one that is empty.
int apxl_named(const LlModule *m, const char *name, const int **nodes);
int apxl_node(const LlModule *m, int id, const int **parts);           // -1: it is not a node
const char *apxl_string(const LlModule *m, int id);                    // NULL: it is not text
bool apxl_integer(const LlModule *m, int id, int64_t *out);
const char *apxl_function_of(const LlModule *m, int id);               // the function that it stands for
int apxl_global_of(const LlModule *m, int id);                         // the variable that it stands for, or -1
// The variables of a module.
bool apxl_initial(const LlModule *m, int global, uint64_t *out);       // of a constant that is an integer of 64 bits
void apxl_column(LlModule *m, int global, int column);                 // its address is what this column holds; after apxl_start
const void *apxl_memory(const LlModule *m, int global);                // what it is after apxl_start
// A value is one column for each number in it, first to last, or two for a pointer and a 64-bit integer.
typedef enum { LL_INT, LL_HALF, LL_FLOAT, LL_POINTER } LlKind;
typedef struct { uint8_t kind, bits; } LlScalar;
int apxl_parameters(const LlModule *m, int k);
int apxl_parameter(const LlModule *m, int k, int n, const LlScalar **out);  // the numbers in parameter n; -1 is the result
int apxl_space(const LlModule *m, int k, int n);     // of parameter n, the address space, or -1 when it is no pointer
int apxl_result_part(const LlModule *m, int k, int part);  // how many numbers part `part` of the result has, -1: it has no such part
typedef struct LlCall {
  GxProgram *program;
  const char *name;
  int nargs, nresult;            // counted in numbers, not in LLVM's arguments
  const int *args; const LlScalar *arg_types;
  int *result; const LlScalar *result_types;  // to be filled with columns
  void *context;
  int nparts; const int *parts;  // how many numbers each of LLVM's arguments has
  bool barrier;                  // to be set: all threads of the group wait for one another behind this call
} LlCall;
typedef bool (*LlOutside)(LlCall *call);   // false: it does not know the function
// Sets up the module's variables for a program: those in `given` have these contents, and what computes others from them is run. Before apxl_translate,
// which else does it itself.
typedef struct { int global; const void *bytes; size_t size; } LlGiven;
bool apxl_start(LlModule *m, GxProgram *p, const LlGiven *given, int ngiven, LlOutside outside, void *context, char **why);
// Puts the function's body into the program, from the last block on, and leaves its results in columns. false: `why` says what is not done here.
bool apxl_translate(LlModule *m, int k, GxProgram *p, const int *args, int *result, LlOutside outside, void *context, char **why);
#pragma GCC visibility pop
#endif
