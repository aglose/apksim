//  EconomyGraphView.h - one horizontal bar per vehicle; green below 8 l/100 km, red above.

@interface EconomyGraphView : UIView {
  NSArray *values_;
  NSArray *labels_;
}
- (void)setValues:(NSArray *)values labels:(NSArray *)labels;
@end
