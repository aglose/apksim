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
  // Interface methods and NewObject of an app exception: lookups a Kotlin/JNI bridge makes in
  // JNI_OnLoad. Guest fields are a later change; a missing field ID must stay an error.
  jclass callback = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerCallback");
  if (!callback || !(*env)->GetMethodID(env, callback, "report", "(Ljava/lang/String;)V")) return JNI_ERR;
  jclass error = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerError");
  jmethodID init = error ? (*env)->GetMethodID(env, error, "<init>", "(Ljava/lang/String;)V") : NULL;
  jobject made = init ? (*env)->NewObject(env, error, init, (*env)->NewStringUTF(env, "peer")) : NULL;
  if (!made || !(*env)->IsInstanceOf(env, made, (*env)->FindClass(env, "java/lang/IllegalArgumentException"))) return JNI_ERR;
  JNINativeMethod method = {"missing", "()I", (void *)answer};
  return (*env)->RegisterNatives(env, type, &method, 1) == 0 ? JNI_VERSION_1_6 : JNI_ERR;
}

JNIEXPORT jint JNICALL Java_dev_apksim_gapsfixture_PeerHolder_probe(JNIEnv *env, jclass owner) {
  (void)owner;
  jclass holder = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerHolder");
  if (!holder) return -1;
  jmethodID bytes = (*env)->GetStaticMethodID(env, holder, "bytes", "()[B");
  jbyteArray array = bytes ? (jbyteArray)(*env)->CallStaticObjectMethod(env, holder, bytes) : NULL;
  if ((*env)->ExceptionCheck(env) || !array || (*env)->GetArrayLength(env, array) != 3) return -2;
  jbyte values[3];
  (*env)->GetByteArrayRegion(env, array, 0, 3, values);
  if (values[0] != 7 || values[1] != 8 || values[2] != 9) return -3;
  jmethodID kind = (*env)->GetStaticMethodID(env, holder, "kind", "()Ldev/apksim/gapsfixture/PeerKind;");
  jobject one = kind ? (*env)->CallStaticObjectMethod(env, holder, kind) : NULL;
  if ((*env)->ExceptionCheck(env)) return -4;
  jclass kindType = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerKind");
  if (!one || !kindType || !(*env)->IsInstanceOf(env, one, kindType)) return -4;
  if ((*env)->GetStaticMethodID(env, holder, "kinds", "()[Ldev/apksim/gapsfixture/PeerKind;")) return -5;
  (*env)->ExceptionClear(env);
  jmethodID names = (*env)->GetStaticMethodID(env, holder, "names", "()[Ljava/lang/String;");
  jobjectArray words = names ? (jobjectArray)(*env)->CallStaticObjectMethod(env, holder, names) : NULL;
  if ((*env)->ExceptionCheck(env) || !words || (*env)->GetArrayLength(env, words) != 2) return -6;
  jstring firstWord = (jstring)(*env)->GetObjectArrayElement(env, words, 0);
  const char *text = firstWord ? (*env)->GetStringUTFChars(env, firstWord, NULL) : NULL;
  if (!text || text[0] != 'a' || text[1] != 0) return -7;
  (*env)->ReleaseStringUTFChars(env, firstWord, text);
  (*env)->SetObjectArrayElement(env, words, 0, (*env)->NewStringUTF(env, "z"));
  jstring rewritten = (jstring)(*env)->GetObjectArrayElement(env, words, 0);
  text = rewritten ? (*env)->GetStringUTFChars(env, rewritten, NULL) : NULL;
  if (!text || text[0] != 'z') return -7;
  (*env)->ReleaseStringUTFChars(env, rewritten, text);
  jmethodID filled = (*env)->GetStaticMethodID(env, holder, "filled", "()Ljava/lang/String;");
  jstring filledText = filled ? (jstring)(*env)->CallStaticObjectMethod(env, holder, filled) : NULL;
  if ((*env)->ExceptionCheck(env) || !filledText) return -14;
  text = (*env)->GetStringUTFChars(env, filledText, NULL);
  if (!text || text[0] != 'x' || text[1] != 'y' || text[2] != 0) return -14;
  (*env)->ReleaseStringUTFChars(env, filledText, text);
  jmethodID grid = (*env)->GetStaticMethodID(env, holder, "grid", "()[[B");
  jobjectArray rows = grid ? (jobjectArray)(*env)->CallStaticObjectMethod(env, holder, grid) : NULL;
  if ((*env)->ExceptionCheck(env) || !rows || (*env)->GetArrayLength(env, rows) != 2) return -15;
  jbyteArray row = (jbyteArray)(*env)->GetObjectArrayElement(env, rows, 1);
  if (!row || (*env)->GetArrayLength(env, row) != 2) return -15;
  jmethodID sink = (*env)->GetStaticMethodID(env, holder, "sink", "()Ldev/apksim/gapsfixture/PeerSink;");
  jobject made = sink ? (*env)->CallStaticObjectMethod(env, holder, sink) : NULL;
  if ((*env)->ExceptionCheck(env)) return -8;
  jclass callback = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerCallback");
  jclass sinkType = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerSink");
  if (!made || !callback || !sinkType || !(*env)->IsInstanceOf(env, made, sinkType)
      || !(*env)->IsInstanceOf(env, made, callback))
    return -8;
  jobject again = (*env)->CallStaticObjectMethod(env, holder, sink);
  // sink() allocates a new object each time; the same object must keep one peer.
  if ((*env)->ExceptionCheck(env) || !again || (*env)->IsSameObject(env, made, again)) return -9;
  jmethodID shared = (*env)->GetStaticMethodID(env, holder, "shared", "()Ldev/apksim/gapsfixture/PeerSink;");
  jobject oneShared = shared ? (*env)->CallStaticObjectMethod(env, holder, shared) : NULL;
  if ((*env)->ExceptionCheck(env)) return -13;
  jobject twoShared = shared ? (*env)->CallStaticObjectMethod(env, holder, shared) : NULL;
  if ((*env)->ExceptionCheck(env) || !oneShared || !twoShared || !(*env)->IsSameObject(env, oneShared, twoShared)) return -13;
  jmethodID report = (*env)->GetMethodID(env, callback, "report", "(Ljava/lang/String;)V");
  if (!report) return -10;
  (*env)->CallVoidMethod(env, made, report, (*env)->NewStringUTF(env, "from probe"));
  if ((*env)->ExceptionCheck(env)) return -11;
  jclass pair = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerPair");
  jmethodID pairInit = pair ? (*env)->GetMethodID(env, pair, "<init>", "(Ljava/lang/Object;I)V") : NULL;
  jobject built = pairInit ? (*env)->NewObject(env, pair, pairInit, made, 4) : NULL;
  if (!built || (*env)->ExceptionCheck(env)) return -12;
  jclass body = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerBody");
  if (!body || !(*env)->GetMethodID(env, body, "ping", "()V")) return -16;
  (*env)->ExceptionClear(env);
  jclass playerType = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerPlayer");
  jmethodID player = (*env)->GetStaticMethodID(env, holder, "player", "()Ldev/apksim/gapsfixture/PeerPlayer;");
  jobject child = player ? (*env)->CallStaticObjectMethod(env, holder, player) : NULL;
  if ((*env)->ExceptionCheck(env) || !playerType || !child) return -17;
  jmethodID ping = (*env)->GetMethodID(env, playerType, "ping", "()I");
  if (!ping || (*env)->CallIntMethod(env, child, ping) != 9 || (*env)->ExceptionCheck(env)) return -17;
  jmethodID hooked = (*env)->GetStaticMethodID(env, holder, "hooked", "()I");
  if (!hooked || (*env)->CallStaticIntMethod(env, holder, hooked) != 5 || (*env)->ExceptionCheck(env)) return -23;
  jmethodID startBase = (*env)->GetStaticMethodID(env, holder, "startBase", "()V");
  jmethodID startChild = (*env)->GetStaticMethodID(env, holder, "startChild", "()V");
  jmethodID closePlayer = (*env)->GetStaticMethodID(env, holder, "closePlayer", "()V");
  jmethodID last = (*env)->GetStaticMethodID(env, holder, "last", "()Ljava/lang/String;");
  if (!startBase || !startChild || !closePlayer || !last) return -18;
  (*env)->CallStaticVoidMethod(env, holder, startBase);
  if ((*env)->ExceptionCheck(env)) return -18;
  jstring seen = (jstring)(*env)->CallStaticObjectMethod(env, holder, last);
  if ((*env)->ExceptionCheck(env) || !seen) return -18;
  text = (*env)->GetStringUTFChars(env, seen, NULL);
  if (!text || text[0] != 'b') return -18;
  (*env)->ReleaseStringUTFChars(env, seen, text);
  (*env)->CallStaticVoidMethod(env, holder, startChild);
  seen = (jstring)(*env)->CallStaticObjectMethod(env, holder, last);
  if ((*env)->ExceptionCheck(env) || !seen) return -19;
  text = (*env)->GetStringUTFChars(env, seen, NULL);
  if (!text || text[0] != 'p') return -19;
  (*env)->ReleaseStringUTFChars(env, seen, text);
  (*env)->CallStaticVoidMethod(env, holder, closePlayer);
  seen = (jstring)(*env)->CallStaticObjectMethod(env, holder, last);
  if ((*env)->ExceptionCheck(env) || !seen) return -20;
  text = (*env)->GetStringUTFChars(env, seen, NULL);
  if (!text || text[0] != 'c') return -20;
  (*env)->ReleaseStringUTFChars(env, seen, text);
  jmethodID caught = (*env)->GetStaticMethodID(env, holder, "caughtMissing", "()Ljava/lang/String;");
  jstring answer = caught ? (jstring)(*env)->CallStaticObjectMethod(env, holder, caught) : NULL;
  if ((*env)->ExceptionCheck(env) || !answer) return -21;
  text = (*env)->GetStringUTFChars(env, answer, NULL);
  if (!text || text[0] != 'a' || text[1] != 'c') return -22;
  (*env)->ReleaseStringUTFChars(env, answer, text);
  return 1;
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_PeerHolder_raiseMissing(JNIEnv *env, jclass owner) {
  (void)owner;
  jclass holder = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerHolder");
  jmethodID missing = holder ? (*env)->GetStaticMethodID(env, holder, "missingActivity", "()V") : NULL;
  if (missing) (*env)->CallStaticVoidMethod(env, holder, missing);
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_PeerHolder_fill(JNIEnv *env, jclass owner, jobjectArray out) {
  (void)owner;
  (*env)->SetObjectArrayElement(env, out, 0, (*env)->NewStringUTF(env, "x"));
  (*env)->SetObjectArrayElement(env, out, 1, (*env)->NewStringUTF(env, "y"));
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_PeerBase_nativeInit(JNIEnv *env, jobject self) {
  (void)self;
  jclass holder = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerHolder");
  jmethodID record = holder ? (*env)->GetStaticMethodID(env, holder, "record", "(Ljava/lang/String;)V") : NULL;
  if (record) (*env)->CallStaticVoidMethod(env, holder, record, (*env)->NewStringUTF(env, "base"));
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_PeerPlayer_nativeInit(JNIEnv *env, jobject self) {
  (void)self;
  jclass holder = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerHolder");
  jmethodID record = holder ? (*env)->GetStaticMethodID(env, holder, "record", "(Ljava/lang/String;)V") : NULL;
  if (record) (*env)->CallStaticVoidMethod(env, holder, record, (*env)->NewStringUTF(env, "player"));
}

JNIEXPORT jint JNICALL Java_dev_apksim_gapsfixture_PeerBase_callHook(JNIEnv *env, jobject self) {
  jclass base = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerBase");
  jmethodID hook = base ? (*env)->GetMethodID(env, base, "hook", "()I") : NULL;
  return hook ? (*env)->CallIntMethod(env, self, hook) : -1;
}

JNIEXPORT jint JNICALL Java_dev_apksim_gapsfixture_PeerPlayer_ping(JNIEnv *env, jobject self) {
  (void)env;
  (void)self;
  return 9;
}

JNIEXPORT void JNICALL Java_dev_apksim_gapsfixture_PeerBase_close(JNIEnv *env, jobject self) {
  (void)self;
  jclass holder = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerHolder");
  jmethodID record = holder ? (*env)->GetStaticMethodID(env, holder, "record", "(Ljava/lang/String;)V") : NULL;
  if (record) (*env)->CallStaticVoidMethod(env, holder, record, (*env)->NewStringUTF(env, "closed"));
}

JNIEXPORT jint JNICALL Java_dev_apksim_gapsfixture_PeerHolder_call(JNIEnv *env, jobject self, jobject callback) {
  jclass type = (*env)->FindClass(env, "dev/apksim/gapsfixture/PeerCallback");
  jmethodID report = type ? (*env)->GetMethodID(env, type, "report", "(Ljava/lang/String;)V") : NULL;
  if (!report) return -1;
  (*env)->CallVoidMethod(env, callback, report, (*env)->NewStringUTF(env, "from peer"));
  return (*env)->ExceptionCheck(env) ? -1 : 1;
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
