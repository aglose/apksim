// libfposfixture.so: fgetpos, fsetpos, fgetpos64 and fsetpos64 (native/bionic_libc.c). Android's fpos_t and fpos64_t
// are 8-byte off_t while glibc's are 16-byte structs; calling glibc directly would write 8 bytes past the caller's
// variable. Checked by FposTest through FposFixture. Built by build.sh into the test app's jniLibs.
#include <errno.h>
#include <jni.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

_Static_assert(sizeof(fpos_t) == 8, "bionic fpos_t");
_Static_assert(sizeof(fpos64_t) == 8, "bionic fpos64_t");

static __thread char err[512];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

static const char *check(const char *dir) {
  char path[1024];
  snprintf(path, sizeof path, "%s/fpos.bin", dir);
  FILE *f = fopen(path, "w+b");
  if (!f) FAIL("fopen: errno %d", errno);

  const char *init = "0123456789abcdef";
  if (fwrite(init, 1, 16, f) != 16) {
    int e = errno;
    fclose(f);
    unlink(path);
    FAIL("fwrite: errno %d", e);
  }
  if (fseek(f, 5, SEEK_SET) != 0) {
    int e = errno;
    fclose(f);
    unlink(path);
    FAIL("fseek(5): errno %d", e);
  }

  // Adjacent canary proves fgetpos and fgetpos64 write only 8 bytes, never glibc's 16-byte fpos_t.
  struct { fpos_t pos; uint64_t canary; } g = {0, 0xdeadbeefcafebabeULL};
  struct { fpos64_t pos; uint64_t canary; } g64 = {0, 0x123456789abcdef0ULL};

  if (fgetpos(f, &g.pos) != 0) {
    int e = errno;
    fclose(f);
    unlink(path);
    FAIL("fgetpos: errno %d", e);
  }
  if (g.pos != 5 || g.canary != 0xdeadbeefcafebabeULL) {
    fclose(f);
    unlink(path);
    FAIL("fgetpos: pos=%lld canary=0x%llx", (long long)g.pos, (unsigned long long)g.canary);
  }

  char buf[16] = {0};
  if (fread(buf, 1, 6, f) != 6 || strcmp(buf, "56789a") != 0) {
    fclose(f);
    unlink(path);
    FAIL("fread after fgetpos: '%s'", buf);
  }

  if (fgetpos64(f, &g64.pos) != 0) {
    int e = errno;
    fclose(f);
    unlink(path);
    FAIL("fgetpos64: errno %d", e);
  }
  if (g64.pos != 11 || g64.canary != 0x123456789abcdef0ULL) {
    fclose(f);
    unlink(path);
    FAIL("fgetpos64: pos=%lld canary=0x%llx", (long long)g64.pos, (unsigned long long)g64.canary);
  }

  // Seek back with fsetpos and verify read.
  memset(buf, 0, sizeof buf);
  if (fsetpos(f, &g.pos) != 0 || fread(buf, 1, 3, f) != 3 || strcmp(buf, "567") != 0) {
    int e = errno;
    fclose(f);
    unlink(path);
    FAIL("fsetpos read: '%s' errno %d", buf, e);
  }

  // Seek forward with fsetpos64, overwrite two bytes, and read back from g.pos.
  if (fsetpos64(f, &g64.pos) != 0 || fwrite("BC", 1, 2, f) != 2 || fflush(f) != 0) {
    int e = errno;
    fclose(f);
    unlink(path);
    FAIL("fsetpos64 write: errno %d", e);
  }
  memset(buf, 0, sizeof buf);
  if (fsetpos(f, &g.pos) != 0 || fread(buf, 1, 11, f) != 11 || strcmp(buf, "56789aBCdef") != 0) {
    int e = errno;
    fclose(f);
    unlink(path);
    FAIL("read after fsetpos64 write: '%s' errno %d", buf, e);
  }

  // Reading past end sets EOF; fsetpos must clear it.
  if (fgetc(f) != EOF || !feof(f)) {
    fclose(f);
    unlink(path);
    FAIL("expected EOF");
  }
  if (fsetpos(f, &g.pos) != 0 || feof(f) || fgetc(f) != '5') {
    int e = errno;
    int eof_after = feof(f);
    fclose(f);
    unlink(path);
    FAIL("fsetpos did not clear EOF: feof=%d errno=%d", eof_after, e);
  }

  // ungetc pushback must be discarded by fsetpos64.
  if (ungetc('Z', f) != 'Z' || fsetpos64(f, &g64.pos) != 0 || fgetc(f) != 'B') {
    int e = errno;
    fclose(f);
    unlink(path);
    FAIL("fsetpos64 did not discard ungetc: errno=%d", e);
  }

  // Negative position fails with EINVAL, visible through a cached errno pointer.
  int *ep = &errno;
  fpos_t neg = -1;
  *ep = 0;
  if (fsetpos(f, &neg) != -1 || *ep != EINVAL) {
    int e = *ep;
    fclose(f);
    unlink(path);
    FAIL("fsetpos(-1): errno=%d want EINVAL(%d)", e, EINVAL);
  }
  fpos64_t neg64 = -42;
  *ep = 0;
  if (fsetpos64(f, &neg64) != -1 || *ep != EINVAL) {
    int e = *ep;
    fclose(f);
    unlink(path);
    FAIL("fsetpos64(-42): errno=%d want EINVAL(%d)", e, EINVAL);
  }

  fclose(f);
  unlink(path);

  // Non-seekable stream (pipe): all four fail with ESPIPE and leave pos + canary untouched.
  int pfd[2];
  if (pipe(pfd) != 0) FAIL("pipe: errno %d", errno);
  FILE *pf = fdopen(pfd[0], "r");
  if (!pf) {
    int e = errno;
    close(pfd[0]);
    close(pfd[1]);
    FAIL("fdopen: errno %d", e);
  }

  g.pos = 77;
  g.canary = 0xdeadbeefcafebabeULL;
  *ep = 0;
  if (fgetpos(pf, &g.pos) != -1 || *ep != ESPIPE || g.pos != 77 || g.canary != 0xdeadbeefcafebabeULL) {
    int e = *ep;
    fclose(pf);
    close(pfd[1]);
    FAIL("pipe fgetpos: errno=%d pos=%lld canary=0x%llx", e, (long long)g.pos, (unsigned long long)g.canary);
  }

  g64.pos = 88;
  g64.canary = 0x123456789abcdef0ULL;
  *ep = 0;
  if (fgetpos64(pf, &g64.pos) != -1 || *ep != ESPIPE || g64.pos != 88 || g64.canary != 0x123456789abcdef0ULL) {
    int e = *ep;
    fclose(pf);
    close(pfd[1]);
    FAIL("pipe fgetpos64: errno=%d pos=%lld canary=0x%llx", e, (long long)g64.pos, (unsigned long long)g64.canary);
  }

  fpos_t zero = 0;
  *ep = 0;
  if (fsetpos(pf, &zero) != -1 || *ep != ESPIPE) {
    int e = *ep;
    fclose(pf);
    close(pfd[1]);
    FAIL("pipe fsetpos: errno=%d want ESPIPE(%d)", e, ESPIPE);
  }

  fpos64_t zero64 = 0;
  *ep = 0;
  if (fsetpos64(pf, &zero64) != -1 || *ep != ESPIPE) {
    int e = *ep;
    fclose(pf);
    close(pfd[1]);
    FAIL("pipe fsetpos64: errno=%d want ESPIPE(%d)", e, ESPIPE);
  }

  fclose(pf);
  close(pfd[1]);
  return "ok";
}

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_FposFixture_check(JNIEnv *env, jobject self, jstring dir) {
  (void)self;
  const char *d = (*env)->GetStringUTFChars(env, dir, NULL);
  jstring r = (*env)->NewStringUTF(env, check(d));
  (*env)->ReleaseStringUTFChars(env, dir, d);
  return r;
}
