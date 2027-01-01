#ifndef APX_ACCELERATE_H
#define APX_ACCELERATE_H
#include <CoreGraphics/CoreGraphics.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
// The vDSP, vForce, vImage and BLAS calls that apps use most, in plain C.
#if defined(__cplusplus)
extern "C" {
#endif
// ---- vDSP ----
typedef unsigned long vDSP_Length;
typedef long vDSP_Stride;
typedef struct DSPComplex { float real, imag; } DSPComplex;
typedef struct DSPSplitComplex { float *realp, *imagp; } DSPSplitComplex;
typedef struct OpaqueFFTSetup *FFTSetup;
typedef int FFTDirection, FFTRadix;
enum { kFFTDirection_Forward = 1, kFFTDirection_Inverse = -1 };
enum { FFT_FORWARD = kFFTDirection_Forward, FFT_INVERSE = kFFTDirection_Inverse };
enum { kFFTRadix2 = 0, kFFTRadix3 = 1, kFFTRadix5 = 2 };
enum { FFT_RADIX2 = kFFTRadix2 };
enum { vDSP_HALF_WINDOW = 1, vDSP_HANN_DENORM = 0, vDSP_HANN_NORM = 2 };

#define APX_VV(name, a, b) \
  void name(const float *a, vDSP_Stride i##a, const float *b, vDSP_Stride i##b, float *c, vDSP_Stride ic, \
            vDSP_Length n);
APX_VV(vDSP_vadd, a, b)  // c = a + b
APX_VV(vDSP_vsub, b, a)  // c = a - b: b comes first
APX_VV(vDSP_vmul, a, b)
APX_VV(vDSP_vdiv, b, a)  // c = a / b: b comes first
APX_VV(vDSP_vmax, a, b)
APX_VV(vDSP_vmin, a, b)
#undef APX_VV
void vDSP_vsadd(const float *a, vDSP_Stride ia, const float *b, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vsmul(const float *a, vDSP_Stride ia, const float *b, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vsdiv(const float *a, vDSP_Stride ia, const float *b, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vsmsa(const float *a, vDSP_Stride ia, const float *b, const float *c, float *d, vDSP_Stride id,
                vDSP_Length n);
void vDSP_vabs(const float *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vneg(const float *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vsq(const float *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vclr(float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vfill(const float *a, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vramp(const float *start, const float *step, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vclip(const float *a, vDSP_Stride ia, const float *low, const float *high, float *d, vDSP_Stride id,
                vDSP_Length n);
void vDSP_vflt16(const short *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vfix16(const float *a, vDSP_Stride ia, short *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vdbcon(const float *a, vDSP_Stride ia, const float *b, float *c, vDSP_Stride ic, vDSP_Length n,
                 unsigned int flag);
void vDSP_sve(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_svesq(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_meanv(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_meamgv(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_measqv(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_rmsqv(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_maxv(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_minv(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_maxmgv(const float *a, vDSP_Stride ia, float *c, vDSP_Length n);
void vDSP_maxvi(const float *a, vDSP_Stride ia, float *c, vDSP_Length *index, vDSP_Length n);
void vDSP_minvi(const float *a, vDSP_Stride ia, float *c, vDSP_Length *index, vDSP_Length n);
void vDSP_dotpr(const float *a, vDSP_Stride ia, const float *b, vDSP_Stride ib, float *c, vDSP_Length n);
void vDSP_hann_window(float *c, vDSP_Length n, int flag);
void vDSP_hamm_window(float *c, vDSP_Length n, int flag);
void vDSP_blkman_window(float *c, vDSP_Length n, int flag);
void vDSP_ctoz(const DSPComplex *c, vDSP_Stride ic, const DSPSplitComplex *z, vDSP_Stride iz, vDSP_Length n);
void vDSP_ztoc(const DSPSplitComplex *z, vDSP_Stride iz, DSPComplex *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_zvmags(const DSPSplitComplex *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n);
void vDSP_zvabs(const DSPSplitComplex *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n);
FFTSetup vDSP_create_fftsetup(vDSP_Length log2n, FFTRadix radix);
void vDSP_destroy_fftsetup(FFTSetup setup);
// In place. The real one takes and gives the packed format: twice the transform, with the last bin in imagp[0].
void vDSP_fft_zip(FFTSetup setup, const DSPSplitComplex *c, vDSP_Stride ic, vDSP_Length log2n, FFTDirection direction);
void vDSP_fft_zrip(FFTSetup setup, const DSPSplitComplex *c, vDSP_Stride ic, vDSP_Length log2n, FFTDirection direction);

// ---- vForce ----
void vvsqrtf(float *y, const float *x, const int *n);
void vvexpf(float *y, const float *x, const int *n);
void vvlogf(float *y, const float *x, const int *n);
void vvlog10f(float *y, const float *x, const int *n);
void vvsinf(float *y, const float *x, const int *n);
void vvcosf(float *y, const float *x, const int *n);
void vvtanhf(float *y, const float *x, const int *n);
void vvfabsf(float *y, const float *x, const int *n);
void vvfloorf(float *y, const float *x, const int *n);

// ---- BLAS ----
enum CBLAS_ORDER { CblasRowMajor = 101, CblasColMajor = 102 };
enum CBLAS_TRANSPOSE { CblasNoTrans = 111, CblasTrans = 112, CblasConjTrans = 113 };
float cblas_sdot(const int n, const float *x, const int ix, const float *y, const int iy);
void cblas_sscal(const int n, const float a, float *x, const int ix);
void cblas_saxpy(const int n, const float a, const float *x, const int ix, float *y, const int iy);
float cblas_snrm2(const int n, const float *x, const int ix);
void cblas_sgemm(const enum CBLAS_ORDER order, const enum CBLAS_TRANSPOSE ta, const enum CBLAS_TRANSPOSE tb,
                 const int m, const int n, const int k, const float alpha, const float *a, const int lda,
                 const float *b, const int ldb, const float beta, float *c, const int ldc);

// ---- LAPACK ----
typedef int __CLPK_integer;
typedef float __CLPK_real;
typedef double __CLPK_doublereal;
// A square or other matrix, by columns, into P * L * U, and the inverse from that.
int sgetrf_(__CLPK_integer *m, __CLPK_integer *n, __CLPK_real *a, __CLPK_integer *lda, __CLPK_integer *ipiv,
            __CLPK_integer *info);
int dgetrf_(__CLPK_integer *m, __CLPK_integer *n, __CLPK_doublereal *a, __CLPK_integer *lda, __CLPK_integer *ipiv,
            __CLPK_integer *info);
int sgetri_(__CLPK_integer *n, __CLPK_real *a, __CLPK_integer *lda, __CLPK_integer *ipiv, __CLPK_real *work,
            __CLPK_integer *lwork, __CLPK_integer *info);
int dgetri_(__CLPK_integer *n, __CLPK_doublereal *a, __CLPK_integer *lda, __CLPK_integer *ipiv, __CLPK_doublereal *work,
            __CLPK_integer *lwork, __CLPK_integer *info);

// ---- vImage ----
typedef unsigned long vImagePixelCount;
typedef ssize_t vImage_Error;
typedef uint32_t vImage_Flags;
typedef uint8_t Pixel_8, Pixel_88[2], Pixel_8888[4];
typedef uint16_t Pixel_16U, Pixel_ARGB_16U[4];
typedef float Pixel_F, Pixel_FFFF[4];
typedef struct vImage_Buffer {
  void *data;
  vImagePixelCount height, width;
  size_t rowBytes;
} vImage_Buffer;
enum {
  kvImageNoFlags = 0,
  kvImageLeaveAlphaUnchanged = 1,
  kvImageCopyInPlace = 2,
  kvImageBackgroundColorFill = 4,
  kvImageEdgeExtend = 8,
  kvImageDoNotTile = 16,
  kvImageHighQualityResampling = 32,
  kvImageTruncateKernel = 64,
  kvImageGetTempBufferSize = 128,
  kvImagePrintDiagnosticsToConsole = 256,
  kvImageNoAllocate = 512,
};
enum {
  kvImageNoError = 0,
  kvImageRoiLargerThanInputBuffer = -21766,
  kvImageInvalidKernelSize = -21767,
  kvImageInvalidEdgeStyle = -21768,
  kvImageMemoryAllocationError = -21771,
  kvImageNullPointerArgument = -21772,
  kvImageInvalidParameter = -21773,
  kvImageBufferSizeMismatch = -21774,
  kvImageUnknownFlagsBit = -21775,
  kvImageInternalError = -21776,
  kvImageInvalidRowBytes = -21777,
  kvImageInvalidImageFormat = -21778,
  kvImageColorSyncIsAbsent = -21779,
  kvImageOutOfPlaceOperationRequired = -21780,
};
vImage_Error vImageBoxConvolve_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp,
                                        vImagePixelCount x, vImagePixelCount y, uint32_t kernelHeight,
                                        uint32_t kernelWidth, const Pixel_8888 background, vImage_Flags flags);
vImage_Error vImageMatrixMultiply_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest,
                                           const int16_t matrix[16], int32_t divisor, const int16_t *preBias,
                                           const int32_t *postBias, vImage_Flags flags);
vImage_Error vImageScale_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp, vImage_Flags flags);
vImage_Error vImageScale_Planar8(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp, vImage_Flags flags);
vImage_Error vImageScale_Planar16U(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp, vImage_Flags flags);
vImage_Error vImageScale_PlanarF(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp, vImage_Flags flags);
vImage_Error vImageScale_ARGB16U(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp, vImage_Flags flags);
vImage_Error vImageScale_ARGBFFFF(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp, vImage_Flags flags);
vImage_Error vImageVerticalReflect_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImageHorizontalReflect_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImageVerticalReflect_Planar8(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImageHorizontalReflect_Planar8(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
// These drop the first channel, or the last, and may work in place.
vImage_Error vImageConvert_ARGB8888toRGB888(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImageConvert_ARGB16UtoRGB16U(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImageConvert_ARGBFFFFtoRGBFFF(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImageConvert_RGBA8888toRGB888(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImagePermuteChannels_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, const uint8_t map[4],
                                            vImage_Flags flags);
vImage_Error vImagePremultiplyData_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImageUnpremultiplyData_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImagePremultiplyData_RGBA8888(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
vImage_Error vImageUnpremultiplyData_RGBA8888(const vImage_Buffer *src, const vImage_Buffer *dest, vImage_Flags flags);
typedef struct vImage_AffineTransform { float a, b, c, d, tx, ty; } vImage_AffineTransform;
typedef struct vImage_AffineTransform_Double { double a, b, c, d, tx, ty; } vImage_AffineTransform_Double;
typedef vImage_AffineTransform_Double vImage_CGAffineTransform;
// The origin is the lower left corner, as in Core Graphics.
vImage_Error vImageAffineWarp_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp,
                                       const vImage_AffineTransform *transform, const Pixel_8888 background,
                                       vImage_Flags flags);
vImage_Error vImageAffineWarpCG_ARGB8888(const vImage_Buffer *src, const vImage_Buffer *dest, void *temp,
                                         const vImage_CGAffineTransform *transform, const Pixel_8888 background,
                                         vImage_Flags flags);
typedef struct vImage_CGImageFormat {
  uint32_t bitsPerComponent, bitsPerPixel;
  CGColorSpaceRef colorSpace;  // NULL is sRGB
  CGBitmapInfo bitmapInfo;
  uint32_t version;  // 0
  const CGFloat *decode;
  CGColorRenderingIntent renderingIntent;
} vImage_CGImageFormat;
vImage_Error vImageBuffer_Init(vImage_Buffer *buffer, vImagePixelCount height, vImagePixelCount width, uint32_t pixelBits, vImage_Flags flags);
vImage_Error vImageBuffer_InitWithCGImage(vImage_Buffer *buffer, vImage_CGImageFormat *format, const CGFloat *background, CGImageRef image,
                                          vImage_Flags flags);
CGImageRef vImageCreateCGImageFromBuffer(const vImage_Buffer *buffer, const vImage_CGImageFormat *format,
                                         void (*callback)(void *userData, void *data), void *userData, vImage_Flags flags,
                                         vImage_Error *error) CF_RETURNS_RETAINED;
typedef const struct CF_BRIDGED_TYPE(id) vImageConverter *vImageConverterRef;
CFTypeID vImageConverter_GetTypeID(void);
vImageConverterRef vImageConverter_CreateWithCGImageFormat(const vImage_CGImageFormat *from,
                                                           const vImage_CGImageFormat *to, const CGFloat *background,
                                                           vImage_Flags flags, vImage_Error *error) CF_RETURNS_RETAINED;
void vImageConverter_Retain(vImageConverterRef converter);
void vImageConverter_Release(vImageConverterRef converter);
unsigned long vImageConverter_GetNumberOfSourceBuffers(vImageConverterRef converter);
unsigned long vImageConverter_GetNumberOfDestinationBuffers(vImageConverterRef converter);
vImage_Error vImageConverter_MustOperateOutOfPlace(vImageConverterRef converter, const vImage_Buffer *srcs,
                                                   const vImage_Buffer *dests, vImage_Flags flags);
vImage_Error vImageConvert_AnyToAny(vImageConverterRef converter, const vImage_Buffer *srcs, const vImage_Buffer *dests,
                                    void *temp, vImage_Flags flags);
#if defined(__cplusplus)
}
#endif
#endif
