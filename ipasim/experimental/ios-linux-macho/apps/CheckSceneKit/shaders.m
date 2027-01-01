// Metal functions and shader modifiers of the app, drawing by delegates, and techniques.
#import "Check.h"
#import <Metal/Metal.h>

static NSString *const functions = @"#include <metal_stdlib>\nusing namespace metal;\n#include <SceneKit/scn_metal>\n"
  "struct In { float3 position [[attribute(SCNVertexSemanticPosition)]]; float3 normal [[attribute(SCNVertexSemanticNormal)]]; float2 uv [[attribute(SCNVertexSemanticTexcoord0)]]; };\n"
  "struct Node { float4x4 modelTransform; float4x4 modelViewProjectionTransform; float2x3 boundingBox; };\n"
  "struct Out { float4 at [[position]]; float2 uv; float3 normal; float3 box; };\n"
  "vertex Out place(In in [[stage_in]], constant SCNSceneBuffer &scn_frame [[buffer(0)]], constant Node &scn_node [[buffer(1)]]) {\n"
  "  Out o; o.at = scn_frame.viewProjectionTransform * (scn_node.modelTransform * float4(in.position, 1)); o.uv = in.uv; o.normal = in.normal; o.box = scn_node.boundingBox[1]; return o; }\n"
  "vertex Out wide(In in [[stage_in]], constant Node &scn_node [[buffer(1)]], constant float &factor [[buffer(2)]]) {\n"
  "  Out o; o.at = scn_node.modelViewProjectionTransform * float4(in.position * factor, 1); o.uv = in.uv; o.normal = in.normal; return o; }\n"
  "struct Colors { float4 first; float4 second; };\n"
  "fragment float4 two(Out in [[stage_in]], constant Colors &colors [[buffer(2)]]) { return in.uv.y < 0.5 ? colors.first : colors.second; }\n"
  "fragment float4 facts(Out in [[stage_in]]) { return float4(in.normal.z, in.box.x / 4, in.box.y / 4, 1); }\n"
  "struct Params { float time; float4 tint; };\nfragment float4 timed(Out in [[stage_in]], constant Params &params [[buffer(0)]]) { return float4(params.time, 0, 0, 0) + params.tint; }\n"
  "fragment float4 half_red(Out in [[stage_in]]) { return float4(0.5, 0, 0, 0.5); }\n"
  "fragment float4 shown(Out in [[stage_in]], texture2d<float> image [[texture(0)]], sampler s [[sampler(0)]]) { return image.sample(s, in.uv); }\n"
  "struct Quad { float4 at [[position]]; float2 uv; };\n"
  "vertex Quad whole(float4 position [[stage_in]]) { Quad o; o.at = position; o.uv = position.xy * float2(0.5, -0.5) + 0.5; return o; }\n";
static NSString *const more = @"#include <metal_stdlib>\nusing namespace metal;\n#include <SceneKit/scn_metal>\n"
  "struct Corner { float4 position [[attribute(SCNVertexSemanticPosition)]]; };\nstruct Quad { float4 at [[position]]; float2 uv; };\n"
  "vertex Quad whole(Corner in [[stage_in]]) { Quad o; o.at = in.position; o.uv = in.position.xy * float2(0.5, -0.5) + 0.5; return o; }\n"
  "fragment float4 inverted(Quad in [[stage_in]], texture2d<float> picture [[texture(0)]], constant float &part [[buffer(0)]]) {\n"
  "  constexpr sampler s; float4 c = picture.sample(s, in.uv); return float4(mix(c.rgb, 1 - c.rgb, part), 1); }\n"
  "fragment float4 deep(Quad in [[stage_in]], depth2d<float> far [[texture(0)]]) { constexpr sampler s; float d = far.sample(s, in.uv); return float4(d < 1, d >= 1, 0, 1); }\n"
  "fragment float4 beside(Quad in [[stage_in]], texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]]) { constexpr sampler s; return in.uv.x < 0.5 ? a.sample(s, in.uv) : b.sample(s, in.uv); }\n"
  "struct Body { float3 position [[attribute(SCNVertexSemanticPosition)]]; };\nstruct Node { float4x4 modelViewProjectionTransform; };\n"
  "vertex float4 only(Body in [[stage_in]], constant Node &scn_node [[buffer(1)]]) { return scn_node.modelViewProjectionTransform * float4(in.position, 1); }\n"
  "fragment float4 yellow() { return float4(1, 1, 0, 1); }\n"
  "vertex float4 raw(uint i [[vertex_id]], constant float4 *at [[buffer(0)]]) { return at[i]; }\nfragment float4 blue() { return float4(0, 0, 1, 1); }\n";
