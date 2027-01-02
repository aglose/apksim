#import "PLMonthLayout.h"

NSString *const PLWeekendDecorationKind = @"PLWeekendDecoration";

static const NSInteger PLColumns = 7;

@interface PLWeekendView : UICollectionReusableView
@end

@implementation PLWeekendView

- (instancetype)initWithFrame:(CGRect)frame
{
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = UIColor.secondarySystemBackgroundColor;
        self.layer.cornerRadius = 6;
        self.userInteractionEnabled = NO;
    }
    return self;
}

@end

@implementation PLMonthLayout

- (instancetype)init
{
    if (self = [super init]) {
        self.minimumInteritemSpacing = 0;
        self.minimumLineSpacing = 0;
        self.headerReferenceSize = CGSizeMake(0, 24);
        _weekendColumns = [NSIndexSet indexSet];
        [self registerClass:PLWeekendView.class forDecorationViewOfKind:PLWeekendDecorationKind];
    }
    return self;
}

- (void)setWeekendColumns:(NSIndexSet *)weekendColumns
{
    _weekendColumns = [weekendColumns copy];
    [self invalidateLayout];
}

- (void)prepareLayout
{
    CGSize size = self.collectionView.bounds.size;
    NSInteger rows = [self.collectionView numberOfSections] > 0 ? ([self.collectionView numberOfItemsInSection:0] + PLColumns - 1) / PLColumns : 0;
    if (rows > 0 && size.width > 0) {
        // Whole points: the rest of the width goes to the side insets.
        CGFloat width = floor(size.width / PLColumns);
        CGFloat side = (size.width - width * PLColumns) / 2;
        self.itemSize = CGSizeMake(width, floor((size.height - self.headerReferenceSize.height) / rows));
        self.sectionInset = UIEdgeInsetsMake(0, floor(side), 0, ceil(side));
    }
    [super prepareLayout];
}

- (BOOL)shouldInvalidateLayoutForBoundsChange:(CGRect)newBounds
{
    return !CGSizeEqualToSize(newBounds.size, self.collectionView.bounds.size);
}

- (NSArray<UICollectionViewLayoutAttributes *> *)layoutAttributesForElementsInRect:(CGRect)rect
{
    NSMutableArray *all = [[super layoutAttributesForElementsInRect:rect] mutableCopy];
    [self.weekendColumns enumerateIndexesUsingBlock:^(NSUInteger column, BOOL *stop) {
        NSIndexPath *indexPath = [NSIndexPath indexPathForItem:column inSection:0];
        UICollectionViewLayoutAttributes *weekend = [self layoutAttributesForDecorationViewOfKind:PLWeekendDecorationKind atIndexPath:indexPath];
        if (weekend && CGRectIntersectsRect(weekend.frame, rect)) [all addObject:weekend];
    }];
    return all;
}

- (UICollectionViewLayoutAttributes *)layoutAttributesForDecorationViewOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)indexPath
{
    if (self.collectionView.numberOfSections == 0 || [self.collectionView numberOfItemsInSection:0] < PLColumns) return nil;
    CGRect top = [self layoutAttributesForItemAtIndexPath:indexPath].frame;
    UICollectionViewLayoutAttributes *attributes = [UICollectionViewLayoutAttributes layoutAttributesForDecorationViewOfKind:kind
                                                                                                               withIndexPath:indexPath];
    attributes.frame = CGRectMake(CGRectGetMinX(top) + 1, 0, CGRectGetWidth(top) - 2, self.collectionViewContentSize.height);
    attributes.zIndex = -1;
    return attributes;
}

@end
