#import "Managed_Private.h"

@interface ApxFetchedSection : NSObject <NSFetchedResultsSectionInfo>
@property (nonatomic, strong) NSString *name;
@property (nonatomic, strong) NSArray *objects;
@property (nonatomic) NSString *indexTitle;
@end
@implementation ApxFetchedSection
- (NSUInteger)numberOfObjects { return _objects.count; }
@end

@interface NSFetchedResultsController ()
- (NSOrderedCollectionDifference *)_apxDifference:(NSArray *)previous;
@end

static NSMapTable<id, NSIndexPath *> *pathsOf(NSArray *sections) {
  NSMapTable *paths = [NSMapTable strongToStrongObjectsMapTable];
  NSUInteger index = 0;
  for (ApxFetchedSection *section in sections) {
    NSUInteger row = 0;
    for (id object in section.objects) [paths setObject:[NSIndexPath indexPathForRow:row++ inSection:index] forKey:object];
    ++index;
  }
  return paths;
}

@implementation NSFetchedResultsController {
  NSMapTable<id, NSIndexPath *> *_paths;
}
+ (void)deleteCacheWithName:(NSString *)name {}  // there is none: sections are made again each time
- (instancetype)initWithFetchRequest:(NSFetchRequest *)request managedObjectContext:(NSManagedObjectContext *)context
                 sectionNameKeyPath:(NSString *)path cacheName:(NSString *)name {
  if ((self = [super init])) {
    _fetchRequest = request;
    _managedObjectContext = context;
    _sectionNameKeyPath = [path copy];
    _cacheName = [name copy];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxChanges:)
                                               name:NSManagedObjectContextObjectsDidChangeNotification object:context];
  }
  return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (BOOL)performFetch:(NSError **)error {
  NSArray *previous = _fetchedObjects;
  if (![self _apxFetch:error]) return NO;
  // A delegate that takes the whole content gets it at once. GUESS for the difference: from nothing, or from the last fetch.
  id<NSFetchedResultsControllerDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(controller:didChangeContentWithSnapshot:)])
    [delegate controller:self didChangeContentWithSnapshot:[self _apxSnapshot:nil]];
  else if (!_sectionNameKeyPath && [delegate respondsToSelector:@selector(controller:didChangeContentWithDifference:)])
    [delegate controller:self didChangeContentWithDifference:[self _apxDifference:previous]];
  return YES;
}
// Section names and object identifiers. Objects with other values count as reloaded. GUESS: whether a phone reloads or
// reconfigures them is not said.
- (NSDiffableDataSourceSnapshot *)_apxSnapshot:(NSSet *)changed {
  NSDiffableDataSourceSnapshot *snapshot = [NSDiffableDataSourceSnapshot new];
  NSMutableArray *ids = [NSMutableArray array];
  for (ApxFetchedSection *section in _sections) {
    [snapshot appendSectionsWithIdentifiers:@[section.name]];
    [snapshot appendItemsWithIdentifiers:[section.objects valueForKey:@"objectID"] intoSectionWithIdentifier:section.name];
    for (NSManagedObject *o in section.objects) if ([changed containsObject:o]) [ids addObject:o.objectID];
  }
  if (ids.count) [snapshot reloadItemsWithIdentifiers:ids];
  return snapshot;
}
- (NSOrderedCollectionDifference *)_apxDifference:(NSArray *)previous {
  return [[_fetchedObjects valueForKey:@"objectID"] differenceFromArray:[previous valueForKey:@"objectID"] ?: @[]];
}
- (NSString *)sectionIndexTitleForSectionName:(NSString *)name {
  if ([self.delegate respondsToSelector:@selector(controller:sectionIndexTitleForSectionName:)])
    return [self.delegate controller:self sectionIndexTitleForSectionName:name];
  return name.length ? [name substringToIndex:1].uppercaseString : nil;
}
- (NSArray *)sectionIndexTitles {
  NSMutableOrderedSet *titles = [NSMutableOrderedSet orderedSet];
  if (_sectionNameKeyPath) for (ApxFetchedSection *s in _sections) if (s.indexTitle) [titles addObject:s.indexTitle];
  return titles.array;
}
- (NSInteger)sectionForSectionIndexTitle:(NSString *)title atIndex:(NSInteger)index {
  NSUInteger found = [_sections indexOfObjectPassingTest:^BOOL(ApxFetchedSection *s, NSUInteger i, BOOL *stop) { return [s.indexTitle isEqual:title]; }];
  if (found == NSNotFound) [NSException raise:NSInvalidArgumentException format:@"No section has the index title %@.", title];
  return found;
}
- (BOOL)_apxFetch:(NSError **)error {
  NSArray *result = [_managedObjectContext executeFetchRequest:_fetchRequest error:error];
  if (!result) return NO;
  _fetchedObjects = [result copy];
  NSMutableArray *groups = [NSMutableArray array];
  NSUInteger start = 0;
  while (start < result.count) {
    ApxFetchedSection *section = [ApxFetchedSection new];
    section.name = _sectionNameKeyPath ? [[result[start] valueForKeyPath:_sectionNameKeyPath] description] ?: @"" : @"";
    NSUInteger end = start + 1;
    while (end < result.count && (!_sectionNameKeyPath ||
           [section.name isEqual:([[result[end] valueForKeyPath:_sectionNameKeyPath] description] ?: @"")])) ++end;
    section.indexTitle = [self sectionIndexTitleForSectionName:section.name];
    section.objects = [result subarrayWithRange:NSMakeRange(start, end - start)];
    [groups addObject:section];
    start = end;
  }
  if (!groups.count && !_sectionNameKeyPath) {  // without a key path there is one section, also of nothing (GUESS, as published apps count on it)
    ApxFetchedSection *section = [ApxFetchedSection new];
    section.name = @"";
    section.objects = @[];
    [groups addObject:section];
  }
  _sections = [groups copy];
  _paths = pathsOf(_sections);
  return YES;
}
- (id)objectAtIndexPath:(NSIndexPath *)path { return _sections[path.section].objects[path.row]; }
- (NSIndexPath *)indexPathForObject:(id)object { return [_paths objectForKey:object]; }
- (void)_apxChanges:(NSNotification *)notification {
  if (!_fetchedObjects) return;
  NSArray *previous = _fetchedObjects, *before = _sections;
  NSMapTable *paths = _paths;
  if (![self _apxFetch:NULL]) { apx_gap("Core Data: results controller refetch failed"); return; }
  id<NSFetchedResultsControllerDelegate> delegate = self.delegate;
  if (!delegate) return;
  NSMutableSet *changed = [NSMutableSet set];
  for (NSString *field in @[NSUpdatedObjectsKey, NSRefreshedObjectsKey])
    if (notification.userInfo[field]) [changed unionSet:notification.userInfo[field]];
  [changed intersectSet:[NSSet setWithArray:_fetchedObjects]];
  if (!changed.count && [previous isEqual:_fetchedObjects]) return;
  // The two that take the content as a whole replace the others.
  if ([delegate respondsToSelector:@selector(controller:didChangeContentWithSnapshot:)]) {
    [delegate controller:self didChangeContentWithSnapshot:[self _apxSnapshot:changed]];
    return;
  }
  if (!_sectionNameKeyPath && [delegate respondsToSelector:@selector(controller:didChangeContentWithDifference:)]) {
    [delegate controller:self didChangeContentWithDifference:[self _apxDifference:previous]];
    return;
  }
  if ([delegate respondsToSelector:@selector(controllerWillChangeContent:)]) [delegate controllerWillChangeContent:self];
  if (_sectionNameKeyPath && [delegate respondsToSelector:@selector(controller:didChangeSection:atIndex:forChangeType:)]) {
    NSArray *oldNames = [before valueForKey:@"name"], *newNames = [_sections valueForKey:@"name"];
    for (NSUInteger i = 0; i < before.count; ++i)
      if (![newNames containsObject:oldNames[i]]) [delegate controller:self didChangeSection:before[i] atIndex:i forChangeType:NSFetchedResultsChangeDelete];
    for (NSUInteger i = 0; i < _sections.count; ++i)
      if (![oldNames containsObject:newNames[i]]) [delegate controller:self didChangeSection:_sections[i] atIndex:i forChangeType:NSFetchedResultsChangeInsert];
  }
  if ([delegate respondsToSelector:@selector(controller:didChangeObject:atIndexPath:forChangeType:newIndexPath:)]) {
    for (id o in previous) if (![_paths objectForKey:o])
      [delegate controller:self didChangeObject:o atIndexPath:[paths objectForKey:o] forChangeType:NSFetchedResultsChangeDelete newIndexPath:nil];
    for (id o in _fetchedObjects) {
      NSIndexPath *old = [paths objectForKey:o], *new = [_paths objectForKey:o];
      if (!old) [delegate controller:self didChangeObject:o atIndexPath:nil forChangeType:NSFetchedResultsChangeInsert newIndexPath:new];
      else if ([changed containsObject:o]) {
        BOOL moved = ![old isEqual:new];
        [delegate controller:self didChangeObject:o atIndexPath:old
               forChangeType:moved ? NSFetchedResultsChangeMove : NSFetchedResultsChangeUpdate newIndexPath:new];
      }
    }
  }
  if ([delegate respondsToSelector:@selector(controllerDidChangeContent:)]) [delegate controllerDidChangeContent:self];
}
@end
