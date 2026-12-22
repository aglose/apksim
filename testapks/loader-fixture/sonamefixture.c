// A library packaged as libfoo.so whose ELF DT_SONAME is libfoo.so.N, referenced by another library's DT_NEEDED
// or dlopen("libfoo.so.N"): Android APKs only package *.so files, while cross-compiled libraries (e.g. Zig/CMake)
// often embed a versioned SONAME.
// Built five times (build.sh):
//   libsonamedep.so  (-DDEP1,  soname libsonamedep.so.1)
//   libsonameuser.so (-DUSER1, DT_NEEDED libsonamedep.so.1; preloaded before user)
//   libsonamedep2.so (-DDEP2,  soname libsonamedep2.so.2)
//   libsonameuser2.so(-DUSER2, DT_NEEDED libsonamedep2.so.2; loaded directly without preloading dep2)
//   libsonamedep3.so (-DDEP3,  soname libsonamedep3.so.3; loaded via dlopen by SONAME)
#include <dlfcn.h>
#include <jni.h>

#if defined(DEP1)
int soname_dep1_value(void) { return 42; }
#elif defined(USER1)
int soname_dep1_value(void);

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_SonameFixture_user1Value(JNIEnv *env, jclass c) {
  return soname_dep1_value() + 1;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_SonameFixture_dlopenLoadedBySoname(JNIEnv *env, jclass c) {
  void *h = dlopen("libsonamedep.so.1", RTLD_NOW | RTLD_NOLOAD);
  if (!h) return -1;
  int (*fn)(void) = (int (*)(void))dlsym(h, "soname_dep1_value");
  return fn ? fn() : -2;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_SonameFixture_dlopenUnloadedBySoname(JNIEnv *env, jclass c) {
  if (dlopen("libsonamedep3.so.3", RTLD_NOW | RTLD_NOLOAD) != NULL) return -1;
  void *h = dlopen("libsonamedep3.so.3", RTLD_NOW);
  if (!h) return -2;
  if (dlopen("libsonamedep3.so.3", RTLD_NOW | RTLD_NOLOAD) != h) return -3;
  int (*fn)(void) = (int (*)(void))dlsym(h, "soname_dep3_value");
  return fn ? fn() : -4;
}
#elif defined(DEP2)
static int dep2_inits;
__attribute__((constructor)) static void dep2_init(void) { dep2_inits++; }
int soname_dep2_value(void) { return 99; }
int soname_dep2_inits(void) { return dep2_inits; }
#elif defined(USER2)
int soname_dep2_value(void);
int soname_dep2_inits(void);

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_SonameFixture_user2Value(JNIEnv *env, jclass c) {
  return soname_dep2_value();
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_SonameFixture_dep2Inits(JNIEnv *env, jclass c) {
  return soname_dep2_inits();
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_SonameFixture_dlopenDep2BySoname(JNIEnv *env, jclass c) {
  void *h = dlopen("libsonamedep2.so.2", RTLD_NOW | RTLD_NOLOAD);
  if (!h) return -1;
  int (*fn)(void) = (int (*)(void))dlsym(h, "soname_dep2_value");
  return fn ? fn() : -2;
}
#elif defined(DEP3)
int soname_dep3_value(void) { return 77; }
#endif
