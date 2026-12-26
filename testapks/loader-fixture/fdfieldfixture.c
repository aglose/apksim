// JNI lookup of ART's java.io.FileDescriptor.descriptor (I) field (native/jnifields.h): GetFieldID maps it to
// OpenJDK's `fd` field so GetIntField, SetIntField, ToReflectedField and FromReflectedField work natively while other
// classes' `descriptor` fields and wrong signatures stay untouched. Built by build.sh into libfdfieldfixture.so.
#include <jni.h>
#include <pthread.h>
#include <stddef.h>

typedef struct {
  JavaVM *vm;
  jobject fd_global;
  jint result;
} ThreadArg;

static void *read_on_attached_thread(void *p) {
  ThreadArg *a = p;
  a->result = -2;
  JNIEnv *env = NULL;
  if ((*a->vm)->AttachCurrentThread(a->vm, &env, NULL) != JNI_OK || !env) return NULL;
  jclass cls = (*env)->FindClass(env, "java/io/FileDescriptor");
  jfieldID fid = cls ? (*env)->GetFieldID(env, cls, "descriptor", "I") : NULL;
  if (fid) a->result = (*env)->GetIntField(env, a->fd_global, fid);
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
  (*a->vm)->DetachCurrentThread(a->vm);
  return NULL;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_FileDescriptorFieldFixture_getDescriptor(
    JNIEnv *env, jclass cls, jobject fd) {
  (void)cls;
  jclass fd_cls = (*env)->FindClass(env, "java/io/FileDescriptor");
  if (!fd_cls) return -1;
  jfieldID fid = (*env)->GetFieldID(env, fd_cls, "descriptor", "I");
  if (!fid) return -1;
  return (*env)->GetIntField(env, fd, fid);
}

JNIEXPORT void JNICALL Java_dev_apksim_composeapp_FileDescriptorFieldFixture_setDescriptor(
    JNIEnv *env, jclass cls, jobject fd, jint val) {
  (void)cls;
  jclass fd_cls = (*env)->FindClass(env, "java/io/FileDescriptor");
  if (!fd_cls) return;
  jfieldID fid = (*env)->GetFieldID(env, fd_cls, "descriptor", "I");
  if (!fid) return;
  (*env)->SetIntField(env, fd, fid, val);
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_composeapp_FileDescriptorFieldFixture_getDescriptorWrongSig(
    JNIEnv *env, jclass cls) {
  (void)cls;
  jclass fd_cls = (*env)->FindClass(env, "java/io/FileDescriptor");
  if (!fd_cls) return JNI_FALSE;
  jfieldID fid = (*env)->GetFieldID(env, fd_cls, "descriptor", "J");
  return fid != NULL ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_FileDescriptorFieldFixture_getOtherClassDescriptor(
    JNIEnv *env, jclass cls, jobject obj) {
  (void)cls;
  jclass obj_cls = (*env)->GetObjectClass(env, obj);
  if (!obj_cls) return -1;
  jfieldID fid = (*env)->GetFieldID(env, obj_cls, "descriptor", "I");
  if (!fid) return -1;
  return (*env)->GetIntField(env, obj, fid);
}

JNIEXPORT jobject JNICALL Java_dev_apksim_composeapp_FileDescriptorFieldFixture_toReflectedDescriptorField(
    JNIEnv *env, jclass cls) {
  (void)cls;
  jclass fd_cls = (*env)->FindClass(env, "java/io/FileDescriptor");
  if (!fd_cls) return NULL;
  jfieldID fid = (*env)->GetFieldID(env, fd_cls, "descriptor", "I");
  if (!fid) return NULL;
  return (*env)->ToReflectedField(env, fd_cls, fid, JNI_FALSE);
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_FileDescriptorFieldFixture_fromReflectedFieldGetInt(
    JNIEnv *env, jclass cls, jobject field, jobject fd) {
  (void)cls;
  jfieldID fid = (*env)->FromReflectedField(env, field);
  if (!fid) return -1;
  return (*env)->GetIntField(env, fd, fid);
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_FileDescriptorFieldFixture_getDescriptorOnAttachedThread(
    JNIEnv *env, jclass cls, jobject fd) {
  (void)cls;
  JavaVM *vm = NULL;
  if ((*env)->GetJavaVM(env, &vm) != JNI_OK || !vm) return -3;
  jobject global = (*env)->NewGlobalRef(env, fd);
  if (!global) return -4;
  ThreadArg arg = {.vm = vm, .fd_global = global, .result = -5};
  pthread_t t;
  if (pthread_create(&t, NULL, read_on_attached_thread, &arg) == 0) {
    pthread_join(t, NULL);
  }
  (*env)->DeleteGlobalRef(env, global);
  return arg.result;
}
