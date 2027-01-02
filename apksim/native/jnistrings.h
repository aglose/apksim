// The JNI string calls, and ThrowNew's message, as ART has them for the APK's own libraries (issues 1694, 1711). JNI's
// text is modified UTF-8, which spells a character above U+FFFF as two surrogates of three bytes each, and that is all
// HotSpot reads or writes. ART also reads the four bytes of standard UTF-8, and writes nothing else
// (art/runtime/jni/jni_internal.cc). Text without such a character is the same in both. Both JNI bridges (jnibridge.c,
// linux/jnibridge_linux.c) include this file.
//
// The table is the whole process's, and the host's own libraries keep HotSpot's answers. Who calls is asked only once a
// string has turned out to need it: on Linux that can take a walk of the stack (jni_guest_call), which cannot tell a host
// library that the app's native method called from the app's. Where apksim's own code passes on the app's text it calls
// the two functions of jniutf.h, which do not ask.
#pragma once
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "jniload.h"
#include "jniutf.h"

static struct {
  jstring(JNICALL *new_utf)(JNIEnv *, const char *);
  jsize(JNICALL *utf_length)(JNIEnv *, jstring);
  const char *(JNICALL *utf_chars)(JNIEnv *, jstring, jboolean *);
  void(JNICALL *utf_region)(JNIEnv *, jstring, jsize, jsize, char *);
  jint(JNICALL *throw_new)(JNIEnv *, jclass, const char *);
} jni_strings;  // HotSpot's

#define UTF_CHUNK 512  // chars looked at in one go, on the stack

// Whether HotSpot and ART read the n bytes at s alike: every character has one to three bytes, all of them there. Eight
// bytes at a time (both ABIs are little-endian), each byte's answer in its high bit: a byte must be a later one of its
// character (10xxxxxx) exactly when the one before it starts two or more, or the one before that starts three.
static int utf_plain(const unsigned char *s, size_t n) {
  uint64_t bad = 0, before = 0;
  for (size_t i = 0;; i += 8) {
    uint64_t x = 0;
    int last = n - i < 8;  // with zeros after the text, where no character may go on
    if (last) memcpy(&x, s + i, n - i);
    else memcpy(&x, s + i, 8);
    uint64_t one = x << 8 | before >> 56, two = x << 16 | before >> 48;
    bad |= (x & ~(x << 1)) ^ ((one & one << 1) | (two & two << 1 & two << 2));
    bad |= x & x << 1 & x << 2 & x << 3;  // 1111xxxx: four bytes
    if (last) return !(bad & 0x8080808080808080ULL);
    before = x;
  }
}

// The n bytes at s as ART reads them (VisitUtf8Chars, NewStringUTFVisitor): the first byte alone says how many a
// character has, the others are not checked, and one cut off by the end is a '?'. Returns the chars written, at most n.
static size_t utf_decode(const unsigned char *s, size_t n, jchar *out) {
  jchar *o = out;
  for (size_t i = 0; i < n;) {
    unsigned c = s[i];
    size_t size = c < 0x80 ? 1 : !(c & 0x20) ? 2 : !(c & 0x10) ? 3 : 4;
    if (n - i < size) {
      *o++ = '?';
      break;
    }
    const unsigned char *p = s + i;
    i += size;
    if (size == 1) {
      *o++ = (jchar)c;
    } else if (size == 2) {
      *o++ = (jchar)((c & 0x1F) << 6 | (p[1] & 0x3F));
    } else if (size == 3) {
      *o++ = (jchar)((c & 0x0F) << 12 | (p[1] & 0x3F) << 6 | (p[2] & 0x3F));
    } else {
      uint32_t bits = ((c & 0x0F) << 18 | (p[1] & 0x3Fu) << 12 | (p[2] & 0x3Fu) << 6 | (p[3] & 0x3Fu)) - 0x10000;
      *o++ = (jchar)(0xD800 | (bits >> 10 & 0x3FF));
      *o++ = (jchar)(0xDC00 | (bits & 0x3FF));
    }
  }
  return (size_t)(o - out);
}

// One char in modified UTF-8, HotSpot's: a surrogate is a character of three bytes, U+0000 one of two.
static inline char *utf_put(char *out, jchar c) {
  if (c && c < 0x80) {
    *out++ = (char)c;
  } else if (c < 0x800) {
    *out++ = (char)(0xC0 | c >> 6);
    *out++ = (char)(0x80 | (c & 0x3F));
  } else {
    *out++ = (char)(0xE0 | c >> 12);
    *out++ = (char)(0x80 | (c >> 6 & 0x3F));
    *out++ = (char)(0x80 | (c & 0x3F));
  }
  return out;
}

