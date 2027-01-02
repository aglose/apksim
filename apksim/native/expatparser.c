/*
 * Copyright (C) 2008 The Android Open Source Project
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

// The native methods of org.apache.harmony.xml.ExpatParser and ExpatAttributes: android.util.Xml.parse with a SAX
// handler. dev.apksim.NativeExpat loads this library, and the JVM finds the methods by their names.
//
// Changed by apksim: a C port of AOSP's libcore/luni/src/main/native/org_apache_harmony_xml_ExpatParser.cpp, over the
// system's Expat (macOS's own, the Linux image's libexpat1). The events, their order and what a failure throws are
// AOSP's. What differs:
// - Strings are converted here. HotSpot's NewStringUTF and GetStringUTFChars speak modified UTF-8 and Expat speaks
//   UTF-8, so a character outside the BMP came out as garbage.
// - No callback calls into Java with an exception pending, which HotSpot does not allow (AOSP's do when memory is out).
// - Input is copied out of Java arrays by region, which throws for a length past the array's end.
// - append() puts back the env and object it found, so an external entity parsed inside a callback leaves them right.
#include <expat.h>
#include <jni.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define BUCKETS 128

// An interned Java string and the UTF-8 it was made from.
typedef struct Name {
  struct Name *next;
  jstring string;  // global
  size_t length;
  uint32_t hash;
  char utf8[];
} Name;

// Expat's user data. An external entity's parser shares its parent's.
typedef struct {
  JNIEnv *env;     // of the append() running now
  jobject object;  // and its ExpatParser
  int namespaces;
  jcharArray buffer;  // global: the char[] text events pass
  size_t buffer_size;
  jchar *chars;  // as large, to decode into
  jstring *stack;  // names between start and end events, out of `names`
  size_t stack_size, stack_capacity;
  Name *names[BUCKETS];
} Context;

static jmethodID s_comment, s_end_cdata, s_end_dtd, s_end_element, s_end_namespace, s_external_entity, s_intern,
    s_notation, s_instruction, s_start_cdata, s_start_dtd, s_start_element, s_start_namespace, s_text, s_unparsed;
static jstring s_empty;

static XML_Parser parser_of(jlong pointer) { return (XML_Parser)(uintptr_t)pointer; }
static Context *context_of(jlong pointer) { return XML_GetUserData(parser_of(pointer)); }

static void throw_new(JNIEnv *env, const char *type, const char *message) {
  if ((*env)->ExceptionCheck(env)) return;
  jclass c = (*env)->FindClass(env, type);
  if (!c) return;
  (*env)->ThrowNew(env, c, message);
  (*env)->DeleteLocalRef(env, c);
}

static void throw_no_memory(JNIEnv *env) { throw_new(env, "java/lang/OutOfMemoryError", "Expat"); }

// n bytes of UTF-8 as UTF-16, U+FFFD for each byte that is not UTF-8. `out` has room for n: never more chars than
// bytes.
static size_t to_utf16(const char *utf8, size_t n, jchar *out) {
  const unsigned char *s = (const unsigned char *)utf8;
  size_t length = 0;
  for (size_t i = 0; i < n;) {
    uint32_t c = s[i];
    int more = c < 0x80 ? 0 : c >= 0xc2 && c < 0xe0 ? 1 : c >= 0xe0 && c < 0xf0 ? 2 : c >= 0xf0 && c < 0xf5 ? 3 : -1;
    int ok = more >= 0 && (size_t)more < n - i;
    if (ok && more) {
      c &= 0x3f >> more;
      for (int k = 1; k <= more; k++) {
        ok &= (s[i + k] & 0xc0) == 0x80;
        c = c << 6 | (s[i + k] & 0x3f);
      }
      if (more == 2) ok &= c >= 0x800 && (c < 0xd800 || c > 0xdfff);
      if (more == 3) ok &= c >= 0x10000 && c <= 0x10ffff;
    }
    if (!ok) {
      out[length++] = 0xfffd;
      i++;
      continue;
    }
    i += more + 1;
    if (c >= 0x10000) {
      out[length++] = 0xd800 | (c - 0x10000) >> 10;
      out[length++] = 0xdc00 | ((c - 0x10000) & 0x3ff);
    } else {
      out[length++] = c;
    }
  }
  return length;
}

// NULL for NULL, and with an exception pending when memory is out.
static jstring new_string_of(JNIEnv *env, const char *utf8, size_t n) {
  if (!utf8) return NULL;
  jchar few[256], *chars = few;
  if (n > sizeof few / sizeof *few && !(chars = n < INT_MAX ? malloc(n * sizeof(jchar)) : NULL)) {
    throw_no_memory(env);
    return NULL;
  }
  jstring s = (*env)->NewString(env, chars, (jsize)to_utf16(utf8, n, chars));
  if (chars != few) free(chars);
  return s;
}

static jstring new_string(JNIEnv *env, const char *utf8) { return new_string_of(env, utf8, utf8 ? strlen(utf8) : 0); }

// A Java string as UTF-8, to free(). A NUL in it is written as C0 80, so that it does not end the string. NULL with an
// exception pending for null or when memory is out.
static char *to_utf8(JNIEnv *env, jstring s) {
  if (!s) {
    throw_new(env, "java/lang/NullPointerException", NULL);
    return NULL;
  }
  size_t n = (*env)->GetStringLength(env, s);
  jchar *chars = malloc((n + 1) * sizeof(jchar));
  char *utf8 = malloc(n * 3 + 1);
  if (!chars || !utf8) {
    free(chars);
    free(utf8);
    throw_no_memory(env);
    return NULL;
  }
  (*env)->GetStringRegion(env, s, 0, (jsize)n, chars);
  char *p = utf8;
  for (size_t i = 0; i < n; i++) {
    uint32_t c = chars[i];
    if ((c & 0xfc00) == 0xd800 && i + 1 < n && (chars[i + 1] & 0xfc00) == 0xdc00) {
      c = 0x10000 + ((c & 0x3ff) << 10 | (chars[++i] & 0x3ff));
      *p++ = (char)(0xf0 | c >> 18);
      *p++ = (char)(0x80 | (c >> 12 & 0x3f));
      *p++ = (char)(0x80 | (c >> 6 & 0x3f));
      *p++ = (char)(0x80 | (c & 0x3f));
    } else if (c >= 0x800) {
      *p++ = (char)(0xe0 | c >> 12);
      *p++ = (char)(0x80 | (c >> 6 & 0x3f));
      *p++ = (char)(0x80 | (c & 0x3f));
    } else if (c >= 0x80 || c == 0) {
      *p++ = (char)(0xc0 | c >> 6);
      *p++ = (char)(0x80 | (c & 0x3f));
    } else {
      *p++ = (char)c;
    }
  }
  *p = 0;
  free(chars);
  return utf8;
}

// The interned Java string of n bytes of UTF-8, a global reference the context keeps. NULL for NULL, and with an
// exception pending when memory is out.
static jstring intern(JNIEnv *env, Context *context, const char *utf8, size_t n) {
  if (!utf8) return NULL;
  uint32_t h = 0;
  for (size_t i = 0; i < n; i++) h = h * 31 + (unsigned char)utf8[i];
  Name **bucket = &context->names[h % BUCKETS];
  for (Name *name = *bucket; name; name = name->next) {
    if (name->hash == h && name->length == n && !memcmp(name->utf8, utf8, n)) return name->string;
  }

  jstring fresh = new_string_of(env, utf8, n);
  if (!fresh) return NULL;
  jstring interned = (*env)->CallObjectMethod(env, fresh, s_intern);
  (*env)->DeleteLocalRef(env, fresh);
  if ((*env)->ExceptionCheck(env)) return NULL;
  Name *name = malloc(sizeof *name + n);
  jstring global = name ? (*env)->NewGlobalRef(env, interned) : NULL;
  (*env)->DeleteLocalRef(env, interned);
  if (!global) {
    free(name);
    throw_no_memory(env);
    return NULL;
  }
  name->string = global;
  name->length = n;
  name->hash = h;
  memcpy(name->utf8, utf8, n);
  name->next = *bucket;
  *bucket = name;
  return global;
}

static jstring intern_all(JNIEnv *env, Context *context, const char *utf8) {
  return intern(env, context, utf8, utf8 ? strlen(utf8) : 0);
}

static int push(JNIEnv *env, Context *context, jstring s) {
  if (context->stack_size == context->stack_capacity) {
    size_t capacity = context->stack_capacity ? context->stack_capacity * 2 : 16;
    jstring *stack = realloc(context->stack, capacity * sizeof *stack);
    if (!stack) {
      throw_no_memory(env);
      return 0;
    }
    context->stack = stack;
    context->stack_capacity = capacity;
  }
  context->stack[context->stack_size++] = s;
  return 1;
}

static jstring pop(Context *context) { return context->stack_size ? context->stack[--context->stack_size] : NULL; }

// The env to call a handler with, or NULL when an earlier handler threw: Expat goes on to the end of what it was given.
static JNIEnv *env_of(Context *context) {
  return (*context->env)->ExceptionCheck(context->env) ? NULL : context->env;
}

// An element's or attribute's name as Expat gives it, one of (the first: http://www.w3.org/1999/xhtml|h1|html)
//   uri|localName|prefix   uri|localName   localName
// With namespaces off the local name is the whole name, prefix and all.
typedef struct {
  const char *uri, *local, *prefix;
  size_t uri_length, local_length, prefix_length;
} Split;

static Split split(const char *s) {
  Split n = {"", s, "", 0, strlen(s), 0};
  const char *bar = strchr(s, '|');
  if (!bar) return n;
  n.uri = s;
  n.uri_length = bar - s;
  n.local = bar + 1;
  n.local_length -= n.uri_length + 1;
  bar = strchr(n.local, '|');
  if (!bar) return n;
  n.prefix = bar + 1;
  n.prefix_length = strlen(n.prefix);
  n.local_length = bar - n.local;
  return n;
}

static jstring q_name(JNIEnv *env, Context *context, const Split *n) {
  if (!n->prefix_length) return intern(env, context, n->local, n->local_length);
  size_t length = n->prefix_length + 1 + n->local_length;
  char few[256], *name = length > sizeof few ? malloc(length) : few;
  if (!name) {
    throw_no_memory(env);
    return NULL;
  }
  memcpy(name, n->prefix, n->prefix_length);
  name[n->prefix_length] = ':';
  memcpy(name + n->prefix_length + 1, n->local, n->local_length);
  jstring s = intern(env, context, name, length);
  if (name != few) free(name);
  return s;
}

static int same(const char *a, size_t n, const char *b, size_t m) { return n == m && !memcmp(a, b, n); }

static int matches_q_name(const Split *n, const char *q_name) {
  const char *colon = strrchr(q_name, ':');
  // The local name alone when either has no prefix. With namespaces off it may hold a colon itself.
  if (!colon || !n->prefix_length) return same(q_name, strlen(q_name), n->local, n->local_length);
  return same(q_name, colon - q_name, n->prefix, n->prefix_length)
      && same(colon + 1, strlen(colon + 1), n->local, n->local_length);
}

static void XMLCALL start_element(void *data, const char *name, const char **attributes) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (!env) return;
  jint count = 0;
  while (attributes[count * 2]) count++;

  Split n = split(name);
  jstring uri = context->namespaces ? intern(env, context, n.uri, n.uri_length) : s_empty;
  jstring local = uri && context->namespaces ? intern(env, context, n.local, n.local_length) : s_empty;
  jstring q = uri && local ? q_name(env, context, &n) : NULL;
  if (!q || !push(env, context, q) || !push(env, context, uri) || !push(env, context, local)) return;
  (*env)->CallVoidMethod(env, context->object, s_start_element, uri, local, q, (jlong)(uintptr_t)attributes, count);
}

static void XMLCALL end_element(void *data, const char *name) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (!env) return;
  jstring local = pop(context), uri = pop(context), q = pop(context);
  (*env)->CallVoidMethod(env, context->object, s_end_element, uri, local, q);
}

static void call_with_chars(Context *context, jmethodID method, const char *utf8, size_t n) {
  JNIEnv *env = env_of(context);
  if (!env) return;
  if (!context->buffer || context->buffer_size < n) {
    jchar *chars = n < INT_MAX ? realloc(context->chars, (n ? n : 1) * sizeof(jchar)) : NULL;
    if (!chars) {
      throw_no_memory(env);
      return;
    }
    context->chars = chars;
    if (context->buffer) (*env)->DeleteGlobalRef(env, context->buffer);
    context->buffer = NULL;
    jcharArray buffer = (*env)->NewCharArray(env, (jsize)n);
    if (!buffer) return;
    context->buffer = (*env)->NewGlobalRef(env, buffer);
    (*env)->DeleteLocalRef(env, buffer);
    if (!context->buffer) {
      throw_no_memory(env);
      return;
    }
    context->buffer_size = n;
  }
  jsize length = (jsize)to_utf16(utf8, n, context->chars);
  (*env)->SetCharArrayRegion(env, context->buffer, 0, length, context->chars);
  (*env)->CallVoidMethod(env, context->object, method, context->buffer, length);
}

static void XMLCALL text(void *data, const char *characters, int length) {
  call_with_chars(data, s_text, characters, length);
}

static void XMLCALL comment(void *data, const char *characters) {
  call_with_chars(data, s_comment, characters, strlen(characters));
}

static void XMLCALL start_namespace(void *data, const char *prefix, const char *uri) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (!env) return;
  jstring p = prefix ? intern_all(env, context, prefix) : s_empty;
  jstring u = !p ? NULL : uri ? intern_all(env, context, uri) : s_empty;
  if (!u || !push(env, context, p)) return;
  (*env)->CallVoidMethod(env, context->object, s_start_namespace, p, u);
}

static void XMLCALL end_namespace(void *data, const char *prefix) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (env) (*env)->CallVoidMethod(env, context->object, s_end_namespace, pop(context));
}

static void XMLCALL start_cdata(void *data) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (env) (*env)->CallVoidMethod(env, context->object, s_start_cdata);
}

static void XMLCALL end_cdata(void *data) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (env) (*env)->CallVoidMethod(env, context->object, s_end_cdata);
}

static void XMLCALL start_dtd(void *data, const char *name, const char *system_id, const char *public_id, int subset) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (!env) return;
  jstring n = intern_all(env, context, name);
  if ((*env)->ExceptionCheck(env)) return;
  jstring p = intern_all(env, context, public_id);
  if ((*env)->ExceptionCheck(env)) return;
  jstring s = intern_all(env, context, system_id);
  if ((*env)->ExceptionCheck(env)) return;
  (*env)->CallVoidMethod(env, context->object, s_start_dtd, n, p, s);
}

static void XMLCALL end_dtd(void *data) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (env) (*env)->CallVoidMethod(env, context->object, s_end_dtd);
}

static void XMLCALL instruction(void *data, const char *target, const char *what) {
  Context *context = data;
  JNIEnv *env = env_of(context);
  if (!env) return;
  jstring t = intern_all(env, context, target);
  jstring w = t ? new_string(env, what) : NULL;
  if (w) (*env)->CallVoidMethod(env, context->object, s_instruction, t, w);
  if (w) (*env)->DeleteLocalRef(env, w);
}

// Calls `method` with up to four new strings, a NULL one as null.
static void call_with_strings(Context *context, jmethodID method, const char *a, const char *b, const char *c,
    const char *d) {
  JNIEnv *env = env_of(context);
  if (!env || (*env)->PushLocalFrame(env, 4)) return;
  const char *utf8[] = {a, b, c, d};
  jvalue args[4];
  for (int i = 0; i < 4 && !(*env)->ExceptionCheck(env); i++) args[i].l = new_string(env, utf8[i]);
  if (!(*env)->ExceptionCheck(env)) (*env)->CallVoidMethodA(env, context->object, method, args);
  (*env)->PopLocalFrame(env, NULL);
}

// The base URI Expat passes is not set: Java resolves system ids itself.
static int XMLCALL external_entity(XML_Parser parser, const char *names, const char *base, const char *system_id,
    const char *public_id) {
  Context *context = XML_GetUserData(parser);
  call_with_strings(context, s_external_entity, names, public_id, system_id, NULL);
  return env_of(context) ? XML_STATUS_OK : XML_STATUS_ERROR;
}

static void XMLCALL unparsed_entity(void *data, const char *name, const char *base, const char *system_id,
    const char *public_id, const char *notation) {
  call_with_strings(data, s_unparsed, name, public_id, system_id, notation);
}

static void XMLCALL notation(void *data, const char *name, const char *base, const char *system_id,
    const char *public_id) {
  call_with_strings(data, s_notation, name, public_id, system_id, NULL);
}

JNIEXPORT jlong JNICALL Java_org_apache_harmony_xml_ExpatParser_createEntityParser(JNIEnv *env, jclass c,
    jlong parent, jstring names) {
  char *utf8 = to_utf8(env, names);
  if (!utf8) return 0;
  XML_Parser parser = XML_ExternalEntityParserCreate(parser_of(parent), utf8, NULL);
  free(utf8);
  if (!parser) throw_no_memory(env);
  return (jlong)(uintptr_t)parser;
}

JNIEXPORT jlong JNICALL Java_org_apache_harmony_xml_ExpatParser_initialize(JNIEnv *env, jobject object,
    jstring encoding, jboolean namespaces) {
  char *utf8 = to_utf8(env, encoding);
  if (!utf8) return 0;
  Context *context = calloc(1, sizeof *context);
  // '|' separates a URI from a local name.
  XML_Parser parser = !context ? NULL : namespaces ? XML_ParserCreateNS(utf8, '|') : XML_ParserCreate(utf8);
  free(utf8);
  if (!parser) {
    free(context);
    throw_no_memory(env);
    return 0;
  }
  context->namespaces = namespaces;
  if (namespaces) {
    XML_SetNamespaceDeclHandler(parser, start_namespace, end_namespace);
    XML_SetReturnNSTriplet(parser, 1);
  }
  XML_SetCdataSectionHandler(parser, start_cdata, end_cdata);
  XML_SetCharacterDataHandler(parser, text);
  XML_SetCommentHandler(parser, comment);
  XML_SetDoctypeDeclHandler(parser, start_dtd, end_dtd);
  XML_SetElementHandler(parser, start_element, end_element);
  XML_SetExternalEntityRefHandler(parser, external_entity);
  XML_SetNotationDeclHandler(parser, notation);
  XML_SetProcessingInstructionHandler(parser, instruction);
  XML_SetUnparsedEntityDeclHandler(parser, unparsed_entity);
  XML_SetUserData(parser, context);
  return (jlong)(uintptr_t)parser;
}

// The parser was created with the charset of `bytes`: UTF-16 for Java's chars.
static void append(JNIEnv *env, jobject object, jlong pointer, const void *bytes, int count, int is_final) {
  XML_Parser parser = parser_of(pointer);
  Context *context = XML_GetUserData(parser);
  JNIEnv *outer_env = context->env;
  jobject outer_object = context->object;
  context->env = env;
  context->object = object;
  if (!XML_Parse(parser, bytes, count, is_final) && !(*env)->ExceptionCheck(env)) {
    throw_new(env, "org/apache/harmony/xml/ExpatException", XML_ErrorString(XML_GetErrorCode(parser)));
  }
  context->env = outer_env;
  context->object = outer_object;
}

// Room for `count` items of `size` bytes, to free(): at least 1 byte, also for a negative count, which copying a region
// then refuses. NULL with an exception pending.
static void *input(JNIEnv *env, jint count, size_t size) {
  void *room = count <= INT_MAX / (jint)size ? malloc(count > 0 ? count * size : 1) : NULL;
  if (!room) throw_no_memory(env);
  return room;
}

JNIEXPORT void JNICALL Java_org_apache_harmony_xml_ExpatParser_appendBytes(JNIEnv *env, jobject object,
    jlong pointer, jbyteArray xml, jint offset, jint count) {
  jbyte *bytes = input(env, count, 1);
  if (!bytes) return;
  (*env)->GetByteArrayRegion(env, xml, offset, count, bytes);
  if (!(*env)->ExceptionCheck(env)) append(env, object, pointer, bytes, count, 0);
  free(bytes);
}

JNIEXPORT void JNICALL Java_org_apache_harmony_xml_ExpatParser_appendChars(JNIEnv *env, jobject object,
    jlong pointer, jcharArray xml, jint offset, jint count) {
  jchar *chars = input(env, count, sizeof(jchar));
  if (!chars) return;
  (*env)->GetCharArrayRegion(env, xml, offset, count, chars);
  if (!(*env)->ExceptionCheck(env)) append(env, object, pointer, chars, count * 2, 0);
  free(chars);
}

JNIEXPORT void JNICALL Java_org_apache_harmony_xml_ExpatParser_appendString(JNIEnv *env, jobject object,
    jlong pointer, jstring xml, jboolean is_final) {
  jsize count = (*env)->GetStringLength(env, xml);
  jchar *chars = input(env, count, sizeof(jchar));
  if (!chars) return;
  (*env)->GetStringRegion(env, xml, 0, count, chars);
  append(env, object, pointer, chars, count * 2, is_final);
  free(chars);
}

// An external entity's parser: its context is its parent's.
JNIEXPORT void JNICALL Java_org_apache_harmony_xml_ExpatParser_releaseParser(JNIEnv *env, jclass c, jlong pointer) {
  XML_ParserFree(parser_of(pointer));
}

// On the finalizer's thread.
JNIEXPORT void JNICALL Java_org_apache_harmony_xml_ExpatParser_release(JNIEnv *env, jobject object, jlong pointer) {
  Context *context = context_of(pointer);
  XML_ParserFree(parser_of(pointer));
  if (context->buffer) (*env)->DeleteGlobalRef(env, context->buffer);
  for (int i = 0; i < BUCKETS; i++) {
    for (Name *name = context->names[i], *next; name; name = next) {
      next = name->next;
      (*env)->DeleteGlobalRef(env, name->string);
      free(name);
    }
  }
  free(context->chars);
  free(context->stack);
  free(context);
}

JNIEXPORT jint JNICALL Java_org_apache_harmony_xml_ExpatParser_line(JNIEnv *env, jclass c, jlong pointer) {
  return (jint)XML_GetCurrentLineNumber(parser_of(pointer));
}

JNIEXPORT jint JNICALL Java_org_apache_harmony_xml_ExpatParser_column(JNIEnv *env, jclass c, jlong pointer) {
  return (jint)XML_GetCurrentColumnNumber(parser_of(pointer));
}

// Expat's attributes: name, value, name, value, ..., NULL.
static const char **attributes_of(jlong pointer) { return (const char **)(uintptr_t)pointer; }

// One block: the pointers, then the strings.
JNIEXPORT jlong JNICALL Java_org_apache_harmony_xml_ExpatParser_cloneAttributes(JNIEnv *env, jclass c,
    jlong pointer, jint count) {
  const char **from = attributes_of(pointer);
  size_t n = (size_t)count * 2, size = (n + 1) * sizeof(char *);
  for (size_t i = 0; i < n; i++) size += strlen(from[i]) + 1;
  char **to = malloc(size);
  if (!to) {
    throw_no_memory(env);
    return 0;
  }
  char *p = (char *)(to + n + 1);
  for (size_t i = 0; i < n; i++) {
    size_t length = strlen(from[i]) + 1;
    to[i] = memcpy(p, from[i], length);
    p += length;
  }
  to[n] = NULL;
  return (jlong)(uintptr_t)to;
}

JNIEXPORT void JNICALL Java_org_apache_harmony_xml_ExpatAttributes_freeAttributes(JNIEnv *env, jobject object,
    jlong pointer) {
  free((void *)(uintptr_t)pointer);
}

JNIEXPORT jstring JNICALL Java_org_apache_harmony_xml_ExpatAttributes_getURI(JNIEnv *env, jclass c,
    jlong parser, jlong attributes, jint index) {
  Split n = split(attributes_of(attributes)[index * 2]);
  return intern(env, context_of(parser), n.uri, n.uri_length);
}

JNIEXPORT jstring JNICALL Java_org_apache_harmony_xml_ExpatAttributes_getLocalName(JNIEnv *env, jclass c,
    jlong parser, jlong attributes, jint index) {
  Split n = split(attributes_of(attributes)[index * 2]);
  return intern(env, context_of(parser), n.local, n.local_length);
}

JNIEXPORT jstring JNICALL Java_org_apache_harmony_xml_ExpatAttributes_getQName(JNIEnv *env, jclass c,
    jlong parser, jlong attributes, jint index) {
  Split n = split(attributes_of(attributes)[index * 2]);
  return q_name(env, context_of(parser), &n);
}

JNIEXPORT jstring JNICALL Java_org_apache_harmony_xml_ExpatAttributes_getValueByIndex(JNIEnv *env, jclass c,
    jlong attributes, jint index) {
  return new_string(env, attributes_of(attributes)[index * 2 + 1]);
}

JNIEXPORT jint JNICALL Java_org_apache_harmony_xml_ExpatAttributes_getIndexForQName(JNIEnv *env, jclass c,
    jlong attributes, jstring q_name) {
  char *q = to_utf8(env, q_name);
  if (!q) return -1;
  const char **a = attributes_of(attributes);
  jint found = -1;
  for (jint i = 0; found < 0 && a[i * 2]; i++) {
    Split n = split(a[i * 2]);
    if (matches_q_name(&n, q)) found = i;
  }
  free(q);
  return found;
}

JNIEXPORT jint JNICALL Java_org_apache_harmony_xml_ExpatAttributes_getIndex(JNIEnv *env, jclass c,
    jlong attributes, jstring uri, jstring local) {
  char *u = to_utf8(env, uri), *l = u ? to_utf8(env, local) : NULL;
  const char **a = attributes_of(attributes);
  jint found = -1;
  for (jint i = 0; l && found < 0 && a[i * 2]; i++) {
    Split n = split(a[i * 2]);
    if (same(u, strlen(u), n.uri, n.uri_length) && same(l, strlen(l), n.local, n.local_length)) found = i;
  }
  free(u);
  free(l);
  return found;
}

JNIEXPORT jstring JNICALL Java_org_apache_harmony_xml_ExpatAttributes_getValueForQName(JNIEnv *env, jclass c,
    jlong attributes, jstring q_name) {
  jint i = Java_org_apache_harmony_xml_ExpatAttributes_getIndexForQName(env, c, attributes, q_name);
  return i < 0 ? NULL : Java_org_apache_harmony_xml_ExpatAttributes_getValueByIndex(env, c, attributes, i);
}

JNIEXPORT jstring JNICALL Java_org_apache_harmony_xml_ExpatAttributes_getValue(JNIEnv *env, jclass c,
    jlong attributes, jstring uri, jstring local) {
  jint i = Java_org_apache_harmony_xml_ExpatAttributes_getIndex(env, c, attributes, uri, local);
  return i < 0 ? NULL : Java_org_apache_harmony_xml_ExpatAttributes_getValueByIndex(env, c, attributes, i);
}

JNIEXPORT void JNICALL Java_org_apache_harmony_xml_ExpatParser_staticInitialize(JNIEnv *env, jclass c, jstring empty) {
#define STRING "Ljava/lang/String;"
  static const struct {
    jmethodID *id;
    const char *name, *type;
  } methods[] = {
      {&s_start_element, "startElement", "(" STRING STRING STRING "JI)V"},
      {&s_end_element, "endElement", "(" STRING STRING STRING ")V"},
      {&s_text, "text", "([CI)V"},
      {&s_comment, "comment", "([CI)V"},
      {&s_start_cdata, "startCdata", "()V"},
      {&s_end_cdata, "endCdata", "()V"},
      {&s_start_dtd, "startDtd", "(" STRING STRING STRING ")V"},
      {&s_end_dtd, "endDtd", "()V"},
      {&s_start_namespace, "startNamespace", "(" STRING STRING ")V"},
      {&s_end_namespace, "endNamespace", "(" STRING ")V"},
      {&s_instruction, "processingInstruction", "(" STRING STRING ")V"},
      {&s_external_entity, "handleExternalEntity", "(" STRING STRING STRING ")V"},
      {&s_notation, "notationDecl", "(" STRING STRING STRING ")V"},
      {&s_unparsed, "unparsedEntityDecl", "(" STRING STRING STRING STRING ")V"},
  };
  for (size_t i = 0; i < sizeof methods / sizeof *methods; i++) {
    if (!(*methods[i].id = (*env)->GetMethodID(env, c, methods[i].name, methods[i].type))) return;
  }
  jclass string = (*env)->FindClass(env, "java/lang/String");
  if (!string || !(s_intern = (*env)->GetMethodID(env, string, "intern", "()" STRING))) return;
  s_empty = (*env)->NewGlobalRef(env, empty);
}
