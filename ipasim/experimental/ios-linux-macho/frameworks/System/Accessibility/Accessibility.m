// Accessibility: the description of a chart and the details of an element. Nothing reads them out: they are values that an app writes and reads.
#import <Accessibility/Accessibility.h>

static NSAttributedString *plain(NSString *s) { return s ? [[NSAttributedString alloc] initWithString:s] : nil; }

@implementation AXCustomContent
+ (instancetype)customContentWithLabel:(NSString *)label value:(NSString *)value { return [self customContentWithAttributedLabel:plain(label ?: @"") attributedValue:plain(value ?: @"")]; }
+ (instancetype)customContentWithAttributedLabel:(NSAttributedString *)label attributedValue:(NSAttributedString *)value {
  AXCustomContent *c = [self new];
  c->_attributedLabel = [label copy];
  c->_attributedValue = [value copy];
  return c;
}
- (NSString *)label { return _attributedLabel.string; }
- (NSString *)value { return _attributedValue.string; }
- (id)copyWithZone:(NSZone *)zone {
  AXCustomContent *c = [self.class customContentWithAttributedLabel:_attributedLabel attributedValue:_attributedValue];
  c.importance = _importance;
  return c;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_attributedLabel forKey:@"label"];
  [coder encodeObject:_attributedValue forKey:@"value"];
  [coder encodeInteger:_importance forKey:@"importance"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) {
    _attributedLabel = [coder decodeObjectOfClass:NSAttributedString.class forKey:@"label"];
    _attributedValue = [coder decodeObjectOfClass:NSAttributedString.class forKey:@"value"];
    _importance = [coder decodeIntegerForKey:@"importance"];
  }
  return self;
}
@end

@implementation AXNumericDataAxisDescriptor
@synthesize attributedTitle = _attributedTitle;
- (instancetype)initWithTitle:(NSString *)title lowerBound:(double)lower upperBound:(double)upper gridlinePositions:(NSArray<NSNumber *> *)lines
    valueDescriptionProvider:(NSString * (^)(double))provider {
  return [self initWithAttributedTitle:plain(title) lowerBound:lower upperBound:upper gridlinePositions:lines valueDescriptionProvider:provider];
}
- (instancetype)initWithAttributedTitle:(NSAttributedString *)title lowerBound:(double)lower upperBound:(double)upper gridlinePositions:(NSArray<NSNumber *> *)lines
    valueDescriptionProvider:(NSString * (^)(double))provider {
  if ((self = [super init])) {
    _attributedTitle = [title copy];
    _lowerBound = lower;
    _upperBound = upper;
    _gridlinePositions = [lines copy] ?: @[];
    _valueDescriptionProvider = [provider copy];
  }
  return self;
}
- (NSString *)title { return _attributedTitle.string; }
- (void)setTitle:(NSString *)title { _attributedTitle = plain(title); }
- (id)copyWithZone:(NSZone *)zone {
  AXNumericDataAxisDescriptor *a = [[self.class alloc] initWithAttributedTitle:_attributedTitle lowerBound:_lowerBound upperBound:_upperBound
                                                             gridlinePositions:_gridlinePositions valueDescriptionProvider:_valueDescriptionProvider];
  a.scaleType = _scaleType;
  return a;
}
@end
@implementation AXCategoricalDataAxisDescriptor
@synthesize attributedTitle = _attributedTitle;
- (instancetype)initWithTitle:(NSString *)title categoryOrder:(NSArray<NSString *> *)order { return [self initWithAttributedTitle:plain(title) categoryOrder:order]; }
- (instancetype)initWithAttributedTitle:(NSAttributedString *)title categoryOrder:(NSArray<NSString *> *)order {
  if ((self = [super init])) {
    _attributedTitle = [title copy];
    _categoryOrder = [order copy];
  }
  return self;
}
- (NSString *)title { return _attributedTitle.string; }
- (void)setTitle:(NSString *)title { _attributedTitle = plain(title); }
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] initWithAttributedTitle:_attributedTitle categoryOrder:_categoryOrder]; }
@end

