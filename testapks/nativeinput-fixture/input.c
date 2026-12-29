// Exercise both kinds of ALooper notification. The first key goes to a callback on the UI thread.
// A worker then consumes the remaining input and waits for a shutdown command on a separate pipe.
#include <android/input.h>
#include <android/native_activity.h>
#include <poll.h>
#include <pthread.h>
#include <string.h>
#include <unistd.h>

static int commands[2];
static pthread_t worker;
static int started;
static AInputQueue *queue;

static void report(const char *line) {
    write(2, line, strlen(line));
}

static int ready(int fd) {
    struct pollfd item = {fd, POLLIN, 0};
    return poll(&item, 1, 0) == 1 && (item.revents & POLLIN);
}

static int key(AInputEvent *e, int action) {
    return AInputEvent_getType(e) == AINPUT_EVENT_TYPE_KEY &&
        AInputEvent_getSource(e) == AINPUT_SOURCE_KEYBOARD && AKeyEvent_getKeyCode(e) == AKEYCODE_A &&
        AKeyEvent_getAction(e) == action && AKeyEvent_getMetaState(e) == AMETA_SHIFT_ON;
}

static void *consume(void *data) {
    ALooper *looper = ALooper_prepare(ALOOPER_PREPARE_ALLOW_NON_CALLBACKS);
    if (ALooper_addFd(looper, commands[0], 7, ALOOPER_EVENT_INPUT, NULL, commands) != 1) return NULL;
    AInputQueue_attachLooper(queue, looper, 9, NULL, queue);
    report("INPUT attached\n");
    for (int n = 0;; n++) {
        int fd = -1, events = 0;
        void *cookie = NULL;
        int id = ALooper_pollOnce(10000, &fd, &events, &cookie);
        if (id == 7 && fd == commands[0] && cookie == commands) {
            AInputQueue_detachLooper(queue);
            ALooper_removeFd(looper, fd);
            if (ALooper_pollOnce(0, NULL, NULL, NULL) == ALOOPER_POLL_TIMEOUT)
                report("INPUT detached\n");
            return NULL;
        }
        AInputEvent *e;
        if (id != 9 || cookie != queue || !(events & ALOOPER_EVENT_INPUT) || !ready(fd) ||
            AInputQueue_hasEvents(queue) != 1 || AInputQueue_getEvent(queue, &e) != 0 ||
            AInputQueue_preDispatchEvent(queue, e)) return NULL;
        if (n == 0 && key(e, AKEY_EVENT_ACTION_UP)) report("INPUT up\n");
        if (AInputEvent_getType(e) == AINPUT_EVENT_TYPE_MOTION) {
            int action = AMotionEvent_getAction(e);
            if (action == AMOTION_EVENT_ACTION_DOWN && AMotionEvent_getX(e, 0) == 12.5f &&
                AMotionEvent_getY(e, 0) == 60 && AMotionEvent_getEventTime(e) == 11000000 &&
                AMotionEvent_getDownTime(e) == 10000000) report("INPUT down\n");
            if (action == (AMOTION_EVENT_ACTION_POINTER_DOWN | 256) &&
                AMotionEvent_getPointerCount(e) == 2 && AMotionEvent_getPointerId(e, 1) == 5 &&
                AMotionEvent_getRawX(e, 1) == 92 && AMotionEvent_getY(e, 1) == 88 &&
                AMotionEvent_getToolType(e, 1) == AMOTION_EVENT_TOOL_TYPE_FINGER) report("INPUT second\n");
            if (action == AMOTION_EVENT_ACTION_CANCEL) report("INPUT cancel\n");
            if (action == AMOTION_EVENT_ACTION_SCROLL && AInputEvent_getSource(e) == AINPUT_SOURCE_MOUSE &&
                AMotionEvent_getAxisValue(e, AMOTION_EVENT_AXIS_VSCROLL, 0) == -2.5f) report("INPUT wheel\n");
        }
        AInputQueue_finishEvent(queue, e, 1);
        if (n == 4 && !ready(fd) && !AInputQueue_hasEvents(queue) && AInputQueue_getEvent(queue, &e) < 0)
            report("INPUT drained\n");
    }
}

static int first(int fd, int events, void *cookie) {
    AInputEvent *e;
    if (started || cookie != queue || !ready(fd) || !(events & ALOOPER_EVENT_INPUT) ||
        AInputQueue_getEvent(queue, &e) != 0 || !key(e, AKEY_EVENT_ACTION_DOWN)) return 0;
    AInputQueue_finishEvent(queue, e, 1);
    report("INPUT key\n");
    AInputQueue_detachLooper(queue);
    if (pipe(commands) == 0) started = pthread_create(&worker, NULL, consume, NULL) == 0;
    return 0;
}

static void created(ANativeActivity *app, AInputQueue *q) {
    queue = q;
    if (!AInputQueue_hasEvents(q)) report("INPUT created\n");
    AInputQueue_attachLooper(q, ALooper_forThread(), -1, first, q);
}

static void destroyed(ANativeActivity *app, AInputQueue *q) {
    if (started) {
        write(commands[1], "q", 1);
        pthread_join(worker, NULL);
        close(commands[0]);
        close(commands[1]);
    }
    if (q == queue && !AInputQueue_hasEvents(q)) report("INPUT destroyed\n");
}

void ANativeActivity_onCreate(ANativeActivity *app, void *state, size_t size) {
    app->callbacks->onInputQueueCreated = created;
    app->callbacks->onInputQueueDestroyed = destroyed;
}
