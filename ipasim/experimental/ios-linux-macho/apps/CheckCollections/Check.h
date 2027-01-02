// The checks of collection views: failures are printed with their line. The expected frames were worked out by hand from
// the documented rules; the arithmetic is beside them where it is not obvious.
#import <UIKit/UIKit.h>
extern int checks, failures;
void report(BOOL ok, const char *file, int line, const char *what, NSString *detail);
BOOL same(id a, id b);
#define CHECK(cond) do { BOOL ok_ = (cond) ? YES : NO; \
    report(ok_, __FILE__, __LINE__, #cond, ok_ ? nil : @"is false"); } while (0)
#define SAME(got, ...) do { id g_ = (got), w_ = (__VA_ARGS__); BOOL ok_ = same(g_, w_); \
    report(ok_, __FILE__, __LINE__, #got, ok_ ? nil : [NSString stringWithFormat:@"got <%@>, want <%@>", g_, w_]); } while (0)
#define INT(got, want) do { long long g_ = (long long)(got), w_ = (long long)(want); \
    report(g_ == w_, __FILE__, __LINE__, #got, \
           g_ == w_ ? nil : [NSString stringWithFormat:@"got %lld, want %lld", g_, w_]); } while (0)
#define REAL(got, want) do { double g_ = (got), w_ = (want); BOOL ok_ = fabs(g_ - w_) < 0.01; \
    report(ok_, __FILE__, __LINE__, #got, ok_ ? nil : [NSString stringWithFormat:@"got %g, want %g", g_, w_]); } while (0)
#define RECT(got, X, Y, W, H) do { CGRect g_ = (got), w_ = CGRectMake(X, Y, W, H); \
    BOOL ok_ = fabs(g_.origin.x - w_.origin.x) < 0.01 && fabs(g_.origin.y - w_.origin.y) < 0.01 && \
               fabs(g_.size.width - w_.size.width) < 0.01 && fabs(g_.size.height - w_.size.height) < 0.01; \
    report(ok_, __FILE__, __LINE__, #got, \
           ok_ ? nil : [NSString stringWithFormat:@"got %@, want %@", NSStringFromCGRect(g_), NSStringFromCGRect(w_)]); } while (0)
#define THROWS(...) do { NSString *got_ = @"nothing"; \
    @try { (void)(__VA_ARGS__); } @catch (NSException *e_) { got_ = e_.name; } \
    BOOL ok_ = [got_ isEqual:NSInternalInconsistencyException]; \
    report(ok_, __FILE__, __LINE__, #__VA_ARGS__, ok_ ? nil : [NSString stringWithFormat:@"threw %@", got_]); } while (0)
#define F(...) [NSString stringWithFormat:__VA_ARGS__]
#define P(section, row) [NSIndexPath indexPathForItem:row inSection:section]

@interface Cell : UICollectionViewCell
@property(nonatomic, readonly) UILabel *label;
@property(nonatomic) int reused;
@end
// A cell that Auto Layout sizes: side points of its own choice.
@interface SizedCell : UICollectionViewCell
- (void)wantWidth:(double)width height:(double)height;
@end
@interface Header : UICollectionReusableView
@property(nonatomic, readonly) UILabel *label;
@end

// Sections of texts, and what the view asked and said, in order.
@interface Source : NSObject <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@property(nonatomic) NSMutableArray<NSMutableArray<NSString *> *> *sections;
@property(nonatomic) NSMutableArray<NSString *> *log;  // nil: nothing is written down
@property(nonatomic, copy) CGSize (^size)(NSIndexPath *path);
@property(nonatomic, copy) void (^dress)(__kindof UICollectionViewCell *cell, NSIndexPath *path);
@property(nonatomic) NSString *cellIdentifier;
@property(nonatomic) BOOL movable;
+ (instancetype)counts:(NSArray<NSNumber *> *)counts;
- (NSArray<NSString *> *)take;  // the log so far, and empties it
@end
UICollectionView *grid(UICollectionViewLayout *layout, CGRect frame, Source *source);  // in the window, laid out
void done(UICollectionView *view);
CGRect at(UICollectionView *view, NSInteger section, NSInteger item);
NSString *path(NSIndexPath *p);
NSString *paths(NSArray<NSIndexPath *> *all);
NSArray<NSString *> *shown(UICollectionView *view);  // the texts of the cells in sight

void check_snapshot(void), check_flow(void), check_view(void), check_updates(void), check_layouts(void);
void check_compositional(void), check_diffable(void), check_lists(void);
@interface Demos : UITabBarController
@end
