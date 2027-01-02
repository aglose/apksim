// libandroid's asset calls (the NDK's <android/asset_manager.h>, asset_manager_jni.h) for loaded ELF code, on macOS
// and Linux alike: AAssetManager_fromJava, open and openDir, AAsset_* and AAssetDir_*. Flutter's engine reads its
// flutter_assets this way. Assets are read through the app's own Java AssetManager (dev.apksim.NativeAssets), so
// native code sees what the app's Java code sees. An open asset is read whole into memory of ours at AAssetManager_open
// (what a device does for a compressed one, ACCESS_BUFFER), so AAsset_getBuffer, read and seek never call into Java
// and work on any thread. AAsset_openFileDescriptor gives a dup of the APK's descriptor for a stored (uncompressed)
// asset, -1 for a compressed one, as on a device. A thread the JVM never saw is attached (as a daemon) until it ends.
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

#include "elfloader.h"
#include "jniutf.h"

static JavaVM *vm;
static jclass helper;
static jmethodID m_read, m_files, m_fd, m_config, m_afd_start, m_afd_length, m_afd_fd, m_afd_close;
static jfieldID f_fd;

typedef struct Manager {
  struct Manager *next;
  jobject java;  // weak global reference to the android.content.res.AssetManager: native code does not keep it alive
} Manager;  // AAssetManager
static Manager *managers;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

typedef struct {
  Manager *manager;
  char *name;
  uint8_t *data;
  int64_t length, pos;
} Asset;  // AAsset

typedef struct {
  char **names;
  int count, next;
} Dir;  // AAssetDir

void assets_init(void *jenv) {
  JNIEnv *env = jenv;
  if (helper) return;
  (*env)->GetJavaVM(env, &vm);
#ifdef APKSIM_STANDALONE_ART
  // The standalone Linux ELF loader sees a VM-local peer, not the default Android framework.
  jclass c = (*env)->FindClass(env, "android/content/res/AssetManager");
  m_config = c ? (*env)->GetMethodID(env, c, "$apksim$configuration", "()[I") : NULL;
#else
  jclass c = (*env)->FindClass(env, "dev/apksim/NativeAssets");
  jclass afd = c ? (*env)->FindClass(env, "android/content/res/AssetFileDescriptor") : NULL;
  jclass fd = afd ? (*env)->FindClass(env, "java/io/FileDescriptor") : NULL;
  if (!fd) {
    (*env)->ExceptionClear(env);
    fprintf(stderr, "[apksim] no dev.apksim.NativeAssets: AAssetManager_* will find no assets\n");
    return;
  }
  m_read = (*env)->GetStaticMethodID(env, c, "read", "(Landroid/content/res/AssetManager;Ljava/lang/String;)[B");
  m_files = !m_read ? NULL : (*env)->GetStaticMethodID(env, c, "files", "(Landroid/content/res/AssetManager;Ljava/lang/String;)[Ljava/lang/String;");
  m_fd = !m_files ? NULL : (*env)->GetStaticMethodID(env, c, "fd",
                                   "(Landroid/content/res/AssetManager;Ljava/lang/String;)Landroid/content/res/AssetFileDescriptor;");
  m_config = !m_fd ? NULL : (*env)->GetStaticMethodID(env, c, "configuration", "(Landroid/content/res/AssetManager;)[I");
  m_afd_start = !m_config ? NULL : (*env)->GetMethodID(env, afd, "getStartOffset", "()J");
  m_afd_length = !m_afd_start ? NULL : (*env)->GetMethodID(env, afd, "getLength", "()J");
  m_afd_fd = !m_afd_length ? NULL : (*env)->GetMethodID(env, afd, "getFileDescriptor", "()Ljava/io/FileDescriptor;");
  m_afd_close = m_afd_fd ? (*env)->GetMethodID(env, afd, "close", "()V") : NULL;
  f_fd = m_afd_close ? (*env)->GetFieldID(env, fd, "fd", "I") : NULL;
#endif
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionDescribe(env);
    return;
  }
