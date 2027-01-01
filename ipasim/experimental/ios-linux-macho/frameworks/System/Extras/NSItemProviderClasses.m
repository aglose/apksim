// The classes of the system that an item provider reads and writes.
#import <UIKit/UIKit.h>

static NSProgress *answer(NSData *data, void (^completion)(NSData *, NSError *)) {
  completion(data, data ? nil : [NSError errorWithDomain:NSItemProviderErrorDomain code:NSItemProviderItemUnavailableError userInfo:nil]);
  NSProgress *p = [NSProgress progressWithTotalUnitCount:1];
  p.completedUnitCount = 1;
  return p;
}

@implementation NSString (NSItemProvider)
+ (NSArray<NSString *> *)readableTypeIdentifiersForItemProvider { return @[ @"public.utf8-plain-text", @"public.plain-text" ]; }
+ (NSArray<NSString *> *)writableTypeIdentifiersForItemProvider { return @[ @"public.utf8-plain-text" ]; }
+ (instancetype)objectWithItemProviderData:(NSData *)data typeIdentifier:(NSString *)type error:(NSError **)error {
  return [[self alloc] initWithData:data encoding:NSUTF8StringEncoding];
}
- (NSProgress *)loadDataWithTypeIdentifier:(NSString *)type
          forItemProviderCompletionHandler:(void (^)(NSData *, NSError *))completion {
  return answer([self dataUsingEncoding:NSUTF8StringEncoding], completion);
}
@end

@implementation NSURL (NSItemProvider)
+ (NSArray<NSString *> *)readableTypeIdentifiersForItemProvider { return @[ @"public.url" ]; }
+ (NSArray<NSString *> *)writableTypeIdentifiersForItemProvider { return @[ @"public.url" ]; }
+ (instancetype)objectWithItemProviderData:(NSData *)data typeIdentifier:(NSString *)type error:(NSError **)error {
  NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  return s ? [self URLWithString:s] : nil;
}
- (NSProgress *)loadDataWithTypeIdentifier:(NSString *)type
          forItemProviderCompletionHandler:(void (^)(NSData *, NSError *))completion {
  return answer([self.absoluteString dataUsingEncoding:NSUTF8StringEncoding], completion);
}
@end

@implementation NSAttributedString (NSItemProvider)
+ (NSArray<NSString *> *)readableTypeIdentifiersForItemProvider { return @[ @"public.utf8-plain-text" ]; }
+ (NSArray<NSString *> *)writableTypeIdentifiersForItemProvider { return @[ @"public.utf8-plain-text" ]; }
+ (instancetype)objectWithItemProviderData:(NSData *)data typeIdentifier:(NSString *)type error:(NSError **)error {
  NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  return s ? [[self alloc] initWithString:s] : nil;
}
- (NSProgress *)loadDataWithTypeIdentifier:(NSString *)type
          forItemProviderCompletionHandler:(void (^)(NSData *, NSError *))completion {
  return answer([self.string dataUsingEncoding:NSUTF8StringEncoding], completion);
}
@end

@implementation UIImage (NSItemProvider)
+ (NSArray<NSString *> *)readableTypeIdentifiersForItemProvider { return @[ @"public.png", @"public.jpeg", @"public.image" ]; }
+ (NSArray<NSString *> *)writableTypeIdentifiersForItemProvider { return @[ @"public.png", @"public.jpeg" ]; }
+ (instancetype)objectWithItemProviderData:(NSData *)data typeIdentifier:(NSString *)type error:(NSError **)error {
  return [[self alloc] initWithData:data];
}
- (NSProgress *)loadDataWithTypeIdentifier:(NSString *)type
          forItemProviderCompletionHandler:(void (^)(NSData *, NSError *))completion {
  return answer([type isEqual:@"public.jpeg"] ? UIImageJPEGRepresentation(self, 0.9) : UIImagePNGRepresentation(self), completion);
}
@end

@implementation UIColor (NSItemProvider)
+ (NSArray<NSString *> *)readableTypeIdentifiersForItemProvider { return @[ @"com.apple.uikit.color" ]; }
+ (NSArray<NSString *> *)writableTypeIdentifiersForItemProvider { return @[ @"com.apple.uikit.color" ]; }
+ (instancetype)objectWithItemProviderData:(NSData *)data typeIdentifier:(NSString *)type error:(NSError **)error {
  return [NSKeyedUnarchiver unarchivedObjectOfClass:self fromData:data error:error];
}
- (NSProgress *)loadDataWithTypeIdentifier:(NSString *)type
          forItemProviderCompletionHandler:(void (^)(NSData *, NSError *))completion {
  return answer([NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:NULL], completion);
}
@end
