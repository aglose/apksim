// Writes messages of Protocol Buffers: a field is its number and what it holds, a message its fields put together.
#import <CoreML/CoreML.h>
NSData *V(int field, int64_t number);
NSData *R(int field, double number);
NSData *F(int field, float number);
NSData *T(int field, NSString *text);
NSData *M(int field, NSArray<NSData *> *message);
NSData *Rs(int field, NSArray<NSNumber *> *doubles);
NSData *Fs(int field, NSArray<NSNumber *> *floats);
NSData *Is(int field, NSArray<NSNumber *> *integers);
NSData *B(int field, NSData *bytes);
// What the model takes and gives.
NSData *number(NSString *name);
NSData *whole(NSString *name);
NSData *text(NSString *name);
NSData *array(NSString *name, NSArray<NSNumber *> *shape);
NSData *dictionary(NSString *name, BOOL texts);
NSData *image(NSString *name, int width, int height, int space);
NSData *optional(NSString *number);  // a number that may be missing
// A Model of this kind, and it written, compiled and loaded.
NSData *model(int kind, NSArray<NSData *> *in, NSArray<NSData *> *out, NSString *predicted, NSString *chances, NSArray<NSData *> *message);
MLModel *loaded(NSData *model, NSError **error);
MLMultiArray *row(NSArray<NSNumber *> *numbers);
MLMultiArray *shaped(NSArray<NSNumber *> *shape, NSArray<NSNumber *> *numbers);
id<MLFeatureProvider> ask(MLModel *m, NSDictionary *in);  // nil and a FAIL line when it does not answer
BOOL near(MLMultiArray *a, NSArray<NSNumber *> *numbers);