#ifdef APKSIM_STANDALONE_ART
  // This peer's loader owns the guest VM and the library. Do not pin all three after the app exits.
  helper = (*env)->NewWeakGlobalRef(env, c);
#else
  helper = (*env)->NewGlobalRef(env, c);
#endif
}

// A Java exception from a call of ours is reported and cleared: native code calling the NDK does not expect one.
static int threw(JNIEnv *env, const char *fn) {
  if (!(*env)->ExceptionCheck(env)) return 0;
  fprintf(stderr, "[apksim] %s: ", fn);
  (*env)->ExceptionDescribe(env);
  return 1;
}

// A thread the JVM never saw is attached at its first call and detached when it ends (a key's destructor), not per
// call: Flutter's IO thread opens one asset after another.
static pthread_key_t attached_key;
static pthread_once_t attached_once = PTHREAD_ONCE_INIT;
static void detach_thread(void *unused) {
  (void)unused;
  (*vm)->DetachCurrentThread(vm);
}
static void make_key(void) { pthread_key_create(&attached_key, detach_thread); }

static JNIEnv *env_for_call(void) {
  JNIEnv *env = NULL;
  if (!vm || !helper) return NULL;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK) return env;
  pthread_once(&attached_once, make_key);
  if ((*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, NULL) != JNI_OK) return NULL;
  pthread_setspecific(attached_key, (void *)1);
  return env;
}

static Manager *am_from_java(JNIEnv *env, jobject am) {
  if (!env || !am || !helper) return NULL;
#ifdef APKSIM_STANDALONE_ART
  jclass type = (*env)->NewLocalRef(env, helper);
  if (!type) return NULL;
  jboolean valid = (*env)->IsInstanceOf(env, am, type);
  (*env)->DeleteLocalRef(env, type);
  if (!valid) return NULL;
#endif
  pthread_mutex_lock(&lock);
  Manager *m = managers;
  while (m && !(*env)->IsSameObject(env, m->java, am)) m = m->next;  // a collected one matches no live object
  if (!m) {
    // The small struct is kept for the process's life (a pointer native code may still hold); a device's lives as long
    // as the Java object. A collected AssetManager opens nothing.
    m = calloc(1, sizeof *m);
    if (m) m->java = (*env)->NewWeakGlobalRef(env, am);
    if (m && m->java) {
      m->next = managers;
      managers = m;
    } else {
      free(m);
      m = NULL;
    }
  }
  pthread_mutex_unlock(&lock);
  return m;
}

void *assets_manager_from_java(void *jenv, void *jam) { return am_from_java((JNIEnv *)jenv, (jobject)jam); }

int assets_read_configuration(void *am_ptr, int32_t out[ACONFIG_WIRE_INTS]) {
  Manager *m = (Manager *)am_ptr;
  if (!m || !out) return 0;
  JNIEnv *env = env_for_call();
  if (!env || !m_config) return 0;
  int ok = 0;
  jobject am = (*env)->NewLocalRef(env, m->java);
#ifdef APKSIM_STANDALONE_ART
  jintArray arr = am ? (*env)->CallObjectMethodA(env, am, m_config, NULL) : NULL;
#else
  jvalue args[1] = {{.l = am}};
  jintArray arr = am ? (*env)->CallStaticObjectMethodA(env, helper, m_config, args) : NULL;
#endif
  if (arr && !threw(env, "AConfiguration_fromAssetManager") && (*env)->GetArrayLength(env, arr) >= ACONFIG_WIRE_INTS) {
    (*env)->GetIntArrayRegion(env, arr, 0, ACONFIG_WIRE_INTS, out);
    ok = !threw(env, "AConfiguration_fromAssetManager");
  }
  if (arr) (*env)->DeleteLocalRef(env, arr);
  if (am) (*env)->DeleteLocalRef(env, am);
  threw(env, "AConfiguration_fromAssetManager");
  return ok;
}

