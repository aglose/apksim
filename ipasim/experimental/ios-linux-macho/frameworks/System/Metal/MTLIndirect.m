// Indirect command buffers: draws and dispatches that an app writes once and runs often. The processor writes them; shaders that do have types which the
// compiler refuses with a message. A command keeps what it was told and is read when it runs, so a change until then counts, as it does on a device.
#import "Metal_Private.h"
#include <string.h>

enum { NOTHING, DRAW, DRAW_INDEXED, GROUPS, THREADS };
enum { VERTEX, FRAGMENT, KERNEL };
@interface ApxIndirectCommand : NSObject <MTLIndirectRenderCommand, MTLIndirectComputeCommand> {
 @package
  MTLIndirectCommandBufferDescriptor *_shape;
  int _kind;
  id _pipeline;  // ApxRenderPipeline or ApxComputePipeline
  ApxBuffer *_buffers[3][31], *_indices;
  NSUInteger _offsets[3][31], _indexOffset;
  uint32_t _strides[31], _lengths[31];  // UINT32_MAX, 0: what the pipeline says
  ApxDepthStencil *_depth;
  float _bias[3];
  MTLDepthClipMode _clip;
  MTLCullMode _cull;
  MTLWinding _front;
  MTLTriangleFillMode _fill;
  MTLPrimitiveType _primitive;
  MTLIndexType _indexType;
  NSUInteger _start, _count, _instances, _baseInstance;
  NSInteger _baseVertex;
  MTLSize _size, _group;
  MTLOrigin _stageIn;
}
@end
@implementation ApxIndirectCommand
- (instancetype)initWithShape:(MTLIndirectCommandBufferDescriptor *)shape { if ((self = [super init])) _shape = shape, [self reset]; return self; }
- (void)_apxAllow:(MTLIndirectCommandType)type { if (!(_shape.commandTypes & type)) ApxMetalMisuse(@"a command of an indirect command buffer whose descriptor does not have it among its commandTypes"); }
- (void)_apxBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset at:(NSUInteger)i stage:(int)stage stride:(NSUInteger)stride {
  NSUInteger most = stage == VERTEX ? _shape.maxVertexBufferBindCount : stage == FRAGMENT ? _shape.maxFragmentBufferBindCount : _shape.maxKernelBufferBindCount;
  if (_shape.inheritBuffers) ApxMetalMisuse(@"a buffer for a command of an indirect command buffer that inherits its buffers");
  if (i >= MIN(most, 31ul)) ApxMetalMisuse([NSString stringWithFormat:@"a buffer at index %lu of an indirect command: its descriptor allows %lu", i, most]);
  if (b && offset > b.length) ApxMetalMisuse([NSString stringWithFormat:@"the offset %lu lies beyond the end of a buffer of %lu bytes", offset, b.length]);
  _buffers[stage][i] = (ApxBuffer *)b, _offsets[stage][i] = offset;
  if (stage != FRAGMENT) _strides[i] = stride == MTLAttributeStrideStatic ? UINT32_MAX : (uint32_t)stride;
}
- (void)_apxPipeline:(id)p can:(BOOL)can {
  if (_shape.inheritPipelineState) ApxMetalMisuse(@"a pipeline for a command of an indirect command buffer that inherits its pipeline");
  if (!can) ApxMetalMisuse(@"a pipeline that was made without supportIndirectCommandBuffers cannot be used by an indirect command buffer");
  _pipeline = p;
}
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)p { [self _apxPipeline:p can:p.supportIndirectCommandBuffers]; }
- (void)setComputePipelineState:(id<MTLComputePipelineState>)p { [self _apxPipeline:p can:p.supportIndirectCommandBuffers]; }
- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxBuffer:b offset:offset at:i stage:VERTEX stride:MTLAttributeStrideStatic]; }
- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self _apxBuffer:b offset:offset at:i stage:VERTEX stride:stride]; }
- (void)setFragmentBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxBuffer:b offset:offset at:i stage:FRAGMENT stride:MTLAttributeStrideStatic]; }
- (void)setKernelBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxBuffer:b offset:offset at:i stage:KERNEL stride:MTLAttributeStrideStatic]; }
- (void)setKernelBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self _apxBuffer:b offset:offset at:i stage:KERNEL stride:stride]; }
- (void)setDepthStencilState:(id<MTLDepthStencilState>)s { _depth = (ApxDepthStencil *)s; }
- (void)setDepthBias:(float)bias slopeScale:(float)slope clamp:(float)clamp { _bias[0] = bias, _bias[1] = slope, _bias[2] = clamp; }
- (void)setDepthClipMode:(MTLDepthClipMode)m { _clip = m; }
- (void)setCullMode:(MTLCullMode)m { _cull = m; }
- (void)setFrontFacingWinding:(MTLWinding)w { _front = w; }
- (void)setTriangleFillMode:(MTLTriangleFillMode)m { _fill = m; }
- (void)drawPrimitives:(MTLPrimitiveType)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count instanceCount:(NSUInteger)n baseInstance:(NSUInteger)base {
  [self _apxAllow:MTLIndirectCommandTypeDraw];
  _kind = DRAW, _primitive = type, _start = start, _count = count, _instances = n, _baseInstance = base, _baseVertex = 0, _indices = nil;
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)it indexBuffer:(id<MTLBuffer>)b indexBufferOffset:(NSUInteger)offset
                instanceCount:(NSUInteger)n baseVertex:(NSInteger)vertex baseInstance:(NSUInteger)base {
  [self _apxAllow:MTLIndirectCommandTypeDrawIndexed];
  if (!b) ApxMetalMisuse(@"drawIndexedPrimitives: there is no buffer of indices");
  _kind = DRAW_INDEXED, _primitive = type, _start = 0, _count = count, _instances = n, _baseInstance = base, _baseVertex = vertex;
  _indices = (ApxBuffer *)b, _indexOffset = offset, _indexType = it;
}
- (void)setThreadgroupMemoryLength:(NSUInteger)n atIndex:(NSUInteger)i {
  if (i >= 31 || n % 16) ApxMetalMisuse(@"setThreadgroupMemoryLength: an index below 31 and a multiple of 16 bytes are wanted");
  _lengths[i] = (uint32_t)n;
}
- (void)setStageInRegion:(MTLRegion)r { _stageIn = r.origin; }
- (void)concurrentDispatchThreadgroups:(MTLSize)n threadsPerThreadgroup:(MTLSize)group { [self _apxAllow:MTLIndirectCommandTypeConcurrentDispatch]; _kind = GROUPS, _size = n, _group = group; }
- (void)concurrentDispatchThreads:(MTLSize)n threadsPerThreadgroup:(MTLSize)group { [self _apxAllow:MTLIndirectCommandTypeConcurrentDispatchThreads]; _kind = THREADS, _size = n, _group = group; }
// Commands run one after the other: there is nothing to wait for.
- (void)setBarrier {}
- (void)clearBarrier {}
- (void)reset {
  _kind = NOTHING, _pipeline = nil, _indices = nil, _depth = nil, _clip = 0, _cull = 0, _front = MTLWindingClockwise, _fill = 0, _stageIn = (MTLOrigin){0, 0, 0};
  for (int s = 0; s < 3; s++) for (int k = 0; k < 31; k++) _buffers[s][k] = nil;
  memset(_bias, 0, sizeof _bias), memset(_strides, 0xff, sizeof _strides), memset(_lengths, 0, sizeof _lengths);
}
- (void)_apxTable:(GxTable *)t stage:(int)stage { for (int k = 0; k < 31; k++) t->buffers[k] = _buffers[stage][k] ? (uintptr_t)_buffers[stage][k]->_bytes + _offsets[stage][k] : 0; }
// After the layouts are those of the pipeline that runs: a stride that it leaves open is that of the command's buffer, or of the encoder's when that is taken.
- (void)_apxStrides:(GxLayout *)layouts from:(const GxLayout *)encoder {
  for (int k = 0; k < 31; k++) {
    if (_shape.inheritBuffers) { if (layouts[k].stride == UINT32_MAX) layouts[k].stride = encoder[k].stride; }
    else if (_strides[k] != UINT32_MAX) layouts[k].stride = _strides[k];
  }
}
- (const char *)_apxDraw:(const GxDraw *)base ready:(BOOL)ready {
  if (_kind == NOTHING) return NULL;
  if (_kind > DRAW_INDEXED) return "a dispatch of an indirect command buffer in a render pass";
  GxDraw d = *base;
  if (!_shape.inheritPipelineState) {
    ApxRenderPipeline *p = _pipeline;
    if (!p) return "an indirect draw without a pipeline";
    if (p->_draw.samples != base->samples && p->_draw.rasterize) return "an indirect draw whose pipeline is for another number of samples";
    ApxUsePipeline(&d, &p->_draw);
  } else if (!ready) return "an indirect draw without a pipeline";
  if (!_shape.inheritBuffers) {
    [self _apxTable:&d.vertex_table stage:VERTEX];
    [self _apxTable:&d.fragment_table stage:FRAGMENT];
  }
  [self _apxStrides:d.layouts from:base->layouts];
  if (!_shape.inheritDepthStencilState && _depth) {
    const GxDraw *s = &_depth->_draw;
    uint32_t front = d.front.reference, back = d.back.reference;
    d.depth_compare = s->depth_compare, d.depth_write = s->depth_write, d.stencil_test = s->stencil_test, d.front = s->front, d.back = s->back;
    d.front.reference = front, d.back.reference = back;
  }
  if (!_shape.inheritDepthBias) d.bias = _bias[0], d.bias_slope = _bias[1], d.bias_clamp = _bias[2];
  if (!_shape.inheritDepthClipMode) d.clamp_depth = _clip == MTLDepthClipModeClamp;
  if (!_shape.inheritCullMode) d.cull = (uint8_t)_cull;
  if (!_shape.inheritFrontFacingWinding) d.front_clockwise = _front == MTLWindingClockwise;
  if (!_shape.inheritTriangleFillMode) d.lines = _fill == MTLTriangleFillModeLines;
  d.primitive = (int)_primitive, d.start = (uint32_t)_start, d.count = (uint32_t)_count, d.instances = (uint32_t)_instances;
  d.base_instance = (uint32_t)_baseInstance, d.base_vertex = (int32_t)_baseVertex;
  if (_kind == DRAW_INDEXED) {
    NSUInteger each = _indexType == MTLIndexTypeUInt32 ? 4 : 2;
    if (_indexOffset > _indices->_length || _count > (_indices->_length - _indexOffset) / each) return "a draw takes indices from beyond the end of their buffer";
    d.indices = _indices->_bytes + _indexOffset, d.index_bytes = (int)each;
  }
  return d.count && d.instances ? apxg_draw(&d) : NULL;
}
- (const char *)_apxDispatch:(const GxDispatch *)base pipeline:(ApxComputePipeline *)inherited {
  if (_kind == NOTHING) return NULL;
  if (_kind < GROUPS) return "a draw of an indirect command buffer in a compute pass";
  GxDispatch d = *base;
  ApxComputePipeline *p = _shape.inheritPipelineState ? inherited : _pipeline;
  if (!p) return "an indirect dispatch without a pipeline";
  if (p != inherited) {
    d.program = p->_dispatch.program;
    memcpy(d.attributes, p->_dispatch.attributes, sizeof d.attributes);
    memcpy(d.layouts, p->_dispatch.layouts, sizeof d.layouts);
  }
  if (!_shape.inheritBuffers) [self _apxTable:&d.table stage:KERNEL];
  [self _apxStrides:d.layouts from:base->layouts];
  for (int k = 0; k < 31; k++) if (_lengths[k]) d.threadgroup_lengths[k] = _lengths[k];
  d.stage_in[0] = (uint32_t)_stageIn.x, d.stage_in[1] = (uint32_t)_stageIn.y, d.stage_in[2] = (uint32_t)_stageIn.z;
  const NSUInteger n[3] = {_size.width, _size.height, _size.depth}, g[3] = {_group.width, _group.height, _group.depth};
  if (!ApxGroupFits(_group, p->_most)) return "an indirect dispatch with a threadgroup of a size that its pipeline does not allow";
  if (!n[0] || !n[1] || !n[2]) return NULL;
  for (int k = 0; k < 3; k++) if (n[k] > UINT32_MAX / (_kind == THREADS ? 1 : g[k])) return "an indirect dispatch of more threads than there can be";
  for (int k = 0; k < 3; k++) {
    d.group[k] = (uint32_t)g[k];
    d.groups[k] = (uint32_t)(_kind == THREADS ? (n[k] + g[k] - 1) / g[k] : n[k]);
    d.grid[k] = (uint32_t)(_kind == THREADS ? n[k] : n[k] * g[k]);
  }
  return apxg_dispatch(&d);
}
@end

