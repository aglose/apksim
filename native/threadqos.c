// dev.apksim.ThreadQos: the priority of the threads a person is waiting for (macOS).
//
// A thread nobody classed runs at the default priority (31), the same as a build's compilers or another simulator's
// workers. On a Mac whose cores are all taken such threads share them evenly, so a launch that needs 0.3 s of its main
// thread took 1-2 s. A Mac app's own UI thread is user-interactive (46-47), which macOS runs ahead of default work
// and on performance cores; the Android main thread here is a Java thread nobody asked that for.
//
// Asking is pthread_set_qos_class_self_np, and macOS honours it only in a process that has an application role, which
// AppKit gives one with a window. In any other (a headless instance: a child of a terminal, an agent or another app),
// user-interactive and user-initiated are silently capped at the default: the call answers 0, the thread reports the
// class, and its priority stays 31 (measured: a spinning thread beside 24 others got the same 30-40% of a core with
// and without the class, and all of one at a raised priority). There the thread's precedence within its task is
// raised instead (THREAD_PRECEDENCE_POLICY), which needs no role.
#include <jni.h>
#include <mach/mach.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <string.h>

#define DEFAULT_PRIORITY 31

static int base_priority(thread_act_t thread) {
  thread_extended_info_data_t info;
  mach_msg_type_number_t n = THREAD_EXTENDED_INFO_COUNT;
  if (thread_info(thread, THREAD_EXTENDED_INFO, (thread_info_t)&info, &n) != KERN_SUCCESS) return -1;
  return info.pth_priority;
}

static void raise(thread_act_t thread, int importance) {
  thread_precedence_policy_data_t p = {importance};
  thread_policy_set(thread, THREAD_PRECEDENCE_POLICY, (thread_policy_t)&p, THREAD_PRECEDENCE_POLICY_COUNT);
}

// The calling thread drives the UI: user-interactive, or where macOS leaves that at the default priority, IMPORTANCE
// above it. Returns its priority afterwards (-1 unknown).
JNIEXPORT jint JNICALL Java_dev_apksim_ThreadQos_nativeUi(JNIEnv *env, jclass c, jint importance) {
  thread_act_t self = pthread_mach_thread_np(pthread_self());
  pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
  int now = base_priority(self);
  if (now >= 0 && now <= DEFAULT_PRIORITY) raise(self, importance);
  return base_priority(self);
}

// Lowers the calling thread to UTILITY QoS while a background standby boots so it does not compete with a
// foreground launch's cores. Restored on hand-off.
JNIEXPORT void JNICALL Java_dev_apksim_ThreadQos_nativeBackground(JNIEnv *env, jclass c) {
  pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
}

// Restores DEFAULT QoS on hand-off when boosting is disabled (-Dapksim.noBoost=true).
JNIEXPORT void JNICALL Java_dev_apksim_ThreadQos_nativeDefault(JNIEnv *env, jclass c) {
  pthread_set_qos_class_self_np(QOS_CLASS_DEFAULT, 0);
}

// Raises the threads of this process named NAME that are at the default priority or under it by IMPORTANCE: threads
// the JVM starts itself ("Java: VM Thread"), which cannot ask for themselves. Through each thread's Mach port, held
// for the call, so a thread that ends meanwhile is only a call that fails. Returns how many were raised.
JNIEXPORT jint JNICALL Java_dev_apksim_ThreadQos_nativeRaise(JNIEnv *env, jclass c, jstring name, jint importance) {
  const char *want = (*env)->GetStringUTFChars(env, name, NULL);
  if (!want) return 0;
  thread_act_array_t threads;
  mach_msg_type_number_t count = 0;
  jint raised = 0;
  if (task_threads(mach_task_self(), &threads, &count) == KERN_SUCCESS) {
    for (mach_msg_type_number_t i = 0; i < count; i++) {
      thread_extended_info_data_t info;
      mach_msg_type_number_t n = THREAD_EXTENDED_INFO_COUNT;
      if (thread_info(threads[i], THREAD_EXTENDED_INFO, (thread_info_t)&info, &n) == KERN_SUCCESS
          && strncmp(info.pth_name, want, sizeof info.pth_name) == 0 && info.pth_priority <= DEFAULT_PRIORITY) {
        raise(threads[i], importance);
        raised++;
      }
      mach_port_deallocate(mach_task_self(), threads[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_act_t));
  }
  (*env)->ReleaseStringUTFChars(env, name, want);
  return raised;
}
