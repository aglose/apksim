// Keep the same __errno pointer across the entire sequence, as optimized Android code can.
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failed: %s (guest errno %d)\n", #expr, *guest); return 1; } } while (0)
#define ERROR(call, code) do { *guest = 0; CHECK((call) == -1 && *guest == (code)); } while (0)

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  if (!lookup || chdir(argv[2])) return 2;
  int *(*location)(void) = lookup("__errno");
  if (!location) return 2;
  int *guest = location();
  int (*make)(const char *, unsigned) = lookup("mkdir");
  int (*remove_dir)(const char *) = lookup("rmdir");
  int (*remove_file)(const char *) = lookup("unlink");
  int (*move)(const char *, const char *) = lookup("rename");
  int (*hard)(const char *, const char *) = lookup("link");
  int (*soft)(const char *, const char *) = lookup("symlink");
  ssize_t (*target)(const char *, char *, size_t) = lookup("readlink");
  CHECK(make && remove_dir && remove_file && move && hard && soft && target);
  char buf[16];
  ERROR(make("missing/dir", 0700), 2);
  ERROR(remove_dir("missing"), 2);
  ERROR(remove_file("missing"), 2);
  ERROR(move("missing", "new"), 2);
  ERROR(hard("missing", "new"), 2);
  ERROR(soft("target", "missing/new"), 2);
  ERROR(target("missing", buf, sizeof buf), 2);
  CHECK(make("dir", 0700) == 0);
  ERROR(make("dir", 0700), 17);
  CHECK(soft("target", "dir/sym") == 0);
  CHECK(target("dir/sym", buf, sizeof buf) == 6 && !memcmp(buf, "target", 6));
  ERROR(remove_dir("dir"), 39);  // ENOTEMPTY is 66 on Darwin.
  CHECK(remove_file("dir/sym") == 0);
  FILE *f = fopen("dir/file", "w");
  CHECK(f && !fclose(f));
  CHECK(hard("dir/file", "dir/other") == 0);
  CHECK(move("dir/other", "dir/new") == 0);
  CHECK(remove_file("dir/file") == 0 && remove_file("dir/new") == 0);
  CHECK(remove_dir("dir") == 0);
  puts("ok: cached errno for path operations");
}
