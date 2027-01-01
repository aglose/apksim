// What the files of this app share: a check says which line failed; the end prints how many passed.
#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>
void check(BOOL ok, const char *file, int line, NSString *what);
BOOL waits(BOOL (^until)(void));  // runs the loop, 10 s at most; once that was in vain, half a second
#define CHECK(...) check((__VA_ARGS__), __FILE_NAME__, __LINE__, @#__VA_ARGS__)
#define NEED(...) do { BOOL ok_ = (__VA_ARGS__); check(ok_, __FILE_NAME__, __LINE__, @#__VA_ARGS__); if (!ok_) return; } while (0)  // for what the rest stands on
#define SAME(a, b) ({ id x_ = (a), y_ = (b); check(x_ == y_ || [x_ isEqual:y_], __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %@, not %@", #a, x_, y_]); })
#define NEAR(a, b, by) ({ double x_ = (a), y_ = (b); check(fabs(x_ - y_) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g, not %g", #a, x_, y_]); })
#define AT(v, X, Y, Z, by) ({ SCNVector3 v_ = (v); check(fabs(v_.x - (X)) <= (by) && fabs(v_.y - (Y)) <= (by) && fabs(v_.z - (Z)) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g %g %g, not %s %s %s", #v, v_.x, v_.y, v_.z, #X, #Y, #Z]); })
#define DOT(p, x, y, color) check(alike(dot((p), (x), (y)), (color)), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"the point %g %g of %s is %@, not %s", (double)(x), (double)(y), #p, dot((p), (x), (y)), #color])
UIColor *dot(UIImage *image, CGFloat x, CGFloat y);  // of a point of it, from its upper left
double light(UIImage *image, CGFloat x, CGFloat y);  // how bright it is there, from 0 to 1
BOOL alike(UIColor *a, UIColor *b);                  // within some steps of 255
SCNNode *plain(SCNGeometry *g, UIColor *color);      // a node in one color without light
SCNNode *lit(SCNGeometry *g, UIColor *color);        // one that needs light
SCNScene *flat(SCNNode **eye);                       // a scene with a camera that shows 10 x 10 units around the origin without perspective: 20 points each in a picture of 200
UIImage *taken(SCNScene *scene, double time);        // 200 x 200, from the scene's camera
void saved(UIImage *image, NSString *name);          // for a look at it, if CHECK_PICTURES names a folder
extern SCNView *stage;
void shapes(void);
void looks(void);
void moves(void);
void bodies(void);
void files(void);
void views(void);
void odd(void);
void maths(void);
void shaders(void);
void cameras(void);
void layers(void);
void screen(void);
