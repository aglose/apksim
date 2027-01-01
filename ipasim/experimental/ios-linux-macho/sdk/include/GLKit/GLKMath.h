// The mathematics of GLKit: vectors, matrices whose columns follow one another, quaternions, and a stack of matrices.
// UNDOCUMENTED: the types are aligned as numbers are. What is around an axis that has no length, or is divided by nothing, is not a number.
#ifndef APX_GLKMATH_H
#define APX_GLKMATH_H
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>
#import <stdbool.h>
#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif
CF_EXTERN_C_BEGIN

typedef union _GLKMatrix2 {
  struct { float m00, m01, m10, m11; };
  float m2[2][2];
  float m[4];
} GLKMatrix2;
typedef union _GLKMatrix3 {
  struct { float m00, m01, m02, m10, m11, m12, m20, m21, m22; };
  float m[9];
} GLKMatrix3;
typedef union _GLKMatrix4 {
  struct { float m00, m01, m02, m03, m10, m11, m12, m13, m20, m21, m22, m23, m30, m31, m32, m33; };
  float m[16];
} GLKMatrix4;
typedef union _GLKVector2 {
  struct { float x, y; };
  struct { float s, t; };
  float v[2];
} GLKVector2;
typedef union _GLKVector3 {
  struct { float x, y, z; };
  struct { float r, g, b; };
  struct { float s, t, p; };
  float v[3];
} GLKVector3;
typedef union _GLKVector4 {
  struct { float x, y, z, w; };
  struct { float r, g, b, a; };
  struct { float s, t, p, q; };
  float v[4];
} GLKVector4;
typedef union _GLKQuaternion {
  struct { GLKVector3 v; float s; };
  struct { float x, y, z, w; };
  float q[4];
} GLKQuaternion;
typedef struct _GLKMatrixStack *GLKMatrixStackRef;

#define APX_GLK static __inline__ __attribute__((unused))
APX_GLK float GLKMathDegreesToRadians(float degrees) { return degrees * (float)(M_PI / 180); }
APX_GLK float GLKMathRadiansToDegrees(float radians) { return radians * (float)(180 / M_PI); }

// ---- Vectors ----
#define APX_GLK_EACH(n) for (int i = 0; i < n; i++)
#define APX_GLK_PAIR(n, name, is) \
  APX_GLK GLKVector##n GLKVector##n##name(GLKVector##n vectorLeft, GLKVector##n vectorRight) { \
    GLKVector##n o; \
    APX_GLK_EACH(n) { float a = vectorLeft.v[i], b = vectorRight.v[i]; o.v[i] = is; } \
    return o; \
  }
#define APX_GLK_WITH(n, name, op) \
  APX_GLK GLKVector##n GLKVector##n##name##Scalar(GLKVector##n vector, float value) { \
    APX_GLK_EACH(n) vector.v[i] = vector.v[i] op value; \
    return vector; \
  }
#define APX_GLK_TEST(n, name, op) \
  APX_GLK bool GLKVector##n##All##name##Scalar(GLKVector##n vector, float value) { \
    APX_GLK_EACH(n) if (!(vector.v[i] op value)) return false; \
    return true; \
  } \
  APX_GLK bool GLKVector##n##All##name##Vector##n(GLKVector##n vectorLeft, GLKVector##n vectorRight) { \
    APX_GLK_EACH(n) if (!(vectorLeft.v[i] op vectorRight.v[i])) return false; \
    return true; \
  }