@implementation ApxIndirectBuffer {
  MTLIndirectCommandBufferDescriptor *_shape;
  NSMutableDictionary<NSNumber *, ApxIndirectCommand *> *_commands;  // those that somebody asked for
  uint64_t _handle;
}
- (instancetype)initWithDescriptor:(MTLIndirectCommandBufferDescriptor *)d count:(NSUInteger)count options:(MTLResourceOptions)options {
  if (!(self = [super init])) return nil;
  if (!count || count > 16384) ApxMetalMisuse(@"newIndirectCommandBufferWithDescriptor: there can be 1 to 16384 commands");
  _shape = [d copy], _count = count, _commands = [NSMutableDictionary new], _handle = ApxNumber();
  [self _apxOptions:options size:0 heap:nil offset:0];
  return self;
}
- (NSUInteger)size { return _count; }
- (MTLResourceID)gpuResourceID { return (MTLResourceID){_handle}; }
- (ApxIndirectCommand *)_apxAt:(NSUInteger)i make:(BOOL)make {
  if (i >= _count) ApxMetalMisuse([NSString stringWithFormat:@"command %lu of an indirect command buffer that has %lu", i, _count]);
  @synchronized (self) {
    ApxIndirectCommand *c = _commands[@(i)];
    if (!c && make) c = _commands[@(i)] = [[ApxIndirectCommand alloc] initWithShape:_shape];
    return c;
  }
}
- (id<MTLIndirectRenderCommand>)indirectRenderCommandAtIndex:(NSUInteger)i { return [self _apxAt:i make:YES]; }
- (id<MTLIndirectComputeCommand>)indirectComputeCommandAtIndex:(NSUInteger)i { return [self _apxAt:i make:YES]; }
- (void)_apxCheck:(NSRange)r { if (r.location > _count || r.length > _count - r.location) ApxMetalMisuse([NSString stringWithFormat:@"commands %lu to %lu of an indirect command buffer that has %lu", r.location, NSMaxRange(r), _count]); }
- (void)resetWithRange:(NSRange)r {
  [self _apxCheck:r];
  for (NSUInteger k = 0; k < r.length; k++) [[self _apxAt:r.location + k make:NO] reset];
}
- (void)_apxCopy:(NSRange)r to:(ApxIndirectBuffer *)other at:(NSUInteger)i {
  for (NSUInteger k = 0; k < r.length; k++) {
    ApxIndirectCommand *from = [self _apxAt:r.location + k make:NO], *to = [other _apxAt:i + k make:from != nil];
    if (!from) { [to reset]; continue; }
    if (from == to) continue;
    to->_kind = from->_kind, to->_pipeline = from->_pipeline, to->_indices = from->_indices, to->_indexOffset = from->_indexOffset, to->_depth = from->_depth;
    for (int s = 0; s < 3; s++) for (int q = 0; q < 31; q++) to->_buffers[s][q] = from->_buffers[s][q], to->_offsets[s][q] = from->_offsets[s][q];
    memcpy(to->_strides, from->_strides, sizeof to->_strides), memcpy(to->_lengths, from->_lengths, sizeof to->_lengths), memcpy(to->_bias, from->_bias, sizeof to->_bias);
    to->_clip = from->_clip, to->_cull = from->_cull, to->_front = from->_front, to->_fill = from->_fill, to->_primitive = from->_primitive, to->_indexType = from->_indexType;
    to->_start = from->_start, to->_count = from->_count, to->_instances = from->_instances, to->_baseInstance = from->_baseInstance, to->_baseVertex = from->_baseVertex;
    to->_size = from->_size, to->_group = from->_group, to->_stageIn = from->_stageIn;
  }
}
static const char *outside = "a range of commands reaches beyond the end of their indirect command buffer";
- (const char *)_apxDraw:(NSRange)r with:(const GxDraw *)d ready:(BOOL)ready {
  if (r.location > _count || r.length > _count - r.location) return outside;
  const char *why = NULL;
  for (NSUInteger k = 0; k < r.length && !why; k++) why = [[self _apxAt:r.location + k make:NO] _apxDraw:d ready:ready];
  return why;
}
- (const char *)_apxDispatch:(NSRange)r with:(const GxDispatch *)d pipeline:(ApxComputePipeline *)p {
  if (r.location > _count || r.length > _count - r.location) return outside;
  const char *why = NULL;
  for (NSUInteger k = 0; k < r.length && !why; k++) why = [[self _apxAt:r.location + k make:NO] _apxDispatch:d pipeline:p];
  return why;
}
@end