static int utf_is_pair(jchar lead, jchar trail) { return (lead & 0xFC00) == 0xD800 && (trail & 0xFC00) == 0xDC00; }

static char *utf_put_pair(char *out, jchar lead, jchar trail) {
  uint32_t c = 0x10000 + ((uint32_t)(lead & 0x3FF) << 10 | (trail & 0x3FF));
  *out++ = (char)(0xF0 | c >> 18);
  *out++ = (char)(0x80 | (c >> 12 & 0x3F));
  *out++ = (char)(0x80 | (c >> 6 & 0x3F));
  *out++ = (char)(0x80 | (c & 0x3F));
  return out;
}

// Reads chars from i on, up to end, into chars, and returns how many. A lead surrogate is never the last while more follow.
static int utf_chunk(JNIEnv *env, jstring s, jsize i, jsize end, jchar *chars) {
  int n = end - i < UTF_CHUNK ? end - i : UTF_CHUNK;
  (*env)->GetStringRegion(env, s, i, n, chars);
  return n < end - i && (chars[n - 1] & 0xFC00) == 0xD800 ? n - 1 : n;
}

// A string of the n bytes at utf as ART reads them, or NULL with an OutOfMemoryError.
static jstring utf_new(JNIEnv *env, const char *utf, size_t n) {
  jchar *chars = n <= SIZE_MAX / sizeof *chars ? malloc(n * sizeof *chars) : NULL;
  size_t length = chars ? utf_decode((const unsigned char *)utf, n, chars) : 0;
  jstring s = NULL;
  if (chars && length <= INT32_MAX) {
    s = (*env)->NewString(env, chars, (jsize)length);
  } else {
    jclass error = (*env)->FindClass(env, "java/lang/OutOfMemoryError");
    if (error) (*env)->ThrowNew(env, error, "NewStringUTF");
  }
  free(chars);
  return s;
}

static jstring JNICALL s_new_string_utf(JNIEnv *env, const char *utf) {
  size_t n = utf ? strlen(utf) : 0;
  if (utf_plain((const unsigned char *)utf, n) || !jni_guest_call(env, __builtin_return_address(0))) {
    return jni_strings.new_utf(env, utf);
  }
  return utf_new(env, utf, n);
}

jstring app_new_string(JNIEnv *env, const char *utf) {
  size_t n = utf ? strlen(utf) : 0;
  return utf_plain((const unsigned char *)utf, n) ? (*env)->NewStringUTF(env, utf) : utf_new(env, utf, n);
}

// ART makes the message with NewStringUTF. HotSpot is given what that would read, in its own modified UTF-8, and does the
// rest as for any other text: the constructor, the return code, an exception that is already pending.
static jint JNICALL s_throw_new(JNIEnv *env, jclass type, const char *utf) {
  size_t n = utf ? strlen(utf) : 0;
  if (utf_plain((const unsigned char *)utf, n) || !jni_guest_call(env, __builtin_return_address(0))) {
    return jni_strings.throw_new(env, type, utf);
  }
  jchar *chars = n < SIZE_MAX / 8 ? malloc(n * sizeof *chars) : NULL;
  char *message = chars ? malloc(n / 2 * 3 + 3) : NULL;  // no character grows by more than half: four bytes to six
  if (message) {
    size_t length = utf_decode((const unsigned char *)utf, n, chars);
    char *out = message;
    for (size_t i = 0; i < length; i++) out = utf_put(out, chars[i]);
    *out = 0;
  }
  jint r = jni_strings.throw_new(env, type, message ? message : utf);  // with no memory, the right type still
  free(message);
  free(chars);
  return r;
}

static jsize JNICALL s_get_string_utf_length(JNIEnv *env, jstring s) {
  jsize bytes = jni_strings.utf_length(env, s);
  if (bytes < 6) return bytes;  // two surrogates have six
  jsize length = (*env)->GetStringLength(env, s), pairs = 0;
  if (bytes - length < 4) return bytes;  // plain ASCII ends here
  jchar chars[UTF_CHUNK];
  for (jsize i = 0; i < length;) {
    int n = utf_chunk(env, s, i, length, chars);
    for (int k = 0; k + 1 < n; k++) {
      if (utf_is_pair(chars[k], chars[k + 1])) pairs++, k++;
    }
    i += n;
  }
  return pairs && jni_guest_call(env, __builtin_return_address(0)) ? bytes - 2 * pairs : bytes;
}

