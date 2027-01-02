// Core ML on the processor alone. A model is the published format (https://apple.github.io/coremltools/mlmodel/), a message of Protocol Buffers; "compiled"
// it is a folder that holds the same bytes. The layout that Apple's compiler writes is not public, so a .mlmodelc of Xcode's does not load.
#ifndef APX_ML_PRIVATE_H
#define APX_ML_PRIVATE_H
#import <CoreML/CoreML.h>
#import "apx.h"

NSError *ApxMLError(MLModelError code, NSString *what);

// ---- Protocol Buffers (https://protobuf.dev/programming-guides/encoding/), read where they lie ----
typedef struct { const uint8_t *at, *end; } ApxPB;
typedef struct { uint32_t field; int wire; uint64_t number; ApxPB bytes; } ApxPBField;  // number: also the bits of a fixed one
BOOL ApxPBNext(ApxPB *m, ApxPBField *f);                  // NO at the end, and at what is no field
BOOL ApxPBHas(ApxPB m, uint32_t field, ApxPB *sub);       // the last one of this number; sub may be NULL
ApxPB ApxPBSub(ApxPB m, uint32_t field);                  // the same, or an empty message
int64_t ApxPBInt(ApxPB m, uint32_t field, int64_t none);
double ApxPBReal(ApxPB m, uint32_t field, double none);  // float or double
NSString *ApxPBText(ApxPB m, uint32_t field);             // nil when it is not there
NSArray<NSString *> *ApxPBTexts(ApxPB m, uint32_t field);
NSData *ApxPBFloats(ApxPB m, uint32_t field);   // of a repeated float
NSData *ApxPBDoubles(ApxPB m, uint32_t field);  // of a repeated double, as double
NSData *ApxPBInts(ApxPB m, uint32_t field);     // of a repeated integer, as int64_t
NSArray<NSNumber *> *ApxPBNumbers(ApxPB m, uint32_t field);

// ---- Values ----
int ApxMLSize(MLMultiArrayDataType type);  // 0: no type
double ApxMLGet(const void *at, MLMultiArrayDataType type);
void ApxMLPut(void *at, MLMultiArrayDataType type, double value);
void ApxMLEach(MLMultiArray *a, void (NS_NOESCAPE ^visit)(NSInteger index, void *at));  // in row-major order, whatever the strides
MLFeatureValue *ApxMLValue(id any);  // what a provider's dictionary may hold, or nil
// The message with some fields written anew: `change` gives their bytes, or nil for one that stays.
NSData *ApxPBChanged(ApxPB m, NSData *(NS_NOESCAPE ^change)(ApxPBField f));
void ApxPBPut(NSMutableData *to, uint32_t field, const void *bytes, NSUInteger length);
void ApxPBPutInt(NSMutableData *to, uint32_t field, int64_t v);
ApxPB ApxPBOf(NSData *d);
NSArray *ApxMLLabels(ApxPB m);       // the class labels of a classifier (fields 100 and 101), or nil

@interface MLModelDescription ()
- (instancetype)initApxMessage:(ApxPB)m function:(NSString *)function;  // nil: the default one
- (void)_apxParametersOf:(MLModelDescription *)other;
- (void)_apxLabels:(NSArray *)labels updatable:(BOOL)updatable;
- (void)_apxParameter:(MLParameterKey *)key message:(ApxPB)m kind:(int)kind;  // 0: an Int64Parameter, 1: a DoubleParameter, 2: a BoolParameter
@property (readonly, nonatomic) NSArray<MLFeatureDescription *> *_apxInputs, *_apxOutputs;  // in the model's order
@end
@interface MLImageConstraint () {
@public
  int64_t _space;  // of ImageFeatureType.ColorSpace
}
@end
@interface MLFeatureDescription ()
- (instancetype)initApx:(NSString *)name kind:(MLFeatureType)type;
- (NSString *)_apxWrong:(MLFeatureValue *)value;  // why it is not allowed, or nil
@end

// ---- Models: what runs one, made from its message, or nil and what is wrong ----
typedef NSDictionary<NSString *, MLFeatureValue *> ApxMLFeatures;
typedef ApxMLFeatures *(^ApxMLRun)(ApxMLFeatures *in, NSString **wrong);
typedef NSData *(^ApxMLFile)(NSString *name);  // a file that belongs to the model: "@model_path/weights/weight.bin"
// What a model that can learn does with a few examples. The parameters are those of the description, with what the app has set.
@interface ApxMLLearner : NSObject {
@public
  BOOL (^learn)(NSArray<ApxMLFeatures *> *examples, NSDictionary<MLParameterKey *, id> *parameters, double *loss, NSString **wrong);
  NSData *(^result)(void);  // the message of the model, as it is by now
  BOOL rounds;              // it goes over the examples in epochs and has a loss
}
@end
// How a model is to be made.
@interface ApxMLAbout : NSObject {
@public
  NSDictionary<MLParameterKey *, id> *parameters;
  NSString *function;
  ApxMLFile files;
  BOOL checking;          // only whether it could run: the app's own classes need not be there
  ApxMLLearner *learner;  // filled in when it is there
  MLModelError code;      // of what went wrong, when it is more than Generic
}
@end
// The kinds are the field numbers of the Model message.
uint32_t ApxMLKind(ApxPB m, ApxPB *sub);  // 0: no model
ApxPB ApxMLActive(ApxPB function);        // the block of a function of a program that runs
ApxMLRun ApxMLMakeSimple(uint32_t kind, ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong);
ApxMLRun ApxMLMakeNetwork(uint32_t kind, ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong);
ApxMLRun ApxMLMakeProgram(ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong);
ApxMLRun ApxMLMakeCustom(ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong);
NSDictionary<NSString *, id> *ApxMLOwnParameters(ApxPB m, uint32_t field);  // of a layer or model of the app's own
Class ApxMLOwnClass(ApxPB m, Protocol *p, ApxMLAbout *about, MLModelError code, NSString **wrong);
// The outputs of a classifier with these probabilities, one for each label.
ApxMLFeatures *ApxMLClassified(MLModelDescription *d, NSArray *labels, const double *p);
MLFeatureValue *ApxMLOut(MLFeatureDescription *f, const double *v, NSInteger n);  // as the description wants it

// UNDOCUMENTED: after how many rounds of all its loops together a prediction is taken to have no end. A million; tests set fewer in
// APKSIM_COREML_ROUNDS, as emulation takes minutes for that many.
int ApxMLMostRounds(void);

// ---- States of programs ----
extern NSString *const kApxMLStates;  // among the features: an ApxMLStates
@class ApxMLHeld;
@interface ApxMLStates : NSObject {
@public
  NSMutableDictionary<NSString *, ApxMLHeld *> *all;
}
@end
@interface MLModelDescription (ApxStates)
- (ApxMLHeld *)_apxHeld:(NSString *)name why:(NSString **)why;  // a new one, of zeros
- (void)_apxCopy:(ApxMLStates *)states name:(NSString *)name array:(MLMultiArray *)a back:(BOOL)back;
@end

// ---- Models in memory ----
@interface MLModel () <MLWritable>
- (instancetype)initApx:(NSData *)data files:(NSURL *)folder configuration:(MLModelConfiguration *)configuration about:(ApxMLAbout *)about error:(NSError **)error;
@end
@interface MLModelAsset ()
- (NSData *)_apxData;  // its message
- (MLModel *)_apxModel:(MLModelConfiguration *)c checking:(BOOL)checking error:(NSError **)error;
@end
NSData *ApxMLCompiled(NSURL *url, NSError **error);  // the message of a compiled model
#endif