static id<MTLDevice> device;
static id<MTLLibrary> library(NSString *text) {
  NSError *e = nil;
  id<MTLLibrary> l = [device newLibraryWithSource:text options:nil error:&e];
  if (!l) NSLog(@"%@", e);
  CHECK(l != nil);
  return l;
}
static SCNProgram *program(id<MTLLibrary> l, NSString *v, NSString *f) {
  SCNProgram *p = [SCNProgram program];
  p.library = l, p.vertexFunctionName = v, p.fragmentFunctionName = f;
  return p;
}
@interface Listener : NSObject <SCNProgramDelegate, SCNSceneRendererDelegate, SCNNodeRendererDelegate>
@property NSError *error;
@property(copy) void (^will)(id<SCNSceneRenderer>), (^did)(id<SCNSceneRenderer>), (^node)(SCNNode *, SCNRenderer *, NSDictionary *);
@end
@implementation Listener
- (void)program:(SCNProgram *)p handleError:(NSError *)e { self.error = e; }
- (void)renderer:(id<SCNSceneRenderer>)r willRenderScene:(SCNScene *)s atTime:(NSTimeInterval)t { if (self.will) self.will(r); }
- (void)renderer:(id<SCNSceneRenderer>)r didRenderScene:(SCNScene *)s atTime:(NSTimeInterval)t { if (self.did) self.did(r); }
- (void)renderNode:(SCNNode *)n renderer:(SCNRenderer *)r arguments:(NSDictionary<NSString *, id> *)a { if (self.node) self.node(n, r, a); }
@end

