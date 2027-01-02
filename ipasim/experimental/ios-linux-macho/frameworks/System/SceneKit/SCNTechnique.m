// More passes of drawing after the main one, by a dictionary of the app: the format is that of the documentation of SCNTechnique.
#import "SceneKit_Private.h"
#import "Shader_Private.h"

#define METAL(name) NSClassFromString(@#name)
static NSDictionary *dict(id v) { return [v isKindOfClass:NSDictionary.class] ? v : nil; }
static NSString *text(id v) { return [v isKindOfClass:NSString.class] ? v : nil; }
static BOOL yes(id v, BOOL otherwise) { return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : otherwise; }
static NSUInteger bits(id v, NSUInteger otherwise) { return [v respondsToSelector:@selector(longLongValue)] ? (NSUInteger)[v longLongValue] : otherwise; }
static int fourOf(id v, double out[4]) {
  if (!text(v)) return 0;
  NSScanner *s = [NSScanner scannerWithString:v];
  s.charactersToBeSkipped = [NSCharacterSet characterSetWithCharactersInString:@" ,\t\nx"];
  int n = 0;
  while (n < 4 && [s scanDouble:out + n]) n++;
  return n;
}
static int one(id v, NSArray<NSString *> *names, int otherwise) {  // the place of a word in a list
  NSUInteger i = text(v) ? [names indexOfObject:v] : NSNotFound;
  return i == NSNotFound ? otherwise : (int)i;
}
static MTLCompareFunction compare(id v, MTLCompareFunction otherwise) {
  static const uint8_t f[] = {MTLCompareFunctionNever, MTLCompareFunctionAlways, MTLCompareFunctionEqual, MTLCompareFunctionNotEqual, MTLCompareFunctionLess, MTLCompareFunctionLessEqual, MTLCompareFunctionGreater, MTLCompareFunctionGreaterEqual};
  int i = one(v, @[@"never", @"always", @"equal", @"notEqual", @"less", @"lessEqual", @"greater", @"greaterEqual"], -1);
  return i < 0 ? otherwise : f[i];
}
static MTLStencilOperation operation(id v) {
  static const uint8_t f[] = {MTLStencilOperationKeep, MTLStencilOperationZero, MTLStencilOperationReplace, MTLStencilOperationIncrementClamp, MTLStencilOperationDecrementClamp, MTLStencilOperationInvert, MTLStencilOperationIncrementWrap,
                              MTLStencilOperationDecrementWrap};
  return f[one(v, @[@"keep", @"zero", @"replace", @"increment", @"decrement", @"invert", @"incrementWrap", @"decrementWrap"], 0)];
}
static MTLBlendFactor factor(id v, MTLBlendFactor otherwise) {
  static const uint8_t f[] = {MTLBlendFactorZero, MTLBlendFactorOne, MTLBlendFactorSourceColor, MTLBlendFactorOneMinusSourceColor, MTLBlendFactorSourceAlpha, MTLBlendFactorOneMinusSourceAlpha, MTLBlendFactorDestinationColor,
                              MTLBlendFactorOneMinusDestinationColor, MTLBlendFactorDestinationAlpha, MTLBlendFactorOneMinusDestinationAlpha, MTLBlendFactorBlendColor, MTLBlendFactorOneMinusBlendColor, MTLBlendFactorBlendAlpha,
                              MTLBlendFactorOneMinusBlendAlpha, MTLBlendFactorSourceAlphaSaturated};
  int i = one(v, @[@"zero", @"one", @"srcColor", @"oneMinusSrcColor", @"srcAlpha", @"oneMinusSrcAlpha", @"dstColor", @"oneMinusDstColor", @"dstAlpha", @"oneMinusDstAlpha", @"constantColor", @"oneMinusConstantColor", @"constantAlpha",
                   @"oneMinusConstantAlpha", @"alphaSaturate"], -1);
  return i < 0 ? otherwise : f[i];
}
static MTLBlendOperation blending(id v) {
  static const uint8_t f[] = {MTLBlendOperationAdd, MTLBlendOperationSubtract, MTLBlendOperationReverseSubtract, MTLBlendOperationMin, MTLBlendOperationMax};
  return f[one(v, @[@"add", @"subtract", @"reverseSubtract", @"min", @"max"], 0)];
}

