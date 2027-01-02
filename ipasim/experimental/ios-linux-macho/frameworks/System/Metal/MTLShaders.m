// Libraries, functions, pipelines, argument encoders and what is told about them (reflection), over gpu_msl.c and gpu_run.c.
#import "Metal_Private.h"
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"  // the protocol of the device is implemented in two files
#include <stdlib.h>
#include <string.h>

// ---- What types are called ----
static MTLDataType data_type(const MtType *t) {
  static const uint8_t first[] = {[MT_BOOL] = MTLDataTypeBool, [MT_CHAR] = MTLDataTypeChar, [MT_UCHAR] = MTLDataTypeUChar, [MT_SHORT] = MTLDataTypeShort, [MT_USHORT] = MTLDataTypeUShort, [MT_INT] = MTLDataTypeInt,
                                  [MT_UINT] = MTLDataTypeUInt, [MT_LONG] = MTLDataTypeLong, [MT_ULONG] = MTLDataTypeULong, [MT_HALF] = MTLDataTypeHalf, [MT_FLOAT] = MTLDataTypeFloat};
  switch (t->kind) {
    case MT_VOID: return MTLDataTypeNone;
    case MT_VECTOR: return first[t->of->kind] + t->n - 1;
    case MT_MATRIX: return (t->of->kind == MT_HALF ? MTLDataTypeHalf2x2 : MTLDataTypeFloat2x2) + (t->n - 2) * 3 + t->rows - 2;
    case MT_ARRAY: return MTLDataTypeArray;
    case MT_STRUCT: return MTLDataTypeStruct;
    case MT_POINTER: return MTLDataTypePointer;
    case MT_TEXTURE: return MTLDataTypeTexture;
    case MT_SAMPLER: return MTLDataTypeSampler;
    case MT_ATOMIC: return data_type(t->of);
    default: return first[t->kind];
  }
}
static void size_of(MTLDataType t, NSUInteger *size, NSUInteger *align) {  // of what an argument descriptor or a constant names
  NSUInteger each = 0, n = 1, columns = 1;
#define RUN(from, count, bytes) if (t >= from && t < from + count) { each = bytes; n = t - from + 1; }
  RUN(MTLDataTypeFloat, 4, 4) RUN(MTLDataTypeHalf, 4, 2) RUN(MTLDataTypeInt, 4, 4) RUN(MTLDataTypeUInt, 4, 4) RUN(MTLDataTypeShort, 4, 2) RUN(MTLDataTypeUShort, 4, 2)
  RUN(MTLDataTypeChar, 4, 1) RUN(MTLDataTypeUChar, 4, 1) RUN(MTLDataTypeBool, 4, 1) RUN(MTLDataTypeLong, 4, 8) RUN(MTLDataTypeULong, 4, 8)
  if (t >= MTLDataTypeFloat2x2 && t <= MTLDataTypeFloat4x4) each = 4, columns = (t - MTLDataTypeFloat2x2) / 3 + 2, n = (t - MTLDataTypeFloat2x2) % 3 + 2;
  if (t >= MTLDataTypeHalf2x2 && t <= MTLDataTypeHalf4x4) each = 2, columns = (t - MTLDataTypeHalf2x2) / 3 + 2, n = (t - MTLDataTypeHalf2x2) % 3 + 2;
  if (t == MTLDataTypePointer || t == MTLDataTypeTexture || t == MTLDataTypeSampler || t == MTLDataTypeRenderPipeline || t == MTLDataTypeComputePipeline || t == MTLDataTypeIndirectCommandBuffer) each = 8;
  if (n == 3) n = 4;
  *align = each * n;
  *size = each * n * columns;
}
static MTLBindingAccess access_of(const MtType *t) {
  if (t->kind == MT_TEXTURE) return t->access == 2 ? MTLBindingAccessWriteOnly : t->access == 3 ? MTLBindingAccessReadWrite : MTLBindingAccessReadOnly;
  return t->kind == MT_POINTER && t->space == 1 && !(t->of && t->of->constant) ? MTLBindingAccessReadWrite : MTLBindingAccessReadOnly;
}