static UIImage *halves(void) {  // red above blue
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), YES, 1);
  [UIColor.redColor setFill], UIRectFill(CGRectMake(0, 0, 16, 8)), [UIColor.blueColor setFill], UIRectFill(CGRectMake(0, 8, 16, 8));
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return i;
}
static void programs(void) {
  id<MTLLibrary> l = library([functions stringByReplacingOccurrencesOfString:@"vertex Quad whole(float4 position [[stage_in]]) { Quad o; o.at = position; o.uv = position.xy * float2(0.5, -0.5) + 0.5; return o; }\n" withString:@""]);
  SCNScene *s = flat(NULL);
  SCNNode *n = plain([SCNPlane planeWithWidth:4 height:4], UIColor.whiteColor);
  SCNMaterial *m = n.geometry.firstMaterial;
  [s.rootNode addChildNode:n];
  m.program = program(l, @"place", @"two");
  simd_float4 both[2] = {{1, 0, 0, 1}, {0, 1, 0, 1}};
  [m setValue:[NSData dataWithBytes:both length:sizeof both] forKey:@"colors"];
  UIImage *p = taken(s, 0);
  saved(p, @"program");
  DOT(p, 100, 80, UIColor.redColor), DOT(p, 100, 120, UIColor.greenColor), DOT(p, 30, 100, UIColor.clearColor);
  // one member by its name, over none
  [m setValue:nil forKey:@"colors"];
  [m setValue:[NSValue valueWithSCNVector4:SCNVector4Make(0, 0, 1, 1)] forKey:@"colors.first"];
  [m setValue:[NSValue valueWithSCNVector4:SCNVector4Make(1, 1, 0, 1)] forKeyPath:@"colors.second"];
  p = taken(s, 0);
  DOT(p, 100, 80, UIColor.blueColor), DOT(p, 100, 120, UIColor.yellowColor);
  // written for every picture
  __block int asked = 0;
  __block id<SCNShadable> of = nil;
  [m.program handleBindingOfBufferNamed:@"colors" frequency:SCNBufferFrequencyPerShadable usingBlock:^(id<SCNBufferStream> b, SCNNode *node, id<SCNShadable> shadable, SCNRenderer *r) {
    asked++, of = shadable;
    simd_float4 c[2] = {{0, 1, 1, 1}, {1, 0, 1, 1}};
    [b writeBytes:c length:16], [b writeBytes:c + 1 length:16];
  }];
  p = taken(s, 0);
  DOT(p, 100, 80, UIColor.cyanColor), DOT(p, 100, 120, UIColor.magentaColor);
  CHECK(asked == 1 && of == (id)m);
  // values of the app at a place where those of the scene usually are, with a name that both have
  m.program = program(l, @"place", @"timed");
  simd_float4 own_[2] = {{.5, 0, 0, 0}, {0, 1, 0, 1}};
  [m setValue:[NSData dataWithBytes:own_ length:sizeof own_] forKey:@"params"];
  DOT(taken(s, 7), 100, 100, ([UIColor colorWithRed:.735 green:1 blue:0 alpha:1]));
  [m setValue:nil forKey:@"params"], [m setValue:[NSValue valueWithSCNVector4:SCNVector4Make(0, 0, 1, 1)] forKey:@"params.tint"];
  DOT(taken(s, 0), 100, 100, UIColor.blueColor);
  m.program = program(l, @"place", @"two");
  [m.program handleBindingOfBufferNamed:@"colors" frequency:SCNBufferFrequencyPerShadable usingBlock:^(id<SCNBufferStream> b, SCNNode *node, id<SCNShadable> shadable, SCNRenderer *r) {
    simd_float4 c[2] = {{0, 1, 1, 1}, {1, 0, 1, 1}};
    [b writeBytes:c length:32];
  }];
  // depths: something of SceneKit's in front, something behind
  SCNNode *front = plain([SCNPlane planeWithWidth:1 height:1], UIColor.whiteColor), *back = plain([SCNPlane planeWithWidth:6 height:1], UIColor.orangeColor);
  front.position = SCNVector3Make(0, 0, 1), back.position = SCNVector3Make(0, 0, -1);
  [s.rootNode addChildNode:front], [s.rootNode addChildNode:back];
  for (int perspective = 0; perspective < 2; perspective++) {
    SCNCamera *c = s.rootNode.childNodes[0].camera;
    c.usesOrthographicProjection = !perspective, c.fieldOfView = 30;
    p = taken(s, 0);
    DOT(p, 100, 100, UIColor.whiteColor), DOT(p, 100, 80, UIColor.cyanColor), DOT(p, 55, 100, UIColor.orangeColor);
  }
  s.rootNode.childNodes[0].camera.usesOrthographicProjection = YES;
  // facts of the node, a number for the vertex function
  front.hidden = back.hidden = YES;
  m.program = program(l, @"place", @"facts");
  DOT(taken(s, 0), 100, 100, ([UIColor colorWithRed:1 green:.735 blue:.735 alpha:1]));  // sRGB of 1 and 0.5
  m.program = program(l, @"wide", @"two");
  [m setValue:@2 forKey:@"factor"];
  DOT(taken(s, 0), 30, 80, UIColor.blueColor);
  [m setValue:@.5 forKey:@"factor"];
  DOT(taken(s, 0), 70, 80, UIColor.clearColor);
  // a picture: as the material shows it
  m.program = program(l, @"place", @"shown");
  [m setValue:[SCNMaterialProperty materialPropertyWithContents:halves()] forKey:@"image"];
  UIImage *own = taken(s, 0);
  m.program = nil, m.diffuse.contents = halves();
  p = taken(s, 0);
  DOT(p, 100, 70, UIColor.redColor), DOT(p, 100, 130, UIColor.blueColor), DOT(own, 100, 70, UIColor.redColor), DOT(own, 100, 130, UIColor.blueColor);
  // what lets something through comes after what does not
  m.program = program(l, @"place", @"half_red"), m.program.opaque = NO;
  back.hidden = NO, back.geometry.firstMaterial.diffuse.contents = UIColor.blueColor;
  p = taken(s, 0);
  DOT(p, 100, 100, ([UIColor colorWithRed:.735 green:0 blue:.735 alpha:1]));
  DOT(p, 100, 70, ([UIColor colorWithRed:1 green:0 blue:0 alpha:.5]));
  // functions that are not there
  Listener *d = [Listener new];
  m.program = program(l, @"place", @"nothing"), m.program.delegate = d;
  CHECK(taken(s, 0) != nil && d.error.code == SCNProgramCompilationError && [d.error.domain isEqual:SCNErrorDomain]);
  // of the geometry, for materials without one
  m.program = nil, back.hidden = YES, n.geometry.program = program(l, @"place", @"half_red");
  DOT(taken(s, 0), 100, 100, ([UIColor colorWithRed:1 green:0 blue:0 alpha:.5]));
}
static void modifiers(void) {
  SCNScene *s = flat(NULL);
  SCNNode *n = plain([SCNPlane planeWithWidth:4 height:4], [UIColor colorWithRed:1 green:0 blue:0 alpha:1]);
  SCNMaterial *m = n.geometry.firstMaterial;
  [s.rootNode addChildNode:n];
  // the examples of the documentation
  m.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"_output.color.rgb = vec3(1.0) - _output.color.rgb;"};
  DOT(taken(s, 0), 100, 100, UIColor.cyanColor);
  m.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"uniform float mixLevel = 0.0;" "vec3 gray = vec3(dot(vec3(0.3, 0.59, 0.11), _output.color.rgb));" "_output.color = mix(_output.color, vec4(gray, 1.0), mixLevel);"};
  DOT(taken(s, 0), 100, 100, UIColor.redColor);
  SAME([m valueForKey:@"mixLevel"], @0);
  [m setValue:@1 forKeyPath:@"mixLevel"];
  DOT(taken(s, 0), 100, 100, ([UIColor colorWithRed:.584 green:.584 blue:.584 alpha:1]));
  m.shaderModifiers = @{SCNShaderModifierEntryPointSurface : @"uniform float Scale = 12.0;\nuniform float Width = 0.25;\nuniform float Blend = 0.3;\nvec2 position = fract(_surface.diffuseTexcoord * Scale);\n"
    "float f1 = clamp(position.y / Blend, 0.0, 1.0);\nfloat f2 = clamp((position.y - Width) / Blend, 0.0, 1.0);\nf1 = f1 * (1.0 - f2);\nf1 = f1 * f1 * 2.0 * (3. * 2. * f1);\n_surface.diffuse = mix(vec4(1.0), vec4(0.0), f1);"};
  saved(taken(s, 0), @"stripes");
  m.shaderModifiers = @{SCNShaderModifierEntryPointGeometry : @"uniform float Amplitude = 0.1;\n_geometry.position += _geometry.normal * (Amplitude*_geometry.position.y*_geometry.position.x) * sin(1.0 * u_time);"};
  DOT(taken(s, 0), 100, 100, UIColor.redColor);
  // arguments and functions, as they are written for Metal
  m.shaderModifiers = @{SCNShaderModifierEntryPointGeometry : @"#pragma arguments\nfloat3 shift;\nfloat size = 1.0; // of all\n\n#pragma body\n_geometry.position = _geometry.position * size + shift;",
                        SCNShaderModifierEntryPointSurface : @"#pragma arguments\nfloat4 tone;\nfloat4 twice(float4 c) { return c * 2.0; }\n#pragma body\nif (_surface.position.x > 0) { return; }\n_surface.diffuse = twice(tone);"};
  [m setValue:[NSValue valueWithSCNVector3:SCNVector3Make(2, 0, 0)] forKey:@"shift"], [m setValue:[NSValue valueWithSCNVector4:SCNVector4Make(0, .5, 0, .5)] forKey:@"tone"];
  UIImage *p = taken(s, 0);
  DOT(p, 70, 100, UIColor.clearColor), DOT(p, 130, 100, UIColor.redColor);
  [m setValue:[NSValue valueWithSCNVector3:SCNVector3Make(-1, 0, 0)] forKey:@"shift"], [m setValue:@.5 forKey:@"size"];
  p = taken(s, 0);
  DOT(p, 80, 100, UIColor.greenColor), DOT(p, 105, 100, UIColor.clearColor), DOT(p, 55, 100, UIColor.clearColor);
  // a picture of the app's and the one of the material, holes, and each part of the item before the other
  m.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"#pragma arguments\ntexture2d<float> other;\n#pragma body\nconstexpr sampler s(filter::linear);\n_output.color = other.sample(s, _surface.diffuseTexcoord);"};
  [m setValue:[SCNMaterialProperty materialPropertyWithContents:halves()] forKey:@"other"];
  p = taken(s, 0);
  DOT(p, 100, 70, UIColor.redColor), DOT(p, 100, 130, UIColor.blueColor);
  m.diffuse.contents = halves();
  m.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"_output.color = texture2D(u_diffuseTexture, vec2(_surface.diffuseTexcoord.x, 1.0 - _surface.diffuseTexcoord.y)); if (_surface.diffuseTexcoord.x < 0.5) discard_fragment();"};
  p = taken(s, 0);
  DOT(p, 120, 70, UIColor.blueColor), DOT(p, 120, 130, UIColor.redColor), DOT(p, 80, 100, UIColor.clearColor);
  // light: that of the example, against a plane that turns away from the lamp
  SCNNode *lamp = [SCNNode node];
  lamp.light = [SCNLight light], lamp.light.type = SCNLightTypeDirectional, lamp.eulerAngles = SCNVector3Make(0, M_PI, 0);
  [s.rootNode addChildNode:lamp];
  m.diffuse.contents = UIColor.whiteColor, m.shaderModifiers = nil, m.lightingModelName = SCNLightingModelLambert;
  DOT(taken(s, 0), 100, 100, UIColor.blackColor);
  m.shaderModifiers = @{SCNShaderModifierEntryPointLightingModel : @"uniform float WrapFactor = 0.5;\nfloat dotProduct = (WrapFactor + max(0.0, dot(_surface.normal,_light.direction))) / (1 + WrapFactor);\n"
    "_lightingContribution.diffuse += (dotProduct * _light.intensity.rgb);\nvec3 halfVector = normalize(_light.direction + _surface.view);\ndotProduct = max(0.0, pow(max(0.0, dot(_surface.normal, halfVector)), _surface.shininess));\n"
    "_lightingContribution.specular += (dotProduct * _light.intensity.rgb);"};
  DOT(taken(s, 0), 100, 100, ([UIColor colorWithRed:.612 green:.612 blue:.612 alpha:1]));  // a third, in sRGB
  // what is in it: directions of the camera, matrices, the time
  m.lightingModelName = SCNLightingModelConstant, n.eulerAngles = SCNVector3Make(0, .5, 0);
  m.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"float3 w = (u_inverseViewTransform * vec4(_surface.normal, 0.0)).xyz; float3 q = normalize((u_modelTransform * vec4(0.0, 0.0, 1.0, 0.0)).xyz);\n"
    "bool a = distance(w, q) < 0.001, b = abs(_surface.view.z - 1.0) < 0.001, c = u_boundingBox[1].x == 2.0 && mod(-1.0, 3.0) == 2.0 && abs(atan(1.0, 1.0) - 0.7853982) < 0.0001;\n_output.color = vec4(a ? 1.0 : 0.0, b ? 1.0 : 0.0, c ? 1.0 : 0.0, 1.0);"};
  DOT(taken(s, 0), 100, 100, UIColor.whiteColor);
  n.eulerAngles = SCNVector3Zero;
  // over time: the renderer counts from its first picture
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s, m.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"_output.color = vec4(u_time > 4.0 ? 1.0 : 0.0, scn_frame.time, 0.0, 1.0);"};
  DOT([r snapshotAtTime:10 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone], 100, 100, UIColor.blackColor);
  DOT([r snapshotAtTime:15 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeMultisampling4X], 100, 100, UIColor.yellowColor);
  // two spheres' worth of overlapping parts in one item that lets through: the nearer one wins
  m.shaderModifiers = nil;
  SCNNode *ring = plain([SCNTorus torusWithRingRadius:2 pipeRadius:1], UIColor.whiteColor);
  ring.geometry.firstMaterial.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"#pragma transparent\n#pragma body\n_output.color = vec4(_surface.position.z > -20.0 ? 1.0 : 0.0, _surface.position.z > -20.0 ? 0.0 : 1.0, 0.0, 1.0);"};
  n.hidden = YES, [s.rootNode addChildNode:ring];
  p = taken(s, 0);
  saved(p, @"ring");
  DOT(p, 100, 100, UIColor.redColor), DOT(p, 80, 100, UIColor.redColor);
  // one that does not compile leaves the material as it is; the app goes on
  ring.hidden = YES, n.hidden = NO;
  m.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"this is not a shader"}, m.diffuse.contents = UIColor.greenColor;
  DOT(taken(s, 0), 100, 100, UIColor.greenColor);
  CHECK([m valueForKey:@"neverSet"] == nil);
  m.shaderModifiers = @{@"no such place" : @"_output.color = vec4(1.0);", SCNShaderModifierEntryPointFragment : @"this is none either"};
  CHECK([m valueForKey:@"neverSet"] == nil && taken(s, 0) != nil);
  // animated by its name, and kept in an archive
  m.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"uniform float part = 0.0;\n_output.color = vec4(part, 0.0, 0.0, 1.0);"};
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"part"];
  a.fromValue = @1, a.toValue = @1, a.duration = 100, a.usesSceneTimeBase = NO;
  [m addAnimation:a forKey:@"part"];
  DOT(taken(s, CACurrentMediaTime() + 1), 100, 100, UIColor.redColor);
  [m removeAllAnimations];
  SCNMaterial *back = [NSKeyedUnarchiver unarchivedObjectOfClass:SCNMaterial.class fromData:[NSKeyedArchiver archivedDataWithRootObject:m requiringSecureCoding:YES error:NULL] error:NULL];
  SAME(back.shaderModifiers, m.shaderModifiers);
}
static void delegates(void) {
  id<MTLLibrary> l = library(more);
  MTLRenderPipelineDescriptor *q = [MTLRenderPipelineDescriptor new];
  q.vertexFunction = [l newFunctionWithName:@"raw"], q.fragmentFunction = [l newFunctionWithName:@"blue"];
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  q.colorAttachments[0].pixelFormat = r.colorPixelFormat, q.depthAttachmentPixelFormat = r.depthPixelFormat;
  id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithDescriptor:q error:NULL];
  MTLDepthStencilDescriptor *z = [MTLDepthStencilDescriptor new];
  z.depthCompareFunction = MTLCompareFunctionLessEqual, z.depthWriteEnabled = YES;
  id<MTLDepthStencilState> depth = [device newDepthStencilStateWithDescriptor:z];
  void (^triangle)(id<SCNSceneRenderer>, float, float, float) = ^(id<SCNSceneRenderer> who, float x0, float x1, float deep) {
    simd_float4 at[4] = {{x0, -1, deep, 1}, {x1, -1, deep, 1}, {x0, 1, deep, 1}, {x1, 1, deep, 1}};
    id<MTLRenderCommandEncoder> e = who.currentRenderCommandEncoder;
    [e setRenderPipelineState:state], [e setDepthStencilState:depth], [e setVertexBytes:at length:sizeof at atIndex:0], [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
  };
  SCNScene *s = flat(NULL);
  s.background.contents = UIColor.greenColor;
  SCNNode *n = plain([SCNPlane planeWithWidth:4 height:4], UIColor.redColor);
  [s.rootNode addChildNode:n];
  Listener *d = [Listener new];
  r.scene = s, r.delegate = d;
  UIImage *(^now)(SCNAntialiasingMode) = ^(SCNAntialiasingMode mode) { return [r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:mode]; };
  CHECK(r.currentRenderCommandEncoder == nil);
  __block int told = 0;
  d.will = ^(id<SCNSceneRenderer> who) { told++, CHECK(who == r && who.currentRenderCommandEncoder && who.currentRenderPassDescriptor.colorAttachments[0].texture.width == 200 && who.commandQueue && who.device); triangle(who, -1, -.6, .99), triangle(who, -.2, .2, .99); };
  UIImage *p = now(SCNAntialiasingModeNone);
  DOT(p, 20, 100, UIColor.blueColor), DOT(p, 100, 100, UIColor.redColor), DOT(p, 100, 20, UIColor.blueColor), DOT(p, 180, 100, UIColor.greenColor);
  d.will = nil, d.did = ^(id<SCNSceneRenderer> who) { told++, triangle(who, -.2, .2, 0), triangle(who, .2, 1, .999); };
  for (int i = 0; i < 2; i++) {
    p = now(i ? SCNAntialiasingModeMultisampling4X : SCNAntialiasingModeNone);
    DOT(p, 100, 100, UIColor.blueColor), DOT(p, 130, 100, UIColor.redColor), DOT(p, 180, 100, UIColor.blueColor), DOT(p, 20, 100, UIColor.greenColor);
  }
  CHECK(told == 3 && r.currentRenderCommandEncoder == nil);
  // a node that a delegate draws
  d.did = nil;
  SCNNode *own = [SCNNode node];
  own.position = SCNVector3Make(2, 0, 3), own.rendererDelegate = d;
  __block NSDictionary *given = nil;
  __block SCNNode *which = nil;
  d.node = ^(SCNNode *node, SCNRenderer *who, NSDictionary *a) { given = a, which = node, triangle(who, -.4, .4, .1); };
  [s.rootNode addChildNode:own];
  p = now(SCNAntialiasingModeNone);
  SAME(which, own), DOT(p, 100, 100, UIColor.blueColor), DOT(p, 180, 100, UIColor.greenColor);
  SCNMatrix4 m = [given[SCNModelTransform] SCNMatrix4Value], v = [given[SCNModelViewTransform] SCNMatrix4Value];
  NEAR(m.m41, 2, 1e-5), NEAR(v.m43, -17, 1e-4);
  CHECK(given.count == 6);
  // in a view, and in a texture of the app's
  stage.scene = s, stage.delegate = d;
  DOT([stage snapshot], 100, 100, UIColor.blueColor);
  stage.scene = nil, stage.delegate = nil;
  MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:200 height:200 mipmapped:NO];
  t.usage = MTLTextureUsageRenderTarget;
  id<MTLTexture> into = [device newTextureWithDescriptor:t];
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = into, pass.colorAttachments[0].loadAction = MTLLoadActionClear;
  id<MTLCommandBuffer> b = [[device newCommandQueue] commandBuffer];
  [r renderAtTime:0 viewport:CGRectMake(0, 0, 200, 200) commandBuffer:b passDescriptor:pass];
  [b commit], [b waitUntilCompleted];
  uint8_t c[4];
  [into getBytes:c bytesPerRow:800 fromRegion:MTLRegionMake2D(100, 100, 1, 1) mipmapLevel:0];
  CHECK(c[0] == 0 && c[1] == 0 && c[2] == 255);
}
static void techniques(void) {
  id<MTLLibrary> l = library(more);
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  s.background.contents = UIColor.blackColor;
  SCNNode *n = plain([SCNPlane planeWithWidth:4 height:4], UIColor.redColor), *other = plain([SCNPlane planeWithWidth:1 height:1], UIColor.greenColor);
  other.position = SCNVector3Make(-4, 0, 0), other.categoryBitMask = 2, other.name = @"other";
  [s.rootNode addChildNode:n], [s.rootNode addChildNode:other];
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s;
  UIImage *(^now)(NSDictionary *) = ^(NSDictionary *d) {
    SCNTechnique *t = [SCNTechnique techniqueWithDictionary:d];
    t.library = l, r.technique = t;
    return [r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeMultisampling4X];
  };
  NSDictionary *invert = @{@"passes" : @{@"invert" : @{@"draw" : @"DRAW_QUAD", @"metalVertexShader" : @"whole", @"metalFragmentShader" : @"inverted", @"inputs" : @{@"picture" : @"COLOR", @"part" : @"partSymbol"}, @"outputs" : @{@"color" : @"COLOR"}}},
                           @"sequence" : @[@"invert"], @"symbols" : @{@"partSymbol" : @{@"type" : @"float"}}};
  UIImage *p = now(invert);
  DOT(p, 100, 100, UIColor.redColor);  // without a value nothing is mixed
  r.technique[@"partSymbol"] = @1;
  SAME(r.technique[@"partSymbol"], @1);
  p = [r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone];
  saved(p, @"technique");
  DOT(p, 100, 100, UIColor.cyanColor), DOT(p, 20, 20, UIColor.whiteColor), DOT(p, 20, 100, UIColor.magentaColor);
  // that of the camera too: inverted twice
  eye.camera.technique = r.technique;
  DOT([r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone], 100, 100, UIColor.redColor);
  eye.camera.technique = nil;
  SCNTechnique *a = [SCNTechnique techniqueWithDictionary:invert], *twice = [SCNTechnique techniqueBySequencingTechniques:@[a, a]];
  a.library = l;
  twice = [SCNTechnique techniqueBySequencingTechniques:@[a, a]], twice[@"partSymbol"] = @1, r.technique = twice;
  DOT([r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone], 100, 100, UIColor.redColor);
  CHECK([twice.dictionaryRepresentation[@"sequence"] count] == 2 && [twice.dictionaryRepresentation[@"passes"] count] == 2);
  // the distances
  p = now(@{@"passes" : @{@"x" : @{@"draw" : @"DRAW_QUAD", @"metalVertexShader" : @"whole", @"metalFragmentShader" : @"deep", @"inputs" : @{@"far" : @"DEPTH"}, @"outputs" : @{@"color" : @"COLOR"}}}, @"sequence" : @[@"x"]});
  DOT(p, 100, 100, UIColor.redColor), DOT(p, 20, 20, UIColor.greenColor);
  // one node with functions of the app, one kind of nodes as SceneKit draws it, each into a target of its own
  NSDictionary *targets = @{@"one" : @{@"type" : @"color", @"scaleFactor" : @.5}, @"two" : @{@"type" : @"color", @"format" : @"rgb32f", @"size" : @"100x100"}};
  p = now(@{@"targets" : targets, @"sequence" : @[@"a", @"b", @"c"], @"passes" : @{
    @"a" : @{@"draw" : @"DRAW_NODE", @"node" : @"other", @"metalVertexShader" : @"only", @"metalFragmentShader" : @"yellow", @"outputs" : @{@"color" : @"one"}, @"colorStates" : @{@"clear" : @YES, @"clearColor" : @"0 0 1 1"}},
    @"b" : @{@"draw" : @"DRAW_SCENE", @"excludeCategoryMask" : @2, @"outputs" : @{@"color" : @"two"}, @"colorStates" : @{@"clear" : @YES, @"clearColor" : @"1 1 1 1"}},
    @"c" : @{@"draw" : @"DRAW_QUAD", @"metalVertexShader" : @"whole", @"metalFragmentShader" : @"beside", @"inputs" : @{@"a" : @"one", @"b" : @{@"target" : @"two", @"magnificationFilter" : @"nearest"}}, @"outputs" : @{@"color" : @"COLOR"}}}});
  saved(p, @"targets");
  DOT(p, 20, 100, UIColor.yellowColor), DOT(p, 90, 100, UIColor.blueColor), DOT(p, 120, 100, UIColor.redColor), DOT(p, 180, 100, UIColor.whiteColor);
  // over the picture, in a part of it, added to what is there
  p = now(@{@"sequence" : @[@"a"], @"passes" : @{@"a" : @{@"draw" : @"DRAW_QUAD", @"metalVertexShader" : @"whole", @"metalFragmentShader" : @"yellow", @"viewport" : @"0 0 200 50", @"outputs" : @{@"color" : @"COLOR"},
    @"colorStates" : @{@"clear" : @NO}, @"blendStates" : @{@"enable" : @YES, @"colorSrc" : @"one", @"colorDst" : @"one"}}}});
  DOT(p, 100, 20, UIColor.yellowColor), DOT(p, 100, 100, UIColor.redColor), DOT(p, 100, 180, UIColor.blackColor);
  // the stencil: one pass marks where the node is, the next draws only there
  NSDictionary *mark = @{@"enable" : @YES, @"clear" : @YES, @"behavior" : @{@"function" : @"always", @"pass" : @"replace", @"referenceValue" : @1}}, *test = @{@"behavior" : @{@"function" : @"equal", @"referenceValue" : @1}};
  p = now(@{@"sequence" : @[@"a", @"b"], @"targets" : @{@"none" : @{@"type" : @"color"}}, @"passes" : @{
    @"a" : @{@"draw" : @"DRAW_NODE", @"node" : @"other", @"metalVertexShader" : @"only", @"metalFragmentShader" : @"yellow", @"outputs" : @{@"color" : @"none"}, @"stencilStates" : mark},
    @"b" : @{@"draw" : @"DRAW_QUAD", @"metalVertexShader" : @"whole", @"metalFragmentShader" : @"yellow", @"outputs" : @{@"color" : @"COLOR"}, @"colorStates" : @{@"clear" : @NO}, @"stencilStates" : test}}});
  DOT(p, 20, 100, UIColor.yellowColor), DOT(p, 100, 100, UIColor.redColor), DOT(p, 20, 20, UIColor.blackColor);
  // what a node's delegate draws belongs to the pass that draws the node
  Listener *painter = [Listener new];
  __block int size = 0;
  painter.node = ^(SCNNode *n, SCNRenderer *who, NSDictionary *a) {
    id<MTLRenderCommandEncoder> e = who.currentRenderCommandEncoder;
    size = (int)who.currentRenderPassDescriptor.colorAttachments[0].texture.width;
    MTLRenderPipelineDescriptor *q = [MTLRenderPipelineDescriptor new];
    q.vertexFunction = [l newFunctionWithName:@"raw"], q.fragmentFunction = [l newFunctionWithName:@"blue"], q.colorAttachments[0].pixelFormat = who.colorPixelFormat, q.depthAttachmentPixelFormat = who.depthPixelFormat;
    simd_float4 at[4] = {{-1, .5, 0, 1}, {1, .5, 0, 1}, {-1, 1, 0, 1}, {1, 1, 0, 1}};
    [e setRenderPipelineState:[device newRenderPipelineStateWithDescriptor:q error:NULL]], [e setVertexBytes:at length:sizeof at atIndex:0], [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
  };
  SCNNode *drawn = [SCNNode node];
  drawn.rendererDelegate = painter, [s.rootNode addChildNode:drawn];
  p = now(@{@"targets" : @{@"one" : @{@"type" : @"color", @"size" : @"100x100"}}, @"sequence" : @[@"a", @"b"], @"passes" : @{
    @"a" : @{@"draw" : @"DRAW_SCENE", @"outputs" : @{@"color" : @"one"}, @"colorStates" : @{@"clear" : @YES, @"clearColor" : @"1 1 1 1"}},
    @"b" : @{@"draw" : @"DRAW_QUAD", @"metalVertexShader" : @"whole", @"metalFragmentShader" : @"beside", @"inputs" : @{@"a" : @"one", @"b" : @"one"}, @"outputs" : @{@"color" : @"COLOR"}}}});
  DOT(p, 100, 20, UIColor.blueColor), DOT(p, 100, 100, UIColor.redColor);
  CHECK(size == 100);
  [drawn removeFromParentNode];
  // nonsense draws the scene
  for (NSDictionary *d in @[@{}, @{@"sequence" : @7}, @{@"sequence" : @[@"a"], @"passes" : @{@"a" : @3}}, @{@"sequence" : @[@"a"], @"passes" : @{@"a" : @{@"draw" : @"DRAW_QUAD", @"metalVertexShader" : @"no", @"metalFragmentShader" : @"no", @"outputs" : @{@"color" : @"COLOR"}}}}])
    DOT(now(d), 100, 100, UIColor.redColor);
  r.technique = nil;
}
void shaders(void) {
  device = MTLCreateSystemDefaultDevice();
  if (!device) return;  // apksim runs without one if it is asked to
  programs(), modifiers(), delegates(), techniques();
}
