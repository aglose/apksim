// The screen as shared IOSurfaces for a host process on the same Mac (`surfacewatch NAME`, SharedSurface.java;
// docs/shared-surfaces.md). Each presented frame is copied into a free surface of a small ring of BGRA IOSurfaces,
// which the host reads with no copy of its own. The surfaces reach the host as Mach send rights
// (IOSurfaceCreateMachPort) in one complex message to the bootstrap service NAME the host checked in: a capability only
// that host receives, unlike a global IOSurface ID, which any process of the user could look up (spike S1, PR 585).
//
// A surface is free when the host has released the frame last copied into it (`r SEQ` on the control connection) and
// no process has it in use (IOSurfaceIsInUse: WindowServer while it composites it as a layer's contents). When none is
// free the frame is dropped, never waited for: this runs on the raster thread. Nothing here sends or blocks: the
// writer thread sends the ring message (nativeSendRing), with a timeout.
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#include <jni.h>
#include <mach/mach.h>
#include <pthread.h>
#include <servers/bootstrap.h>
#include <stdint.h>
#include <string.h>

#define RING 4
#define MSG_ID 0x51u  // msgh_id of the ring message, so a host can tell it from anything else on its port

static IOSurfaceRef ring[RING];
static int64_t seqOf[RING];  // the frame last copied into each surface, 0 for none; cleared by the host's release
static int used[RING];       // whether a frame was ever copied into it: until then only its own Mach port holds it in use
static int ringW, ringH, next;
static int droppedSince;    // a frame was dropped since SharedSurface last asked (nativeTakeDropped)
static jint watch;           // the watch the ring belongs to (0: none), so a late release from an old one is ignored
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

// One ring for the host: RING port descriptors, then the ring's generation and size.
typedef struct {
  mach_msg_header_t header;
  mach_msg_body_t body;
  mach_msg_port_descriptor_t ports[RING];
  int32_t gen, w, h, count;
} RingMsg;

static void freeRing(void) {
  for (int i = 0; i < RING; i++) {
    if (ring[i]) CFRelease(ring[i]);
    ring[i] = NULL;
    seqOf[i] = 0;
    used[i] = 0;
  }
  ringW = ringH = next = droppedSince = 0;
}

static void throwState(JNIEnv *env, const char *msg) {
  jclass c = (*env)->FindClass(env, "java/lang/IllegalStateException");
  if (c) (*env)->ThrowNew(env, c, msg);
}

// The host's service: a send right to NAME, or a negative bootstrap error.
JNIEXPORT jint JNICALL Java_dev_apksim_SharedSurface_nativeLookup(JNIEnv *env, jclass c, jstring name) {
  const char *n = (*env)->GetStringUTFChars(env, name, NULL);
  if (!n) return -1;
  mach_port_t port = MACH_PORT_NULL;
  kern_return_t kr = bootstrap_look_up(bootstrap_port, n, &port);
  (*env)->ReleaseStringUTFChars(env, name, n);
  return kr == KERN_SUCCESS ? (jint)port : -(jint)kr;
}

JNIEXPORT void JNICALL Java_dev_apksim_SharedSurface_nativeDeallocate(JNIEnv *env, jclass c, jint port) {
  if (port > 0) mach_port_deallocate(mach_task_self(), (mach_port_t)port);
}

JNIEXPORT void JNICALL Java_dev_apksim_SharedSurface_nativeStart(JNIEnv *env, jclass c, jint wid) {
  pthread_mutex_lock(&lock);
  freeRing();
  watch = wid;
  pthread_mutex_unlock(&lock);
}

// Lets go of the ring. The host keeps its own references, so a surface it still shows stays valid there.
JNIEXPORT void JNICALL Java_dev_apksim_SharedSurface_nativeStop(JNIEnv *env, jclass c, jint wid) {
  pthread_mutex_lock(&lock);
  if (watch == wid) {
    freeRing();
    watch = 0;
  }
  pthread_mutex_unlock(&lock);
}

