#include "../elfloader.h"

// Use ANGLE directly for EGLImages. Android hardware-buffer imports require
// their own lifetime and fence support and are not advertised on Windows.
void *externaltex_egl(const char *name) { return NULL; }
void *externaltex_function(const char *name) { return NULL; }
void *externaltex_context(void *egl, void *share) { return egl; }
void *externaltex_display_end(void) { return NULL; }
void externaltex_images_free(void *all) {}
void crash_note_gles(const char *problem) {}

#define GUEST __attribute__((sysv_abi))
#include "entries.h"

static void *GUEST get_proc(const char *name) {
  return name && (is_gl(name) || is_egl(name)) ? gles_symbol(name) : NULL;
}

// Resolve a name once. EGL extensions and dlsym must return the same SysV
// entry as a direct relocation, never the address of a Windows function.
void *gles_symbol(const char *name) {
  if (!strcmp(name, "eglGetProcAddress")) return get_proc;
  size_t lo = 0, hi = sizeof functions / sizeof *functions;
  while (lo < hi) {
    size_t i = (lo + hi) / 2;
    int diff = strcmp(name, functions[i].name);
    if (diff < 0) hi = i;
    else if (diff > 0) lo = i + 1;
    else {
      if (!targets[i]) {
        void *fn = alooper_lookup(name);
        if (!fn) fn = nativegl_lookup(name);
        if (!fn && (is_gl(name) || is_egl(name))) fn = gles_library_function(name);
        if (!fn) return NULL;
        targets[i] = fn;
      }
      return functions[i].entry;
    }
  }
  return NULL;
}