@implementation SCNTechnique {
  NSMutableDictionary *_values;
  NSMutableDictionary<NSString *, SCNBindingBlock> *_blocks;
  NSArray<SCNTechnique *> *_parts;  // of one made of others
}
APX_ANIMATABLE
+ (SCNTechnique *)techniqueWithDictionary:(NSDictionary<NSString *, id> *)dictionary {
  if (!dict(dictionary)) return nil;
  SCNTechnique *t = [self new];
  t->_dictionaryRepresentation = [dictionary copy], t->_values = [NSMutableDictionary new], t->_blocks = [NSMutableDictionary new];
  return t;
}
+ (SCNTechnique *)techniqueBySequencingTechniques:(NSArray<SCNTechnique *> *)all {
  if (!all.count) return nil;
  NSMutableDictionary *whole = [NSMutableDictionary new];
  NSMutableArray *sequence = [NSMutableArray new], *parts = [NSMutableArray new];
  for (NSUInteger i = 0; i < all.count; i++) {  // what goes into a property list: passes that have the same name get a number
    NSDictionary *d = all[i]->_dictionaryRepresentation;
    for (NSString *kind in @[@"passes", @"targets", @"symbols"]) {
      NSMutableDictionary *into = whole[kind] ?: (whole[kind] = [NSMutableDictionary new]), *from = dict(d[kind]).mutableCopy;
      for (NSString *name in from) into[[kind isEqual:@"passes"] && into[name] ? [NSString stringWithFormat:@"%@ %lu", name, i] : name] = from[name];
    }
    for (NSString *name in [d[@"sequence"] isKindOfClass:NSArray.class] ? d[@"sequence"] : @[]) [sequence addObject:[sequence containsObject:name] ? [NSString stringWithFormat:@"%@ %lu", name, i] : name];
    [parts addObject:[all[i] copy]];
  }
  whole[@"sequence"] = sequence;
  SCNTechnique *t = [self techniqueWithDictionary:whole];
  t->_parts = parts;
  return t;
}
- (void)handleBindingOfSymbol:(NSString *)symbol usingBlock:(SCNBindingBlock)block {
  if (symbol) _blocks[symbol] = [block copy];
  for (SCNTechnique *t in _parts) [t handleBindingOfSymbol:symbol usingBlock:block];
}
- (void)setObject:(id)v forKeyedSubscript:(id<NSCopying>)key {
  if (!key) return;
  if (text(key)) ApxSCNWillChange(self, (NSString *)key);
  @synchronized(self) { _values[key] = v; }
  for (SCNTechnique *t in _parts) t[key] = v;
}
- (id)objectForKeyedSubscript:(id)key { @synchronized(self) { return key ? _values[key] : nil; } }
- (id)valueForUndefinedKey:(NSString *)key { return self[key]; }
- (void)setValue:(id)v forUndefinedKey:(NSString *)key { self[key] = v; }
- (id)copyWithZone:(NSZone *)zone { return self; }  // UNDOCUMENTED: a renderer keeps this one, so that its symbols can be set later
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [SCNTechnique techniqueWithDictionary:[coder decodeObjectOfClasses:ApxSCNClasses() forKey:@"dictionary"] ?: @{}]; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_dictionaryRepresentation forKey:@"dictionary"]; }

