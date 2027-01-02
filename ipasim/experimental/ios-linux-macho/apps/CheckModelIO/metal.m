// MetalKit's meshes, descriptors and textures from those of Model I/O.
#import "Check.h"
#import <MetalKit/MetalKit.h>

void metal(void) {
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  NEED(device != nil);
  CHECK(MTKMetalVertexFormatFromModelIO(MDLVertexFormatFloat3) == MTLVertexFormatFloat3 && MTKModelIOVertexFormatFromMetal(MTLVertexFormatHalf2) == MDLVertexFormatHalf2);
  CHECK(MTKMetalVertexFormatFromModelIO(MDLVertexFormatUChar4Normalized) == MTLVertexFormatUChar4Normalized && MTKMetalVertexFormatFromModelIO(MDLVertexFormatInvalid) == MTLVertexFormatInvalid);
  BOOL both = YES;
  for (NSUInteger f = 1; f < 60; f++) { MDLVertexFormat m = MTKModelIOVertexFormatFromMetal(f); both &= m == MDLVertexFormatInvalid || MTKMetalVertexFormatFromModelIO(m) == f; }
  CHECK(both);
  MTLVertexDescriptor *d = [MTLVertexDescriptor vertexDescriptor];
  d.attributes[0].format = MTLVertexFormatFloat3, d.attributes[2].format = MTLVertexFormatFloat2, d.attributes[2].offset = 12, d.attributes[2].bufferIndex = 1, d.layouts[0].stride = 32, d.layouts[1].stride = 20;
  MDLVertexDescriptor *e = MTKModelIOVertexDescriptorFromMetal(d);
  NEED(e.attributes.count > 2);
  CHECK(e.attributes[0].format == MDLVertexFormatFloat3 && e.attributes[2].format == MDLVertexFormatFloat2 && e.attributes[2].offset == 12 && e.attributes[2].bufferIndex == 1 && e.layouts[1].stride == 20);
  e.attributes[0].name = MDLVertexAttributePosition, e.attributes[2].name = MDLVertexAttributeTextureCoordinate;
  NSError *error = nil;
  MTLVertexDescriptor *back = MTKMetalVertexDescriptorFromModelIOWithError(e, &error);
  CHECK(back && !error && back.attributes[2].format == MTLVertexFormatFloat2 && back.attributes[2].bufferIndex == 1 && back.layouts[0].stride == 32);

  MTKMeshBufferAllocator *a = [[MTKMeshBufferAllocator alloc] initWithDevice:device];
  CHECK(a.device == device);
  MDLMesh *box = [[MDLMesh alloc] initBoxWithExtent:(V3){1, 1, 1} segments:(vector_uint3){1, 1, 1} inwardNormals:NO geometryType:MDLGeometryTypeTriangles allocator:a];
  box.name = @"box", box.vertexDescriptor = e;
  MTKMesh *m = [[MTKMesh alloc] initWithMesh:box device:device error:&error];
  NEED(m != nil);
  CHECK(!error && m.vertexCount == box.vertexCount && m.submeshes.count == 1 && m.vertexBuffers.count == 2 && [m.name isEqual:@"box"]);
  MTKSubmesh *s = m.submeshes[0];
  CHECK(s.primitiveType == MTLPrimitiveTypeTriangle && s.indexCount == 36 && s.mesh == m && s.indexBuffer.buffer.length >= s.indexBuffer.offset + s.indexCount * (s.indexType == MTLIndexTypeUInt16 ? 2 : 4));
  const float *p = (const float *)((const char *)m.vertexBuffers[0].buffer.contents + m.vertexBuffers[0].offset);
  CHECK(fabsf(fabsf(p[0]) - .5f) < 1e-5 && fabsf(fabsf(p[8]) - .5f) < 1e-5);
  // Buffers that are not Metal's own cannot be used.
  MDLMesh *plain = [[MDLMesh alloc] initBoxWithExtent:(V3){1, 1, 1} segments:(vector_uint3){1, 1, 1} inwardNormals:NO geometryType:MDLGeometryTypeTriangles allocator:nil];
  error = nil;
  CHECK(![[MTKMesh alloc] initWithMesh:plain device:device error:&error] && [error.domain isEqual:MTKModelErrorDomain]);
  MDLAsset *asset = [[MDLAsset alloc] initWithURL:file(@"tri.obj", @"o a\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\no b\nf 3 2 1\n") vertexDescriptor:e bufferAllocator:a];
  NSArray<MDLMesh *> *from = nil;
  NSArray<MTKMesh *> *all = [MTKMesh newMeshesFromAsset:asset device:device sourceMeshes:&from error:&error];
  CHECK(all.count == 2 && from.count == 2 && all[1].submeshes[0].indexCount == 3 && [from[1].name isEqual:@"b"]);
  id<MDLMeshBufferZone> zone = [a newZone:4096];
  id<MDLMeshBuffer> b1 = [a newBufferFromZone:zone length:100 type:MDLMeshBufferTypeVertex], b2 = [a newBufferFromZone:zone data:[NSData dataWithBytes:"four" length:4] type:MDLMeshBufferTypeIndex];
  CHECK(zone.capacity >= 4096 && b1.length == 100 && b2 && !memcmp(b2.map.bytes, "four", 4) && ((MTKMeshBuffer *)b1).buffer == ((MTKMeshBuffer *)b2).buffer && ((MTKMeshBuffer *)b1).offset != ((MTKMeshBuffer *)b2).offset);
  CHECK(![a newBufferFromZone:zone length:1 << 20 type:MDLMeshBufferTypeVertex]);

  // ---- Drawn, as an app does it ----
  id<MTLLibrary> code = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\nstruct In { float3 at [[attribute(0)]]; };\nvertex float4 v(In i [[stage_in]]) { return float4(i.at.xy, .5, 1); }\nfragment float4 f() { return float4(0, 1, 0, 1); }" options:nil error:&error];
  NEED(code != nil);
  MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new];
  r.vertexFunction = [code newFunctionWithName:@"v"], r.fragmentFunction = [code newFunctionWithName:@"f"], r.vertexDescriptor = MTKMetalVertexDescriptorFromModelIO(m.vertexDescriptor), r.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
  id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithDescriptor:r error:&error];
  NEED(state != nil);
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:NO];
  td.usage = MTLTextureUsageRenderTarget;
  id<MTLTexture> to = [device newTextureWithDescriptor:td];
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = to, pass.colorAttachments[0].loadAction = MTLLoadActionClear, pass.colorAttachments[0].storeAction = MTLStoreActionStore, pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
  id<MTLCommandBuffer> commands = [[device newCommandQueue] commandBuffer];
  id<MTLRenderCommandEncoder> draw = [commands renderCommandEncoderWithDescriptor:pass];
  [draw setRenderPipelineState:state], [draw setVertexBuffer:m.vertexBuffers[0].buffer offset:m.vertexBuffers[0].offset atIndex:0], [draw setVertexBuffer:m.vertexBuffers[1].buffer offset:m.vertexBuffers[1].offset atIndex:1];
  [draw drawIndexedPrimitives:s.primitiveType indexCount:s.indexCount indexType:s.indexType indexBuffer:s.indexBuffer.buffer indexBufferOffset:s.indexBuffer.offset];
  [draw endEncoding], [commands commit], [commands waitUntilCompleted];
  uint8_t px[16 * 16 * 4];
  [to getBytes:px bytesPerRow:64 fromRegion:MTLRegionMake2D(0, 0, 16, 16) mipmapLevel:0];
  CHECK(px[(8 * 16 + 8) * 4 + 1] == 255 && px[1] == 0);

  MTKTextureLoader *loader = [[MTKTextureLoader alloc] initWithDevice:device];
  MDLCheckerboardTexture *board = [[MDLCheckerboardTexture alloc] initWithDivisions:2 name:@"b" dimensions:(vector_int2){8, 8} channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 color1:UIColor.redColor.CGColor color2:UIColor.whiteColor.CGColor];
  id<MTLTexture> t = [loader newTextureWithMDLTexture:board options:nil error:&error];
  NEED(t.width == 8 && t.height == 8);
  uint8_t c[4];
  [t getBytes:c bytesPerRow:4 fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0];
  CHECK(c[0] == 255 && c[1] == ((const uint8_t *)board.texelDataWithTopLeftOrigin.bytes)[1]);
  MDLSkyCubeTexture *sky = [[MDLSkyCubeTexture alloc] initWithName:nil channelEncoding:MDLTextureChannelEncodingUInt8 textureDimensions:(vector_int2){8, 8} turbidity:.2 sunElevation:.8 upperAtmosphereScattering:.2 groundAlbedo:.3];
  CHECK([loader newTextureWithMDLTexture:sky options:nil error:&error].textureType == MTLTextureTypeCube);
}
