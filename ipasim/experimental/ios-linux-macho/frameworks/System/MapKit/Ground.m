// What is drawn where a map would be: a grid of coordinates, and the places that the command `map` gave.
#import "MapKit_Private.h"

#define WORLD (MKMapSizeWorld.width)
// Lines at round degrees, a few to a screen, with their names at the edges.
void apx_draw_ground(CGContextRef context, ApxSight s, ApxGroundLook look) {
  CGSize size = s.size;
  [look.dark ? [UIColor colorWithRed:0.13 green:0.15 blue:0.18 alpha:1] : [UIColor colorWithRed:0.97 green:0.95 blue:0.91 alpha:1] setFill];
  UIRectFill((CGRect){CGPointZero, size});
  if (look.plain || !apx_sight_ok(s) || size.width <= 0) return;
  MKMapRect seen = apx_sight_rect(s);
  double wide = 100 * s.scale / WORLD * 360, step = pow(10, floor(log10(wide)));
  step *= wide / step > 5 ? 10 : wide / step > 2 ? 5 : 2;
  UIColor *line = look.dark ? [UIColor colorWithWhite:1 alpha:0.15] : [UIColor colorWithRed:0.72 green:0.8 blue:0.88 alpha:1];
  NSDictionary *a = @{NSFontAttributeName : [UIFont systemFontOfSize:9], NSForegroundColorAttributeName : [look.dark ? UIColor.whiteColor : UIColor.blackColor colorWithAlphaComponent:0.45]};
  int digits = MAX(0, (int)ceil(-log10(step)));
  double west = seen.origin.x / WORLD * 360 - 180, east = west + seen.size.width / WORLD * 360;
  double north = MKCoordinateForMapPoint(seen.origin).latitude;
  double south = MKCoordinateForMapPoint((MKMapPoint){seen.origin.x, MKMapRectGetMaxY(seen)}).latitude;
  BOOL turned = s.heading != 0;  // then the names have no edge to stand at
  CGContextSaveGState(context);
  if (turned) {
    CGContextTranslateCTM(context, size.width / 2, size.height / 2);
    CGContextRotateCTM(context, -s.heading * M_PI / 180);
    CGContextTranslateCTM(context, -size.width / 2, -size.height / 2);
  }
  MKMapPoint origin = {s.middle.x - size.width / 2 * s.scale, s.middle.y - size.height / 2 * s.scale};
  CGFloat top = (seen.origin.y - origin.y) / s.scale, left = (seen.origin.x - origin.x) / s.scale, high = seen.size.height / s.scale, broad = seen.size.width / s.scale;
  [line setFill];
  for (double v = ceil(west / step) * step; v <= east; v += step) {
    CGFloat x = ((v + 180) / 360 * WORLD - origin.x) / s.scale;
    UIRectFill(CGRectMake(round(x), top, 1, high));
    if (turned) continue;
    double shown = v - 360 * floor((v + 180) / 360);
    [[NSString stringWithFormat:@"%.*f°%@", digits, fabs(shown), shown < 0 ? @"W" : @"E"] drawAtPoint:CGPointMake(x + 3, size.height - 14) withAttributes:a];
    [line setFill];
  }
  for (double v = ceil(south / step) * step; v <= north; v += step) {
    CGFloat y = (MKMapPointForCoordinate(CLLocationCoordinate2DMake(v, 0)).y - origin.y) / s.scale;
    UIRectFill(CGRectMake(left, round(y), broad, 1));
    if (turned) continue;
    [[NSString stringWithFormat:@"%.*f°%@", digits, fabs(v), v < 0 ? @"S" : @"N"] drawAtPoint:CGPointMake(3, y + 2) withAttributes:a];
    [line setFill];
  }
  CGContextRestoreGState(context);
}
void apx_draw_places(CGContextRef context, ApxSight s, ApxGroundLook look, MKPointOfInterestFilter *filter) {
  UIColor *ink = look.dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.25 alpha:1];
  CGRect near = CGRectInset((CGRect){CGPointZero, s.size}, -20, -20);
  NSUInteger drawn = 0;
  for (MKMapItem *m in apx_map_places()) {
    if (!apx_map_shows(m, filter)) continue;
    CGPoint p = apx_sight_place(s, MKMapPointForCoordinate(m.placemark.coordinate));
    if (!CGRectContainsPoint(near, p)) continue;
    if (++drawn > 500) break;
    UIColor *own = apx_category_color(m.pointOfInterestCategory);
    if (look.muted) own = [own colorWithAlphaComponent:0.5];
    BOOL land = m._apxKind == ApxPlaceTerritory;
    NSDictionary *a = @{NSFontAttributeName : [UIFont systemFontOfSize:land ? 14 : 10 weight:UIFontWeightMedium], NSForegroundColorAttributeName : ink};
    CGSize t = [m.name sizeWithAttributes:a];
    if (!land) {
      [own setFill];
      [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(p.x - 6, p.y - 6, 12, 12)] fill];
    }
    [m.name drawAtPoint:CGPointMake(p.x - t.width / 2, land ? p.y - t.height / 2 : p.y + 7) withAttributes:a];
  }
}