#define APX_GLK_VECTOR(n) \
  APX_GLK GLKVector##n GLKVector##n##MakeWithArray(float values[n]) { \
    GLKVector##n o; \
    APX_GLK_EACH(n) o.v[i] = values[i]; \
    return o; \
  } \
  APX_GLK_PAIR(n, Add, a + b) APX_GLK_PAIR(n, Subtract, a - b) APX_GLK_PAIR(n, Multiply, a * b) APX_GLK_PAIR(n, Divide, a / b) \
  APX_GLK_PAIR(n, Maximum, a > b ? a : b) APX_GLK_PAIR(n, Minimum, a < b ? a : b) \
  APX_GLK_WITH(n, Add, +) APX_GLK_WITH(n, Subtract, -) APX_GLK_WITH(n, Multiply, *) APX_GLK_WITH(n, Divide, /) \
  APX_GLK_TEST(n, EqualTo, ==) APX_GLK_TEST(n, GreaterThan, >) APX_GLK_TEST(n, GreaterThanOrEqualTo, >=) \
  APX_GLK GLKVector##n GLKVector##n##Negate(GLKVector##n vector) { return GLKVector##n##MultiplyScalar(vector, -1); } \
  APX_GLK float GLKVector##n##DotProduct(GLKVector##n vectorLeft, GLKVector##n vectorRight) { \
    float sum = 0; \
    APX_GLK_EACH(n) sum += vectorLeft.v[i] * vectorRight.v[i]; \
    return sum; \
  } \
  APX_GLK float GLKVector##n##Length(GLKVector##n vector) { return sqrtf(GLKVector##n##DotProduct(vector, vector)); } \
  APX_GLK float GLKVector##n##Distance(GLKVector##n vectorStart, GLKVector##n vectorEnd) { return GLKVector##n##Length(GLKVector##n##Subtract(vectorEnd, vectorStart)); } \
  APX_GLK GLKVector##n GLKVector##n##Normalize(GLKVector##n vector) { return GLKVector##n##MultiplyScalar(vector, 1 / GLKVector##n##Length(vector)); } \
  APX_GLK GLKVector##n GLKVector##n##Lerp(GLKVector##n vectorStart, GLKVector##n vectorEnd, float t) { \
    return GLKVector##n##Add(vectorStart, GLKVector##n##MultiplyScalar(GLKVector##n##Subtract(vectorEnd, vectorStart), t)); \
  } \
  APX_GLK GLKVector##n GLKVector##n##Project(GLKVector##n vectorToProject, GLKVector##n projectionVector) { \
    return GLKVector##n##MultiplyScalar(projectionVector, GLKVector##n##DotProduct(projectionVector, vectorToProject) / GLKVector##n##DotProduct(projectionVector, projectionVector)); \
  }
APX_GLK_VECTOR(2)
APX_GLK_VECTOR(3)
APX_GLK_VECTOR(4)
APX_GLK GLKVector2 GLKVector2Make(float x, float y) { GLKVector2 o = {{x, y}}; return o; }
APX_GLK GLKVector3 GLKVector3Make(float x, float y, float z) { GLKVector3 o = {{x, y, z}}; return o; }
APX_GLK GLKVector4 GLKVector4Make(float x, float y, float z, float w) { GLKVector4 o = {{x, y, z, w}}; return o; }
APX_GLK GLKVector4 GLKVector4MakeWithVector3(GLKVector3 vector, float w) { return GLKVector4Make(vector.v[0], vector.v[1], vector.v[2], w); }
APX_GLK GLKVector3 GLKVector3CrossProduct(GLKVector3 vectorLeft, GLKVector3 vectorRight) {
  const float *a = vectorLeft.v, *b = vectorRight.v;
  return GLKVector3Make(a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]);
}
APX_GLK GLKVector4 GLKVector4CrossProduct(GLKVector4 vectorLeft, GLKVector4 vectorRight) {  // of the first three parts; the fourth is 0
  return GLKVector4MakeWithVector3(GLKVector3CrossProduct(GLKVector3Make(vectorLeft.v[0], vectorLeft.v[1], vectorLeft.v[2]), GLKVector3Make(vectorRight.v[0], vectorRight.v[1], vectorRight.v[2])), 0);
}