// ---- Reflection ----
// The descriptions live in the library that they come from.
#define OVER(name, base) @interface name () { @package const MtType *_t; ApxLibrary *_keeps; } @end
OVER(MTLStructType, MTLType) OVER(MTLArrayType, MTLType) OVER(MTLPointerType, MTLType) OVER(MTLTextureReferenceType, MTLType)
@interface MTLType () { @package MTLDataType _type; } @end
static id described(Class kind, const MtType *t, ApxLibrary *keeps, MtKind wanted) {
  if (!t || t->kind != wanted) return nil;
  MTLType *o = [kind new];
  o->_type = data_type(t);
#define SET(c) if (kind == c.class) ((c *)o)->_t = t, ((c *)o)->_keeps = keeps;
  SET(MTLStructType) SET(MTLArrayType) SET(MTLPointerType) SET(MTLTextureReferenceType)
  return o;
}
#define A_STRUCT(t) described(MTLStructType.class, t, _keeps, MT_STRUCT)
#define AN_ARRAY(t) described(MTLArrayType.class, t, _keeps, MT_ARRAY)
#define A_POINTER(t) described(MTLPointerType.class, t, _keeps, MT_POINTER)
#define A_TEXTURE(t) described(MTLTextureReferenceType.class, t, _keeps, MT_TEXTURE)
@implementation MTLType
- (MTLDataType)dataType { return _type; }
@end
@interface MTLStructMember () { @package const MtMember *_m; NSUInteger _index; ApxLibrary *_keeps; } @end
@implementation MTLStructMember
- (NSString *)name { return ApxText(_m->name); }
- (MTLDataType)dataType { return data_type(_m->type); }
- (NSUInteger)offset { return _m->offset; }
- (NSUInteger)argumentIndex { return _index; }
- (MTLArrayType *)arrayType { return AN_ARRAY(_m->type); }
- (MTLStructType *)structType { return A_STRUCT(_m->type); }
- (MTLPointerType *)pointerType { return A_POINTER(_m->type); }
- (MTLTextureReferenceType *)textureReferenceType { return A_TEXTURE(_m->type); }
@end
@implementation MTLStructType
- (NSArray<MTLStructMember *> *)members {
  NSMutableArray *all = [NSMutableArray new];
  NSUInteger next = 0;
  for (int k = 0; k < _t->nmembers; k++) {
    MTLStructMember *m = [MTLStructMember new];
    m->_m = &_t->members[k], m->_keeps = _keeps;
    if (!strcmp(m->_m->role, "id") && m->_m->index >= 0) next = (NSUInteger)m->_m->index;
    m->_index = next++;
    [all addObject:m];
  }
  return all;
}
- (MTLStructMember *)memberByName:(NSString *)name {
  for (MTLStructMember *m in self.members) if ([m.name isEqualToString:name]) return m;
  return nil;
}
@end
@implementation MTLArrayType
- (NSUInteger)arrayLength { return _t->count; }
- (MTLDataType)elementType { return data_type(_t->of); }
- (NSUInteger)stride { return _t->of->size; }
- (NSUInteger)argumentIndexStride { return 1; }
- (MTLArrayType *)elementArrayType { return AN_ARRAY(_t->of); }
- (MTLStructType *)elementStructType { return A_STRUCT(_t->of); }
- (MTLPointerType *)elementPointerType { return A_POINTER(_t->of); }
- (MTLTextureReferenceType *)elementTextureReferenceType { return A_TEXTURE(_t->of); }
@end
static BOOL holds_handles(const MtType *t) {
  if (t->kind == MT_TEXTURE || t->kind == MT_SAMPLER || t->kind == MT_POINTER) return YES;
  if (t->kind == MT_ARRAY) return holds_handles(t->of);
  for (int k = 0; t->kind == MT_STRUCT && k < t->nmembers; k++) if (holds_handles(t->members[k].type)) return YES;
  return NO;
}
@implementation MTLPointerType
- (NSUInteger)alignment { return _t->of->align; }
- (NSUInteger)dataSize { return _t->of->size; }
- (MTLDataType)elementType { return data_type(_t->of); }
- (MTLBindingAccess)access { return access_of(_t); }
- (BOOL)elementIsArgumentBuffer { return holds_handles(_t->of); }
- (MTLArrayType *)elementArrayType { return AN_ARRAY(_t->of); }
- (MTLStructType *)elementStructType { return A_STRUCT(_t->of); }
@end
@implementation MTLTextureReferenceType
- (MTLTextureType)textureType { return (MTLTextureType)_t->dims; }
- (MTLDataType)textureDataType { return data_type(_t->of); }
- (MTLBindingAccess)access { return access_of(_t); }
- (BOOL)isDepthTexture { return _t->depth; }
@end

@interface MTLArgument () { @package const MtMember *_m; const MtType *_t; ApxLibrary *_keeps; } @end
@interface ApxBinding : MTLArgument <MTLBufferBinding, MTLTextureBinding, MTLThreadgroupBinding>  // the same under its newer names
@end
static BOOL is_kind(const MtMember *m, const char *role) { return !strcmp(m->role, role); }
@implementation MTLArgument  // _t: what a buffer is made of, or the texture
- (NSString *)name { return ApxText(_m->name); }
- (BOOL)isActive { return YES; }
- (NSUInteger)index { return (NSUInteger)_m->index; }
- (MTLArgumentType)type {
  if (is_kind(_m, "texture")) return MTLArgumentTypeTexture;
  if (is_kind(_m, "sampler")) return MTLArgumentTypeSampler;
  return is_kind(_m, "threadgroup") || (_m->type->kind == MT_POINTER && _m->type->space == 3) ? MTLArgumentTypeThreadgroupMemory : MTLArgumentTypeBuffer;
}
- (MTLBindingAccess)access { return access_of(_t->kind == MT_TEXTURE ? _t : _m->type); }
- (NSUInteger)bufferAlignment { return _t->align; }
- (NSUInteger)bufferDataSize { return _t->size; }
- (MTLDataType)bufferDataType { return data_type(_t); }
- (MTLStructType *)bufferStructType { return A_STRUCT(_t); }
- (MTLPointerType *)bufferPointerType { return A_POINTER(_m->type); }
- (MTLDataType)textureDataType { return _t->kind == MT_TEXTURE ? data_type(_t->of) : MTLDataTypeNone; }
- (MTLTextureType)textureType { return (MTLTextureType)_t->dims; }
- (BOOL)isDepthTexture { return _t->depth; }
- (NSUInteger)arrayLength { return _m->type->kind == MT_ARRAY ? _m->type->count : 1; }
- (NSUInteger)threadgroupMemoryAlignment { return _t->align; }
- (NSUInteger)threadgroupMemoryDataSize { return _t->size; }
@end
@implementation ApxBinding
- (MTLBindingType)type { return (MTLBindingType)[super type]; }
- (BOOL)isUsed { return YES; }
- (BOOL)isArgument { return YES; }
@end
static NSArray *arguments(ApxFunction *f, Class kind) {
  if (!f) return nil;
  NSMutableArray *all = [NSMutableArray new];
  for (int k = 0; k < f->_info->narguments; k++) {
    const MtMember *m = &f->_info->arguments[k];
    MTLArgument *a = [kind new];
    a->_m = m, a->_keeps = f->_library;
    a->_t = m->type->kind == MT_POINTER || m->type->kind == MT_ARRAY ? m->type->of : m->type;
    [all addObject:a];
  }
  return all;
}
@interface MTLRenderPipelineReflection () { @package ApxFunction *_vertex, *_fragment; } @end
@implementation MTLRenderPipelineReflection
- (NSArray<id<MTLBinding>> *)vertexBindings { return arguments(_vertex, ApxBinding.class) ?: @[]; }
- (NSArray<id<MTLBinding>> *)fragmentBindings { return arguments(_fragment, ApxBinding.class) ?: @[]; }
- (NSArray<id<MTLBinding>> *)meshBindings { return @[]; }
- (NSArray<id<MTLBinding>> *)objectBindings { return @[]; }
- (NSArray<id<MTLBinding>> *)tileBindings { return @[]; }
- (NSArray<MTLArgument *> *)vertexArguments { return arguments(_vertex, MTLArgument.class); }
- (NSArray<MTLArgument *> *)fragmentArguments { return arguments(_fragment, MTLArgument.class); }
- (NSArray<MTLArgument *> *)tileArguments { return nil; }
@end
@interface MTLComputePipelineReflection () { @package ApxFunction *_function; } @end
@implementation MTLComputePipelineReflection
- (NSArray<MTLArgument *> *)arguments { return arguments(_function, MTLArgument.class); }
- (NSArray<id<MTLBinding>> *)bindings { return arguments(_function, ApxBinding.class); }
@end
@interface MTLVertexAttribute () { @package const MtMember *_m; ApxLibrary *_keeps; } @end
@interface MTLAttribute () { @package const MtMember *_m; ApxLibrary *_keeps; } @end
#define ATTRIBUTE(name_) \
  @implementation name_ \
  - (NSString *)name { return ApxText(_m->name); } \
  - (NSUInteger)attributeIndex { return (NSUInteger)_m->index; } \
  - (MTLDataType)attributeType { return data_type(_m->type); } \
  - (BOOL)isActive { return YES; } \
  - (BOOL)isPatchData { return NO; } \
  @end
