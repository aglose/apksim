// The split fixture's native library, only in its ABI splits (scripts/split-fixture-check.sh).
#include <jni.h>

JNIEXPORT jint JNICALL Java_dev_apksim_splitfixture_Main_answer(JNIEnv *env, jclass cls) {
  (void) env;
  (void) cls;
  return 42;
}
