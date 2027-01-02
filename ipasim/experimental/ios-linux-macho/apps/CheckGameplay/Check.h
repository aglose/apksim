// What the files of this app share: a check says which line failed; the end prints how many passed.
#import <GameplayKit/GameplayKit.h>
#import <SpriteKit/SpriteKit.h>
void check(BOOL ok, const char *file, int line, NSString *what);
#define CHECK(...) check((__VA_ARGS__), __FILE_NAME__, __LINE__, @#__VA_ARGS__)
#define SAME(a, b) ({ id x_ = (a), y_ = (b); check(x_ == y_ || [x_ isEqual:y_], __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %@, not %@", #a, x_, y_]); })
#define NEAR(a, b, by) ({ double x_ = (a), y_ = (b); check(fabs(x_ - y_) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g, not %g", #a, x_, y_]); })
static inline vector_float2 at(float x, float y) { return (vector_float2){x, y}; }
static inline vector_int2 cell(int x, int y) { return (vector_int2){x, y}; }
void chances(void);
void entities(void);
void rules(void);
void graphs(void);
void trees(void);
void noises(void);
void players(void);
void agents(void);
void flyers(void);
void meshes(void);
