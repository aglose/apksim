// Text between Java and the app's native code in apksim's own stand-ins for Android's libraries (libandroid's assets, ATrace,
// NativeActivity): as ART reads and writes it, whoever the JNI table takes for the caller. On the Mac that is apksim, on
// Linux the app when its native method called the stand-in. Defined in jnistrings.h.
#pragma once
#include <jni.h>

// NewStringUTF for text the app gave.
jstring app_new_string(JNIEnv *env, const char *utf);
// GetStringUTFChars for text the app gets. ReleaseStringUTFChars frees it.
const char *app_string_chars(JNIEnv *env, jstring s);
