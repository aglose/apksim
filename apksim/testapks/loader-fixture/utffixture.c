// Part of libloaderfixture.so: text through JNI's UTF calls. ART reads and writes a character above U+FFFF as the four
// bytes of standard UTF-8, where JNI's modified UTF-8 has six (issue 1694: Expo's modules lost every emoji). NativeLoaderTest runs it.
#include <jni.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char why[300];
#define FAIL(...) return snprintf(why, sizeof why, __VA_ARGS__), why

typedef struct {
  const char *name, *in;
  jchar chars[12];
  int count;
  const char *out;  // what comes back, or NULL for in
} Text;

static const Text texts[] = {
    {"empty", "", {0}, 0},
    {"one byte", "plain ASCII", {'p', 'l', 'a', 'i', 'n', ' ', 'A', 'S', 'C', 'I', 'I'}, 11},
    {"two bytes", "\xC2\x80\xC3\xA9\xDF\xBF", {0x80, 0xE9, 0x7FF}, 3},
    {"three bytes", "\xE0\xA0\x80\xE2\x82\xAC\xED\x9F\xBF\xEE\x80\x80\xEF\xBF\xBF", {0x800, 0x20AC, 0xD7FF, 0xE000, 0xFFFF}, 5},
    {"four bytes", "\xF0\x9F\x98\x80", {0xD83D, 0xDE00}, 2},
    {"four bytes' ends", "\xF0\x90\x80\x80\xF4\x8F\xBF\xBF", {0xD800, 0xDC00, 0xDBFF, 0xDFFF}, 4},
    {"all four", "a\xC3\xA9\xE2\x82\xAC\xF0\x9F\x98\x80z\xF0\x9F\x98\x81", {'a', 0xE9, 0x20AC, 0xD83D, 0xDE00, 'z', 0xD83D, 0xDE01}, 8},
    {"after eight letters", "abcdefgh\xF0\x9F\x98\x80", {'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 0xD83D, 0xDE00}, 10},
    {"NUL as two bytes", "a\xC0\x80z", {'a', 0, 'z'}, 3},
    {"NUL and four bytes", "\xC0\x80\xF0\x9F\x98\x80", {0, 0xD83D, 0xDE00}, 3},
    {"modified UTF-8", "\xED\xA0\xBD\xED\xB8\x80!", {0xD83D, 0xDE00, '!'}, 3, "\xF0\x9F\x98\x80!"},
    {"surrogates alone", "\xED\xA0\xBD.\xED\xB8\x80\xED\xA0\xBD", {0xD83D, '.', 0xDE00, 0xD83D}, 4},
};

// The three ways out of s, which has count chars, against want.
static const char *check_out(JNIEnv *env, const char *name, jstring s, jsize count, const char *want) {
  size_t n = strlen(want);
  jsize length = (*env)->GetStringUTFLength(env, s);
  if (length != (jsize)n) FAIL("%s: GetStringUTFLength is %d, not %zu", name, length, n);
  jboolean copy = 7;
  const char *chars = (*env)->GetStringUTFChars(env, s, &copy);
  int same = chars && !strcmp(chars, want);
  size_t got = chars ? strlen(chars) : 0;
  if (chars) (*env)->ReleaseStringUTFChars(env, s, chars);
  if (!same) FAIL("%s: GetStringUTFChars gives %zu other bytes for %zu", name, got, n);
  if (copy != JNI_TRUE) FAIL("%s: isCopy is %d", name, copy);
  // As much room as GetStringUTFLength asks for, and guard bytes after it.
  char *buf = malloc(n + 9);
  memset(buf, 0x55, n + 9);
  (*env)->GetStringUTFRegion(env, s, 0, count, buf);
  same = !strcmp(buf, want);
  int guarded = 1;
  for (size_t i = n + 1; i < n + 9; i++) guarded &= buf[i] == 0x55;
  free(buf);
  if (!same) FAIL("%s: GetStringUTFRegion gives other bytes", name);
  if (!guarded) FAIL("%s: GetStringUTFRegion writes past the text", name);
  return NULL;
}

static const char *check_in(JNIEnv *env, const char *name, const char *utf, const jchar *want, jsize count, jstring *out) {
  jstring s = (*env)->NewStringUTF(env, utf);
  if (!s) FAIL("%s: NewStringUTF gives NULL", name);
  jsize length = (*env)->GetStringLength(env, s);
  if (length != count) FAIL("%s: NewStringUTF makes %d chars, not %d", name, length, count);
  const jchar *chars = (*env)->GetStringChars(env, s, NULL);
  jsize i = 0;
  while (i < count && chars[i] == want[i]) i++;
  jchar other = i < count ? chars[i] : 0;
  (*env)->ReleaseStringChars(env, s, chars);
  if (i < count) FAIL("%s: char %d is U+%04X, not U+%04X", name, i, other, want[i]);
  *out = s;
  return NULL;
}

// letters times letter, then an emoji, twice: the emoji falls on every side of a buffer the text is copied through.
static const char *check_long(JNIEnv *env, int letters, const char *letter, jchar letter_char) {
  char name[60];
  snprintf(name, sizeof name, "an emoji after %d of U+%04X", letters, letter_char);
  size_t size = strlen(letter);
  char *utf = malloc(2 * (letters * size + 4) + 1), *u = utf;
  jchar *chars = malloc(2 * (letters + 2) * sizeof *chars), *c = chars;
  for (int half = 0; half < 2; half++) {
    for (int i = 0; i < letters; i++, u += size) memcpy(u, letter, size), *c++ = letter_char;
    memcpy(u, "\xF0\x9F\x98\x80", 4), u += 4;
    *c++ = 0xD83D, *c++ = 0xDE00;
  }
  *u = 0;
  jstring s;
  const char *r = check_in(env, name, utf, chars, (jsize)(c - chars), &s);
  if (!r) {
    r = check_out(env, name, s, (jsize)(c - chars), utf);
    (*env)->DeleteLocalRef(env, s);
  }
  free(utf), free(chars);
  return r;
}

const char *check_utf(JNIEnv *env) {
  const char *r;
  jstring s;
  for (size_t i = 0; i < sizeof texts / sizeof *texts; i++) {
    const Text *t = &texts[i];
    if ((r = check_in(env, t->name, t->in, t->chars, t->count, &s))) return r;
    if ((r = check_out(env, t->name, s, t->count, t->out ? t->out : t->in))) return r;
    (*env)->DeleteLocalRef(env, s);
  }
  for (int letters = 500; letters < 520; letters++) {
    if ((r = check_long(env, letters, "a", 'a')) || (r = check_long(env, letters, "\xE2\x82\xAC", 0x20AC))) return r;
  }
  if ((r = check_long(env, 200000, "\xC3\xA9", 0xE9))) return r;
  // Regions: inside the text, one that cuts the emoji in two, an empty one, and one that is not there.
  s = (*env)->NewStringUTF(env, "ab\xF0\x9F\x98\x80z");
  char buf[16];
  (*env)->GetStringUTFRegion(env, s, 1, 4, buf);
  if (strcmp(buf, "b\xF0\x9F\x98\x80z")) FAIL("a region around the emoji is wrong");
  (*env)->GetStringUTFRegion(env, s, 1, 2, buf);
  if (strcmp(buf, "b\xED\xA0\xBD")) FAIL("a region up to half the emoji is wrong");
  (*env)->GetStringUTFRegion(env, s, 3, 2, buf);
  if (strcmp(buf, "\xED\xB8\x80z")) FAIL("a region from half the emoji is wrong");
  (*env)->GetStringUTFRegion(env, s, 5, 0, buf);
  if (buf[0]) FAIL("an empty region is not empty");
  buf[0] = 'k';
  (*env)->GetStringUTFRegion(env, s, 2, 4, buf);
  jthrowable thrown = (*env)->ExceptionOccurred(env);
  (*env)->ExceptionClear(env);
  if (!thrown || !(*env)->IsInstanceOf(env, thrown, (*env)->FindClass(env, "java/lang/StringIndexOutOfBoundsException")))
    FAIL("a region past the end throws no StringIndexOutOfBoundsException");
  if (buf[0] != 'k') FAIL("a region past the end is written");
  buf[0] = 'k';
  (*env)->GetStringUTFRegion(env, s, 1, 0x7FFFFFFF, buf);
  thrown = (*env)->ExceptionOccurred(env);
  (*env)->ExceptionClear(env);
  if (!thrown || buf[0] != 'k') FAIL("a region that ends past the last int does not throw");
  (*env)->GetStringUTFRegion(env, s, 0x7FFFFFFF, 2, buf);
  thrown = (*env)->ExceptionOccurred(env);
  (*env)->ExceptionClear(env);
  if (!thrown || buf[0] != 'k') FAIL("a region from the last int does not throw");
  if ((*env)->NewStringUTF(env, NULL)) FAIL("NewStringUTF(NULL) is not NULL");
  return "ok";
}

// What ART makes of bytes that are no UTF-8: a character cut off by the end is a '?', nothing else is checked. Not for a
// debuggable app on a device: CheckJNI ends its process at the first.
const char *check_utf_invalid(JNIEnv *env) {
  static const Text invalid[] = {
      {"one of two bytes", "a\xC3", {'a', '?'}, 2},
      {"two of three bytes", "a\xE2\x82", {'a', '?'}, 2},
      {"three of four bytes", "a\xF0\x9F\x98", {'a', '?'}, 2},
      {"one of four bytes and letters", "\xF0zz", {'?'}, 1},
      {"a stray second byte", "a\x80z!", {'a', 0x3A, '!'}, 3},
      {"a letter for a second byte", "\xC3zz", {0xFA, 'z'}, 2},
      {"past U+10FFFF", "\xFF\xBF\xBF\xBF", {0xDBBF, 0xDFFF}, 2},
      {"four bytes, then one of two", "\xF0\x9F\x98\x80\xC3", {0xD83D, 0xDE00, '?'}, 3},
  };
  jstring s;
  for (size_t i = 0; i < sizeof invalid / sizeof *invalid; i++) {
    const char *r = check_in(env, invalid[i].name, invalid[i].in, invalid[i].chars, invalid[i].count, &s);
    if (r) return r;
  }
  if ((*env)->GetStringUTFChars(env, NULL, NULL)) FAIL("GetStringUTFChars(NULL) is not NULL");
  return "ok";
}

// Throws a type with utf for its message, and returns what was thrown, no longer pending. *code is ThrowNew's.
static jthrowable throw_new(JNIEnv *env, const char *type, const char *utf, jint *code) {
  jclass c = (*env)->FindClass(env, type);
  if (!c) return NULL;
  *code = (*env)->ThrowNew(env, c, utf);
  jthrowable thrown = (*env)->ExceptionOccurred(env);
  (*env)->ExceptionClear(env);
  (*env)->DeleteLocalRef(env, c);
  return thrown;
}

static const char *check_message(JNIEnv *env, const char *type, const Text *t) {
  jint code = 7;
  jthrowable thrown = throw_new(env, type, t->in, &code);
  if (!thrown || code != JNI_OK) FAIL("%s: ThrowNew of %s returns %d", t->name, type, code);
  if (!(*env)->IsInstanceOf(env, thrown, (*env)->FindClass(env, type))) FAIL("%s: ThrowNew throws no %s", t->name, type);
  jmethodID get = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, thrown), "getMessage", "()Ljava/lang/String;");
  jstring s = (*env)->CallObjectMethod(env, thrown, get);
  if (!s) FAIL("%s: ThrowNew's message is null", t->name);
  if ((*env)->GetStringLength(env, s) != t->count) FAIL("%s: ThrowNew's message has %d chars, not %d", t->name, (*env)->GetStringLength(env, s), t->count);
  jchar chars[12];
  (*env)->GetStringRegion(env, s, 0, t->count, chars);
  if (memcmp(chars, t->chars, t->count * sizeof *chars)) FAIL("%s: ThrowNew's message has other chars", t->name);
  return NULL;
}

