// A system property as the app's native code reads it: one set with apksim's --prop or with `setprop`
// (DeviceIdentityTest, LogTagTest). Built by build.sh into libpropfixture.so.
#include <jni.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/system_properties.h>

typedef struct { char *text; int calls; } Read;
static void on_read(void *cookie, const char *name, const char *value, uint32_t serial) {
  (void)serial;
  Read *r = cookie;
  size_t size = strlen(name) + strlen(value) + 2;
  r->calls++;
  free(r->text);
  r->text = malloc(size);
  if (r->text) snprintf(r->text, size, "%s=%s", name, value);
}

// {__system_property_get's value and its length, "NAME=VALUE" from __system_property_read_callback}, or null for a property
// __system_property_find does not know.
JNIEXPORT jobjectArray JNICALL Java_dev_apksim_composeapp_PropertyFixture_read(JNIEnv *env, jclass cls, jstring jname) {
  (void)cls;
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  char value[PROP_VALUE_MAX], length[16];
  snprintf(length, sizeof length, "%d", __system_property_get(name, value));
  const prop_info *found = __system_property_find(name);
  (*env)->ReleaseStringUTFChars(env, jname, name);
  if (!found) return NULL;
  Read r = {NULL, 0};
  __system_property_read_callback(found, on_read, &r);
  const char *all[] = {value, length, r.calls == 1 && r.text ? r.text : "not called once"};
  jobjectArray out = (*env)->NewObjectArray(env, 3, (*env)->FindClass(env, "java/lang/String"), NULL);
  for (int i = 0; out && i < 3; i++) (*env)->SetObjectArrayElement(env, out, i, (*env)->NewStringUTF(env, all[i]));
  free(r.text);
  return out;
}
