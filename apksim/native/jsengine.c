// apksim-jsengine: one JavaScript isolate of androidx.javascriptengine, run by the system's JavaScriptCore in a process
// of its own (dev.apksim.webview.JsSandbox starts it; docs/internals/webview.md "androidx.javascriptengine").
//
// A process, as on a device, because JavaScriptCore cannot be stopped from outside in every script: its execution time
// limit never fires in a chain of promise jobs or in a WebAssembly loop, and a script that fills the memory takes its
// process down. Here the caller closes the pipe, and this process ends wherever the script is.
//
// Standard input and output carry one evaluation at a time, numbers and UTF-16 code units in the Mac's byte order:
//   in   uint32 code units, the script
//   out  uint8 'O' (a string, or empty for any other type) or 'E' (an exception), uint32 code units, the text
// It ends with status 0 at the end of its input, also in the middle of a script, and with EXIT_MEMORY past the memory
// limit, its one argument, in MB.

#include <JavaScriptCore/JavaScriptCore.h>
#include <errno.h>
#include <mach/mach.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define EXIT_BROKEN 1
#define EXIT_MEMORY 9  // JsSandbox.EXIT_MEMORY
#define WATCH_MS 20
#define MAX_UNITS (512u << 20)  // what one Java array of bytes holds, with room to spare

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static bool busy;
static uint64_t memory_limit;

static void set_busy(bool now) {
  pthread_mutex_lock(&lock);
  busy = now;
  pthread_cond_signal(&changed);
  pthread_mutex_unlock(&lock);
}

static uint64_t footprint(void) {
  task_vm_info_data_t info;
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS ? info.phys_footprint : 0;
}

// While a script runs nothing reads the input: this thread sees its end, and the memory. Asleep between scripts.
static void *watch(void *unused) {
  (void)unused;
  for (;;) {
    pthread_mutex_lock(&lock);
    while (!busy) pthread_cond_wait(&changed, &lock);
    pthread_mutex_unlock(&lock);
    // (macOS reports the other end's close only to a poll that asks for input.)
    struct pollfd in = {.fd = STDIN_FILENO, .events = POLLIN};
    if (poll(&in, 1, WATCH_MS) > 0 && (in.revents & (POLLHUP | POLLERR | POLLNVAL))) _exit(0);
    if (footprint() > memory_limit) _exit(EXIT_MEMORY);
  }
  return NULL;
}

// False at the end of the input.
static bool read_fully(void *to, size_t n) {
  for (char *p = to; n > 0;) {
    ssize_t got = read(STDIN_FILENO, p, n < (1u << 30) ? n : (1u << 30));
    if (got < 0 && errno == EINTR) continue;
    if (got <= 0) return false;
    p += got;
    n -= (size_t)got;
  }
  return true;
}

static void write_fully(const void *from, size_t n) {
  for (const char *p = from; n > 0;) {
    ssize_t put = write(STDOUT_FILENO, p, n < (1u << 30) ? n : (1u << 30));
    if (put < 0 && errno == EINTR) continue;
    if (put <= 0) _exit(0);  // nobody reads any more
    p += put;
    n -= (size_t)put;
  }
}

static void answer(char status, const JSChar *text, size_t units) {
  uint32_t n = (uint32_t)units;
  char head[5] = {status};
  memcpy(head + 1, &n, sizeof n);
  write_fully(head, sizeof head);
  write_fully(text, units * sizeof(JSChar));
}

static JSStringRef stack_of(JSContextRef ctx, JSValueRef thrown) {
  if (!JSValueIsObject(ctx, thrown)) return NULL;
  JSValueRef again = NULL;
  JSObjectRef object = JSValueToObject(ctx, thrown, &again);
  if (!object || again) return NULL;
  JSStringRef name = JSStringCreateWithUTF8CString("stack");
  JSValueRef stack = JSObjectGetProperty(ctx, object, name, &again);
  JSStringRelease(name);
  return stack && !again && JSValueIsString(ctx, stack) ? JSValueToStringCopy(ctx, stack, NULL) : NULL;
}

// "Uncaught Error: message", as V8 words it, and the stack's lines. What a script throws may run script again here
// (toString, a getter named stack), so this too is done while busy.
static void answer_exception(JSContextRef ctx, JSValueRef thrown) {
  static const char uncaught[] = "Uncaught ";
  JSStringRef message = thrown ? JSValueToStringCopy(ctx, thrown, NULL) : NULL;
  if (!message) message = JSStringCreateWithUTF8CString("exception");
  JSStringRef stack = thrown ? stack_of(ctx, thrown) : NULL;
  size_t head = sizeof uncaught - 1, m = JSStringGetLength(message), s = stack ? JSStringGetLength(stack) : 0;
  size_t units = head + m + (s ? 1 + s : 0);
  JSChar *text = units <= MAX_UNITS ? malloc(units * sizeof(JSChar)) : NULL;
  if (!text) _exit(EXIT_MEMORY);
  for (size_t i = 0; i < head; i++) text[i] = (JSChar)uncaught[i];
  memcpy(text + head, JSStringGetCharactersPtr(message), m * sizeof(JSChar));
  if (s) {
    text[head + m] = '\n';
    memcpy(text + head + m + 1, JSStringGetCharactersPtr(stack), s * sizeof(JSChar));
  }
  if (stack) JSStringRelease(stack);
  JSStringRelease(message);
  answer('E', text, units);
  free(text);
}

int main(int argc, char **argv) {
  long mb = argc == 2 ? strtol(argv[1], NULL, 10) : 0;
  if (mb <= 0) {
    fprintf(stderr, "usage: apksim-jsengine MEMORY_LIMIT_MB (started by apksim)\n");
    return 2;
  }
  memory_limit = (uint64_t)mb << 20;
  signal(SIGPIPE, SIG_IGN);
  pthread_t watcher;
  JSGlobalContextRef ctx = JSGlobalContextCreate(NULL);
  if (!ctx || pthread_create(&watcher, NULL, watch, NULL) != 0) return EXIT_BROKEN;
  for (uint32_t units; read_fully(&units, sizeof units);) {
    if (units > MAX_UNITS) return EXIT_MEMORY;
    JSChar *code = malloc(units ? units * sizeof(JSChar) : 1);
    if (!code) return EXIT_MEMORY;
    if (!read_fully(code, units * sizeof(JSChar))) return 0;
    set_busy(true);
    JSStringRef script = JSStringCreateWithCharacters(code, units);
    free(code);
    JSValueRef thrown = NULL;
    JSValueRef value = JSEvaluateScript(ctx, script, NULL, NULL, 1, &thrown);
    JSStringRelease(script);
    if (!value) {
      answer_exception(ctx, thrown);
    } else if (JSValueIsString(ctx, value)) {
      JSStringRef text = JSValueToStringCopy(ctx, value, NULL);
      size_t n = text ? JSStringGetLength(text) : 0;
      if (!text || n > MAX_UNITS) _exit(EXIT_MEMORY);
      answer('O', JSStringGetCharactersPtr(text), n);
      JSStringRelease(text);
    } else {
      answer('O', NULL, 0);  // the library's rule: a value of any other type is an empty string
    }
    set_busy(false);
  }
  return 0;
}
