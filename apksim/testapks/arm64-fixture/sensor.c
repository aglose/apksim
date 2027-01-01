#include <jni.h>

extern int adjust(int);
static jmethodID normalize;

static jint JNICALL calibrate(JNIEnv *env, jclass type, jintArray samples) {
  jint values[16];
  if ((*env)->GetArrayLength(env, samples) != 16) return -1;
  (*env)->GetIntArrayRegion(env, samples, 0, 16, values);
  int sum = 0;
  for (int i = 0; i < 16; ++i) {
    values[i] = adjust(values[i]);
    sum += values[i];
  }
  (*env)->SetIntArrayRegion(env, samples, 0, 16, values);
  return (*env)->CallStaticIntMethod(env, type, normalize, sum);
}

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass type = (*env)->FindClass(env, "dev/apksim/armprobe/Main");
  if (!type) return JNI_ERR;
  normalize = (*env)->GetStaticMethodID(env, type, "normalize", "(I)I");
  if (!normalize) return JNI_ERR;
  static const JNINativeMethod method = {"calibrate", "([I)I", (void *)calibrate};
  if ((*env)->RegisterNatives(env, type, &method, 1) != JNI_OK) return JNI_ERR;
  return JNI_VERSION_1_6;
}

JNIEXPORT jdouble JNICALL Java_dev_apksim_armprobe_Main_scale(JNIEnv *env, jclass type,
    jlong a, jlong b, jlong c, jlong d, jlong e, jlong f, jlong g, jlong h, jdouble factor) {
  return (a + b + c + d + e + f + g + h) * factor;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_armprobe_Main_label(JNIEnv *env, jclass type, jstring name) {
  const char *s = (*env)->GetStringUTFChars(env, name, 0);
  if (!s) return 0;
  char result[7];
  int length = 0;
  while (length < 6 && s[length]) ++length;
  for (int i = 0; i < length; ++i) result[length - i - 1] = s[i];
  result[length] = 0;
  (*env)->ReleaseStringUTFChars(env, name, s);
  return (*env)->NewStringUTF(env, result);
}
