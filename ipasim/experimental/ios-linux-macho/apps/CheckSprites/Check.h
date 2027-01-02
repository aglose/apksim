// What the files of this app share: a check says which line failed; the end prints how many passed.
#import <SpriteKit/SpriteKit.h>
void check(BOOL ok, const char *file, int line, NSString *what);
BOOL waits(BOOL (^until)(void));  // runs the loop, 10 s at most; once that was in vain, half a second: without check.py nobody answers
#define CHECK(...) check((__VA_ARGS__), __FILE_NAME__, __LINE__, @#__VA_ARGS__)
#define NEED(...) do { BOOL ok_ = (__VA_ARGS__); check(ok_, __FILE_NAME__, __LINE__, @#__VA_ARGS__); if (!ok_) return; } while (0)  // for what the rest stands on
#define SAME(a, b) ({ id x_ = (a), y_ = (b); check(x_ == y_ || [x_ isEqual:y_], __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %@, not %@", #a, x_, y_]); })
#define NEAR(a, b, by) ({ double x_ = (a), y_ = (b); check(fabs(x_ - y_) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g, not %g", #a, x_, y_]); })
UIColor *dot(UIImage *image, CGFloat x, CGFloat y);  // of a point of it, from its upper left
BOOL alike(UIColor *a, UIColor *b);                  // within some steps of 255
UIImage *seen(SKView *view);
extern SKView *stage;
void tree(void);
void actions(void);
void looks(void);
void shading(void);
void numbers(void);
void bodies(void);
void scenes(void);
void more(void);
