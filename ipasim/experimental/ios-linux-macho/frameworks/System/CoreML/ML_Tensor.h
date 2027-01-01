// The arithmetic of networks and programs: arrays of 32-bit floats and what is done with them. In all of it the numbers of whole and logical arrays are
// floats too: exact up to 2²⁴.
#ifndef APX_ML_TENSOR_H
#define APX_ML_TENSOR_H
#import "ML_Private.h"

enum { kMostRank = 6, kMostNumbers = 1 << 28 };
@interface ApxTensor : NSObject {
@public
  int rank;
  NSInteger dims[kMostRank], count;
  float *v;
  int type;  // of programs: the DataType of the format; 0 where nobody asked
}
@end
// The short names are for the files of this folder; what the linker sees has the prefix.
#define refuse ApxMLRefuse
#define tensor ApxMLTensor
#define like ApxMLLike
#define shaped ApxMLShaped
#define axisOf ApxMLAxisOf
#define product ApxMLProduct
#define stepsOf ApxMLStepsOf
#define taken ApxMLTaken
#define planes ApxMLPlanes
#define each ApxMLEachNumber
#define stretched ApxMLStretched
#define combined ApxMLCombined
#define reduced ApxMLReduced
#define joined ApxMLJoined
#define mixed ApxMLMixed
#define cut ApxMLCut
#define split ApxMLSplit
#define turned ApxMLTurned
#define soften ApxMLSoften
#define multiply ApxMLMultiply
#define matrices ApxMLMatrices
#define flipped ApxMLFlipped
#define reshaped ApxMLReshaped
#define slicing ApxMLSlicing
#define filter ApxMLFilter
#define unfilter ApxMLUnfilter
#define pool ApxMLPool
#define grid ApxMLGrid
#define resized ApxMLResized
#define cropped ApxMLCropped
#define blocks ApxMLBlocks
#define suppress ApxMLSuppress
#define sampled ApxMLSampled
#define entering ApxMLEntering
#define leaving ApxMLLeaving

id refuse(NSString **wrong, NSString *what);  // nil, and the first thing that was wrong
ApxTensor *tensor(int rank, const NSInteger *dims, NSString **why);  // of zeros
ApxTensor *like(ApxTensor *x, NSString **why);
ApxTensor *shaped(ApxTensor *x, int rank, const NSInteger *dims, NSString **why);          // the same numbers in another shape
ApxTensor *reshaped(ApxTensor *x, NSArray<NSNumber *> *to, BOOL keep, NSString **why);  // where -1 is what is left over and, when `keep`, 0 the dimension that was there
int axisOf(int64_t axis, int rank);                                                        // -1: none
NSInteger product(const NSInteger *d, int from, int to);
void stepsOf(ApxTensor *x, NSInteger *s);
// Numbers taken from `x` with these steps, beginning at `from`: what transposes, slices and stretches. The caller has checked that it stays inside.
ApxTensor *taken(ApxTensor *x, NSInteger from, int rank, const NSInteger *dims, const NSInteger *steps, NSString **why);
// Batch, channels and the size of a channel's plane of a blob whose last three dimensions are [C, H, W].
BOOL planes(ApxTensor *x, NSInteger *b, NSInteger *c, NSInteger *plane, NSString **why);

typedef float (^One)(float);
#define ONE(expression) ^float(float x) { return (float)(expression); }
ApxTensor *each(ApxTensor *x, One f, NSString **why);
typedef float (*Two)(float, float);
#define TWO(name, expression) static __attribute__((unused)) float name(float a, float b) { return (float)(expression); }
TWO(plus, a + b)
TWO(minus, a - b)
TWO(times, a * b)
TWO(over, a / b)
TWO(floorOver, floorf(a / b))
TWO(modulo, a - floorf(a / b) * b)
TWO(least, a < b ? a : b)
TWO(most, a > b ? a : b)
TWO(equal, a == b)
TWO(unequal, a != b)
TWO(less, a < b)
TWO(lessEqual, a <= b)
TWO(greater, a > b)
TWO(greaterEqual, a >= b)
TWO(either, a != 0 || b != 0)
TWO(both, a != 0 && b != 0)
TWO(oneOf, (a != 0) != (b != 0))
ApxTensor *stretched(ApxTensor *x, int rank, const NSInteger *dims, NSString **why);  // as NumPy stretches dimensions of 1
ApxTensor *combined(ApxTensor *a, ApxTensor *b, Two f, NSString **why);