// ---- Quaternions ----
extern const GLKQuaternion GLKQuaternionIdentity;
APX_GLK GLKQuaternion GLKQuaternionMake(float x, float y, float z, float w) { GLKQuaternion o; o.q[0] = x, o.q[1] = y, o.q[2] = z, o.q[3] = w; return o; }
APX_GLK GLKQuaternion GLKQuaternionMakeWithVector3(GLKVector3 vector, float scalar) { return GLKQuaternionMake(vector.v[0], vector.v[1], vector.v[2], scalar); }
APX_GLK GLKQuaternion GLKQuaternionMakeWithArray(float values[4]) { return GLKQuaternionMake(values[0], values[1], values[2], values[3]); }
APX_GLK GLKQuaternion GLKQuaternionMakeWithAngleAndAxis(float radians, float x, float y, float z) {
  float half = radians / 2, scale = sinf(half);
  return GLKQuaternionMake(scale * x, scale * y, scale * z, cosf(half));
}
APX_GLK GLKQuaternion GLKQuaternionMakeWithAngleAndVector3Axis(float radians, GLKVector3 axisVector) { return GLKQuaternionMakeWithAngleAndAxis(radians, axisVector.v[0], axisVector.v[1], axisVector.v[2]); }
extern GLKQuaternion GLKQuaternionMakeWithMatrix3(GLKMatrix3 matrix);
extern GLKQuaternion GLKQuaternionMakeWithMatrix4(GLKMatrix4 matrix);
extern float GLKQuaternionAngle(GLKQuaternion quaternion);
extern GLKVector3 GLKQuaternionAxis(GLKQuaternion quaternion);
APX_GLK GLKQuaternion GLKQuaternionAdd(GLKQuaternion a, GLKQuaternion b) { return GLKQuaternionMake(a.q[0] + b.q[0], a.q[1] + b.q[1], a.q[2] + b.q[2], a.q[3] + b.q[3]); }
APX_GLK GLKQuaternion GLKQuaternionSubtract(GLKQuaternion a, GLKQuaternion b) { return GLKQuaternionMake(a.q[0] - b.q[0], a.q[1] - b.q[1], a.q[2] - b.q[2], a.q[3] - b.q[3]); }
APX_GLK GLKQuaternion GLKQuaternionMultiply(GLKQuaternion a, GLKQuaternion b) {  // the turn of the right one comes first
  return GLKQuaternionMake(a.q[3] * b.q[0] + a.q[0] * b.q[3] + a.q[1] * b.q[2] - a.q[2] * b.q[1], a.q[3] * b.q[1] + a.q[1] * b.q[3] + a.q[2] * b.q[0] - a.q[0] * b.q[2],
                           a.q[3] * b.q[2] + a.q[2] * b.q[3] + a.q[0] * b.q[1] - a.q[1] * b.q[0], a.q[3] * b.q[3] - a.q[0] * b.q[0] - a.q[1] * b.q[1] - a.q[2] * b.q[2]);
}
extern GLKQuaternion GLKQuaternionSlerp(GLKQuaternion quaternionStart, GLKQuaternion quaternionEnd, float t);
APX_GLK float GLKQuaternionLength(GLKQuaternion a) { return sqrtf(a.q[0] * a.q[0] + a.q[1] * a.q[1] + a.q[2] * a.q[2] + a.q[3] * a.q[3]); }
APX_GLK GLKQuaternion GLKQuaternionConjugate(GLKQuaternion a) { return GLKQuaternionMake(-a.q[0], -a.q[1], -a.q[2], a.q[3]); }
APX_GLK GLKQuaternion GLKQuaternionInvert(GLKQuaternion a) {
  float scale = 1 / (a.q[0] * a.q[0] + a.q[1] * a.q[1] + a.q[2] * a.q[2] + a.q[3] * a.q[3]);
  return GLKQuaternionMake(-a.q[0] * scale, -a.q[1] * scale, -a.q[2] * scale, a.q[3] * scale);
}
APX_GLK GLKQuaternion GLKQuaternionNormalize(GLKQuaternion a) {
  float scale = 1 / GLKQuaternionLength(a);
  return GLKQuaternionMake(a.q[0] * scale, a.q[1] * scale, a.q[2] * scale, a.q[3] * scale);
}
APX_GLK GLKVector3 GLKQuaternionRotateVector3(GLKQuaternion quaternion, GLKVector3 vector) {
  GLKQuaternion o = GLKQuaternionMultiply(GLKQuaternionMultiply(quaternion, GLKQuaternionMakeWithVector3(vector, 0)), GLKQuaternionInvert(quaternion));
  return GLKVector3Make(o.q[0], o.q[1], o.q[2]);
}
APX_GLK GLKVector4 GLKQuaternionRotateVector4(GLKQuaternion quaternion, GLKVector4 vector) {
  return GLKVector4MakeWithVector3(GLKQuaternionRotateVector3(quaternion, GLKVector3Make(vector.v[0], vector.v[1], vector.v[2])), vector.v[3]);
}
extern void GLKQuaternionRotateVector3Array(GLKQuaternion quaternion, GLKVector3 *vectors, size_t vectorCount);
extern void GLKQuaternionRotateVector4Array(GLKQuaternion quaternion, GLKVector4 *vectors, size_t vectorCount);