// The first two surrogates of one character in HotSpot's modified UTF-8, or NULL. Only a first byte can be 0xED.
static char *utf_find_pair(char *s) {
  while ((s = strchr(s, 0xED))) {
    const unsigned char *p = (const unsigned char *)s;
    if ((p[1] & 0xF0) == 0xA0 && p[3] == 0xED && (p[4] & 0xF0) == 0xB0) return s;
    s += 3;
  }
  return NULL;
}

// Makes four bytes of every pair from the first one, from, on. They fit where six were.
static void utf_join_pairs(char *from) {
  char *out = from;
  while (from) {
    const unsigned char *p = (const unsigned char *)from;
    out = utf_put_pair(out, (jchar)((p[1] & 0x3F) << 6 | (p[2] & 0x3F)) | 0xD000, (jchar)((p[4] & 0x3F) << 6 | (p[5] & 0x3F)) | 0xD000);
    from += 6;
    char *next = utf_find_pair(from);
    size_t between = next ? (size_t)(next - from) : strlen(from) + 1;
    memmove(out, from, between);
    out += between;
    from = next;
  }
}

static const char *JNICALL s_get_string_utf_chars(JNIEnv *env, jstring s, jboolean *copy) {
  if (!s) return NULL;  // as ART; HotSpot crashes
  char *chars = (char *)jni_strings.utf_chars(env, s, copy);  // the caller's own copy until ReleaseStringUTFChars frees it
  char *pair = chars ? utf_find_pair(chars) : NULL;
  if (pair && jni_guest_call(env, __builtin_return_address(0))) utf_join_pairs(pair);
  return chars;
}

const char *app_string_chars(JNIEnv *env, jstring s) {
  char *chars = s ? (char *)(*env)->GetStringUTFChars(env, s, NULL) : NULL;
  char *pair = chars ? utf_find_pair(chars) : NULL;
  if (pair) utf_join_pairs(pair);
  return chars;
}

// Never HotSpot's call for text with surrogates: the caller's buffer may have room for ART's four bytes only.
static void JNICALL s_get_string_utf_region(JNIEnv *env, jstring s, jsize start, jsize length, char *buf) {
  // What fits in one chunk has its bounds checked as that is read, which saves short text a call into the JVM.
  // One that ends past the last int is out of bounds too: start + length would overflow.
  if (start < 0 || length <= 0 || start > INT32_MAX - length ||
      (length > UTF_CHUNK && length > (*env)->GetStringLength(env, s) - start)) {
    jni_strings.utf_region(env, s, start, length, buf);  // throws, or has nothing to write
    return;
  }
  jchar chars[UTF_CHUNK];
  chars[0] = 0xFFFF;  // still there if the read threw
  char *out = buf;
  int guest = 0;
  for (jsize i = start, end = start + length; i < end;) {
    int n = utf_chunk(env, s, i, end, chars);
    if (i == start && chars[0] == 0xFFFF && (*env)->ExceptionCheck(env)) return;
    unsigned other = 0;
    for (int k = 0; k < n; k++) other |= (jchar)(chars[k] - 1) >= 0x7F;
    if (!other) {  // ASCII without a NUL
      for (int k = 0; k < n; k++) out[k] = (char)chars[k];
      out += n;
      i += n;
      continue;
    }
    for (int k = 0; k < n; k++) {
      jchar c = chars[k];
      if (k + 1 < n && utf_is_pair(c, chars[k + 1])) {
        if (!guest && !(guest = jni_guest_call(env, __builtin_return_address(0)))) {
          jni_strings.utf_region(env, s, start, length, buf);
          return;
        }
        out = utf_put_pair(out, c, chars[++k]);
      } else {
        out = utf_put(out, c);
      }
    }
    i += n;
  }
  *out = 0;
}

// Puts the five into table, a copy of HotSpot's.
static void jni_strings_install(struct JNINativeInterface_ *table) {
  jni_strings.new_utf = table->NewStringUTF;
  table->NewStringUTF = s_new_string_utf;
  jni_strings.utf_length = table->GetStringUTFLength;
  table->GetStringUTFLength = s_get_string_utf_length;
  jni_strings.utf_chars = table->GetStringUTFChars;
  table->GetStringUTFChars = s_get_string_utf_chars;
  jni_strings.utf_region = table->GetStringUTFRegion;
  table->GetStringUTFRegion = s_get_string_utf_region;
  jni_strings.throw_new = table->ThrowNew;
  table->ThrowNew = s_throw_new;
}
