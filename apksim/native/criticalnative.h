// @CriticalNative (dalvik.annotation.optimization, Android 8 and later): ART calls such a method's native function without
// JNIEnv* and the class, so a call as HotSpot makes it gives the function those two for its first arguments. Which
// methods of a class have it, only its DEX file says (the annotation is not kept in the translated class):
// ElfLoader.criticalNatives. Both JNI bridges ask as a library registers natives, and put code before the function that
// drops the two (jnibridge.c's trampolines, linux/criticalthunk.h). @FastNative changes nothing in the call.
#pragma once
#include <jni.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "elfloader.h"
#include "jniclasses.h"

// Why m, or any when NULL, cannot be registered: UnsatisfiedLinkError, and JNI_ERR for the caller to return. Its function called
// as HotSpot does would take JNIEnv* and the class for its arguments, so none of the array is registered. Also said
// in the log, as a JNI_OnLoad that then returns JNI_ERR fails the load with ART's words in place of these.
static jint critical_refuse(JNIEnv *env, const JNINativeMethod *m, const char *why) {
  char text[512];
  if (m) snprintf(text, sizeof text, "cannot register the @CriticalNative method %s%s: %s", m->name, m->signature, why);
  else snprintf(text, sizeof text, "cannot register methods that may be @CriticalNative: %s", why);
  fprintf(stderr, "[apksim] %s\n", text);
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
  jclass error = (*env)->FindClass(env, "java/lang/UnsatisfiedLinkError");
  if (error) (*env)->ThrowNew(env, error, text), (*env)->DeleteLocalRef(env, error);
  return JNI_ERR;
}

// Whether c's are known: *list is "name(I)V\nother()I\n", for critical_has, or NULL when it has none, which is nearly
// always, or none of the methods is a library's of the app. To be freed. False when there is no memory to find or list
// them. Native code may have left an exception, which it finds as it was.
static int critical_list(JNIEnv *env, jclass c, const JNINativeMethod *methods, jint n, char **list) {
  static jmethodID ask;
  jint i = 0;
  *list = NULL;
  while (i < n && ((uintptr_t)methods[i].fnPtr < elf_arena_lo || (uintptr_t)methods[i].fnPtr >= elf_arena_hi)) i++;
  if (i >= n || !jni_classes.elf_loader) return 1;
  jthrowable left = (*env)->ExceptionOccurred(env);
  if (left) (*env)->ExceptionClear(env);
  if (!ask) ask = (*env)->GetStaticMethodID(env, jni_classes.elf_loader, "criticalNatives", "(Ljava/lang/Class;)Ljava/lang/String;");
  // Not the variadic call: env may be a table of the library's own, compiled for Android (native.md, FindClass).
  jvalue args[] = {{.l = c}};
  jstring s = ask ? (*env)->CallStaticObjectMethodA(env, jni_classes.elf_loader, ask, args) : NULL;
  if (s) {
    const char *chars = (*env)->GetStringUTFChars(env, s, NULL);
    if (chars) *list = strdup(chars), (*env)->ReleaseStringUTFChars(env, s, chars);
    (*env)->DeleteLocalRef(env, s);
  }
  int known = !(*env)->ExceptionCheck(env) && (!s || *list);
  if (!known) (*env)->ExceptionClear(env), free(*list), *list = NULL;
  if (left) (*env)->Throw(env, left), (*env)->DeleteLocalRef(env, left);
  return known;
}

static int critical_has(const char *list, const char *name, const char *sig) {
  size_t n = name ? strlen(name) : 0, s = sig ? strlen(sig) : 0;
  for (const char *line = list; line && *line && n && s; line = strchr(line, '\n') + 1) {
    if (!strncmp(line, name, n) && !strncmp(line + n, sig, s) && line[n + s] == '\n') return 1;
  }
  return 0;
}

// The name HotSpot knows a native method by. It has no native "<clinit>", which a DEX file may: ClassTranslator
// (NATIVE_CLINIT) makes that one a method of this name, which the class's initializer calls.
static char *hotspot_name(char *name) { return name && !strcmp(name, "<clinit>") ? "$apksim$clinit" : name; }