// ---- Matrices ----
extern const GLKMatrix3 GLKMatrix3Identity;
extern const GLKMatrix4 GLKMatrix4Identity;
extern GLKMatrix3 GLKMatrix3Invert(GLKMatrix3 matrix, bool *isInvertible);
extern GLKMatrix3 GLKMatrix3InvertAndTranspose(GLKMatrix3 matrix, bool *isInvertible);
extern GLKMatrix4 GLKMatrix4Invert(GLKMatrix4 matrix, bool *isInvertible);
extern GLKMatrix4 GLKMatrix4InvertAndTranspose(GLKMatrix4 matrix, bool *isInvertible);
APX_GLK GLKMatrix3 GLKMatrix3Make(float m00, float m01, float m02, float m10, float m11, float m12, float m20, float m21, float m22) {
  GLKMatrix3 o = {{m00, m01, m02, m10, m11, m12, m20, m21, m22}};
  return o;
}
APX_GLK GLKMatrix3 GLKMatrix3MakeAndTranspose(float m00, float m01, float m02, float m10, float m11, float m12, float m20, float m21, float m22) {
  return GLKMatrix3Make(m00, m10, m20, m01, m11, m21, m02, m12, m22);
}
APX_GLK GLKMatrix4 GLKMatrix4Make(float m00, float m01, float m02, float m03, float m10, float m11, float m12, float m13, float m20, float m21, float m22, float m23, float m30, float m31, float m32, float m33) {
  GLKMatrix4 o = {{m00, m01, m02, m03, m10, m11, m12, m13, m20, m21, m22, m23, m30, m31, m32, m33}};
  return o;
}
APX_GLK GLKMatrix4 GLKMatrix4MakeAndTranspose(float m00, float m01, float m02, float m03, float m10, float m11, float m12, float m13, float m20, float m21, float m22, float m23, float m30, float m31, float m32, float m33) {
  return GLKMatrix4Make(m00, m10, m20, m30, m01, m11, m21, m31, m02, m12, m22, m32, m03, m13, m23, m33);
}
#define APX_GLK_MATRIX(n) \
  APX_GLK GLKMatrix##n GLKMatrix##n##MakeWithArray(float values[n * n]) { \
    GLKMatrix##n o; \
    APX_GLK_EACH(n * n) o.m[i] = values[i]; \
    return o; \
  } \
  APX_GLK GLKMatrix##n GLKMatrix##n##Transpose(GLKMatrix##n matrix) { \
    GLKMatrix##n o; \
    APX_GLK_EACH(n * n) o.m[i] = matrix.m[i % n * n + i / n]; \
    return o; \
  } \
  APX_GLK GLKMatrix##n GLKMatrix##n##MakeWithArrayAndTranspose(float values[n * n]) { return GLKMatrix##n##Transpose(GLKMatrix##n##MakeWithArray(values)); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##Add(GLKMatrix##n matrixLeft, GLKMatrix##n matrixRight) { \
    APX_GLK_EACH(n * n) matrixLeft.m[i] += matrixRight.m[i]; \
    return matrixLeft; \
  } \
  APX_GLK GLKMatrix##n GLKMatrix##n##Subtract(GLKMatrix##n matrixLeft, GLKMatrix##n matrixRight) { \
    APX_GLK_EACH(n * n) matrixLeft.m[i] -= matrixRight.m[i]; \
    return matrixLeft; \
  } \
  APX_GLK GLKMatrix##n GLKMatrix##n##Multiply(GLKMatrix##n matrixLeft, GLKMatrix##n matrixRight) { \
    GLKMatrix##n o; \
    APX_GLK_EACH(n * n) { \
      o.m[i] = 0; \
      for (int k = 0; k < n; k++) o.m[i] += matrixLeft.m[k * n + i % n] * matrixRight.m[i / n * n + k]; \
    } \
    return o; \
  } \
  APX_GLK GLKVector##n GLKMatrix##n##GetColumn(GLKMatrix##n matrix, int column) { return GLKVector##n##MakeWithArray(matrix.m + column * n); } \
  APX_GLK GLKVector##n GLKMatrix##n##GetRow(GLKMatrix##n matrix, int row) { return GLKVector##n##MakeWithArray(GLKMatrix##n##Transpose(matrix).m + row * n); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##SetColumn(GLKMatrix##n matrix, int column, GLKVector##n vector) { \
    APX_GLK_EACH(n) matrix.m[column * n + i] = vector.v[i]; \
    return matrix; \
  } \
  APX_GLK GLKMatrix##n GLKMatrix##n##SetRow(GLKMatrix##n matrix, int row, GLKVector##n vector) { \
    APX_GLK_EACH(n) matrix.m[i * n + row] = vector.v[i]; \
    return matrix; \
  } \
  APX_GLK GLKVector##n GLKMatrix##n##MultiplyVector##n(GLKMatrix##n matrixLeft, GLKVector##n vectorRight) { \
    GLKVector##n o; \
    APX_GLK_EACH(n) { \
      o.v[i] = 0; \
      for (int k = 0; k < n; k++) o.v[i] += matrixLeft.m[k * n + i] * vectorRight.v[k]; \
    } \
    return o; \
  } \
  APX_GLK void GLKMatrix##n##MultiplyVector##n##Array(GLKMatrix##n matrix, GLKVector##n *vectors, size_t vectorCount) { \
    for (size_t i = 0; i < vectorCount; i++) vectors[i] = GLKMatrix##n##MultiplyVector##n(matrix, vectors[i]); \
  }