// Whether a frame was dropped since the last call, clearing it. Kept under the ring's lock so that a drop and the
// writer's check cannot pass each other (SharedSurface's redraw after a drop).
JNIEXPORT jboolean JNICALL Java_dev_apksim_SharedSurface_nativeTakeDropped(JNIEnv *env, jclass c, jint wid) {
  pthread_mutex_lock(&lock);
  int d = watch == wid && droppedSince;
  if (watch == wid) droppedSince = 0;
  pthread_mutex_unlock(&lock);
  return d ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL Java_dev_apksim_SharedSurface_nativeRelease(JNIEnv *env, jclass c, jint wid, jlong seq) {
  pthread_mutex_lock(&lock);
  if (watch == wid && seq > 0)
    for (int i = 0; i < RING; i++)
      if (seqOf[i] == seq) seqOf[i] = 0;
  pthread_mutex_unlock(&lock);
}

// Copies a frame into the ring as frame SEQ. Returns the index used, with 0x100 set when the ring was made anew (first
// frame, a new size: the caller sends it with nativeRingPorts before the frame), -2 when no surface is free (the frame
// is dropped), or -1 when there is no watch or a surface could not be made.
JNIEXPORT jint JNICALL Java_dev_apksim_SharedSurface_nativeFrame(JNIEnv *env, jclass c, jint wid, jobject buf, jint w,
                                                                 jint h, jlong seq) {
  const uint8_t *src = (*env)->GetDirectBufferAddress(env, buf);
  if (!src || w <= 0 || h <= 0 || (*env)->GetDirectBufferCapacity(env, buf) < (jlong)w * h * 4) return -1;
  pthread_mutex_lock(&lock);
  if (watch != wid || !wid) {
    pthread_mutex_unlock(&lock);
    return -1;
  }
  int fresh = 0;
  if (w != ringW || h != ringH) {
    freeRing();
    int ok = 1;
    @autoreleasepool {  // the raster thread is a Java thread, with no pool of its own
      NSDictionary *props = @{
        (id)kIOSurfaceWidth : @(w),
        (id)kIOSurfaceHeight : @(h),
        (id)kIOSurfaceBytesPerElement : @4,
        (id)kIOSurfacePixelFormat : @((uint32_t)'BGRA'),
      };
      for (int i = 0; i < RING; i++) ok &= (ring[i] = IOSurfaceCreate((__bridge CFDictionaryRef)props)) != NULL;
    }
    if (!ok) {
      freeRing();
      pthread_mutex_unlock(&lock);
      return -1;
    }
    ringW = w;
    ringH = h;
    fresh = 1;
  }
  int idx = -1;
  for (int k = 0; k < RING; k++) {
    int i = (next + k) % RING;
    // A live Mach port of a surface counts as a use (IOSurfaceRef.h), so a new ring is "in use" until the host has
    // taken its message and freed the ports; a surface that never held a frame cannot be on anyone's screen.
    if (!seqOf[i] && (!used[i] || !IOSurfaceIsInUse(ring[i]))) {
      idx = i;
      break;
    }
  }
  if (idx < 0) {
    droppedSince = 1;
    pthread_mutex_unlock(&lock);
    return -2;
  }
  next = (idx + 1) % RING;
  IOSurfaceRef s = ring[idx];
  IOSurfaceLock(s, 0, NULL);
  uint8_t *dst = IOSurfaceGetBaseAddress(s);
  size_t stride = IOSurfaceGetBytesPerRow(s), row = (size_t)w * 4;
  if (stride == row) memcpy(dst, src, row * h);
  else for (int y = 0; y < h; y++) memcpy(dst + y * stride, src + y * row, row);
  IOSurfaceUnlock(s, 0, NULL);
  seqOf[idx] = seq;
  used[idx] = 1;
  pthread_mutex_unlock(&lock);
  return idx | (fresh ? 0x100 : 0);
}

// A send right for each surface of the current ring, made now (on the raster thread, right after nativeFrame made the
// ring) so that a ring made again before the writer sends this one cannot mix the two. nativeSendRing moves them.
JNIEXPORT jintArray JNICALL Java_dev_apksim_SharedSurface_nativeRingPorts(JNIEnv *env, jclass c, jint wid) {
  jint ports[RING] = {0};
  pthread_mutex_lock(&lock);
  int ok = watch == wid && wid;
  for (int i = 0; ok && i < RING; i++) ok = (ports[i] = ring[i] ? (jint)IOSurfaceCreateMachPort(ring[i]) : 0) != 0;
  pthread_mutex_unlock(&lock);
  if (!ok) {  // every descriptor of a ring message must be a live right (nativeSendRing's cleanup relies on it)
    for (int i = 0; i < RING; i++)
      if (ports[i]) mach_port_deallocate(mach_task_self(), (mach_port_t)ports[i]);
    return NULL;
  }
  jintArray a = (*env)->NewIntArray(env, RING);
  if (a) (*env)->SetIntArrayRegion(env, a, 0, RING, ports);
  return a;
}

// Sends a ring to the host's service, moving the rights in PORTS. Returns 0, or the Mach error (the rights are then
// deallocated: the watch ends). A host that does not take the message in 100 ms is taken to be gone.
JNIEXPORT jint JNICALL Java_dev_apksim_SharedSurface_nativeSendRing(JNIEnv *env, jclass c, jint host, jintArray ports,
                                                                    jint gen, jint w, jint h) {
  if ((*env)->GetArrayLength(env, ports) != RING) {
    throwState(env, "ring size");
    return -1;
  }
  jint p[RING];
  (*env)->GetIntArrayRegion(env, ports, 0, RING, p);
  RingMsg m;
  memset(&m, 0, sizeof m);
  m.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0) | MACH_MSGH_BITS_COMPLEX;
  m.header.msgh_size = sizeof m;
  m.header.msgh_remote_port = (mach_port_t)host;
  m.header.msgh_id = MSG_ID;
  m.body.msgh_descriptor_count = RING;
  for (int i = 0; i < RING; i++) {
    m.ports[i].name = (mach_port_t)p[i];
    m.ports[i].disposition = MACH_MSG_TYPE_MOVE_SEND;
    m.ports[i].type = MACH_MSG_PORT_DESCRIPTOR;
  }
  m.gen = gen;
  m.w = w;
  m.h = h;
  m.count = RING;
  kern_return_t kr =
      mach_msg(&m.header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof m, 0, MACH_PORT_NULL, 100, MACH_PORT_NULL);
  if (kr != KERN_SUCCESS) {
    // A send that failed leaves the rights with us: untouched for an error before the kernel copied the message in,
    // or put back by a pseudo-receive (MACH_SEND_TIMED_OUT), which also hands back a reference on the destination
    // (measured: the host port's references went 1 -> 2) and rewrites the header to say so. mach_msg_destroy frees
    // whatever the message holds, the destination's extra reference included.
    mach_msg_destroy(&m.header);
    return kr;
  }
  return 0;
}

// Frees rights a ring message never carried (the watch ended before the writer sent it).
JNIEXPORT void JNICALL Java_dev_apksim_SharedSurface_nativeDropPorts(JNIEnv *env, jclass c, jintArray ports) {
  jsize n = (*env)->GetArrayLength(env, ports);
  jint p[RING];
  if (n > RING) n = RING;
  (*env)->GetIntArrayRegion(env, ports, 0, n, p);
  for (int i = 0; i < n; i++)
    if (p[i]) mach_port_deallocate(mach_task_self(), (mach_port_t)p[i]);
}