#define FIXTURE "dev/apksim/composeapp/LoaderFixture$"
// ThrowNew: ART makes the message with NewStringUTF (issue 1711). All else is the same for a text with an emoji and one without.
const char *check_utf_throw(JNIEnv *env) {
  static const Text emoji = {"an emoji", "\xF0\x9F\x98\x80!", {0xD83D, 0xDE00, '!'}, 3};
  const char *r;
  for (size_t i = 0; i < sizeof texts / sizeof *texts; i++) {
    (*env)->PushLocalFrame(env, 16);
    r = check_message(env, "java/lang/IllegalStateException", &texts[i]);
    (*env)->PopLocalFrame(env, NULL);
    if (r) return r;
  }
  if ((r = check_message(env, FIXTURE "PrivateException", &emoji))) return r;
  // No message.
  jint code = 7;
  jthrowable thrown = throw_new(env, "java/lang/IllegalStateException", NULL, &code);
  if (!thrown || code != JNI_OK) FAIL("ThrowNew(NULL) returns %d", code);
  jmethodID get = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, thrown), "getMessage", "()Ljava/lang/String;");
  if ((*env)->CallObjectMethod(env, thrown, get)) FAIL("ThrowNew(NULL) gives a message");
  // A type it cannot make, without a constructor of a String. (HotSpot crashes at an abstract one, whatever the text.)
  static const char unmade[] = "java/nio/BufferOverflowException";
  jint codes[2] = {7, 7};
  jthrowable plain = throw_new(env, unmade, "plain", &codes[0]), other = throw_new(env, unmade, emoji.in, &codes[1]);
  if (!plain || !other) FAIL("ThrowNew of %s throws nothing", unmade);
  jclass type = (*env)->GetObjectClass(env, plain);
  if ((*env)->IsInstanceOf(env, plain, (*env)->FindClass(env, unmade))) FAIL("ThrowNew makes a %s", unmade);
  if (codes[0] != codes[1] || !(*env)->IsSameObject(env, type, (*env)->GetObjectClass(env, other)))
    FAIL("ThrowNew of %s with an emoji returns %d, not %d, or throws another type", unmade, codes[1], codes[0]);
  return "ok";
}

