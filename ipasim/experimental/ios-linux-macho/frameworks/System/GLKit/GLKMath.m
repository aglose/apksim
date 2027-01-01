// What of GLKit's mathematics is not in its header.
#import <GLKit/GLKMath.h>

const GLKQuaternion GLKQuaternionIdentity = {.q = {0, 0, 0, 1}};
const GLKMatrix3 GLKMatrix3Identity = {.m = {1, 0, 0, 0, 1, 0, 0, 0, 1}};
const GLKMatrix4 GLKMatrix4Identity = {.m = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}};

// UNDOCUMENTED: a matrix that has no inverse gives the identity.
static bool inverted(int n, const float *m, float *o) {  // by elimination, with the largest number of each column
  double a[4][8] = {{0}};
  for (int r = 0; r < n; r++) for (int c = 0; c < n; c++) a[r][c] = m[c * n + r], a[r][n + c] = r == c;
  for (int c = 0; c < n; c++) {
    int best = c;
    for (int r = c + 1; r < n; r++) if (fabs(a[r][c]) > fabs(a[best][c])) best = r;
    double by = a[best][c];
    if (!(fabs(by) > 1e-12) || !isfinite(by)) return false;
    for (int k = 0; k < 2 * n; k++) { double t = a[best][k]; a[best][k] = a[c][k], a[c][k] = t / by; }
    for (int r = 0; r < n; r++) {
      double t = a[r][c];
      if (r != c) for (int k = 0; k < 2 * n; k++) a[r][k] -= t * a[c][k];
    }
  }
  for (int r = 0; r < n; r++) for (int c = 0; c < n; c++) o[c * n + r] = (float)a[r][n + c];
  return true;
}
#define INVERSE(n) \
  GLKMatrix##n GLKMatrix##n##Invert(GLKMatrix##n matrix, bool *isInvertible) { \
    GLKMatrix##n o; \
    bool can = inverted(n, matrix.m, o.m); \
    if (isInvertible) *isInvertible = can; \
    return can ? o : GLKMatrix##n##Identity; \
  } \
  GLKMatrix##n GLKMatrix##n##InvertAndTranspose(GLKMatrix##n matrix, bool *isInvertible) { return GLKMatrix##n##Transpose(GLKMatrix##n##Invert(matrix, isInvertible)); }
INVERSE(3)
INVERSE(4)

GLKQuaternion GLKQuaternionMakeWithMatrix3(GLKMatrix3 matrix) {  // from the largest of its four parts
  const float *m = matrix.m;
  float four[4] = {1 + m[0] - m[4] - m[8], 1 - m[0] + m[4] - m[8], 1 - m[0] - m[4] + m[8], 1 + m[0] + m[4] + m[8]}, o[4];
  int i = 0;
  for (int k = 1; k < 4; k++) if (four[k] > four[i]) i = k;
  float half = sqrtf(four[i]) / 2, by = 0.25f / half;
  float xy = (m[1] + m[3]) * by, xz = (m[2] + m[6]) * by, yz = (m[5] + m[7]) * by, xw = (m[5] - m[7]) * by, yw = (m[6] - m[2]) * by, zw = (m[1] - m[3]) * by;
  const float all[4][4] = {{half, xy, xz, xw}, {xy, half, yz, yw}, {xz, yz, half, zw}, {xw, yw, zw, half}};
  memcpy(o, all[i], sizeof o);
  return GLKQuaternionMakeWithArray(o);
}
GLKQuaternion GLKQuaternionMakeWithMatrix4(GLKMatrix4 matrix) { return GLKQuaternionMakeWithMatrix3(GLKMatrix4GetMatrix3(matrix)); }
float GLKQuaternionAngle(GLKQuaternion quaternion) { return 2 * atan2f(GLKVector3Length(quaternion.v), quaternion.s); }
GLKVector3 GLKQuaternionAxis(GLKQuaternion quaternion) { return GLKVector3Length(quaternion.v) > 0 ? GLKVector3Normalize(quaternion.v) : GLKVector3Make(0, 0, 0); }
GLKQuaternion GLKQuaternionSlerp(GLKQuaternion a, GLKQuaternion b, float t) {  // UNDOCUMENTED: the shorter way
  float is = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w, sign = is < 0 ? -1 : 1, angle = acosf(MIN(1, fabsf(is))), s = sinf(angle);
  float p = s > 1e-4f ? sinf((1 - t) * angle) / s : 1 - t, q = sign * (s > 1e-4f ? sinf(t * angle) / s : t);
  return GLKQuaternionMake(p * a.x + q * b.x, p * a.y + q * b.y, p * a.z + q * b.z, p * a.w + q * b.w);
}
void GLKQuaternionRotateVector3Array(GLKQuaternion quaternion, GLKVector3 *vectors, size_t count) { for (size_t i = 0; i < count; i++) vectors[i] = GLKQuaternionRotateVector3(quaternion, vectors[i]); }
void GLKQuaternionRotateVector4Array(GLKQuaternion quaternion, GLKVector4 *vectors, size_t count) { for (size_t i = 0; i < count; i++) vectors[i] = GLKQuaternionRotateVector4(quaternion, vectors[i]); }

