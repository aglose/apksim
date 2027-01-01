#import <UIKit/UIKit.h>
// libdispatch as C has it, whatever names the SDK's headers give its functions in Swift.
typedef void (^Block)(void);
void on_main(__attribute__((swift_attr("@Sendable"))) Block);
void on_thread(__attribute__((swift_attr("@Sendable"))) Block);
void on_thread_after(int ms, __attribute__((swift_attr("@Sendable"))) Block);
void on_queue(id queue, __attribute__((swift_attr("@Sendable"))) Block);
id make_queue(const char *name);
int run_app(const char *delegate);