ATTRIBUTE(MTLVertexAttribute)
ATTRIBUTE(MTLAttribute)
@interface MTLFunctionConstant () { @package const MtConstant *_c; ApxLibrary *_keeps; } @end
@implementation MTLFunctionConstant
- (NSString *)name { return ApxText(_c->name); }
- (MTLDataType)type { return data_type(_c->type); }
- (NSUInteger)index { return (NSUInteger)_c->index; }
- (BOOL)required { return _c->required; }
@end
@implementation MTLArchitecture  // GUESS: a name that no device has, so that nobody takes it for one
- (NSString *)name { return @"apksim"; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- Constants of functions ----
@interface MTLFunctionConstantValues () { @package NSMutableDictionary<id, NSData *> *_values; } @end
@implementation MTLFunctionConstantValues
- (instancetype)init { if ((self = [super init])) _values = [NSMutableDictionary new]; return self; }
- (id)copyWithZone:(NSZone *)zone { MTLFunctionConstantValues *v = [MTLFunctionConstantValues new]; [v->_values addEntriesFromDictionary:_values]; return v; }
- (void)_apxDescribes {}
- (NSUInteger)_apxSet:(const void *)value type:(MTLDataType)type key:(id)key {
  NSUInteger size, align;
  size_of(type, &size, &align);
  if (!size || size > 32) ApxMetalMisuse([NSString stringWithFormat:@"MTLFunctionConstantValues: a constant cannot be of the type %lu", type]);
  NSUInteger n = type >= MTLDataTypeBool && type <= MTLDataTypeBool4 ? type - MTLDataTypeBool + 1 : 0, each = align;
  // One 32-bit value for each scalar, extended as its type says.
  uint32_t bits[8] = {0};
  const uint8_t *p = value;
#define EACH(from, count, c, expr) if (type >= from && type < from + count) for (NSUInteger k = 0; k <= type - from; k++) { c x; memcpy(&x, p + k * sizeof x, sizeof x); bits[k] = expr; }
  EACH(MTLDataTypeFloat, 4, uint32_t, x) EACH(MTLDataTypeInt, 4, uint32_t, x) EACH(MTLDataTypeUInt, 4, uint32_t, x) EACH(MTLDataTypeShort, 4, int16_t, (uint32_t)(int32_t)x) EACH(MTLDataTypeUShort, 4, uint16_t, x)
  EACH(MTLDataTypeChar, 4, int8_t, (uint32_t)(int32_t)x) EACH(MTLDataTypeUChar, 4, uint8_t, x)
  if (type >= MTLDataTypeHalf && type <= MTLDataTypeHalf4) for (NSUInteger k = 0; k <= type - MTLDataTypeHalf; k++) { uint16_t h; memcpy(&h, p + k * 2, 2); float f = apxg_half_to_float(h); memcpy(&bits[k], &f, 4); }
  if (n) for (NSUInteger k = 0; k < n; k++) bits[k] = p[k] != 0;
  if (type == MTLDataTypeLong || type == MTLDataTypeULong) memcpy(bits, p, 8);
  _values[key] = [NSData dataWithBytes:bits length:16];
  return each;
}
- (void)setConstantValue:(const void *)value type:(MTLDataType)type atIndex:(NSUInteger)i { [self _apxSet:value type:type key:@(i)]; }
- (void)setConstantValue:(const void *)value type:(MTLDataType)type withName:(NSString *)name { [self _apxSet:value type:type key:[name copy]]; }
- (void)setConstantValues:(const void *)values type:(MTLDataType)type withRange:(NSRange)r {
  NSUInteger size, align;
  size_of(type, &size, &align);
  for (NSUInteger k = 0; k < r.length; k++) [self setConstantValue:(const uint8_t *)values + k * size type:type atIndex:r.location + k];
}
- (void)reset { [_values removeAllObjects]; }
@end

// ---- Libraries and functions ----
@implementation ApxLibrary
@synthesize label = _label;
- (instancetype)initWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error {
  if (!(self = [super init])) return nil;
  NSMutableArray<NSString *> *texts = [NSMutableArray new];
  [options.preprocessorMacros enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSObject *value, BOOL *stop) { [texts addObject:name]; [texts addObject:value.description]; }];
  const char **macros = calloc(texts.count + 1, sizeof *macros);
  for (NSUInteger k = 0; k < texts.count; k++) macros[k] = texts[k].UTF8String;
  char *why = NULL;
  _l = apxm_compile(source.UTF8String ?: "", macros, (int)texts.count / 2, &why);
  free(macros);
  if (_l) return self;
  NSString *text = ApxText(why);
  free(why);
  // What an app sees as an error of its own may be something that is missing here: both go to the log.
  apx_gap([@"Metal: shader source that does not compile here: " stringByAppendingString:text].UTF8String);
  if (error) *error = ApxMetalError(MTLLibraryErrorDomain, MTLLibraryErrorCompileFailure, text);
  return nil;
}
- (instancetype)initWithCompiled:(NSData *)data name:(NSString *)name error:(NSError **)error {
  if (!(self = [super init])) return nil;
  char *why = NULL;
  _air = apxa_open(data.bytes, data.length, &why);
  if (_air) return self;
  NSString *text = ApxText(why);
  free(why);
  apx_gap([NSString stringWithFormat:@"Metal: the library %@ cannot be read: %@", name, text].UTF8String);
  if (error) *error = ApxMetalError(MTLLibraryErrorDomain, MTLLibraryErrorInternal, text);
  return nil;
}
- (void)dealloc { if (_l) apxm_release(_l); apxa_release(_air); }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (MTLLibraryType)type { return MTLLibraryTypeExecutable; }
- (NSArray<NSString *> *)functionNames {
  NSMutableArray *names = [NSMutableArray new];
  const MtFunction *all;
  for (int k = 0; _air && k < apxa_functions(_air); k++) [names addObject:ApxText(apxa_name(_air, k))];
  if (_l) for (int k = 0, n = apxm_functions(_l, &all); k < n; k++) [names addObject:ApxText(all[k].name)];
  return names;
}
- (id<MTLFunction>)_apxFunction:(NSString *)name values:(MTLFunctionConstantValues *)values error:(NSError **)error {
  const MtFunction *all, *f = NULL;
  BOOL there = NO;
  char *why = NULL;
  for (int k = 0; _air && k < apxa_functions(_air); k++) there |= [name isEqualToString:ApxText(apxa_name(_air, k))];
  if (there) f = apxa_function(_air, name.UTF8String, &why);
  if (_l) for (int k = 0, n = apxm_functions(_l, &all); k < n; k++) if ([name isEqualToString:ApxText(all[k].name)]) f = &all[k];
  if (!f && !there) {
    if (error) *error = ApxMetalError(MTLLibraryErrorDomain, MTLLibraryErrorFunctionNotFound, [NSString stringWithFormat:@"There is no function named %@.", name]);
    return nil;
  }
  NSDictionary<id, NSData *> *given = values ? values->_values : nil;
  MtValue *v = calloc(given.count + 1, sizeof *v);
  __block int n = 0;
  [given enumerateKeysAndObjectsUsingBlock:^(id key, NSData *bits, BOOL *stop) {
    if ([key isKindOfClass:NSString.class]) v[n].name = [key UTF8String], v[n].index = -1; else v[n].index = [key intValue];
    memcpy(v[n++].bits, bits.bytes, 16);
  }];
  GxProgram *p = !f ? NULL : _air ? apxa_program(_air, f->name, v, n, &why) : apxm_program(_l, f->name, v, n, &why);
  free(v);
  if (!p) {
    NSString *text = ApxText(why);
    free(why);
    apx_gap([NSString stringWithFormat:@"Metal: the shader %@ cannot be run: %@", name, text].UTF8String);
    if (error) *error = ApxMetalError(MTLLibraryErrorDomain, MTLLibraryErrorCompileFailure, text);
    return nil;
  }
  ApxFunction *o = [ApxFunction new];
  o->_library = self, o->_program = p, o->_info = f;
  return o;
}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name { return [self _apxFunction:name values:nil error:NULL]; }
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)values error:(NSError **)error { return [self _apxFunction:name values:values error:error]; }
- (void)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)values completionHandler:(void (^)(id<MTLFunction>, NSError *))done {
  MTLFunctionConstantValues *own = [values copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ NSError *e = nil; id f = [self _apxFunction:name values:own error:&e]; done(f, e); });
}
- (id<MTLFunction>)newFunctionWithDescriptor:(MTLFunctionDescriptor *)d error:(NSError **)error {
  ApxFunction *f = (ApxFunction *)[self _apxFunction:d.name values:d.constantValues error:error];
  if (f && d.specializedName) f->_name = [d.specializedName copy];
  return f;
}
- (void)newFunctionWithDescriptor:(MTLFunctionDescriptor *)d completionHandler:(void (^)(id<MTLFunction>, NSError *))done {
  MTLFunctionDescriptor *own = [d copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ NSError *e = nil; id f = [self newFunctionWithDescriptor:own error:&e]; done(f, e); });
}
@end
@implementation ApxFunction
@synthesize label = _label;
- (void)dealloc { if (_program) { apxg_forget(_program); apxg_program_free(_program); } }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (MTLFunctionType)functionType { return (MTLFunctionType)_info->stage; }
- (NSString *)name { return _name ?: ApxText(_info->name); }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> name = %@", self.class, self, self.name]; }
- (MTLFunctionOptions)options { return MTLFunctionOptionNone; }
- (MTLPatchType)patchType { return MTLPatchTypeNone; }
- (NSInteger)patchControlPointCount { return -1; }
- (NSArray<MTLVertexAttribute *> *)vertexAttributes {
  if (_info->stage != MTLFunctionTypeVertex) return nil;
  NSMutableArray *all = [NSMutableArray new];
  for (int k = 0; k < _info->ninputs; k++) { MTLVertexAttribute *a = [MTLVertexAttribute new]; a->_m = &_info->inputs[k], a->_keeps = _library; [all addObject:a]; }
  return all;
}
- (NSArray<MTLAttribute *> *)stageInputAttributes {
  if (_info->stage == MTLFunctionTypeFragment) return nil;
  NSMutableArray *all = [NSMutableArray new];
  for (int k = 0; k < _info->ninputs; k++) { MTLAttribute *a = [MTLAttribute new]; a->_m = &_info->inputs[k], a->_keeps = _library; [all addObject:a]; }
  return all;
}
- (NSDictionary<NSString *, MTLFunctionConstant *> *)functionConstantsDictionary {  // of the whole library: which of them a function uses is not told apart
  NSMutableDictionary *all = [NSMutableDictionary new];
  const MtConstant *c;
  for (int k = 0, n = _library->_air ? apxa_constants(_library->_air, _info->name, &c) : apxm_constants(_library->_l, &c); k < n; k++) { MTLFunctionConstant *o = [MTLFunctionConstant new]; o->_c = &c[k], o->_keeps = _library; all[o.name] = o; }
  return all;
}
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)i {
  for (int k = 0; k < _info->narguments; k++) {
    const MtMember *m = &_info->arguments[k];
    if (is_kind(m, "buffer") && (NSUInteger)m->index == i && m->type->kind == MT_POINTER && m->type->of->kind == MT_STRUCT) return ApxArgumentEncoderFor(m->type->of, _library);
  }
  ApxMetalMisuse([NSString stringWithFormat:@"newArgumentEncoderWithBufferIndex: the function %@ has no argument buffer at %lu", self.name, i]);
}
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)i reflection:(MTLAutoreleasedArgument *)reflection {
  id<MTLArgumentEncoder> e = [self newArgumentEncoderWithBufferIndex:i];
  if (reflection) for (MTLArgument *a in arguments(self, MTLArgument.class)) if (a.type == MTLArgumentTypeBuffer && a.index == i) *reflection = a;
  return e;
}
@end

