#include "gpu_msl.h"
extern int failures, checks;
void check(bool ok, const char *format, ...) __attribute__((format(printf, 2, 3)));
bool near_(double a, double b, double by);
MtLibrary *compile(const char *source);
GxProgram *program(MtLibrary *l, const char *name);
void run_kernel(GxProgram *p, void *const *buffers, int n, uint32_t count, uint32_t group);
void *shared(size_t n);
void unshared(void *p);
void blocks(void);
void llvm(const char *folder);
void whole(void);
void ways(void);
void air(const char *folder);
void compiled(const void *bytes, size_t n, const char *source, const char *file);
void speed(void);
void safe(const char *folder);  // PART=name: one part of it
uint8_t *safe_only(const uint8_t *bytes, size_t n, const char *list, int which, size_t *size);
struct LlCall;
bool llvm_known(struct LlCall *c);
void fuzz(const char *folder, const char *made);