GLKVector3 GLKMathProject(GLKVector3 object, GLKMatrix4 model, GLKMatrix4 projection, int *viewport) {
  GLKVector3 p = GLKMatrix4MultiplyAndProjectVector3(GLKMatrix4Multiply(projection, model), object);
  return GLKVector3Make(viewport[0] + viewport[2] * (p.x + 1) / 2, viewport[1] + viewport[3] * (p.y + 1) / 2, (p.z + 1) / 2);
}
GLKVector3 GLKMathUnproject(GLKVector3 window, GLKMatrix4 model, GLKMatrix4 projection, int *viewport, bool *success) {
  bool can = false;
  GLKMatrix4 back = GLKMatrix4Invert(GLKMatrix4Multiply(projection, model), &can);
  can = can && viewport[2] && viewport[3];
  if (success) *success = can;
  if (!can) return GLKVector3Make(0, 0, 0);
  return GLKMatrix4MultiplyAndProjectVector3(back, GLKVector3Make((window.x - viewport[0]) / viewport[2] * 2 - 1, (window.y - viewport[1]) / viewport[3] * 2 - 1, window.z * 2 - 1));
}

@interface ApxGLKMatrixStack : NSObject {
 @public
  NSMutableData *_all;
}
@end
@implementation ApxGLKMatrixStack
- (CFTypeID)_cfTypeID { return (CFTypeID)ApxGLKMatrixStack.class; }
@end
static ApxGLKMatrixStack *of(GLKMatrixStackRef s) { return (__bridge ApxGLKMatrixStack *)(void *)s; }
CFTypeID GLKMatrixStackGetTypeID(void) { return (CFTypeID)ApxGLKMatrixStack.class; }
GLKMatrixStackRef GLKMatrixStackCreate(CFAllocatorRef alloc) {
  ApxGLKMatrixStack *s = [ApxGLKMatrixStack new];
  s->_all = [NSMutableData dataWithBytes:&GLKMatrix4Identity length:sizeof(GLKMatrix4)];
  return (GLKMatrixStackRef)(void *)CFBridgingRetain(s);
}
int GLKMatrixStackSize(GLKMatrixStackRef stack) { return stack ? (int)(of(stack)->_all.length / sizeof(GLKMatrix4)) : 0; }
GLKMatrix4 GLKMatrixStackGetMatrix4(GLKMatrixStackRef stack) {
  GLKMatrix4 m = GLKMatrix4Identity;
  int n = GLKMatrixStackSize(stack);
  if (n) [of(stack)->_all getBytes:&m range:NSMakeRange((NSUInteger)(n - 1) * sizeof m, sizeof m)];
  return m;
}
void GLKMatrixStackLoadMatrix4(GLKMatrixStackRef stack, GLKMatrix4 matrix) {
  int n = GLKMatrixStackSize(stack);
  if (n) [of(stack)->_all replaceBytesInRange:NSMakeRange((NSUInteger)(n - 1) * sizeof matrix, sizeof matrix) withBytes:&matrix];
}
void GLKMatrixStackPush(GLKMatrixStackRef stack) {
  GLKMatrix4 m = GLKMatrixStackGetMatrix4(stack);
  if (stack) [of(stack)->_all appendBytes:&m length:sizeof m];
}
void GLKMatrixStackPop(GLKMatrixStackRef stack) { if (GLKMatrixStackSize(stack) > 1) of(stack)->_all.length -= sizeof(GLKMatrix4); }  // UNDOCUMENTED: the last one stays
#define TOP GLKMatrixStackGetMatrix4(stack)
#define BECOMES(name, ...) void GLKMatrixStack##name { GLKMatrixStackLoadMatrix4(stack, __VA_ARGS__); }
GLKMatrix3 GLKMatrixStackGetMatrix3(GLKMatrixStackRef stack) { return GLKMatrix4GetMatrix3(TOP); }
GLKMatrix2 GLKMatrixStackGetMatrix2(GLKMatrixStackRef stack) { return GLKMatrix4GetMatrix2(TOP); }
GLKMatrix4 GLKMatrixStackGetMatrix4Inverse(GLKMatrixStackRef stack) { return GLKMatrix4Invert(TOP, NULL); }
GLKMatrix4 GLKMatrixStackGetMatrix4InverseTranspose(GLKMatrixStackRef stack) { return GLKMatrix4InvertAndTranspose(TOP, NULL); }
GLKMatrix3 GLKMatrixStackGetMatrix3Inverse(GLKMatrixStackRef stack) { return GLKMatrix3Invert(GLKMatrixStackGetMatrix3(stack), NULL); }
GLKMatrix3 GLKMatrixStackGetMatrix3InverseTranspose(GLKMatrixStackRef stack) { return GLKMatrix3InvertAndTranspose(GLKMatrixStackGetMatrix3(stack), NULL); }
void GLKMatrixStackMultiplyMatrixStack(GLKMatrixStackRef stack, GLKMatrixStackRef right) { GLKMatrixStackLoadMatrix4(stack, GLKMatrix4Multiply(TOP, GLKMatrixStackGetMatrix4(right))); }
BECOMES(MultiplyMatrix4(GLKMatrixStackRef stack, GLKMatrix4 matrix), GLKMatrix4Multiply(TOP, matrix))
BECOMES(Translate(GLKMatrixStackRef stack, float x, float y, float z), GLKMatrix4Translate(TOP, x, y, z))
BECOMES(TranslateWithVector3(GLKMatrixStackRef stack, GLKVector3 v), GLKMatrix4TranslateWithVector3(TOP, v))
BECOMES(TranslateWithVector4(GLKMatrixStackRef stack, GLKVector4 v), GLKMatrix4TranslateWithVector4(TOP, v))
BECOMES(Scale(GLKMatrixStackRef stack, float x, float y, float z), GLKMatrix4Scale(TOP, x, y, z))
BECOMES(ScaleWithVector3(GLKMatrixStackRef stack, GLKVector3 v), GLKMatrix4ScaleWithVector3(TOP, v))
BECOMES(ScaleWithVector4(GLKMatrixStackRef stack, GLKVector4 v), GLKMatrix4ScaleWithVector4(TOP, v))
BECOMES(Rotate(GLKMatrixStackRef stack, float radians, float x, float y, float z), GLKMatrix4Rotate(TOP, radians, x, y, z))
BECOMES(RotateWithVector3(GLKMatrixStackRef stack, float radians, GLKVector3 v), GLKMatrix4RotateWithVector3(TOP, radians, v))
BECOMES(RotateWithVector4(GLKMatrixStackRef stack, float radians, GLKVector4 v), GLKMatrix4RotateWithVector4(TOP, radians, v))
BECOMES(RotateX(GLKMatrixStackRef stack, float radians), GLKMatrix4RotateX(TOP, radians))
BECOMES(RotateY(GLKMatrixStackRef stack, float radians), GLKMatrix4RotateY(TOP, radians))
BECOMES(RotateZ(GLKMatrixStackRef stack, float radians), GLKMatrix4RotateZ(TOP, radians))