// ---- Argument buffers ----
// They lie in memory as the struct does in the language: a pointer is an address, a texture and a sampler are numbers of eight bytes.
// UNDOCUMENTED on a device; an app fills them through an encoder, or by gpuAddress and gpuResourceID, and both fit this.
typedef struct { NSUInteger index, offset; MTLDataType type; const MtType *inner; } Slot;
@interface ApxArgumentEncoder : NSObject <MTLArgumentEncoder> { @package Slot *_slots; int _n; NSUInteger _size, _align; ApxLibrary *_keeps; ApxBuffer *_buffer; NSUInteger _offset; }
@end
static void slot(ApxArgumentEncoder *e, NSUInteger index, NSUInteger offset, MTLDataType type, const MtType *inner) {
  e->_slots = realloc(e->_slots, sizeof(Slot) * (size_t)(e->_n + 1));
  e->_slots[e->_n++] = (Slot){index, offset, type, inner};
}
static void slots_of(ApxArgumentEncoder *e, const MtType *t, NSUInteger offset, NSUInteger *next) {
  if (t->kind == MT_STRUCT) for (int k = 0; k < t->nmembers; k++) {
    if (!strcmp(t->members[k].role, "id") && t->members[k].index >= 0) *next = (NSUInteger)t->members[k].index;
    slots_of(e, t->members[k].type, offset + t->members[k].offset, next);
  } else if (t->kind == MT_ARRAY) for (uint32_t k = 0; k < t->count; k++) slots_of(e, t->of, offset + k * t->of->size, next);
  else slot(e, (*next)++, offset, data_type(t), t->kind == MT_POINTER ? t->of : NULL);
}
id<MTLArgumentEncoder> ApxArgumentEncoderFor(const MtType *t, ApxLibrary *whose) {
  ApxArgumentEncoder *e = [ApxArgumentEncoder new];
  e->_keeps = whose;
  NSUInteger next = 0;
  slots_of(e, t, 0, &next);
  e->_size = t->size, e->_align = t->align;
  return e;
}
@implementation ApxArgumentEncoder
@synthesize label = _label;
- (void)dealloc { free(_slots); }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSUInteger)encodedLength { return _size; }
- (NSUInteger)alignment { return MAX(_align, 8ul); }
- (void)setArgumentBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset {
  if (b && offset + _size > b.length) ApxMetalMisuse(@"MTLArgumentEncoder: the argument buffer is too short");
  _buffer = (ApxBuffer *)b, _offset = offset;
}
- (void)setArgumentBuffer:(id<MTLBuffer>)b startOffset:(NSUInteger)start arrayElement:(NSUInteger)i { [self setArgumentBuffer:b offset:start + i * _size]; }
- (uint8_t *)_apxAt:(NSUInteger)index type:(MTLDataType)type slot:(Slot **)out {
  if (!_buffer) ApxMetalMisuse(@"MTLArgumentEncoder: there is no argument buffer to write to");
  for (int k = 0; k < _n; k++) if (_slots[k].index == index && (type == MTLDataTypeNone || _slots[k].type == type)) { if (out) *out = &_slots[k]; return _buffer->_bytes + _offset + _slots[k].offset; }
  ApxMetalMisuse([NSString stringWithFormat:@"MTLArgumentEncoder: there is no such argument at index %lu", index]);
}
static void put(uint8_t *at, uint64_t v) { memcpy(at, &v, 8); }
- (void)setBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset atIndex:(NSUInteger)i { put([self _apxAt:i type:MTLDataTypePointer slot:NULL], b ? b.gpuAddress + offset : 0); }
- (void)setTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i { put([self _apxAt:i type:MTLDataTypeTexture slot:NULL], t.gpuResourceID._impl); }
- (void)setSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i { put([self _apxAt:i type:MTLDataTypeSampler slot:NULL], s.gpuResourceID._impl); }
// No shader that the compiler takes can use these three: they only have their place.
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)p atIndex:(NSUInteger)i { put([self _apxAt:i type:MTLDataTypeRenderPipeline slot:NULL], p.gpuResourceID._impl); }
- (void)setComputePipelineState:(id<MTLComputePipelineState>)p atIndex:(NSUInteger)i { put([self _apxAt:i type:MTLDataTypeComputePipeline slot:NULL], p.gpuResourceID._impl); }
- (void)setIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)b atIndex:(NSUInteger)i { put([self _apxAt:i type:MTLDataTypeIndirectCommandBuffer slot:NULL], b.gpuResourceID._impl); }
- (void)setBuffers:(id<MTLBuffer> const[])b offsets:(const NSUInteger[])offsets withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setBuffer:b[k] offset:offsets[k] atIndex:r.location + k]; }
- (void)setTextures:(id<MTLTexture> const[])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTexture:t[k] atIndex:r.location + k]; }
- (void)setSamplerStates:(id<MTLSamplerState> const[])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setSamplerState:s[k] atIndex:r.location + k]; }
- (void)setRenderPipelineStates:(id<MTLRenderPipelineState> const[])p withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setRenderPipelineState:p[k] atIndex:r.location + k]; }
- (void)setComputePipelineStates:(id<MTLComputePipelineState> const[])p withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setComputePipelineState:p[k] atIndex:r.location + k]; }
- (void)setIndirectCommandBuffers:(id<MTLIndirectCommandBuffer> const[])b withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setIndirectCommandBuffer:b[k] atIndex:r.location + k]; }
- (void *)constantDataAtIndex:(NSUInteger)i { return [self _apxAt:i type:MTLDataTypeNone slot:NULL]; }
- (id<MTLArgumentEncoder>)newArgumentEncoderForBufferAtIndex:(NSUInteger)i {
  for (int k = 0; k < _n; k++) if (_slots[k].index == i && _slots[k].inner && _slots[k].inner->kind == MT_STRUCT) return ApxArgumentEncoderFor(_slots[k].inner, _keeps);
  return nil;
}
@end

