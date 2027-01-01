#import "DYContainer.h"
#import "DYRuntime.h"

NSExceptionName const DYUnboundException = @"DYUnboundException";
NSExceptionName const DYCycleException = @"DYCycleException";

@interface DYContainerException ()
@property (nonatomic, copy) NSArray<NSString *> *path;
@end

@implementation DYContainerException
@end

@implementation DYContainer {
  NSMutableDictionary<NSString *, id (^)(DYContainer *)> *_factories;
  NSMutableDictionary<NSString *, id> *_shared;
  NSMutableSet<NSString *> *_sharedNames;
  NSMutableArray<NSString *> *_resolving;
}

- (instancetype)init {
  if ((self = [super init])) {
    _factories = [NSMutableDictionary dictionary];
    _shared = [NSMutableDictionary dictionary];
    _sharedNames = [NSMutableSet set];
    _resolving = [NSMutableArray array];
  }
  return self;
}

- (void)bind:(Protocol *)protocol toClass:(Class)cls {
  NSParameterAssert([cls conformsToProtocol:protocol]);
  [self bind:protocol
       shared:NO
      toBlock:^id(DYContainer *container) {
        id object = [cls new];
        [container injectInto:object];
        return object;
      }];
}

- (void)bind:(Protocol *)protocol shared:(BOOL)shared toBlock:(id (^)(DYContainer *))block {
  NSString *name = NSStringFromProtocol(protocol);
  _factories[name] = block;
  if (shared) [_sharedNames addObject:name];
}

- (void)fail:(NSExceptionName)name path:(NSArray *)path {
  NSString *reason = [NSString stringWithFormat:@"%@: %@", name, [path componentsJoinedByString:@" > "]];
  DYContainerException *exception = [[DYContainerException alloc] initWithName:name reason:reason userInfo:@{@"depth" : @(path.count)}];
  exception.path = path;
  @throw exception;
}

- (id)resolve:(Protocol *)protocol {
  NSString *name = NSStringFromProtocol(protocol);
  if (_shared[name]) return _shared[name];
  NSArray *path = [_resolving arrayByAddingObject:name];
  if (!_factories[name]) [self fail:DYUnboundException path:path];
  if ([_resolving containsObject:name]) [self fail:DYCycleException path:path];
  [_resolving addObject:name];
  @try {
    id object = _factories[name](self);
    if ([_sharedNames containsObject:name]) _shared[name] = object;
    return object;
  } @finally {
    [_resolving removeLastObject];
  }
}

- (id)objectForKeyedSubscript:(Protocol *)protocol { return [self resolve:protocol]; }

- (void)injectInto:(id)object {
  for (DYProperty *property in [DYProperty propertiesOfClass:[object class] upTo:NSObject.class]) {
    if (![property.protocolNames containsObject:@"DYInject"]) continue;
    for (NSString *name in property.protocolNames) {
      if ([name isEqualToString:@"DYInject"]) continue;
      Protocol *protocol = NSProtocolFromString(name);
      [object setValue:[self resolve:protocol] forKey:property.name];
    }
  }
}

@end
