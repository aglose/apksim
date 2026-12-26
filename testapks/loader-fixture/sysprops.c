// Exercises native/bionic_common.c's __system_property_* shims directly against libelfloader.dylib (issue 1366).
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failed: %s\n", #expr); return 1; } } while (0)

typedef struct {
  int calls;
  char name[128];
  char value[128];
  uint32_t serial;
} CallbackCapture;

static void on_prop(void *cookie, const char *name, const char *value, uint32_t serial) {
  CallbackCapture *cap = (CallbackCapture *)cookie;
  cap->calls++;
  snprintf(cap->name, sizeof cap->name, "%s", name ? name : "");
  snprintf(cap->value, sizeof cap->value, "%s", value ? value : "");
  cap->serial = serial;
}

int main(int argc, char **argv) {
  if (argc != 2) return 2;
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  if (!lookup) return 2;

  int (*prop_get)(const char *, char *) = lookup("__system_property_get");
  const void *(*prop_find)(const char *) = lookup("__system_property_find");
  void (*prop_read_cb)(const void *, void (*)(void *, const char *, const char *, uint32_t), void *) =
      lookup("__system_property_read_callback");
  int (*prop_read)(const void *, char *, char *) = lookup("__system_property_read");
  int (*api_level)(void) = lookup("android_get_device_api_level");
  CHECK(prop_get && prop_find && prop_read_cb && prop_read && api_level);

  int sdk = api_level();
  char expected[16];
  snprintf(expected, sizeof expected, "%d", sdk);

  // ro.build.version.sdk is always exposed and agrees across get/find/read_callback/read and android_get_device_api_level.
  char val[128] = "sentinel";
  int len = prop_get("ro.build.version.sdk", val);
  CHECK(len == (int)strlen(expected) && !strcmp(val, expected));

  const void *pi = prop_find("ro.build.version.sdk");
  CHECK(pi != NULL);

  CallbackCapture cap = {0};
  prop_read_cb(pi, on_prop, &cap);
  CHECK(cap.calls == 1 && !strcmp(cap.name, "ro.build.version.sdk") && !strcmp(cap.value, expected) && cap.serial > 0);

  char rname[128] = "sentinel", rval[128] = "sentinel";
  int rlen = prop_read(pi, rname, rval);
  CHECK(rlen == len && !strcmp(rname, "ro.build.version.sdk") && !strcmp(rval, expected));

  // Absent properties and NULL inputs are handled safely without crashing.
  strcpy(val, "sentinel");
  CHECK(prop_get("apksim.no.such.property", val) == 0 && val[0] == '\0');
  CHECK(prop_find("apksim.no.such.property") == NULL);
  CHECK(prop_get(NULL, val) == 0 && val[0] == '\0');
  CHECK(prop_find(NULL) == NULL);

  CallbackCapture empty = {0};
  prop_read_cb(NULL, on_prop, &empty);
  CHECK(empty.calls == 0);

  strcpy(rname, "sentinel");
  strcpy(rval, "sentinel");
  CHECK(prop_read(NULL, rname, rval) == 0 && rname[0] == '\0' && rval[0] == '\0');

  puts("ok: sysprops");
  return 0;
}