// ---- Pipelines ----
@implementation ApxDepthStencil {
  NSString *_label;
}
static GxStencil stencil(MTLStencilDescriptor *d) {
  return (GxStencil){(uint8_t)d.stencilFailureOperation, (uint8_t)d.depthFailureOperation, (uint8_t)d.depthStencilPassOperation, (uint8_t)d.stencilCompareFunction, d.readMask, d.writeMask, 0};
}
static BOOL idle(GxStencil s) { return s.compare == MTLCompareFunctionAlways && !s.fail && !s.depth_fail && !s.pass; }
- (instancetype)initWithDescriptor:(MTLDepthStencilDescriptor *)d {
  if (!(self = [super init])) return nil;
  _label = [d.label copy];
  _draw.depth_compare = (uint8_t)d.depthCompareFunction, _draw.depth_write = d.depthWriteEnabled;
  _draw.front = stencil(d.frontFaceStencil), _draw.back = stencil(d.backFaceStencil);
  _draw.stencil_test = !idle(_draw.front) || !idle(_draw.back);
  return self;
}
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _label; }
@end
@implementation ApxRenderPipeline
- (void)dealloc { if (_link) apxg_link_free(_link); }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _label; }
- (NSUInteger)allocatedSize { return 0; }
- (MTLResourceID)gpuResourceID { return (MTLResourceID){_number}; }
- (BOOL)supportIndirectCommandBuffers { return _indirect; }
- (NSUInteger)maxTotalThreadsPerThreadgroup { return 0; }
@end
@implementation ApxComputePipeline
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _label; }
- (NSUInteger)allocatedSize { return 0; }
- (MTLResourceID)gpuResourceID { return (MTLResourceID){_number}; }
- (BOOL)supportIndirectCommandBuffers { return _indirect; }
- (NSUInteger)maxTotalThreadsPerThreadgroup { return _most; }
- (NSUInteger)threadExecutionWidth { return 32; }  // that of Apple's processors: apps make their groups of whole multiples of it
- (NSUInteger)staticThreadgroupMemoryLength { return (_function->_program->threadgroup_bytes + 15) & ~15u; }
@end