APX_GLK_MATRIX(3)
APX_GLK_MATRIX(4)
APX_GLK GLKMatrix3 GLKMatrix3MakeWithColumns(GLKVector3 a, GLKVector3 b, GLKVector3 c) { return GLKMatrix3Make(a.v[0], a.v[1], a.v[2], b.v[0], b.v[1], b.v[2], c.v[0], c.v[1], c.v[2]); }
APX_GLK GLKMatrix3 GLKMatrix3MakeWithRows(GLKVector3 a, GLKVector3 b, GLKVector3 c) { return GLKMatrix3Transpose(GLKMatrix3MakeWithColumns(a, b, c)); }
APX_GLK GLKMatrix4 GLKMatrix4MakeWithColumns(GLKVector4 a, GLKVector4 b, GLKVector4 c, GLKVector4 d) {
  return GLKMatrix4Make(a.v[0], a.v[1], a.v[2], a.v[3], b.v[0], b.v[1], b.v[2], b.v[3], c.v[0], c.v[1], c.v[2], c.v[3], d.v[0], d.v[1], d.v[2], d.v[3]);
}
APX_GLK GLKMatrix4 GLKMatrix4MakeWithRows(GLKVector4 a, GLKVector4 b, GLKVector4 c, GLKVector4 d) { return GLKMatrix4Transpose(GLKMatrix4MakeWithColumns(a, b, c, d)); }
APX_GLK GLKMatrix2 GLKMatrix3GetMatrix2(GLKMatrix3 matrix) { GLKMatrix2 o = {{matrix.m[0], matrix.m[1], matrix.m[3], matrix.m[4]}}; return o; }
APX_GLK GLKMatrix2 GLKMatrix4GetMatrix2(GLKMatrix4 matrix) { GLKMatrix2 o = {{matrix.m[0], matrix.m[1], matrix.m[4], matrix.m[5]}}; return o; }
APX_GLK GLKMatrix3 GLKMatrix4GetMatrix3(GLKMatrix4 matrix) {
  const float *m = matrix.m;
  return GLKMatrix3Make(m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10]);
}
APX_GLK GLKMatrix3 GLKMatrix3MakeWithQuaternion(GLKQuaternion quaternion) {
  GLKQuaternion n = GLKQuaternionNormalize(quaternion);
  float x = n.q[0], y = n.q[1], z = n.q[2], w = n.q[3];
  return GLKMatrix3Make(1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w), 2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y));
}
APX_GLK GLKMatrix3 GLKMatrix3MakeRotation(float radians, float x, float y, float z) {
  GLKVector3 v = GLKVector3Normalize(GLKVector3Make(x, y, z));
  float c = cosf(radians), s = sinf(radians), k = 1 - c, a = v.v[0], b = v.v[1], d = v.v[2];
  return GLKMatrix3Make(c + k * a * a, k * a * b + d * s, k * a * d - b * s, k * a * b - d * s, c + k * b * b, k * b * d + a * s, k * a * d + b * s, k * b * d - a * s, c + k * d * d);
}
APX_GLK GLKMatrix3 GLKMatrix3MakeScale(float sx, float sy, float sz) { return GLKMatrix3Make(sx, 0, 0, 0, sy, 0, 0, 0, sz); }
APX_GLK GLKMatrix4 apx_glk_wide(GLKMatrix3 matrix) {
  const float *m = matrix.m;
  return GLKMatrix4Make(m[0], m[1], m[2], 0, m[3], m[4], m[5], 0, m[6], m[7], m[8], 0, 0, 0, 0, 1);
}
APX_GLK GLKMatrix4 GLKMatrix4MakeWithQuaternion(GLKQuaternion quaternion) { return apx_glk_wide(GLKMatrix3MakeWithQuaternion(quaternion)); }
APX_GLK GLKMatrix4 GLKMatrix4MakeRotation(float radians, float x, float y, float z) { return apx_glk_wide(GLKMatrix3MakeRotation(radians, x, y, z)); }
APX_GLK GLKMatrix4 GLKMatrix4MakeScale(float sx, float sy, float sz) { return apx_glk_wide(GLKMatrix3MakeScale(sx, sy, sz)); }
#define APX_GLK_TURNS(n) \
  APX_GLK GLKMatrix##n GLKMatrix##n##MakeXRotation(float radians) { return GLKMatrix##n##MakeRotation(radians, 1, 0, 0); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##MakeYRotation(float radians) { return GLKMatrix##n##MakeRotation(radians, 0, 1, 0); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##MakeZRotation(float radians) { return GLKMatrix##n##MakeRotation(radians, 0, 0, 1); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##Rotate(GLKMatrix##n matrix, float radians, float x, float y, float z) { return GLKMatrix##n##Multiply(matrix, GLKMatrix##n##MakeRotation(radians, x, y, z)); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##RotateWithVector3(GLKMatrix##n matrix, float radians, GLKVector3 axisVector) { return GLKMatrix##n##Rotate(matrix, radians, axisVector.v[0], axisVector.v[1], axisVector.v[2]); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##RotateWithVector4(GLKMatrix##n matrix, float radians, GLKVector4 axisVector) { return GLKMatrix##n##Rotate(matrix, radians, axisVector.v[0], axisVector.v[1], axisVector.v[2]); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##RotateX(GLKMatrix##n matrix, float radians) { return GLKMatrix##n##Rotate(matrix, radians, 1, 0, 0); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##RotateY(GLKMatrix##n matrix, float radians) { return GLKMatrix##n##Rotate(matrix, radians, 0, 1, 0); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##RotateZ(GLKMatrix##n matrix, float radians) { return GLKMatrix##n##Rotate(matrix, radians, 0, 0, 1); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##Scale(GLKMatrix##n matrix, float sx, float sy, float sz) { return GLKMatrix##n##Multiply(matrix, GLKMatrix##n##MakeScale(sx, sy, sz)); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##ScaleWithVector3(GLKMatrix##n matrix, GLKVector3 scaleVector) { return GLKMatrix##n##Scale(matrix, scaleVector.v[0], scaleVector.v[1], scaleVector.v[2]); } \
  APX_GLK GLKMatrix##n GLKMatrix##n##ScaleWithVector4(GLKMatrix##n matrix, GLKVector4 scaleVector) { return GLKMatrix##n##Scale(matrix, scaleVector.v[0], scaleVector.v[1], scaleVector.v[2]); }
