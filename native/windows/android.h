// assets.c takes a Windows JNIEnv and returns host function pointers.
static void *GUEST B(AAssetManager_fromJava)(JNIEnv *env, jobject object) {
  return assets_manager_from_java(win_env(), object);
}
static void *GUEST B(AAssetManager_open)(void *m, const char *name, int mode) {
  return ((void *(*)(void *, const char *, int))assets_lookup("AAssetManager_open"))(m,name,mode);
}
static void GUEST B(AAsset_close)(void *a) { ((void (*)(void *))assets_lookup("AAsset_close"))(a); }
static int GUEST B(AAsset_read)(void *a, void *buf, size_t n) { return ((int (*)(void *,void *,size_t))assets_lookup("AAsset_read"))(a,buf,n); }
static int64_t GUEST B(AAsset_getLength)(void *a) { return ((int64_t (*)(void *))assets_lookup("AAsset_getLength64"))(a); }
static void *GUEST B(AAsset_getBuffer)(void *a) { return ((void *(*)(void *))assets_lookup("AAsset_getBuffer"))(a); }
static int GUEST B(AAsset_isAllocated)(void *a) { return ((int (*)(void *))assets_lookup("AAsset_isAllocated"))(a); }
static void GUEST B(ATrace_beginSection)(const char *s) {
  ((void (*)(const char *))atrace_lookup("ATrace_beginSection"))(s);
}
static void GUEST B(ATrace_endSection)(void) {
  ((void (*)(void))atrace_lookup("ATrace_endSection"))();
}
static int GUEST B(ATrace_isEnabled)(void) {
  return ((int (*)(void))atrace_lookup("ATrace_isEnabled"))();
}
static uint64_t GUEST B(crc32)(uint64_t initial, const unsigned char *buf, unsigned n) {
  if (!buf) return 0;
  uint32_t crc = ~(uint32_t)initial;
  while (n--) {
    crc ^= *buf++;
    for (int bit=0; bit<8; bit++) crc = (crc >> 1) ^ ((0u - (crc & 1u)) & 0xedb88320u);
  }
  return ~crc;
}

static int GUEST B(AndroidBitmap_getInfo)(void *env, jobject bitmap, void *info) {
  return ((int (*)(JNIEnv *, jobject, void *))jnigraphics_lookup("AndroidBitmap_getInfo"))(win_env(), bitmap, info);
}
static int GUEST B(AndroidBitmap_lockPixels)(void *env, jobject bitmap, void **pixels) {
  return ((int (*)(JNIEnv *, jobject, void **))jnigraphics_lookup("AndroidBitmap_lockPixels"))(win_env(), bitmap, pixels);
}
static int GUEST B(AndroidBitmap_unlockPixels)(void *env, jobject bitmap) {
  return ((int (*)(JNIEnv *, jobject))jnigraphics_lookup("AndroidBitmap_unlockPixels"))(win_env(), bitmap);
}

static void *GUEST B(ANativeWindow_fromSurface)(void *env, jobject surface) {
  void *(*fn)(JNIEnv *, jobject) = nativegl_lookup("ANativeWindow_fromSurface");
  return fn ? fn(win_env(), surface) : NULL;
}
static jobject GUEST B(ANativeWindow_toSurface)(void *env, void *surface) {
  jobject (*fn)(JNIEnv *, void *) = nativegl_lookup("ANativeWindow_toSurface");
  return fn ? fn(win_env(), surface) : NULL;
}