// ---- Running it ----
static BOOL isDepth(id<MTLTexture> t) { return t.pixelFormat == MTLPixelFormatDepth32Float; }
static id<MTLTexture> made(id<MTLDevice> device, MTLPixelFormat format, NSUInteger w, NSUInteger h) {
  if (w < 1 || h < 1 || w > 8192 || h > 8192) return nil;
  MTLTextureDescriptor *d = [METAL(MTLTextureDescriptor) texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
  d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, d.storageMode = MTLStorageModeShared;
  return [device newTextureWithDescriptor:d];
}
static void wipe(id<MTLCommandQueue> queue, id<MTLTexture> t) {  // a target begins empty, and as far away as can be
  MTLRenderPassDescriptor *p = [METAL(MTLRenderPassDescriptor) renderPassDescriptor];
  if (isDepth(t)) p.depthAttachment.texture = t, p.depthAttachment.loadAction = MTLLoadActionClear, p.depthAttachment.clearDepth = 1, p.depthAttachment.storeAction = MTLStoreActionStore;
  else p.colorAttachments[0].texture = t, p.colorAttachments[0].loadAction = MTLLoadActionClear, p.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLCommandBuffer> b = [queue commandBuffer];
  [[b renderCommandEncoderWithDescriptor:p] endEncoding];
  [b commit], [b waitUntilCompleted];
}
static void put(const ApxSCNMetal *from, id<MTLTexture> to) {  // colors into a texture of any of the formats of targets
  int w = from->width, h = from->height;
  size_t n = (size_t)w * h, size = to.pixelFormat == MTLPixelFormatRGBA32Float ? 16 : to.pixelFormat == MTLPixelFormatRGBA16Float ? 8 : to.pixelFormat == MTLPixelFormatR16Float ? 2 : to.pixelFormat == MTLPixelFormatR8Unorm ? 1 : 4;
  uint8_t *p = malloc(n * size);
  if (!p) return;
  for (size_t i = 0; i < n; i++) {
    V4 c = from->color[i];
    if (size == 16) ((V4 *)p)[i] = c;
    else if (size == 8) for (int k = 0; k < 4; k++) ((__fp16 *)p)[4 * i + k] = c[k];
    else if (size == 2) ((__fp16 *)p)[i] = c.x;
    else for (size_t k = 0; k < size; k++) p[size * i + k] = MIN(1, MAX(0, c[k])) * 255 + .5f;
  }
  [to replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:p bytesPerRow:w * size];
  free(p);
}
static id<MTLTexture> copied(id<MTLCommandQueue> queue, id<MTLTexture> t) {  // to read what the same pass draws into
  id<MTLTexture> to = made(queue.device, t.pixelFormat, t.width, t.height);
  if (!to) return t;
  id<MTLCommandBuffer> b = [queue commandBuffer];
  id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
  [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(t.width, t.height, 1) toTexture:to destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
  [e endEncoding], [b commit], [b waitUntilCompleted];
  return to;
}
- (ApxSCNMetal *)_apxRun:(ApxSCNMetal *)picture shot:(ApxSCNShot *)shot render:(ApxSCNRender *)render eye:(SCNNode *)eye scale:(double)scale {
  if (_parts) {
    for (SCNTechnique *t in _parts) picture = [t _apxRun:picture shot:shot render:render eye:eye scale:scale] ?: picture;
    return picture;
  }
  id<MTLCommandQueue> queue = render->_owner.commandQueue;
  id<MTLDevice> device = queue.device;
  NSDictionary *passes = dict(_dictionaryRepresentation[@"passes"]), *targets = dict(_dictionaryRepresentation[@"targets"]), *symbols = dict(_dictionaryRepresentation[@"symbols"]);
  NSArray *sequence = _dictionaryRepresentation[@"sequence"];
  if (!device || ![sequence isKindOfClass:NSArray.class] || !(picture = [shot joined:picture queue:queue])) return nil;
  [picture close];
  int w = picture->width, h = picture->height;
  NSMutableDictionary<NSString *, id<MTLTexture>> *images = [NSMutableDictionary new];
  images[@"COLOR"] = picture.picture;
  for (NSString *name in targets) {
    NSDictionary *t = dict(targets[name]);
    double size[4] = {0}, part = [t[@"scaleFactor"] respondsToSelector:@selector(doubleValue)] ? [t[@"scaleFactor"] doubleValue] : 1;
    BOOL given = fourOf(t[@"size"], size) >= 2;  // UNDOCUMENTED: without a size, that of the view
    if (!(part > 0) || !isfinite(part)) part = 1;
    double tw = (given ? size[0] : w) * part, th = (given ? size[1] : h) * part;
    if (!(tw >= 1 && th >= 1 && tw <= 8192 && th <= 8192)) continue;
    static const uint16_t formats[] = {MTLPixelFormatRGBA8Unorm, MTLPixelFormatRGBA32Float, MTLPixelFormatR8Unorm, MTLPixelFormatR16Float};
    NSString *kind = text(t[@"type"]);
    MTLPixelFormat f = [kind isEqual:@"depth"] ? MTLPixelFormatDepth32Float : [kind isEqual:@"stencil"] ? MTLPixelFormatStencil8 : formats[one(t[@"format"], @[@"rgba", @"rgb32f", @"r8", @"r16"], 0)];
    id<MTLTexture> made_ = made(device, f, tw, th);
    if (made_ && f != MTLPixelFormatStencil8) wipe(queue, made_);
    if (made_) images[name] = made_;
  }
  NSString *const depthName = @"DEPTH";
  int left = 64;
  for (NSString *name in sequence) {
    NSDictionary *pass = dict(passes[name]);
    if (!pass || left-- <= 0) continue;
    NSDictionary *inputs = dict(pass[@"inputs"]), *outputs = dict(pass[@"outputs"]), *colors = dict(pass[@"colorStates"]), *depths = dict(pass[@"depthStates"]), *stencils = dict(pass[@"stencilStates"]), *blends = dict(pass[@"blendStates"]);
    NSString *vertex = text(pass[@"metalVertexShader"]), *fragment = text(pass[@"metalFragmentShader"]), *what = text(pass[@"draw"]);
    if (!vertex && text(pass[@"program"])) { apx_gap("SceneKit: passes of a technique with a program in GLSL are left out; Metal functions are run"); continue; }
    BOOL quad = [what isEqual:@"DRAW_QUAD"], node = [what isEqual:@"DRAW_NODE"];
    if (quad && !vertex) continue;
    if (bits(pass[@"samples"], 1) > 1) apx_gap("SceneKit: a pass of a technique has one sample for each pixel");
    NSString *colorName = text(outputs[@"color"]), *deepName = text(outputs[@"depth"]), *stencilName = text(outputs[@"stencil"]);
    id<MTLTexture> color = colorName ? images[colorName] : nil;
    BOOL usesDepth = [deepName isEqual:depthName];
    if (!images[depthName]) {
      BOOL reads = usesDepth;
      for (id v in inputs.allValues) reads |= [text(v) ?: text(dict(v)[@"target"]) isEqual:depthName];
      if (reads) images[depthName] = [picture distance];
    }
    id<MTLTexture> depth = deepName ? images[deepName] : nil;
    NSUInteger tw = (color ?: depth).width, th = (color ?: depth).height;
    if (!tw) continue;
    BOOL ownDepth = !depth && !quad;
    if (ownDepth) depth = made(device, MTLPixelFormatDepth32Float, tw, th);
    if (depth && (depth.width != tw || depth.height != th)) { apx_gap("SceneKit: a pass of a technique whose color and depth differ in size is left out"); continue; }
    BOOL clears = yes(colors[@"clear"], YES), clearsDepth = ownDepth || yes(depths[@"clear"], NO), sky = [text(colors[@"clearColor"]) isEqual:@"sceneBackground"] || yes(colors[@"clearWithSceneBackgroundColor"], NO);
    double clear[4] = {0};
    fourOf(colors[@"clearColor"], clear);
    // the scene as this pass sees it
    __block ApxSCNShot *seen = nil;
    __block BOOL failed = NO;
    NSString *look = text(pass[@"pointOfView"]);
    SCNNode *from = look ? [render->_scene.rootNode.name isEqual:look] ? render->_scene.rootNode : [render->_scene.rootNode childNodeWithName:look recursively:YES] ?: eye : eye, *under = nil;
    if (node) {
      NSString *n = text(pass[@"node"]);
      under = [n isEqual:@"self"] ? eye : n ? [render->_scene.rootNode childNodeWithName:n recursively:YES] : nil;
      if (!under) continue;
    }
    ApxSCNPipe *pipe = nil;
    if (vertex) {
      NSError *e = nil;
      BOOL blend = blends && yes(blends[@"enable"], YES);
      NSString *key = [NSString stringWithFormat:@"%lu %lu %d %@", color.pixelFormat, depth.pixelFormat, stencils != nil, blend ? blends : nil];
      pipe = [ApxSCNPipe vertex:vertex fragment:fragment library:_library device:device key:key states:^(MTLRenderPipelineDescriptor *d) {
        MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
        c.pixelFormat = color ? color.pixelFormat : MTLPixelFormatInvalid, d.depthAttachmentPixelFormat = depth ? depth.pixelFormat : MTLPixelFormatInvalid;
        if (stencils) d.stencilAttachmentPixelFormat = MTLPixelFormatStencil8;
        if (!blend) return;
        c.blendingEnabled = YES, c.sourceRGBBlendFactor = factor(blends[@"colorSrc"], MTLBlendFactorOne), c.destinationRGBBlendFactor = factor(blends[@"colorDst"], MTLBlendFactorZero);
        c.sourceAlphaBlendFactor = factor(blends[@"alphaSrc"], c.sourceRGBBlendFactor), c.destinationAlphaBlendFactor = factor(blends[@"alphaDst"], c.destinationRGBBlendFactor);
        c.rgbBlendOperation = blending(blends[@"colorOp"]), c.alphaBlendOperation = blending(blends[@"alphaOp"] ?: blends[@"colorOp"]);
      } error:&e];
      if (!pipe) {
        NSLog(@"SCNTechnique: %@: %@", name, e.localizedDescription);
        apx_gap("SceneKit: a pass of a technique was left out, as its functions are missing or do not fit; the log says why");
        continue;
      }
    }
    void (^states)(ApxSCNDraw *) = ^(ApxSCNDraw *d) {
      void (^stencil)(MTLDepthStencilDescriptor *) = stencils ? ^(MTLDepthStencilDescriptor *s) {
        for (int side = 0; side < 2; side++) {
          NSDictionary *b = (side ? dict(stencils[@"backFaceBehavior"]) : nil) ?: dict(stencils[@"behavior"]);
          MTLStencilDescriptor *x = [METAL(MTLStencilDescriptor) new];
          x.stencilCompareFunction = compare(b[@"function"], MTLCompareFunctionAlways), x.stencilFailureOperation = operation(b[@"fail"]), x.depthFailureOperation = operation(b[@"depthFail"]), x.depthStencilPassOperation = operation(b[@"pass"]);
          x.readMask = (uint32_t)bits(b[@"readMask"], 255), x.writeMask = yes(stencils[@"enable"], NO) ? (uint32_t)bits(b[@"writeMask"], 255) : 0;
          if (side) s.backFaceStencil = x; else s.frontFaceStencil = x;
        }
      } : (void (^)(MTLDepthStencilDescriptor *))nil;
      BOOL reads = !quad && yes(depths[@"enableRead"], YES), writes = !quad && yes(depths[@"enableWrite"], YES);
      if (quad && depth) reads = yes(depths[@"enableRead"], NO), writes = yes(depths[@"enableWrite"], NO);
      [d depth:reads ? compare(depths[@"func"], MTLCompareFunctionLessEqual) : MTLCompareFunctionAlways write:writes stencil:stencil device:device];
      d->reference = (uint32_t)bits(dict(stencils[@"behavior"])[@"referenceValue"], 0);
    };
    void (^bind)(ApxSCNDraw *, const ApxShaderFrame *, const ApxShaderNode *) = ^(ApxSCNDraw *d, const ApxShaderFrame *f, const ApxShaderNode *n) {
      [d bind:f node:n device:device bytes:^NSData *(NSString *a, NSUInteger size) { return nil; } value:^id(NSString *a) {
        NSRange dot = [a rangeOfString:@"." options:NSBackwardsSearch];
        NSString *input = text(inputs[a]) ?: dot.length ? text(inputs[[a substringFromIndex:NSMaxRange(dot)]]) : nil, *symbol = input ?: a;
        return [self _apxValue:symbol of:dict(symbols[symbol]) frame:f node:n renderer:render->_owner];
      } texture:^id(NSString *a, SCNMaterialProperty **settings) {
        NSDictionary *more = dict(inputs[a]);
        NSString *source = text(inputs[a]) ?: text(more[@"target"]);
        if (more) {
          SCNMaterialProperty *p = [SCNMaterialProperty new];
          static const uint8_t wraps[] = {SCNWrapModeClamp, SCNWrapModeRepeat, SCNWrapModeClampToBorder, SCNWrapModeMirror}, filters[] = {SCNFilterModeLinear, SCNFilterModeNearest, SCNFilterModeNone};
          NSArray *w_ = @[@"clamp", @"repeat", @"clampToBorder", @"mirror"], *f_ = @[@"linear", @"nearest", @"none"];
          p.wrapS = wraps[one(more[@"wrapS"], w_, 0)], p.wrapT = wraps[one(more[@"wrapT"], w_, 0)];
          p.minificationFilter = filters[one(more[@"minificationFilter"], f_, 0)], p.magnificationFilter = filters[one(more[@"magnificationFilter"], f_, 0)], p.mipFilter = filters[one(more[@"mipFilter"], f_, 2)];
          *settings = p;
        }
        if (!source) return nil;
        id<MTLTexture> t = images[source];
        if (t) return t == color || t == depth ? copied(queue, t) : t;
        NSDictionary *s = dict(symbols[source]);
        return self[source] ?: text(s[@"image"]);
      }];
    };
    static const uint8_t cullings[] = {MTLCullModeBack, MTLCullModeFront, MTLCullModeNone};
    MTLCullMode cull = cullings[one(pass[@"cullMode"], @[@"back", @"front", @"none"], 0)];
    ApxSCNDraw *flat = nil;
    if (quad) {
      flat = [ApxSCNDraw new];
      [flat quadWith:pipe device:device], states(flat);
      ApxShaderNode n;
      ApxSCNFillNode(&n, &shot->shader, matrix_identity_float4x4, (ApxBox){{-1, -1, 0}, {1, 1, 0}});
      bind(flat, &shot->shader, &n);
    }
    if (!quad || (color && clears && sky))
      [ApxSCNStage apply:^{
        seen = [render shotFrom:from size:CGSizeMake(w / scale, h / scale) width:(int)tw height:(int)th include:quad ? 0 : bits(pass[@"includeCategoryMask"], ~(NSUInteger)0) exclude:bits(pass[@"excludeCategoryMask"], 0) under:under
                           with:!pipe || quad ? nil : ^ApxSCNDraw *(const ApxMesh *m, const ApxItem *item, SCNNode *n, SCNMaterial *material, const ApxShaderFrame *f) {
          ApxSCNDraw *d = [ApxSCNDraw new];
          ApxShaderNode s;
          ApxSCNFillNode(&s, f, item->model, m->box);
          M3 turn = {{item->model.columns[0].xyz, item->model.columns[1].xyz, item->model.columns[2].xyz}};
          [d mesh:m item:item device:device pipe:pipe], states(d), bind(d, f, &s);
          d->cull = cull, d->winding = simd_determinant(turn) < 0 ? MTLWindingClockwise : MTLWindingCounterClockwise;
          return d;
        }];
        failed = !seen;
      }];
    if (failed) continue;
    if (seen && !sky && clears) seen->f.background_map = NULL, seen->f.background_sphere = NULL, seen->f.background = (V4){clear[0], clear[1], clear[2], clear[3]};
    BOOL main = color == images[@"COLOR"];
    ApxSCNMetal *canvas = nil;
    if (!quad && !pipe) {  // the scene as SceneKit draws it
      canvas = main ? picture : [ApxSCNMetal of:queue width:(int)tw height:(int)th];
      if (!canvas) continue;
      canvas->samples_x = canvas->samples_y = 1, canvas->used = NO;
      if (![seen into:canvas owner:render onTop:!clears && main]) continue;
      if (color && !main) put(canvas, color);
    } else {
      if (color && clears && sky) {  // its background first
        ApxSCNMetal *back = [ApxSCNMetal of:nil width:(int)tw height:(int)th];
        if (back) {
          ApxFrame g = seen->f;
          g.samples = back->color, g.depths = back->depth, g.items = NULL, g.item_count = 0, g.goes_on = 0, g.samples_x = g.samples_y = 1;
          if (apx_raster(&g, NULL, 0, NULL, NULL)) put(back, color);
        }
      }
      MTLRenderPassDescriptor *p = [METAL(MTLRenderPassDescriptor) renderPassDescriptor];
      if (color) {
        p.colorAttachments[0].texture = color, p.colorAttachments[0].storeAction = MTLStoreActionStore, p.colorAttachments[0].loadAction = clears && !sky ? MTLLoadActionClear : MTLLoadActionLoad;
        p.colorAttachments[0].clearColor = MTLClearColorMake(clear[0], clear[1], clear[2], clear[3]);
      }
      if (depth) p.depthAttachment.texture = depth, p.depthAttachment.loadAction = clearsDepth ? MTLLoadActionClear : MTLLoadActionLoad, p.depthAttachment.clearDepth = 1, p.depthAttachment.storeAction = MTLStoreActionStore;
      if (stencils) {  // UNDOCUMENTED: without a target of its own, passes of one size share a buffer
        NSString *own = stencilName ?: [NSString stringWithFormat:@"stencil %lux%lu", tw, th];
        id<MTLTexture> s = images[own];
        BOOL fresh = s.pixelFormat != MTLPixelFormatStencil8 || s.width != tw || s.height != th;
        if (fresh) images[own] = s = made(device, MTLPixelFormatStencil8, tw, th);
        p.stencilAttachment.texture = s, p.stencilAttachment.loadAction = fresh || yes(stencils[@"clear"], NO) ? MTLLoadActionClear : MTLLoadActionLoad, p.stencilAttachment.storeAction = MTLStoreActionStore;
      }
      id<MTLCommandBuffer> b = [queue commandBuffer];
      id<MTLRenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:p];
      double v[4];
      if (fourOf(pass[@"viewport"], v) == 4 && v[2] > 0 && v[3] > 0) {
        double across = tw / (w / scale), down = th / (h / scale);  // it is in points of the view
        [e setViewport:(MTLViewport){v[0] * across, v[1] * down, v[2] * across, v[3] * down, 0, 1}];
      }
      if (flat) [flat drawIn:e];
      else [seen drawIn:e];
      [e endEncoding], [b commit], [b waitUntilCompleted];
    }
    if (usesDepth || (main && !quad && !pipe)) {  // later passes and effects see the new depths
      if (canvas && !main && usesDepth) memcpy(picture->depth, canvas->depth, MIN((size_t)w * h, tw * th) * 4);
      else if (!canvas) [picture takeDepths:depth];
      images[depthName] = usesDepth || images[depthName] ? [picture distance] : nil;
    } else if (canvas && deepName && depth) {
      id<MTLTexture> d = [canvas distance];
      images[deepName] = d;
    }
  }
  return picture;
}
- (id)_apxValue:(NSString *)symbol of:(NSDictionary *)d frame:(const ApxShaderFrame *)f node:(const ApxShaderNode *)n renderer:(id<SCNSceneRenderer>)renderer {
  SCNBindingBlock block = _blocks[symbol];
  if (block) block(0, 0, nil, (SCNRenderer *)renderer);  // there is no program of OpenGL; the block can set the value
  NSString *s = text(d[@"semantic"]);
  if (!s) return self[symbol];
  if ([s isEqual:@"time"]) return @(f->time);
  const M4 *m = NULL;
  M4 other;
#define IS(name, from) if ([s isEqual:@name]) m = &from;
  IS("modelViewProjectionTransform", n->modelViewProjectionTransform) IS("modelViewTransform", n->modelViewTransform) IS("modelTransform", n->modelTransform) IS("viewTransform", f->viewTransform)
  IS("projectionTransform", f->projectionTransform) IS("normalTransform", n->normalTransform) IS("modelViewProjectionInverseTransform", n->inverseModelViewProjectionTransform)
  IS("modelViewInverseTransform", n->inverseModelViewTransform) IS("modelInverseTransform", n->inverseModelTransform) IS("viewInverseTransform", f->inverseViewTransform)
  IS("projectionInverseTransform", n->inverseProjectionTransform)
#undef IS
  if ([s isEqual:@"normalInverseTransform"]) other = simd_inverse(n->normalTransform), m = &other;
  return m ? [NSValue valueWithSCNMatrix4:M4To(*m)] : nil;
}
@end