@implementation AXDataPointValue
+ (instancetype)valueWithNumber:(double)number {
  AXDataPointValue *v = [self new];
  v.number = number;
  return v;
}
+ (instancetype)valueWithCategory:(NSString *)category {
  AXDataPointValue *v = [self new];
  v.category = category;
  return v;
}
- (id)copyWithZone:(NSZone *)zone {
  AXDataPointValue *v = [self.class valueWithNumber:_number];
  v.category = _category;
  return v;
}
@end
@implementation AXDataPoint
- (instancetype)initWithX:(AXDataPointValue *)x y:(AXDataPointValue *)y { return [self initWithX:x y:y additionalValues:nil label:nil]; }
- (instancetype)initWithX:(AXDataPointValue *)x y:(AXDataPointValue *)y additionalValues:(NSArray<AXDataPointValue *> *)more { return [self initWithX:x y:y additionalValues:more label:nil]; }
- (instancetype)initWithX:(AXDataPointValue *)x y:(AXDataPointValue *)y additionalValues:(NSArray<AXDataPointValue *> *)more label:(NSString *)label {
  if ((self = [super init])) {
    _xValue = [x copy];
    _yValue = [y copy];
    _additionalValues = [more copy] ?: @[];
    _attributedLabel = plain(label);
  }
  return self;
}
- (NSString *)label { return _attributedLabel.string; }
- (void)setLabel:(NSString *)label { _attributedLabel = plain(label); }
- (id)copyWithZone:(NSZone *)zone {
  AXDataPoint *p = [[self.class alloc] initWithX:_xValue y:_yValue additionalValues:_additionalValues];
  p.attributedLabel = _attributedLabel;
  return p;
}
@end
@implementation AXDataSeriesDescriptor
- (instancetype)initWithName:(NSString *)name isContinuous:(BOOL)continuous dataPoints:(NSArray<AXDataPoint *> *)points {
  return [self initWithAttributedName:plain(name ?: @"") isContinuous:continuous dataPoints:points];
}
- (instancetype)initWithAttributedName:(NSAttributedString *)name isContinuous:(BOOL)continuous dataPoints:(NSArray<AXDataPoint *> *)points {
  if ((self = [super init])) {
    _attributedName = [name copy];
    _isContinuous = continuous;
    _dataPoints = [points copy];
  }
  return self;
}
- (NSString *)name { return _attributedName.string; }
- (void)setName:(NSString *)name { _attributedName = plain(name ?: @""); }
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] initWithAttributedName:_attributedName isContinuous:_isContinuous dataPoints:_dataPoints]; }
@end

@implementation AXChartDescriptor
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary xAxisDescriptor:(id<AXDataAxisDescriptor>)x yAxisDescriptor:(AXNumericDataAxisDescriptor *)y
    series:(NSArray<AXDataSeriesDescriptor *> *)series {
  return [self initWithTitle:title summary:summary xAxisDescriptor:x yAxisDescriptor:y additionalAxes:nil series:series];
}
- (instancetype)initWithTitle:(NSString *)title summary:(NSString *)summary xAxisDescriptor:(id<AXDataAxisDescriptor>)x yAxisDescriptor:(AXNumericDataAxisDescriptor *)y
    additionalAxes:(NSArray<id<AXDataAxisDescriptor>> *)axes series:(NSArray<AXDataSeriesDescriptor *> *)series {
  return [self initWithAttributedTitle:plain(title) summary:summary xAxisDescriptor:x yAxisDescriptor:y additionalAxes:axes series:series];
}
- (instancetype)initWithAttributedTitle:(NSAttributedString *)title summary:(NSString *)summary xAxisDescriptor:(id<AXDataAxisDescriptor>)x yAxisDescriptor:(AXNumericDataAxisDescriptor *)y
    additionalAxes:(NSArray<id<AXDataAxisDescriptor>> *)axes series:(NSArray<AXDataSeriesDescriptor *> *)series {
  if ((self = [super init])) {
    _attributedTitle = [title copy];
    _summary = [summary copy];
    _xAxis = x;
    _yAxis = y;
    _additionalAxes = [axes copy];
    _series = [series copy];
  }
  return self;
}
- (NSString *)title { return _attributedTitle.string; }
- (void)setTitle:(NSString *)title { _attributedTitle = plain(title); }
- (id)copyWithZone:(NSZone *)zone {
  AXChartDescriptor *c = [[self.class alloc] initWithAttributedTitle:_attributedTitle summary:_summary xAxisDescriptor:_xAxis yAxisDescriptor:_yAxis additionalAxes:_additionalAxes series:_series];
  c.contentDirection = _contentDirection;
  c.contentFrame = _contentFrame;
  return c;
}
@end