APX_GLK_TURNS(3)
APX_GLK_TURNS(4)
APX_GLK GLKMatrix4 GLKMatrix4MakeTranslation(float tx, float ty, float tz) { return GLKMatrix4Make(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, tx, ty, tz, 1); }
APX_GLK GLKMatrix4 GLKMatrix4Translate(GLKMatrix4 matrix, float tx, float ty, float tz) { return GLKMatrix4Multiply(matrix, GLKMatrix4MakeTranslation(tx, ty, tz)); }
APX_GLK GLKMatrix4 GLKMatrix4TranslateWithVector3(GLKMatrix4 matrix, GLKVector3 translationVector) { return GLKMatrix4Translate(matrix, translationVector.v[0], translationVector.v[1], translationVector.v[2]); }
APX_GLK GLKMatrix4 GLKMatrix4TranslateWithVector4(GLKMatrix4 matrix, GLKVector4 translationVector) { return GLKMatrix4Translate(matrix, translationVector.v[0], translationVector.v[1], translationVector.v[2]); }
APX_GLK GLKMatrix4 GLKMatrix4MakePerspective(float fovyRadians, float aspect, float nearZ, float farZ) {  // depths from -1 to 1, as in OpenGL
  float f = 1 / tanf(fovyRadians / 2);
  return GLKMatrix4Make(f / aspect, 0, 0, 0, 0, f, 0, 0, 0, 0, (farZ + nearZ) / (nearZ - farZ), -1, 0, 0, 2 * farZ * nearZ / (nearZ - farZ), 0);
}
APX_GLK GLKMatrix4 GLKMatrix4MakeFrustum(float left, float right, float bottom, float top, float nearZ, float farZ) {
  float w = right - left, h = top - bottom, d = nearZ - farZ;
  return GLKMatrix4Make(2 * nearZ / w, 0, 0, 0, 0, 2 * nearZ / h, 0, 0, (right + left) / w, (top + bottom) / h, (farZ + nearZ) / d, -1, 0, 0, 2 * farZ * nearZ / d, 0);
}
APX_GLK GLKMatrix4 GLKMatrix4MakeOrtho(float left, float right, float bottom, float top, float nearZ, float farZ) {
  float w = right - left, h = top - bottom, d = farZ - nearZ;
  return GLKMatrix4Make(2 / w, 0, 0, 0, 0, 2 / h, 0, 0, 0, 0, -2 / d, 0, -(right + left) / w, -(top + bottom) / h, -(farZ + nearZ) / d, 1);
}
APX_GLK GLKMatrix4 GLKMatrix4MakeLookAt(float eyeX, float eyeY, float eyeZ, float centerX, float centerY, float centerZ, float upX, float upY, float upZ) {
  GLKVector3 e = GLKVector3Make(eyeX, eyeY, eyeZ), n = GLKVector3Normalize(GLKVector3Make(eyeX - centerX, eyeY - centerY, eyeZ - centerZ));
  GLKVector3 u = GLKVector3Normalize(GLKVector3CrossProduct(GLKVector3Make(upX, upY, upZ), n)), v = GLKVector3CrossProduct(n, u);
  return GLKMatrix4Make(u.v[0], v.v[0], n.v[0], 0, u.v[1], v.v[1], n.v[1], 0, u.v[2], v.v[2], n.v[2], 0, -GLKVector3DotProduct(u, e), -GLKVector3DotProduct(v, e), -GLKVector3DotProduct(n, e), 1);
}
APX_GLK GLKVector3 GLKMatrix4MultiplyVector3(GLKMatrix4 matrixLeft, GLKVector3 vectorRight) { return GLKMatrix3MultiplyVector3(GLKMatrix4GetMatrix3(matrixLeft), vectorRight); }
APX_GLK GLKVector3 GLKMatrix4MultiplyVector3WithTranslation(GLKMatrix4 matrixLeft, GLKVector3 vectorRight) {
  GLKVector4 o = GLKMatrix4MultiplyVector4(matrixLeft, GLKVector4MakeWithVector3(vectorRight, 1));
  return GLKVector3Make(o.v[0], o.v[1], o.v[2]);
}
APX_GLK GLKVector3 GLKMatrix4MultiplyAndProjectVector3(GLKMatrix4 matrixLeft, GLKVector3 vectorRight) {
  GLKVector4 o = GLKMatrix4MultiplyVector4(matrixLeft, GLKVector4MakeWithVector3(vectorRight, 1));
  return GLKVector3Make(o.v[0] / o.v[3], o.v[1] / o.v[3], o.v[2] / o.v[3]);
}
APX_GLK void GLKMatrix4MultiplyVector3Array(GLKMatrix4 matrix, GLKVector3 *vectors, size_t vectorCount) { for (size_t i = 0; i < vectorCount; i++) vectors[i] = GLKMatrix4MultiplyVector3(matrix, vectors[i]); }
APX_GLK void GLKMatrix4MultiplyVector3ArrayWithTranslation(GLKMatrix4 matrix, GLKVector3 *vectors, size_t vectorCount) { for (size_t i = 0; i < vectorCount; i++) vectors[i] = GLKMatrix4MultiplyVector3WithTranslation(matrix, vectors[i]); }
APX_GLK void GLKMatrix4MultiplyAndProjectVector3Array(GLKMatrix4 matrix, GLKVector3 *vectors, size_t vectorCount) { for (size_t i = 0; i < vectorCount; i++) vectors[i] = GLKMatrix4MultiplyAndProjectVector3(matrix, vectors[i]); }

