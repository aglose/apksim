#import "CheckSwiftAsync-Bridging-Header.h"
void on_main(Block b) { dispatch_async(dispatch_get_main_queue(), b); }
void on_thread(Block b) { dispatch_async(dispatch_get_global_queue(0, 0), b); }
void on_thread_after(int ms, Block b) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), b); }
void on_queue(id queue, Block b) { dispatch_async(queue, b); }
id make_queue(const char *name) { return dispatch_queue_create(name, DISPATCH_QUEUE_SERIAL); }
int run_app(const char *delegate) { return UIApplicationMain(0, NULL, nil, @(delegate)); }
