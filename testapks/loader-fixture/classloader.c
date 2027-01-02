// ClassLoaderFixture: the six JNI calls to Class.getClassLoader and the three to Proxy.newProxyInstance.
#include <jni.h>
#include <stdarg.h>
#include <stddef.h>

static jobject loader_v(JNIEnv *env, jclass receiver, jclass owner, jmethodID get, ...) {
  va_list args;
  va_start(args, get);
  jobject result = owner ? (*env)->CallNonvirtualObjectMethodV(env, receiver, owner, get, args)
                         : (*env)->CallObjectMethodV(env, receiver, get, args);
  va_end(args);
  return result;
}

JNIEXPORT jobject JNICALL Java_dev_apksim_composeapp_ClassLoaderFixture_loaderOf(
    JNIEnv *env, jobject self, jclass type, jint form) {
  jclass cls = (*env)->GetObjectClass(env, type);
  if (!cls) return NULL;
  jmethodID get = (*env)->GetMethodID(env, cls, "getClassLoader", "()Ljava/lang/ClassLoader;");
  if (!get) return NULL;
  // No arguments: the A forms can pass NULL.
  switch (form) {
    case 0: return (*env)->CallObjectMethod(env, type, get);
    case 1: return loader_v(env, type, NULL, get);
    case 2: return (*env)->CallObjectMethodA(env, type, get, NULL);
    case 3: return (*env)->CallNonvirtualObjectMethod(env, type, cls, get);
    case 4: return loader_v(env, type, cls, get);
    default: return (*env)->CallNonvirtualObjectMethodA(env, type, cls, get, NULL);
  }
}

static jobject proxy_v(JNIEnv *env, jclass proxy, jmethodID create, ...) {
  va_list args;
  va_start(args, create);
  jobject result = (*env)->CallStaticObjectMethodV(env, proxy, create, args);
  va_end(args);
  return result;
}

JNIEXPORT jobject JNICALL Java_dev_apksim_composeapp_ClassLoaderFixture_proxy(
    JNIEnv *env, jobject self, jobject loader, jobjectArray interfaces, jobject handler, jint form) {
  jclass proxy = (*env)->FindClass(env, "java/lang/reflect/Proxy");
  if (!proxy) return NULL;
  jmethodID create = (*env)->GetStaticMethodID(env, proxy, "newProxyInstance",
      "(Ljava/lang/ClassLoader;[Ljava/lang/Class;Ljava/lang/reflect/InvocationHandler;)Ljava/lang/Object;");
  if (!create) return NULL;
  if (form == 0) return (*env)->CallStaticObjectMethod(env, proxy, create, loader, interfaces, handler);
  if (form == 1) return proxy_v(env, proxy, create, loader, interfaces, handler);
  jvalue args[] = {{.l = loader}, {.l = interfaces}, {.l = handler}};
  return (*env)->CallStaticObjectMethodA(env, proxy, create, args);
}