typedef enum { kSum, kMean, kProduct, kLogSum, kSumSquare, kL1, kL2, kMax, kMin, kArgMax, kArgMin, kLogSumExp } Reduce;
ApxTensor *reduced(ApxTensor *x, unsigned axes, Reduce how, BOOL keep, double epsilon, NSString **why);
ApxTensor *joined(NSArray<ApxTensor *> *all, int64_t axis, NSString **why);
ApxTensor *mixed(NSArray<ApxTensor *> *all, int64_t axis, NSString **why);  // the first of each, then the second of each
ApxTensor *cut(ApxTensor *x, int axis, NSInteger from, NSInteger step, NSInteger n, NSString **why);
NSArray *split(ApxTensor *x, int64_t axis, NSUInteger parts, NSArray<NSNumber *> *sizes, NSString **why);
ApxTensor *turned(ApxTensor *x, const int64_t *order, NSString **why);
ApxTensor *flipped(ApxTensor *x, NSString **why);  // the last two dimensions, one for the other
void soften(ApxTensor *y, int axis);
void multiply(const float *x, NSInteger n, NSInteger in, const float *w, NSInteger out, BOOL across, const float *bias, float *y);
ApxTensor *matrices(ApxTensor *a, ApxTensor *b, BOOL ta, BOOL tb, NSString **why);

// What a slice of `x` takes: where it begins, its shape without the dimensions that are taken out, and the steps.
typedef struct { int rank; NSInteger from, dims[kMostRank], steps[kMostRank]; } ApxSlice;
typedef struct { NSArray<NSNumber *> *begins, *ends, *strides, *beginMasks, *endMasks, *squeeze; } ApxSliced;  // strides and what follows may be nil
BOOL slicing(ApxTensor *x, ApxSliced s, ApxSlice *to, NSString **why);

// How a kernel lies along depth, height and width; a flat one has a depth of 1.
typedef struct { NSInteger kernel[3], stride[3], apart[3], before[3], in[3], out[3]; } ApxWindow;
// w is [outC, inC / groups, kernel]; y holds [batch, outC, out].
void filter(const float *x, NSInteger batch, NSInteger inC, const float *w, NSInteger outC, NSInteger groups, const ApxWindow *k, const float *bias, float *y);
// The other way round: w is [inC, outC / groups, kernel], and `before` is what is cut off.
void unfilter(const float *x, NSInteger batch, NSInteger inC, const float *w, NSInteger outC, NSInteger groups, const ApxWindow *k, const float *bias, float *y);
void pool(const float *x, NSInteger parts, const ApxWindow *k, int how, BOOL inside, float *y);  // how: 0 the most, 1 the mean, 2 the root of the squares

// Where N points between `from` and `to` lie, of a side with X numbers (SamplingMode of the format, and one more that programs have).
typedef enum { kStrictEnds, kEnds, kUpsample, kRoi, kHalfPixels } Sampling;
void grid(Sampling how, float from, float to, NSInteger n, float *points);
ApxTensor *resized(ApxTensor *x, NSInteger h, NSInteger w, BOOL nearest, Sampling how, NSString **why);
// Boxes [N, 4] or, with the image that each is of, [N, 5] of images [B, C, H, W]: [N, B or 1, C, h, w]. `order`: BoxCoordinatesMode of the format.
ApxTensor *cropped(ApxTensor *x, ApxTensor *boxes, NSInteger h, NSInteger w, BOOL normal, float scale, int64_t order, Sampling how, float around, NSString **why);
// Images [B, C, H, W] at the points (x, y) of [B or 1, h, w, 2], in numbers of the image.
typedef enum { kAround, kBorder, kReflection, kSymmetric } Outside;
ApxTensor *sampled(ApxTensor *x, ApxTensor *points, BOOL nearest, Outside outside, float around, NSString **why);
typedef enum { kSpaceToDepth, kDepthToSpace, kPixelShuffle, kPixelUnshuffle } Blocks;
ApxTensor *blocks(ApxTensor *x, NSInteger size, Blocks how, NSString **why);
// The boxes [B, 4] (centre and size, the width first) that stay, the best first, by the scores [B, K]; whose best score is under `floor` is not looked at.
NSArray<NSNumber *> *suppress(const float *boxes, const float *scores, NSInteger n, NSInteger classes, float overlap, float floor, BOOL perClass, NSInteger most);

// ---- Operations of programs, by their names in the format; layers of networks use some of them ----
@interface ApxMLCall : NSObject {
@public
  NSDictionary<NSString *, id> *in;  // by the names of the operation: arrays, texts, and lists of either
  NSUInteger outs;
  NSString *__autoreleasing *why;
  uint64_t *dice;  // what the operation keeps for its random numbers; 0 before the first
}
@end
@interface ApxMLHeld : NSObject {  // a state
@public
  ApxTensor *t;
}
@end
typedef id (^ApxOperation)(ApxMLCall *c);  // an array, or a list of what it makes; nil and `why`
ApxOperation ApxMLOperation(NSString *name, NSArray<NSString *> **needs);  // nil: it does not run; needs: what has to be an array

// What goes in and out of a model. `exact`: as many dimensions as the array has; `four`: an image is [1, C, H, W], not [1, 1, C, H, W].
ApxTensor *entering(MLFeatureDescription *f, MLFeatureValue *v, BOOL exact, BOOL four, ApxPB prepare, NSString **why);
MLFeatureValue *leaving(MLFeatureDescription *f, ApxTensor *t, BOOL exact, NSString **why);
#endif
