// What the files of this app share: a check says which line failed; the end prints how many passed.
#import <ModelIO/ModelIO.h>
#import <UIKit/UIKit.h>
typedef vector_float2 V2;
typedef vector_float3 V3;
typedef vector_float4 V4;
typedef matrix_float4x4 M4;
void check(BOOL ok, const char *file, int line, NSString *what);
#define CHECK(...) check((__VA_ARGS__), __FILE_NAME__, __LINE__, @#__VA_ARGS__)
#define NEED(...) do { BOOL ok_ = (__VA_ARGS__); check(ok_, __FILE_NAME__, __LINE__, @#__VA_ARGS__); if (!ok_) return; } while (0)  // for what the rest stands on
#define SAME(a, b) ({ id x_ = (a), y_ = (b); check(x_ == y_ || [x_ isEqual:y_], __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %@, not %@", #a, x_, y_]); })
#define NEAR(a, b, by) ({ double x_ = (a), y_ = (b); check(fabs(x_ - y_) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g, not %g", #a, x_, y_]); })
#define AT(v, X, Y, Z, by) ({ V3 v_ = (v); check(fabs(v_.x - (X)) <= (by) && fabs(v_.y - (Y)) <= (by) && fabs(v_.z - (Z)) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g %g %g, not %s %s %s", #v, v_.x, v_.y, v_.z, #X, #Y, #Z]); })
#define IS4(v, X, Y, Z, W, by) ({ V4 v_ = (v); check(fabs(v_.x - (X)) <= (by) && fabs(v_.y - (Y)) <= (by) && fabs(v_.z - (Z)) <= (by) && fabs(v_.w - (W)) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g %g %g %g, not %s %s %s %s", #v, v_.x, v_.y, v_.z, v_.w, #X, #Y, #Z, #W]); })
NSURL *file(NSString *name, id contents);  // a string or data as a file of this name; nil: only its place
NSURL *own(NSString *name);                // one that came with the app
MDLMesh *first(MDLAsset *a);               // its first mesh
V4 value(MDLMesh *m, NSString *attribute, NSUInteger i);  // of a point, by way of Float4
uint32_t indexAt(MDLSubmesh *s, NSUInteger i);
double volume(MDLMesh *m, double *area, double *agree);  // what its triangles enclose, seen from outside; agree: the least dot product of a face with the normals of its points
void values(void);
void shapes(void);
void meshes(void);
void files(void);
void looks(void);
void metal(void);
void scenes(void);
