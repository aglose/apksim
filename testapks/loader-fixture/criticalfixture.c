// @CriticalNative methods (CriticalFixture.kt): ART calls their functions without JNIEnv* and the class. As HotSpot calls
// them, the first two arguments were those, so a function that allocates the bytes it is asked for was asked for a
// JNIEnv* of them (MapLibre's, in StreetComplete: "cannot allocate 4100 bytes of native memory"). The registered ones cover
// arguments that all fit in the registers, that do only without those two, and that stay on the stack either way.
#include <jni.h>

// Each argument in its own place of a sum, so that one lost, moved or cut shows.
static jlong c_two(jlong a, jint b) { return a * 1000 + b; }
static jlong c_eight(jlong a, jint b, jbyte c, jshort d, jchar e, jboolean f, jint g, jlong h) {
  return a + b * 10LL + c * 100LL + d * 1000LL + e * 10000LL + f * 100000LL + g * 1000000LL + h * 10000000LL;
}
static jlong c_twelve(jint a, jlong b, jint c, jlong d, jint e, jlong f, jint g, jlong h, jbyte i, jlong j, jshort k, jint l) {
  jlong all[] = {a, b, c, d, e, f, g, h, i, j, k, l}, sum = 0;
  for (int n = 0; n < 12; n++) sum = sum * 10 + all[n];
  return sum;
}
static jdouble c_floats(jfloat a, jdouble b, jdouble c, jdouble d, jint e, jdouble f, jdouble g, jdouble h, jdouble i, jdouble j, jfloat k) {
  jdouble all[] = {a, b, c, d, e, f, g, h, i, j, k}, sum = 0;
  for (int n = 0; n < 11; n++) sum = sum * 10 + all[n];
  return sum;
}
static jdouble c_mixed(jlong a, jlong b, jlong c, jlong d, jlong e, jlong f, jdouble g, jdouble h, jdouble i, jdouble j, jdouble k, jdouble l,
                       jdouble m, jdouble n, jfloat o, jint p, jlong q, jdouble r, jshort s) {
  jdouble all[] = {a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s}, sum = 0;
  for (int t = 0; t < 19; t++) sum = sum * 2 + all[t];
  return sum;
}
static jint c_none(void) { return 7; }
// Without the annotation, and with @FastNative, which leaves the call as it is.
static jlong c_plain(JNIEnv *env, jclass c, jlong a, jint b) { return (*env)->GetVersion(env) >= JNI_VERSION_1_6 ? a * 1000 + b : -1; }

// Found by its name: ART calls it the same way.
JNIEXPORT jlong JNICALL Java_dev_apksim_composeapp_CriticalFixture_exported(jlong a, jint b) { return a * 1000 + b; }

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass c = (*env)->FindClass(env, "dev/apksim/composeapp/CriticalFixture");
  JNINativeMethod m[] = {
      {"two", "(JI)J", (void *)c_two},
      {"eight", "(JIBSCZIJ)J", (void *)c_eight},
      {"twelve", "(IJIJIJIJBJSI)J", (void *)c_twelve},
      {"floats", "(FDDDIDDDDDF)D", (void *)c_floats},
      {"mixed", "(JJJJJJDDDDDDDDFIJDS)D", (void *)c_mixed},
      {"none", "()I", (void *)c_none},
      {"plain", "(JI)J", (void *)c_plain},
      {"fast", "(JI)J", (void *)c_plain},
  };
  if (!c || (*env)->RegisterNatives(env, c, m, sizeof m / sizeof m[0])) return JNI_ERR;
  return JNI_VERSION_1_6;
}