void ApxUsePipeline(GxDraw *d, const GxDraw *from) {
  d->vertex = from->vertex, d->fragment = from->fragment, d->link = from->link;
  memcpy(d->attributes, from->attributes, sizeof d->attributes);
  memcpy(d->layouts, from->layouts, sizeof d->layouts);
  memcpy(d->blend, from->blend, sizeof d->blend);
  d->alpha_to_coverage = from->alpha_to_coverage, d->alpha_to_one = from->alpha_to_one, d->rasterize = from->rasterize;
}
static BOOL refuse(NSError **error, NSString *text) {
  apx_gap([@"Metal: no pipeline: " stringByAppendingString:text].UTF8String);
  if (error) *error = ApxMetalError(@"AGXMetalSoftware", 3, text);  // GUESS: the domain is that of a device's driver, and each has its own
  return NO;
}
// Every [[attribute(n)]] that a stage reads has to be described.
static NSString *undescribed(ApxFunction *f, const GxAttribute *a) {
  for (int k = 0; k < f->_info->ninputs; k++) { int i = f->_info->inputs[k].index; if (is_kind(&f->_info->inputs[k], "attribute") && (i < 0 || i > 30 || !a[i].format)) return [NSString stringWithFormat:@"The attribute %@ (%d) of %@ is missing from the vertex descriptor.", ApxText(f->_info->inputs[k].name), i, f.name]; }
  return nil;
}
@implementation ApxDevice (Shaders)
static NSError *noSuch(void) { return ApxMetalError(MTLLibraryErrorDomain, MTLLibraryErrorFileNotFound, @"There is no library with that name."); }
// A library that Xcode compiled, or text: build.py puts the shaders of an app that is built here, without Apple's compiler, into default.metallib so.
static id<MTLLibrary> compiled(NSString *path, NSData *data, NSError **error) {
  if (data.length >= 4 && !memcmp(data.bytes, "MTLB", 4)) return [[ApxLibrary alloc] initWithCompiled:data name:path.lastPathComponent error:error];
  NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  if (text) return [[ApxLibrary alloc] initWithSource:text options:nil error:error];
  return [[ApxLibrary alloc] initWithCompiled:data name:path.lastPathComponent error:error];
}
- (id<MTLLibrary>)newDefaultLibrary { return [self newDefaultLibraryWithBundle:NSBundle.mainBundle error:NULL]; }
- (id<MTLLibrary>)newDefaultLibraryWithBundle:(NSBundle *)bundle error:(NSError **)error {
  NSString *path = [bundle pathForResource:@"default" ofType:@"metallib"];
  if (path) return compiled(path, [NSData dataWithContentsOfFile:path], error);
  if (error) *error = noSuch();
  return nil;
}
- (id<MTLLibrary>)newLibraryWithURL:(NSURL *)url error:(NSError **)error { return [self newLibraryWithFile:url.path error:error]; }
- (id<MTLLibrary>)newLibraryWithFile:(NSString *)path error:(NSError **)error {
  if ([NSFileManager.defaultManager fileExistsAtPath:path ?: @""]) return compiled(path, [NSData dataWithContentsOfFile:path], error);
  if (error) *error = noSuch();
  return nil;
}
- (id<MTLLibrary>)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error { return compiled(@"data", (NSData *)data, error); }
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error { return [[ApxLibrary alloc] initWithSource:source options:options error:error]; }
- (void)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options completionHandler:(MTLNewLibraryCompletionHandler)done {
  MTLCompileOptions *own = [options copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ NSError *e = nil; id l = [self newLibraryWithSource:source options:own error:&e]; done(l, e); });
}