static Asset *am_open(Manager *m, const char *name, int mode) {
  (void)mode;  // every asset is read whole (AASSET_MODE_BUFFER): the others only hint at how it will be read
  if (!m || !name || !m_read) return NULL;
  JNIEnv *env = env_for_call();
  if (!env) return NULL;
  Asset *a = NULL;
  jstring jname = app_new_string(env, name);
  jobject am = (*env)->NewLocalRef(env, m->java);
  jvalue args[2] = {{.l = am}, {.l = jname}};
  jbyteArray bytes = jname && am ? (*env)->CallStaticObjectMethodA(env, helper, m_read, args) : NULL;
  if (threw(env, "AAssetManager_open") || !bytes) goto out;
  jsize n = (*env)->GetArrayLength(env, bytes);
  a = calloc(1, sizeof *a);
  if (a) {
    a->data = malloc(n ? (size_t)n : 1);
    a->name = strdup(name);
  }
  if (!a || !a->data || !a->name) {
    if (a) {
      free(a->data);
      free(a->name);
      free(a);
    }
    a = NULL;
    goto out;
  }
  (*env)->GetByteArrayRegion(env, bytes, 0, n, (jbyte *)a->data);
  a->manager = m;
  a->length = n;
out:
  if (am) (*env)->DeleteLocalRef(env, am);
  if (bytes) (*env)->DeleteLocalRef(env, bytes);
  if (jname) (*env)->DeleteLocalRef(env, jname);
  threw(env, "AAssetManager_open");
  return a;
}

static Dir *am_open_dir(Manager *m, const char *name) {
  if (!m || !name || !m_files) return NULL;
  JNIEnv *env = env_for_call();
  if (!env) return NULL;
  Dir *d = calloc(1, sizeof *d);
  jstring jname = app_new_string(env, name);
  jobject am = (*env)->NewLocalRef(env, m->java);
  jvalue args[2] = {{.l = am}, {.l = jname}};
  jobjectArray files = jname && am ? (*env)->CallStaticObjectMethodA(env, helper, m_files, args) : NULL;
  if (d && files && !threw(env, "AAssetManager_openDir")) {
    jsize n = (*env)->GetArrayLength(env, files);
    d->names = calloc(n ? (size_t)n : 1, sizeof *d->names);
    for (jsize i = 0; d->names && i < n; i++) {
      jstring s = (*env)->GetObjectArrayElement(env, files, i);
      const char *c = s ? app_string_chars(env, s) : NULL;
      if (c) {
        d->names[d->count] = strdup(c);
        if (d->names[d->count]) d->count++;
        (*env)->ReleaseStringUTFChars(env, s, c);
      }
      if (s) (*env)->DeleteLocalRef(env, s);
    }
  }
  if (files) (*env)->DeleteLocalRef(env, files);
  if (am) (*env)->DeleteLocalRef(env, am);
  if (jname) (*env)->DeleteLocalRef(env, jname);
  threw(env, "AAssetManager_openDir");
  return d;  // a folder with no files is an empty AAssetDir, as on a device
}

static const char *dir_next(Dir *d) { return d && d->next < d->count ? d->names[d->next++] : NULL; }
static void dir_rewind(Dir *d) {
  if (d) d->next = 0;
}
static void dir_close(Dir *d) {
  if (!d) return;
  for (int i = 0; i < d->count; i++) free(d->names[i]);
  free(d->names);
  free(d);
}

static int asset_read(Asset *a, void *buf, size_t count) {
  if (!a || !buf) return -1;
  size_t left = (size_t)(a->length - a->pos);
  if (count > left) count = left;
  if (count > INT32_MAX) count = INT32_MAX;
  memcpy(buf, a->data + a->pos, count);
  a->pos += (int64_t)count;
  return (int)count;
}

// Android's Asset::handleSeek: SEEK_SET, SEEK_CUR or SEEK_END; a place before the start or past the end is -1.
static int64_t asset_seek64(Asset *a, int64_t offset, int whence) {
  if (!a) return -1;
  int64_t base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? a->pos : whence == SEEK_END ? a->length : -1;
  if (base < 0) return -1;
  int64_t to = base + offset;
  if (to < 0 || to > a->length) return -1;
  return a->pos = to;
}
static off_t asset_seek(Asset *a, off_t offset, int whence) { return (off_t)asset_seek64(a, offset, whence); }

