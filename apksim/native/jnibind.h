// Shared ElfLoader JNI symbol-enumeration and binding exports, included by jnibridge.c and linux/jnibridge_linux.c.
#pragma once

// The module and its transitive DT_NEEDED dependencies, breadth first, for binding exported Java_* symbols.
JNIEXPORT jlongArray JNICALL Java_dev_apksim_ElfLoader_nativeLocalGroup(JNIEnv *env, jclass c, jlong handle) {
  Module *group[256];
  int n = elf_local_group((Module *)handle, group, 256);
  jlongArray out = (*env)->NewLongArray(env, n);
  if (!out) return NULL;
  jlong handles[256];
  for (int i = 0; i < n; i++) handles[i] = (jlong)group[i];
  (*env)->SetLongArrayRegion(env, out, 0, n, handles);
  return out;
}

// Exported Java_* names, newline-separated, for the Java side to bind.
JNIEXPORT jstring JNICALL Java_dev_apksim_ElfLoader_nativeJavaSymbols(JNIEnv *env, jclass c, jlong handle) {
  Module *m = (Module *)handle;
  size_t start = 1, count = 0;
  if (m->gnu_hash) {
    const uint32_t *h = m->gnu_hash;
    uint32_t nbuckets = h[0], symoff = h[1], bloom = h[2];
    const uint32_t *buckets = (const uint32_t *)((const uint64_t *)(h + 4) + bloom);
    const uint32_t *chain = buckets + nbuckets;
    uint32_t last = 0;
    for (uint32_t i = 0; i < nbuckets; i++) {
      if (buckets[i] > last) last = buckets[i];
    }
    if (symoff > 1) start = symoff;
    if (last >= symoff) {
      while (!(chain[last - symoff] & 1)) last++;
      count = last + 1;
    } else {
      count = symoff;
    }
  } else if (m->sysv_hash) {
    count = m->sysv_hash[1];
  }
  typedef struct { uint32_t name; uint8_t info, other; uint16_t shndx; uint64_t value, size; } Sym;
  const Sym *syms = m->symtab;
  if (!syms || !m->strtab) count = 0;
  size_t cap = 4096, len = 0;
  char *out = malloc(cap);
  out[0] = 0;
  for (size_t i = start; i < count; i++) {
    if (!syms[i].shndx) continue;
    const char *n = m->strtab + syms[i].name;
    if (strncmp(n, "Java_", 5)) continue;
    size_t l = strlen(n);
    if (len + l + 2 > cap) {
      cap = (len + l + 2) * 2;
      out = realloc(out, cap);
    }
    memcpy(out + len, n, l);
    len += l;
    out[len++] = '\n';
    out[len] = 0;
  }
  jstring r = (*env)->NewStringUTF(env, out);
  free(out);
  return r;
}

JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeBind(JNIEnv *env, jclass c, jlong handle, jclass target, jstring jname, jstring jsig, jstring jsym) {
  const char *name = (*env)->GetStringUTFChars(env, jname, NULL);
  const char *sig = (*env)->GetStringUTFChars(env, jsig, NULL);
  const char *sym = (*env)->GetStringUTFChars(env, jsym, NULL);
  void *fn = elf_find((Module *)handle, sym);
  if (fn) {
    JNINativeMethod method = {(char *)name, (char *)sig, fn};
    (*env)->RegisterNatives(env, target, &method, 1);
  }
  (*env)->ReleaseStringUTFChars(env, jname, name);
  (*env)->ReleaseStringUTFChars(env, jsig, sig);
  (*env)->ReleaseStringUTFChars(env, jsym, sym);
}
