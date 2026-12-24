// @CriticalNative (dalvik.annotation.optimization, Android 8 and later): ART calls such a method's native function without
// JNIEnv* and the class, so a call as HotSpot makes it gives the function those two for its first arguments. Which
// methods of a class have it, only its DEX file says (the annotation is not kept in the translated class):
// ElfLoader.criticalNatives. Both JNI bridges ask as a library registers natives, and put code before the function that
// drops the two (jnibridge.c's trampolines, linux/criticalthunk.h). @FastNative changes nothing in the call.
#pragma once
#include <jni.h>
#include <stdlib.h>
#include <string.h>

#include "elfloader.h"
#include "jniclasses.h"

// "name(I)V\nother()I\n", for critical_has, or NULL when c has none, which is nearly always, or none of the methods is a
// library's of the app. To be freed. Native code may have left an exception, which it finds as it was.
static char *critical_list(JNIEnv *env, jclass c, const JNINativeMethod *methods, jint n) {
  static jmethodID ask;
  jint i = 0;
  while (i < n && ((uintptr_t)methods[i].fnPtr < elf_arena_lo || (uintptr_t)methods[i].fnPtr >= elf_arena_hi)) i++;
  if (i >= n || !jni_classes.elf_loader) return NULL;
  jthrowable left = (*env)->ExceptionOccurred(env);
  if (left) (*env)->ExceptionClear(env);
  char *list = NULL;
  if (!ask) ask = (*env)->GetStaticMethodID(env, jni_classes.elf_loader, "criticalNatives", "(Ljava/lang/Class;)Ljava/lang/String;");
  jstring s = ask ? (*env)->CallStaticObjectMethod(env, jni_classes.elf_loader, ask, c) : NULL;
  if (s) {
    const char *chars = (*env)->GetStringUTFChars(env, s, NULL);
    if (chars) list = strdup(chars), (*env)->ReleaseStringUTFChars(env, s, chars);
    (*env)->DeleteLocalRef(env, s);
  }
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
  if (left) (*env)->Throw(env, left), (*env)->DeleteLocalRef(env, left);
  return list;
}

static int critical_has(const char *list, const char *name, const char *sig) {
  size_t n = name ? strlen(name) : 0, s = sig ? strlen(sig) : 0;
  for (const char *line = list; line && *line && n && s; line = strchr(line, '\n') + 1) {
    if (!strncmp(line, name, n) && !strncmp(line + n, sig, s) && line[n + s] == '\n') return 1;
  }
  return 0;
}