// UNDOCUMENTED: in braces, the rows of a matrix in braces of their own.
static NSString *list(const float *f, int count, int step) {
  NSMutableArray *a = [NSMutableArray new];
  for (int i = 0; i < count; i++) [a addObject:[NSString stringWithFormat:@"%g", f[i * step]]];
  return [NSString stringWithFormat:@"{%@}", [a componentsJoinedByString:@", "]];
}
static NSString *rows(const float *f, int n) {
  NSMutableArray *a = [NSMutableArray new];
  for (int i = 0; i < n; i++) [a addObject:list(f + i, n, n)];
  return [NSString stringWithFormat:@"{%@}", [a componentsJoinedByString:@", "]];
}
NSString *NSStringFromGLKMatrix2(GLKMatrix2 matrix) { return rows(matrix.m, 2); }
NSString *NSStringFromGLKMatrix3(GLKMatrix3 matrix) { return rows(matrix.m, 3); }
NSString *NSStringFromGLKMatrix4(GLKMatrix4 matrix) { return rows(matrix.m, 4); }
NSString *NSStringFromGLKVector2(GLKVector2 vector) { return list(vector.v, 2, 1); }
NSString *NSStringFromGLKVector3(GLKVector3 vector) { return list(vector.v, 3, 1); }
NSString *NSStringFromGLKVector4(GLKVector4 vector) { return list(vector.v, 4, 1); }
NSString *NSStringFromGLKQuaternion(GLKQuaternion quaternion) { return list(quaternion.q, 4, 1); }
