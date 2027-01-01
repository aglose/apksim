// libenvfixture.so: native environment calls (getenv, setenv, unsetenv, putenv, environ) shared with Java's
// android.system.Os (OsEnvTest). A library of its own, so adding cases here leaves libloaderfixture.so alone.
#include <errno.h>
#include <jni.h>
#include <stdlib.h>
#include <string.h>

extern char **environ;

JNIEXPORT jstring JNICALL Java_dev_apksim_composeapp_EnvFixture_getenv(JNIEnv *env, jobject self, jstring jname) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  const char *val = getenv(name);
  (*env)->ReleaseStringUTFChars(env, jname, name);
  return val ? (*env)->NewStringUTF(env, val) : NULL;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_EnvFixture_setenv(
    JNIEnv *env, jobject self, jstring jname, jstring jvalue, jint overwrite) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  const char *value = (*env)->GetStringUTFChars(env, jvalue, NULL);
  errno = 0;
  int r = setenv(name, value, overwrite);
  int err = r ? errno : 0;
  (*env)->ReleaseStringUTFChars(env, jname, name);
  (*env)->ReleaseStringUTFChars(env, jvalue, value);
  return r ? -err : 0;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_EnvFixture_unsetenv(JNIEnv *env, jobject self, jstring jname) {
  (void)self;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  errno = 0;
  int r = unsetenv(name);
  int err = r ? errno : 0;
  (*env)->ReleaseStringUTFChars(env, jname, name);
  return r ? -err : 0;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_EnvFixture_putenv(JNIEnv *env, jobject self, jstring jentry) {
  (void)self;
  const char *entry = (*env)->GetStringUTFChars(env, jentry, NULL);
  // POSIX putenv retains the caller's pointer rather than copying it.
  char *copy = strdup(entry);
  (*env)->ReleaseStringUTFChars(env, jentry, entry);
  if (!copy) return -ENOMEM;
  errno = 0;
  int r = putenv(copy);
  int err = r ? errno : 0;
  if (r) free(copy);
  return r ? -err : 0;
}

JNIEXPORT jobjectArray JNICALL Java_dev_apksim_composeapp_EnvFixture_environ(JNIEnv *env, jobject self) {
  (void)self;
  char **ep = environ;
  jsize count = 0;
  if (ep) {
    while (ep[count]) count++;
  }
  jclass strCls = (*env)->FindClass(env, "java/lang/String");
  jobjectArray out = (*env)->NewObjectArray(env, count, strCls, NULL);
  if (!out) return NULL;
  for (jsize i = 0; i < count; i++) {
    jstring s = (*env)->NewStringUTF(env, ep[i]);
    (*env)->SetObjectArrayElement(env, out, i, s);
    (*env)->DeleteLocalRef(env, s);
  }
  return out;
}