- (id<MTLDepthStencilState>)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)d { return [[ApxDepthStencil alloc] initWithDescriptor:d]; }
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d error:(NSError **)error { return [self newRenderPipelineStateWithDescriptor:d options:0 reflection:NULL error:error]; }
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d options:(MTLPipelineOption)options reflection:(MTLAutoreleasedRenderPipelineReflection *)reflection
                                                             error:(NSError **)error {
  ApxFunction *v = (ApxFunction *)d.vertexFunction, *f = (ApxFunction *)d.fragmentFunction;
  if (!v) ApxMetalMisuse(@"MTLRenderPipelineDescriptor: vertexFunction must not be nil");
  if (v->_info->stage != MTLFunctionTypeVertex || (f && f->_info->stage != MTLFunctionTypeFragment)) ApxMetalMisuse(@"MTLRenderPipelineDescriptor: a function is of another stage");
  if (![self supportsTextureSampleCount:d.rasterSampleCount]) ApxMetalMisuse([NSString stringWithFormat:@"MTLRenderPipelineDescriptor: %lu samples are not supported", d.rasterSampleCount]);
  if ([ApxBinaryArchive misses:d options:options error:error]) return nil;
  ApxRenderPipeline *p = [ApxRenderPipeline new];
  p->_label = [d.label copy];
  p->_number = ApxNumber(), p->_indirect = d.supportIndirectCommandBuffers;
  p->_vertex = v, p->_fragment = d.rasterizationEnabled ? f : nil;
  GxDraw *g = &p->_draw;
  g->vertex = v->_program, g->fragment = p->_fragment ? f->_program : NULL;
  for (NSUInteger k = 0; k < 31 && d.vertexDescriptor; k++) {
    MTLVertexAttributeDescriptor *a = d.vertexDescriptor.attributes[k];
    MTLVertexBufferLayoutDescriptor *l = d.vertexDescriptor.layouts[k];
    g->attributes[k] = (GxAttribute){(uint8_t)a.format, (uint8_t)a.bufferIndex, (uint32_t)a.offset};
    g->layouts[k] = (GxLayout){(uint32_t)l.stride, (uint32_t)l.stepRate, (uint8_t)l.stepFunction};
    if (a.format && !apxg_attribute_size((int)a.format)) return refuse(error, [NSString stringWithFormat:@"The vertex format %lu is not supported.", a.format]), nil;
  }
  NSString *missing = undescribed(v, g->attributes);
  if (missing) return refuse(error, missing), nil;
  for (NSUInteger k = 0; k < 8; k++) {
    MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[k];
    const GxFormat *format = apxg_format((int)c.pixelFormat);
    if (c.pixelFormat && (!format || format->depth || format->stencil || format->block_w > 1)) return refuse(error, [NSString stringWithFormat:@"The pixel format %lu cannot be drawn to.", c.pixelFormat]), nil;
    if (c.blendingEnabled && format && format->cls != GX_FLOAT) return refuse(error, [NSString stringWithFormat:@"The pixel format %lu cannot be blended.", c.pixelFormat]), nil;
    g->blend[k] = (GxBlend){c.blendingEnabled, (uint8_t)c.writeMask, (uint8_t)c.rgbBlendOperation, (uint8_t)c.alphaBlendOperation, (uint8_t)c.sourceRGBBlendFactor, (uint8_t)c.sourceAlphaBlendFactor,
                            (uint8_t)c.destinationRGBBlendFactor, (uint8_t)c.destinationAlphaBlendFactor};
  }
  g->alpha_to_coverage = d.alphaToCoverageEnabled, g->alpha_to_one = d.alphaToOneEnabled, g->rasterize = d.rasterizationEnabled;
  g->samples = (int)d.rasterSampleCount;
  char *why = NULL;
  g->link = p->_link = apxg_link(g->vertex, g->fragment, &why);
  if (!g->link) { NSString *text = ApxText(why); free(why); return refuse(error, text), nil; }
  if (reflection) { MTLRenderPipelineReflection *r = [MTLRenderPipelineReflection new]; r->_vertex = v, r->_fragment = f; *reflection = r; }
  return p;
}
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d completionHandler:(MTLNewRenderPipelineStateCompletionHandler)done {
  [self newRenderPipelineStateWithDescriptor:d options:0 completionHandler:^(id<MTLRenderPipelineState> p, MTLRenderPipelineReflection *r, NSError *e) { done(p, e); }];
}
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d options:(MTLPipelineOption)options completionHandler:(MTLNewRenderPipelineStateWithReflectionCompletionHandler)done {
  MTLRenderPipelineDescriptor *own = [d copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ NSError *e = nil; MTLRenderPipelineReflection *r = nil; id p = [self newRenderPipelineStateWithDescriptor:own options:options reflection:&r error:&e]; done(p, r, e); });
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)d options:(MTLPipelineOption)options reflection:(MTLAutoreleasedComputePipelineReflection *)reflection
                                                               error:(NSError **)error {
  ApxFunction *f = (ApxFunction *)d.computeFunction;
  if (!f || f->_info->stage != MTLFunctionTypeKernel) ApxMetalMisuse(@"a compute pipeline needs a kernel function");
  if ([ApxBinaryArchive misses:d options:options error:error]) return nil;
  ApxComputePipeline *p = [ApxComputePipeline new];
  p->_label = [d.label copy];
  p->_number = ApxNumber(), p->_indirect = d.supportIndirectCommandBuffers;
  p->_function = f;
  p->_most = d.maxTotalThreadsPerThreadgroup ?: f->_info->total_threads ?: 512;
  p->_dispatch.program = f->_program;
  for (NSUInteger k = 0; k < 31 && d.stageInputDescriptor; k++) {
    MTLAttributeDescriptor *a = d.stageInputDescriptor.attributes[k];
    MTLBufferLayoutDescriptor *l = d.stageInputDescriptor.layouts[k];
    p->_dispatch.attributes[k] = (GxAttribute){(uint8_t)a.format, (uint8_t)a.bufferIndex, (uint32_t)a.offset};
    p->_dispatch.layouts[k] = (GxLayout){(uint32_t)l.stride, (uint32_t)l.stepRate, (uint8_t)l.stepFunction};
  }
  NSString *missing = undescribed(f, p->_dispatch.attributes);
  if (missing) return refuse(error, missing), nil;
  if (reflection) { MTLComputePipelineReflection *r = [MTLComputePipelineReflection new]; r->_function = f; *reflection = r; }
  return p;
}
static MTLComputePipelineDescriptor *of(id<MTLFunction> f) { MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new]; d.computeFunction = f; return d; }
- (void)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)d options:(MTLPipelineOption)options completionHandler:(MTLNewComputePipelineStateWithReflectionCompletionHandler)done {
  MTLComputePipelineDescriptor *own = [d copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ NSError *e = nil; MTLComputePipelineReflection *r = nil; id p = [self newComputePipelineStateWithDescriptor:own options:options reflection:&r error:&e]; done(p, r, e); });
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)f error:(NSError **)error { return [self newComputePipelineStateWithDescriptor:of(f) options:0 reflection:NULL error:error]; }
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)f options:(MTLPipelineOption)options reflection:(MTLAutoreleasedComputePipelineReflection *)reflection error:(NSError **)error {
  return [self newComputePipelineStateWithDescriptor:of(f) options:options reflection:reflection error:error];
}
- (void)newComputePipelineStateWithFunction:(id<MTLFunction>)f completionHandler:(MTLNewComputePipelineStateCompletionHandler)done {
  [self newComputePipelineStateWithDescriptor:of(f) options:0 completionHandler:^(id<MTLComputePipelineState> p, MTLComputePipelineReflection *r, NSError *e) { done(p, e); }];
}
- (void)newComputePipelineStateWithFunction:(id<MTLFunction>)f options:(MTLPipelineOption)options completionHandler:(MTLNewComputePipelineStateWithReflectionCompletionHandler)done {
  [self newComputePipelineStateWithDescriptor:of(f) options:options completionHandler:done];
}
- (id<MTLArgumentEncoder>)newArgumentEncoderWithArguments:(NSArray<MTLArgumentDescriptor *> *)all {
  ApxArgumentEncoder *e = [ApxArgumentEncoder new];
  e->_align = 1;
  for (MTLArgumentDescriptor *d in [all sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"index" ascending:YES]]]) {
    NSUInteger size, align;
    size_of(d.dataType, &size, &align);
    if (!size) ApxMetalMisuse([NSString stringWithFormat:@"newArgumentEncoderWithArguments: the type %lu cannot be in an argument buffer", d.dataType]);
    align = MAX(align, d.constantBlockAlignment);
    e->_size = (e->_size + align - 1) / align * align;
    e->_align = MAX(e->_align, align);
    for (NSUInteger k = 0; k < MAX(d.arrayLength, 1ul); k++, e->_size += size) slot(e, d.index + k, e->_size, d.dataType, NULL);
  }
  e->_size = (e->_size + e->_align - 1) / e->_align * e->_align;
  return e;
}
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferBinding:(id<MTLBufferBinding>)binding {
  const MtType *t = ((ApxBinding *)binding)->_t;
  if (t->kind != MT_STRUCT) ApxMetalMisuse(@"newArgumentEncoderWithBufferBinding: this is no argument buffer");
  return ApxArgumentEncoderFor(t, ((ApxBinding *)binding)->_keeps);
}
@end
