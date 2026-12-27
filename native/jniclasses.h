// FindClass and NewObjectArray as ART has them. HotSpot's initialize the class; ART's leave that to whoever uses it. The
// difference is a deadlock when native code that holds a lock looks up a class whose initializer, on another thread,
// waits for that lock (issue 1131: React Native registers most of its natives so). Both JNI bridges (jnibridge.c,
// linux/jnibridge_linux.c) include this file. HotSpot's FromReflectedMethod and FromReflectedField still initialize.
#pragma once
#include <jni.h>
#include <stdio.h>
#include <string.h>

// The loader of the library whose JNI_OnLoad this thread runs, NULL when it runs none (nativeOnLoad sets it).
static __thread jobject onload_loader;

static struct {
  jclass elf_loader, array;
  jmethodID find, new_array;  // ElfLoader.findFromNative, which picks the loader, and java.lang.reflect.Array.newInstance
  jclass(JNICALL *hotspot_find)(JNIEnv *, const char *);
} jni_classes;

static jclass JNICALL s_find_class(JNIEnv *env, const char *name) {
  // java/... is the same class for every loader, and no app code runs in its initializer: HotSpot's own, without the
  // calls into Java. So are nearly all the names the JDK's libraries, which share this table, look up.
  if (name && strncmp(name, "java/", 5)) {
    jstring n = (*env)->NewStringUTF(env, name);
    // An ELF library may wrap JNIEnv with an Android-compiled forwarding table: pass jvalue[] so a forwarder
    // never receives host-ABI varargs (macOS arm64 puts them on the stack, Android AAPCS64 in registers).
    jvalue args[] = {{.l = onload_loader}, {.l = n}};
    jclass found = n ? (*env)->CallStaticObjectMethodA(env, jni_classes.elf_loader, jni_classes.find, args) : NULL;
    (*env)->DeleteLocalRef(env, n);
    if (found) return found;
  }
  return jni_classes.hotspot_find(env, name);
}

static jobjectArray JNICALL s_new_object_array(JNIEnv *env, jsize length, jclass of, jobject initial) {
  jvalue args[] = {{.l = of}, {.i = length}};
  jobjectArray a = (*env)->CallStaticObjectMethodA(env, jni_classes.array, jni_classes.new_array, args);
  for (jsize i = 0; a && initial && i < length; i++) (*env)->SetObjectArrayElement(env, a, i, initial);
  return a;
}

// Runs m's JNI_OnLoad (elf_find_in_group: whose) as ART does. JNI_ERR, or a version ART has none of, throws the
// UnsatisfiedLinkError with ART's words in place of any exception it left, and so does every later load of the library:
// it stays in the process, as its natives may be registered, but does not count as loaded. An exception left with a
// good version is the app's to catch, and the library is loaded. While it runs, a load of the same library is one.
static void run_onload(JNIEnv *env, JavaVM *vm, Module *m, jobject loader) {
  char why[sizeof m->name + 100];
  if (m->jni_onload == ONLOAD_FAILED) {
    snprintf(why, sizeof why, "JNI_OnLoad failed on a previous attempt to load \"%s\"", m->name);
  } else {
    if (m->jni_onload == ONLOAD_RAN) return;
    m->jni_onload = ONLOAD_RAN;
    jint (*onload)(JavaVM *, void *) = elf_find_in_group(m, "JNI_OnLoad");
    if (!onload) return;
    jobject outer = onload_loader;
    onload_loader = loader;
    jint version = onload(vm, NULL);
    onload_loader = outer;
    if (version == JNI_VERSION_1_2 || version == JNI_VERSION_1_4 || version == JNI_VERSION_1_6) return;
    m->jni_onload = ONLOAD_FAILED;
    if (version == JNI_ERR) snprintf(why, sizeof why, "JNI_ERR returned from JNI_OnLoad in \"%s\"", m->name);
    else snprintf(why, sizeof why, "Bad JNI version returned from JNI_OnLoad in \"%s\": %d", m->name, (int)version);
    (*env)->ExceptionClear(env);
  }
  jclass error = (*env)->FindClass(env, "java/lang/UnsatisfiedLinkError");
  if (error) (*env)->ThrowNew(env, error, why);
}

// Puts both into table, a copy of HotSpot's. False, and the table is as it was, if anything is missing.
static int jni_classes_install(JNIEnv *env, jclass elf_loader, struct JNINativeInterface_ *table) {
  jclass array = (*env)->FindClass(env, "java/lang/reflect/Array");
  if (!array ||
      !(jni_classes.find = (*env)->GetStaticMethodID(env, elf_loader, "findFromNative", "(Ljava/lang/ClassLoader;Ljava/lang/String;)Ljava/lang/Class;")) ||
      !(jni_classes.new_array = (*env)->GetStaticMethodID(env, array, "newInstance", "(Ljava/lang/Class;I)Ljava/lang/Object;")) ||
      !(jni_classes.elf_loader = (*env)->NewGlobalRef(env, elf_loader)) || !(jni_classes.array = (*env)->NewGlobalRef(env, array))) return 0;
  jni_classes.hotspot_find = table->FindClass;
  table->FindClass = s_find_class;
  table->NewObjectArray = s_new_object_array;
  return 1;
}
