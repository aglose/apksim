#import "Collection_Private.h"

// How one item or group is to be laid out, compiled from the objects of the app so that thousands of groups can be
// placed without messaging. Axes: 0 across the screen, 1 down.
typedef struct {
  enum { ApxFractionOfWidth, ApxFractionOfHeight, ApxAbsolute, ApxEstimated, ApxUniform } type;
  double value;
} ApxDim;
typedef struct {
  BOOL flexible;
  double value;
} ApxGap;
typedef struct ApxNode {
  enum { ApxLeaf, ApxGroup, ApxCustom } kind;
  int axis;             // of a group: along which its children follow each other
  ApxDim size[2];
  double inset[2][2];   // by axis: before, after
  ApxGap edge[2][2];
  ApxGap between;
  int repeat;           // how many children; 0: as many as fit
  BOOL equal;           // they share the length of the group, whatever they say themselves
  int childCount;
  struct ApxNode *children;
  __unsafe_unretained NSArray<NSCollectionLayoutSupplementaryItem *> *extras;
  __unsafe_unretained NSCollectionLayoutGroupCustomItemProvider provider;
  int customCount;      // the provider's answer, the same for every group of a section
  CGRect *custom;
  NSInteger *customZ;
} ApxNode;

@interface NSCollectionLayoutItem () {
 @package
  NSCollectionLayoutSize *_layoutSize;
  NSArray<NSCollectionLayoutSupplementaryItem *> *_supplementaryItems;
}
- (void)_apxCompile:(ApxNode *)node;
@end
@interface NSCollectionLayoutSection () {
 @package
  NSCollectionLayoutGroup *_group;
  UICollectionLayoutListConfiguration *_list;
}
@end
void apx_free_node(ApxNode *node);  // and what is below it, but not the node itself
ApxDim apx_dim(NSCollectionLayoutDimension *dimension);
double apx_length(ApxDim dim, const double room[2]);

// The size of what holds a section or a group, for the app's blocks.
@interface ApxEnvironment : NSObject <NSCollectionLayoutEnvironment, NSCollectionLayoutContainer>
- (instancetype)initWithSize:(CGSize)size insets:(NSDirectionalEdgeInsets)insets traits:(UITraitCollection *)traits;
@end

@interface UICollectionLayoutListConfiguration (ApxList)
// item -1: a header or footer
- (void)_apxDress:(UICollectionViewLayoutAttributes *)a
             item:(NSInteger)item
               of:(NSInteger)count
          section:(NSInteger)section;
- (double)_apxSpaceAbove:(NSInteger)section;
- (BOOL)_apxSwipes;
@end