static void asset_close(Asset *a) {
  if (!a) return;
  free(a->data);
  free(a->name);
  free(a);
}

static const void *asset_buffer(Asset *a) { return a ? a->data : NULL; }
static int64_t asset_length64(Asset *a) { return a ? a->length : 0; }
static off_t asset_length(Asset *a) { return (off_t)asset_length64(a); }
static int64_t asset_remaining64(Asset *a) { return a ? a->length - a->pos : 0; }
static off_t asset_remaining(Asset *a) { return (off_t)asset_remaining64(a); }
static int asset_is_allocated(Asset *a) { return a != NULL; }  // always read into memory of ours

static int asset_fd64(Asset *a, int64_t *start, int64_t *length) {
  if (!a || !m_fd) return -1;
  JNIEnv *env = env_for_call();
  if (!env) return -1;
  int r = -1;
  jstring jname = app_new_string(env, a->name);
  jobject am = (*env)->NewLocalRef(env, a->manager->java);
  jvalue args[2] = {{.l = am}, {.l = jname}};
  jobject afd = jname && am ? (*env)->CallStaticObjectMethodA(env, helper, m_fd, args) : NULL;
  if (afd && !threw(env, "AAsset_openFileDescriptor")) {
    jlong s = (*env)->CallLongMethodA(env, afd, m_afd_start, NULL);
    jlong n = (*env)->CallLongMethodA(env, afd, m_afd_length, NULL);
    jobject fd = (*env)->CallObjectMethodA(env, afd, m_afd_fd, NULL);
    if (!threw(env, "AAsset_openFileDescriptor") && fd) {
      int raw = (*env)->GetIntField(env, fd, f_fd);
      r = raw >= 0 ? dup(raw) : -1;
      if (r >= 0) {
        if (start) *start = s;
        if (length) *length = n;
      }
    }
    if (fd) (*env)->DeleteLocalRef(env, fd);
    (*env)->CallVoidMethodA(env, afd, m_afd_close, NULL);
    threw(env, "AAsset_openFileDescriptor");
  }
  if (afd) (*env)->DeleteLocalRef(env, afd);
  if (am) (*env)->DeleteLocalRef(env, am);
  if (jname) (*env)->DeleteLocalRef(env, jname);
  threw(env, "AAsset_openFileDescriptor");
  return r;
}

static int asset_fd(Asset *a, off_t *start, off_t *length) {
  int64_t s = 0, n = 0;
  int r = asset_fd64(a, &s, &n);
  if (r >= 0) {
    if (start) *start = (off_t)s;
    if (length) *length = (off_t)n;
  }
  return r;
}

void *assets_lookup(const char *name) {
  if (strncmp(name, "AAsset", 6)) return NULL;
  static const struct { const char *name; void *fn; } table[] = {
      {"AAssetManager_fromJava", (void *)am_from_java}, {"AAssetManager_open", (void *)am_open},
      {"AAssetManager_openDir", (void *)am_open_dir}, {"AAssetDir_getNextFileName", (void *)dir_next},
      {"AAssetDir_rewind", (void *)dir_rewind}, {"AAssetDir_close", (void *)dir_close},
      {"AAsset_read", (void *)asset_read}, {"AAsset_seek", (void *)asset_seek}, {"AAsset_seek64", (void *)asset_seek64},
      {"AAsset_close", (void *)asset_close}, {"AAsset_getBuffer", (void *)asset_buffer},
      {"AAsset_getLength", (void *)asset_length}, {"AAsset_getLength64", (void *)asset_length64},
      {"AAsset_getRemainingLength", (void *)asset_remaining}, {"AAsset_getRemainingLength64", (void *)asset_remaining64},
      {"AAsset_isAllocated", (void *)asset_is_allocated}, {"AAsset_openFileDescriptor", (void *)asset_fd},
      {"AAsset_openFileDescriptor64", (void *)asset_fd64},
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name, table[i].name)) return table[i].fn;
  }
  return NULL;
}
