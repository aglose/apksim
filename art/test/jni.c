// Host counterpart for existing native declarations in two checked-in test apps. No system calls.
#include <jni.h>

static void say(JNIEnv *env, const char *text) {
  jclass activity = (*env)->FindClass(env, "dev/apksim/gapsfixture/Main");
  if (!activity) return;
  jmethodID m = (*env)->GetStaticMethodID(env, activity, "say", "(Ljava/lang/String;)V");
  if (!m) return;
  (*env)->CallStaticVoidMethod(env, activity, m, (*env)->NewStringUTF(env, text));
}

static void JNICALL native_init_registered(JNIEnv *env, jclass owner) {
  (void)owner;
  say(env, "registered <clinit>");
}

static void JNICALL native_init_face(JNIEnv *env, jclass owner) {
  (void)owner;
  say(env, "face <clinit>");
}

static void JNICALL checks_face(JNIEnv *env, jclass owner) {
  (void)owner;
  say(env, "checks face <clinit>");
}

static void JNICALL checks_new_registered(JNIEnv *env, jobject self, jint n) {
  jclass cls = (*env)->FindClass(env, "fixture/Checks$NativeNew");
  if (!self || !cls || !(*env)->IsInstanceOf(env, self, cls) || n != 9) {
    (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalArgumentException"), "bad registered <init>");
    return;
  }
  say(env, "registered <init>");
}

static jint JNICALL register_checks_new(JNIEnv *env, jclass owner) {
  (void)owner;
  jclass cls = (*env)->FindClass(env, "fixture/Checks$NativeNew");
  if (!cls) return -1;
  JNINativeMethod method = {"<init>", "(I)V", (void *)checks_new_registered};
  return (*env)->RegisterNatives(env, cls, &method, 1) == 0 ? 1 : -1;
}

JNIEXPORT void JNICALL Java_fixture_NativeInit_00024Exported__0003cclinit_0003e(JNIEnv *env, jclass owner) {
  (void)owner;
  say(env, "exported <clinit>");
}

JNIEXPORT void JNICALL Java_fixture_NativeInit_00024Made__0003cinit_0003e(JNIEnv *env, jobject self, jint n) {
  jclass cls = (*env)->FindClass(env, "fixture/NativeInit$Made");
  if (!self || !cls || !(*env)->IsInstanceOf(env, self, cls) || n != 7) {
    (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalArgumentException"), "bad exported <init>");
    return;
  }
  say(env, "exported <init>");
}

JNIEXPORT void JNICALL Java_fixture_Checks_00024NativeInit__0003cclinit_0003e__(JNIEnv *env, jclass owner) {
  (void)owner;
  say(env, "overloaded <clinit>");
}

JNIEXPORT void JNICALL Java_fixture_Checks_00024NativeNew__0003cinit_0003e__I(JNIEnv *env, jobject self, jint n) {
  if (n < 0) {
    (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalArgumentException"), "negative <init>");
    return;
  }
  jclass cls = (*env)->FindClass(env, "fixture/Checks$NativeNew");
  if (!self || !cls || !(*env)->IsInstanceOf(env, self, cls) || n != 3) {
    (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalArgumentException"), "bad overloaded <init>");
    return;
  }
  say(env, "overloaded <init>");
}

static jint JNICALL answer(JNIEnv *env, jclass owner) {
  return 42;
}

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *unused) {
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
  jclass reg = (*env)->FindClass(env, "fixture/NativeInit$Registered");
  if (reg) {
    jclass face = (*env)->FindClass(env, "fixture/NativeInit$Face");
    if (!face) return JNI_ERR;
    JNINativeMethod regInit = {"<clinit>", "()V", (void *)native_init_registered};
    JNINativeMethod faceInit = {"<clinit>", "()V", (void *)native_init_face};
    if ((*env)->RegisterNatives(env, reg, &regInit, 1) != JNI_OK) return JNI_ERR;
    if ((*env)->RegisterNatives(env, face, &faceInit, 1) != JNI_OK) return JNI_ERR;
    return JNI_VERSION_1_6;
  }
  (*env)->ExceptionClear(env);
  jclass checksFace = (*env)->FindClass(env, "fixture/Checks$NativeFace");
  if (checksFace) {
    jclass gapsNative = (*env)->FindClass(env, "dev/apksim/gapsfixture/Main$Native");
    if (!gapsNative) return JNI_ERR;
    JNINativeMethod faceInit = {"<clinit>", "()V", (void *)checks_face};
    JNINativeMethod late = {"missing", "()I", (void *)register_checks_new};
    if ((*env)->RegisterNatives(env, checksFace, &faceInit, 1) != JNI_OK) return JNI_ERR;
    if ((*env)->RegisterNatives(env, gapsNative, &late, 1) != JNI_OK) return JNI_ERR;
    return JNI_VERSION_1_6;
  }
  (*env)->ExceptionClear(env);
  jclass type = (*env)->FindClass(env, "dev/apksim/gapsfixture/Main$Native");
  if (!type) {  // ComposeApp's FdFixture uses exported instance methods instead.
    (*env)->ExceptionClear(env);
    return (*env)->FindClass(env, "dev/apksim/composeapp/FdFixture") ? JNI_VERSION_1_6 : JNI_ERR;
  }
  // The enclosing activity has no native methods. Its interpreter-owned method must be
  // discoverable through the same loader and callable from JNI_OnLoad.
  jclass activity = (*env)->FindClass(env, "dev/apksim/gapsfixture/Main");
  if (!activity) return JNI_ERR;
  jmethodID sayMethod = (*env)->GetStaticMethodID(env, activity, "say", "(Ljava/lang/String;)V");
  if (!sayMethod) return JNI_ERR;
  (*env)->CallStaticVoidMethod(env, activity, sayMethod, (*env)->NewStringUTF(env, "JNI callback"));
  jthrowable failed = (*env)->ExceptionOccurred(env);
  if (failed) {  // an IllegalStateException becomes one of the library's own, and the rest is thrown again
    (*env)->ExceptionClear(env);
    if ((*env)->IsInstanceOf(env, failed, (*env)->FindClass(env, "java/lang/IllegalStateException")))
      (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/UnsupportedOperationException"), "from JNI_OnLoad");
    else (*env)->Throw(env, failed);
    return JNI_VERSION_1_6;  // JNI_ERR would put an UnsatisfiedLinkError in its place, as on a phone
  }
  JNINativeMethod method = {"missing", "()I", (void *)answer};
  return (*env)->RegisterNatives(env, type, &method, 1) == 0 ? JNI_VERSION_1_6 : JNI_ERR;
}

JNIEXPORT jint JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_syscall(JNIEnv *env, jclass owner) {
  static int count;
  return ++count;
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_lookup(JNIEnv *env, jclass owner) {
  (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalArgumentException"), "from JNI");
}

// Goes back into the app, and leaves what that throws to the caller. Where it throws nothing, this does.
JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_crash(JNIEnv *env, jclass owner) {
  jclass activity = (*env)->FindClass(env, "dev/apksim/gapsfixture/Main");
  jmethodID say = (*env)->GetStaticMethodID(env, activity, "say", "(Ljava/lang/String;)V");
  (*env)->CallStaticVoidMethod(env, activity, say, (*env)->NewStringUTF(env, "from native code"));
  if (!(*env)->ExceptionCheck(env)) (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/InternalError"), "from JNI");
}

static jobject opened;

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_FdFixture_open(JNIEnv *env, jobject self, jstring path) {
  if (opened) (*env)->DeleteGlobalRef(env, opened);
  opened = (*env)->NewGlobalRef(env, self);
  return (*env)->GetStringLength(env, path);
}

JNIEXPORT jlong JNICALL Java_dev_apksim_composeapp_FdFixture_inode(JNIEnv *env, jobject self, jint fd) {
  if (!(*env)->IsSameObject(env, self, opened)) return -1;
  return ((jlong)fd << 32) + 7;
}

JNIEXPORT jint JNICALL Java_dev_apksim_composeapp_FdFixture_close(JNIEnv *env, jobject self, jint fd) {
  if (!(*env)->IsSameObject(env, self, opened)) return -1;
  (*env)->DeleteGlobalRef(env, opened);
  opened = NULL;
  return 0;
}

JNIEXPORT jbyteArray JNICALL Java_dev_apksim_composeapp_FdFixture_read(JNIEnv *env, jobject self, jint fd, jint max) {
  jbyteArray result = (*env)->NewByteArray(env, max);
  jbyte first = (jbyte)fd;
  if (result && max > 0) (*env)->SetByteArrayRegion(env, result, 0, 1, &first);
  return result;
}
