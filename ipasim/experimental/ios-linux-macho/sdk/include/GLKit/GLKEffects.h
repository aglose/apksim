// GLKit: effects, which bring the shaders for what OpenGL ES 1.1 did by itself.
#ifndef APX_GLKEFFECTS_H
#define APX_GLKEFFECTS_H
#import <Foundation/Foundation.h>
#import <GLKit/GLKMath.h>
#import <OpenGLES/ES3/gl.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(GLint, GLKVertexAttrib) {
  GLKVertexAttribPosition = 0,
  GLKVertexAttribNormal,
  GLKVertexAttribColor,
  GLKVertexAttribTexCoord0,
  GLKVertexAttribTexCoord1,
};
// UNDOCUMENTED: the numbers of these, in the order of the names.
typedef NS_ENUM(GLint, GLKLightingType) { GLKLightingTypePerVertex = 0, GLKLightingTypePerPixel };
typedef NS_ENUM(GLint, GLKTextureEnvMode) { GLKTextureEnvModeReplace = 0, GLKTextureEnvModeModulate, GLKTextureEnvModeDecal };
typedef NS_ENUM(GLenum, GLKTextureTarget) {
  GLKTextureTarget2D = GL_TEXTURE_2D,
  GLKTextureTargetCubeMap = GL_TEXTURE_CUBE_MAP,
  GLKTextureTargetCt = 2,
};
typedef NS_ENUM(GLint, GLKFogMode) { GLKFogModeExp = 0, GLKFogModeExp2, GLKFogModeLinear };

@protocol GLKNamedEffect
- (void)prepareToDraw;
@end

@interface GLKEffectProperty : NSObject
@end

@interface GLKEffectPropertyTransform : GLKEffectProperty
@property(nonatomic, assign) GLKMatrix4 modelviewMatrix;
@property(nonatomic, assign) GLKMatrix4 projectionMatrix;
@property(nonatomic, readonly) GLKMatrix3 normalMatrix;
@end

@interface GLKEffectPropertyLight : GLKEffectProperty
@property(nonatomic, assign) GLboolean enabled;
@property(nonatomic, assign) GLKVector4 position;
@property(nonatomic, assign) GLKVector4 ambientColor;
@property(nonatomic, assign) GLKVector4 diffuseColor;
@property(nonatomic, assign) GLKVector4 specularColor;
@property(nonatomic, assign) GLKVector3 spotDirection;
@property(nonatomic, assign) GLfloat spotExponent;
@property(nonatomic, assign) GLfloat spotCutoff;
@property(nonatomic, assign) GLfloat constantAttenuation;
@property(nonatomic, assign) GLfloat linearAttenuation;
@property(nonatomic, assign) GLfloat quadraticAttenuation;
@property(nonatomic, retain) GLKEffectPropertyTransform *transform;
@end

@interface GLKEffectPropertyMaterial : GLKEffectProperty
@property(nonatomic, assign) GLKVector4 ambientColor;
@property(nonatomic, assign) GLKVector4 diffuseColor;
@property(nonatomic, assign) GLKVector4 specularColor;
@property(nonatomic, assign) GLKVector4 emissiveColor;
@property(nonatomic, assign) GLfloat shininess;
@end

@interface GLKEffectPropertyTexture : GLKEffectProperty
@property(nonatomic, assign) GLboolean enabled;
@property(nonatomic, assign) GLuint name;
@property(nonatomic, assign) GLKTextureTarget target;
@property(nonatomic, assign) GLKTextureEnvMode envMode;
@end

@interface GLKEffectPropertyFog : GLKEffectProperty
@property(nonatomic, assign) GLboolean enabled;
@property(nonatomic, assign) GLint mode;
@property(nonatomic, assign) GLKVector4 color;
@property(nonatomic, assign) GLfloat density;
@property(nonatomic, assign) GLfloat start;
@property(nonatomic, assign) GLfloat end;
@end

@interface GLKBaseEffect : NSObject <GLKNamedEffect>
- (void)prepareToDraw;
@property(nonatomic, assign) GLboolean colorMaterialEnabled;
@property(nonatomic, assign) GLboolean lightModelTwoSided;
@property(nonatomic, assign) GLboolean useConstantColor;
@property(nonatomic, readonly) GLKEffectPropertyTransform *transform;
@property(nonatomic, readonly) GLKEffectPropertyLight *light0, *light1, *light2;
@property(nonatomic, assign) GLKLightingType lightingType;
@property(nonatomic, assign) GLKVector4 lightModelAmbientColor;
@property(nonatomic, readonly) GLKEffectPropertyMaterial *material;
@property(nonatomic, readonly) GLKEffectPropertyTexture *texture2d0, *texture2d1;
@property(nullable, nonatomic, copy) NSArray<GLKEffectPropertyTexture *> *textureOrder;
@property(nonatomic, assign) GLKVector4 constantColor;
@property(nonatomic, readonly) GLKEffectPropertyFog *fog;
@property(nullable, nonatomic, copy) NSString *label;
@end

@interface GLKReflectionMapEffect : GLKBaseEffect <GLKNamedEffect>
- (void)prepareToDraw;
@property(nonatomic, readonly) GLKEffectPropertyTexture *textureCubeMap;
@property(nonatomic, assign) GLKMatrix3 matrix;
@end

@interface GLKSkyboxEffect : NSObject <GLKNamedEffect>
- (void)prepareToDraw;
- (void)draw;
@property(nonatomic, assign) GLKVector3 center;
@property(nonatomic, assign) GLfloat xSize, ySize, zSize;
@property(nonatomic, readonly) GLKEffectPropertyTexture *textureCubeMap;
@property(nonatomic, readonly) GLKEffectPropertyTransform *transform;
@property(nullable, nonatomic, copy) NSString *label;
@end

NS_ASSUME_NONNULL_END
#endif
