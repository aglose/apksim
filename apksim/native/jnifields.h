// ART's java.io.FileDescriptor stores its native descriptor in a private `int descriptor`, while OpenJDK's stores it
// in `int fd`. Both JNI bridges (jnibridge.c, linux/jnibridge_linux.c) include this file so native code calling
// GetFieldID(FileDescriptor, "descriptor", "I") receives OpenJDK's real `fd` field ID; GetIntField, SetIntField,
// ToReflectedField, etc. then work natively without further interception.
#pragma once
#include <jni.h>
#include <string.h>

static struct {
  jclass fd_class;
  jfieldID (JNICALL *hotspot_get_field_id)(JNIEnv *, jclass, const char *, const char *);
} jni_fields;

static jfieldID JNICALL s_get_field_id(JNIEnv *env, jclass cls, const char *name, const char *sig) {
  if (sig && sig[0] == 'I' && sig[1] == '\0' && name && !strcmp(name, "descriptor") &&
      cls && (*env)->IsSameObject(env, cls, jni_fields.fd_class)) {
    return jni_fields.hotspot_get_field_id(env, cls, "fd", "I");
  }
  return jni_fields.hotspot_get_field_id(env, cls, name, sig);
}

// Installs GetFieldID into table, a copy of HotSpot's. False, leaving table unchanged, if java/io/FileDescriptor
// cannot be cached.
static int jni_fields_install(JNIEnv *env, struct JNINativeInterface_ *table) {
  jclass fd = (*env)->FindClass(env, "java/io/FileDescriptor");
  if (!fd) return 0;
  jclass global = (*env)->NewGlobalRef(env, fd);
  (*env)->DeleteLocalRef(env, fd);
  if (!global) return 0;
  jni_fields.fd_class = global;
  jni_fields.hotspot_get_field_id = table->GetFieldID;
  table->GetFieldID = s_get_field_id;
  return 1;
}