// Between an object's own space and a window; the depth of a window goes from 0 to 1.
extern GLKVector3 GLKMathProject(GLKVector3 object, GLKMatrix4 model, GLKMatrix4 projection, int *viewport);
extern GLKVector3 GLKMathUnproject(GLKVector3 window, GLKMatrix4 model, GLKMatrix4 projection, int *viewport, bool *success);

// ---- A stack of matrices ----
extern CFTypeID GLKMatrixStackGetTypeID(void);
extern GLKMatrixStackRef GLKMatrixStackCreate(CFAllocatorRef alloc) CF_RETURNS_RETAINED;  // released with CFRelease()
extern void GLKMatrixStackPush(GLKMatrixStackRef stack);
extern void GLKMatrixStackPop(GLKMatrixStackRef stack);
extern int GLKMatrixStackSize(GLKMatrixStackRef stack);
extern void GLKMatrixStackLoadMatrix4(GLKMatrixStackRef stack, GLKMatrix4 matrix);
extern GLKMatrix4 GLKMatrixStackGetMatrix4(GLKMatrixStackRef stack);
extern GLKMatrix3 GLKMatrixStackGetMatrix3(GLKMatrixStackRef stack);
extern GLKMatrix2 GLKMatrixStackGetMatrix2(GLKMatrixStackRef stack);
extern GLKMatrix4 GLKMatrixStackGetMatrix4Inverse(GLKMatrixStackRef stack);
extern GLKMatrix4 GLKMatrixStackGetMatrix4InverseTranspose(GLKMatrixStackRef stack);
extern GLKMatrix3 GLKMatrixStackGetMatrix3Inverse(GLKMatrixStackRef stack);
extern GLKMatrix3 GLKMatrixStackGetMatrix3InverseTranspose(GLKMatrixStackRef stack);
extern void GLKMatrixStackMultiplyMatrix4(GLKMatrixStackRef stack, GLKMatrix4 matrix);
extern void GLKMatrixStackMultiplyMatrixStack(GLKMatrixStackRef stackLeft, GLKMatrixStackRef stackRight);
extern void GLKMatrixStackTranslate(GLKMatrixStackRef stack, float tx, float ty, float tz);
extern void GLKMatrixStackTranslateWithVector3(GLKMatrixStackRef stack, GLKVector3 translationVector);
extern void GLKMatrixStackTranslateWithVector4(GLKMatrixStackRef stack, GLKVector4 translationVector);
extern void GLKMatrixStackScale(GLKMatrixStackRef stack, float sx, float sy, float sz);
extern void GLKMatrixStackScaleWithVector3(GLKMatrixStackRef stack, GLKVector3 scaleVector);
extern void GLKMatrixStackScaleWithVector4(GLKMatrixStackRef stack, GLKVector4 scaleVector);
extern void GLKMatrixStackRotate(GLKMatrixStackRef stack, float radians, float x, float y, float z);
extern void GLKMatrixStackRotateWithVector3(GLKMatrixStackRef stack, float radians, GLKVector3 axisVector);
extern void GLKMatrixStackRotateWithVector4(GLKMatrixStackRef stack, float radians, GLKVector4 axisVector);
extern void GLKMatrixStackRotateX(GLKMatrixStackRef stack, float radians);
extern void GLKMatrixStackRotateY(GLKMatrixStackRef stack, float radians);
extern void GLKMatrixStackRotateZ(GLKMatrixStackRef stack, float radians);

#ifdef __OBJC__
extern NSString *NSStringFromGLKMatrix2(GLKMatrix2 matrix);
extern NSString *NSStringFromGLKMatrix3(GLKMatrix3 matrix);
extern NSString *NSStringFromGLKMatrix4(GLKMatrix4 matrix);
extern NSString *NSStringFromGLKVector2(GLKVector2 vector);
extern NSString *NSStringFromGLKVector3(GLKVector3 vector);
extern NSString *NSStringFromGLKVector4(GLKVector4 vector);
extern NSString *NSStringFromGLKQuaternion(GLKQuaternion quaternion);
#endif
CF_EXTERN_C_END
#endif