// ThrowNew with bytes that are no UTF-8, as NewStringUTF reads them, and with an exception pending, which it replaces.
// CheckJNI ends a debuggable app's process at both.
const char *check_utf_throw_invalid(JNIEnv *env) {
  static const Text invalid[] = {
      {"three of four bytes", "a\xF0\x9F\x98", {'a', '?'}, 2},
      {"past U+10FFFF", "\xFF\xBF\xBF\xBF", {0xDBBF, 0xDFFF}, 2},
      {"four bytes, then one of two", "\xF0\x9F\x98\x80\xC3", {0xD83D, 0xDE00, '?'}, 3},
  };
  for (size_t i = 0; i < sizeof invalid / sizeof *invalid; i++) {
    const char *r = check_message(env, "java/lang/IllegalStateException", &invalid[i]);
    if (r) return r;
  }
  jclass state = (*env)->FindClass(env, "java/lang/IllegalStateException"), argument = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
  static const char *const second[] = {"plain", "\xF0\x9F\x98\x80"};
  for (int i = 0; i < 2; i++) {
    (*env)->ThrowNew(env, state, "first");
    jint code = (*env)->ThrowNew(env, argument, second[i]);
    jthrowable thrown = (*env)->ExceptionOccurred(env);
    (*env)->ExceptionClear(env);
    if (code != JNI_OK || !(*env)->IsInstanceOf(env, thrown, argument)) FAIL("ThrowNew %d with an exception pending returns %d or keeps it", i, code);
  }
  return "ok";
}

// Tail calls (no stack protector, so a jump): JNI is then entered with the return address of whoever called the native method.
#define TAIL JNIEXPORT __attribute__((no_stack_protector))
TAIL jstring JNICALL Java_dev_apksim_composeapp_LoaderFixture_emoji(JNIEnv *env, jobject o) {
  return (*env)->NewStringUTF(env, "\xF0\x9F\x98\x80");
}
TAIL jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_utfLength(JNIEnv *env, jobject o, jstring s) {
  return (*env)->GetStringUTFLength(env, s);
}
TAIL jint JNICALL Java_dev_apksim_composeapp_LoaderFixture_throwEmoji(JNIEnv *env, jobject o, jclass type) {
  return (*env)->ThrowNew(env, type, "\xF0\x9F\x98\x80");
}
