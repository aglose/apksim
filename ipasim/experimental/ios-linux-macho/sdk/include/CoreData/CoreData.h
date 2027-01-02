#ifndef APX_COREDATA_H
#define APX_COREDATA_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const NSSQLiteStoreType, *const NSBinaryStoreType, *const NSInMemoryStoreType;
FOUNDATION_EXPORT NSString *const NSMigratePersistentStoresAutomaticallyOption,
    *const NSInferMappingModelAutomaticallyOption;
FOUNDATION_EXPORT NSNotificationName const NSManagedObjectContextDidSaveNotification,
    NSManagedObjectContextWillSaveNotification, NSManagedObjectContextObjectsDidChangeNotification,
    NSPersistentStoreRemoteChangeNotification;
FOUNDATION_EXPORT NSString *const NSPersistentStoreURLKey, *const NSPersistentHistoryTokenKey;
FOUNDATION_EXPORT NSString *const NSStoreTypeKey, *const NSStoreUUIDKey, *const NSStoreModelVersionHashesKey,
    *const NSReadOnlyPersistentStoreOption,
    *const NSPersistentStoreFileProtectionKey, *const NSPersistentStoreTimeoutOption,
    *const NSPersistentStoreForceDestroyOption, *const NSSQLiteAnalyzeOption, *const NSSQLiteManualVacuumOption;
FOUNDATION_EXPORT NSString *const NSInsertedObjectsKey, *const NSUpdatedObjectsKey, *const NSDeletedObjectsKey,
    *const NSRefreshedObjectsKey;
FOUNDATION_EXPORT NSString *const NSInsertedObjectIDsKey, *const NSUpdatedObjectIDsKey, *const NSDeletedObjectIDsKey,
    *const NSPersistentHistoryTrackingKey, *const NSPersistentStoreRemoteChangeNotificationPostOptionKey,
    *const NSSQLitePragmasOption;
FOUNDATION_EXPORT NSString *const NSValidationObjectErrorKey, *const NSValidationKeyErrorKey,
    *const NSValidationPredicateErrorKey, *const NSValidationValueErrorKey,
    *const NSAffectedStoresErrorKey, *const NSAffectedObjectsErrorKey,
    *const NSPersistentStoreSaveConflictsErrorKey, *const NSDetailedErrorsKey;
enum {
  NSManagedObjectValidationError = 1550,
  NSManagedObjectConstraintValidationError = 1551,
  NSValidationMultipleErrorsError = 1560,
  NSValidationMissingMandatoryPropertyError = 1570,
  NSValidationRelationshipLacksMinimumCountError = 1580,
  NSValidationRelationshipExceedsMaximumCountError = 1590,
  NSValidationRelationshipDeniedDeleteError = 1600,
  NSValidationNumberTooLargeError = 1610,
  NSValidationNumberTooSmallError = 1620,
  NSValidationDateTooLateError = 1630,
  NSValidationDateTooSoonError = 1640,
  NSValidationInvalidDateError = 1650,
  NSValidationStringTooLongError = 1660,
  NSValidationStringTooShortError = 1670,
  NSValidationStringPatternMatchingError = 1680,
  NSValidationInvalidURIError = 1690,
  NSManagedObjectReferentialIntegrityError = 133000,
  NSManagedObjectMergeError = 133020,
  NSManagedObjectConstraintMergeError = 133021,
  NSPersistentStoreInvalidTypeError = 134000,
  NSPersistentStoreSaveError = 134030,
  NSPersistentStoreSaveConflictsError = 134050,
  NSCoreDataError = 134060,
  NSPersistentStoreOperationError = 134070,
  NSPersistentStoreOpenError = 134080,
  NSPersistentStoreTimeoutError = 134090,
  NSPersistentStoreIncompatibleVersionHashError = 134100,
  NSMigrationError = 134110,
};
@class NSEntityDescription, NSManagedObject, NSManagedObjectContext, NSManagedObjectModel, NSPersistentStoreCoordinator;
@class NSPersistentStore, NSFetchRequest, NSPersistentStoreDescription, NSMergeConflict;
typedef NS_ENUM(NSUInteger, NSAttributeType) {
  NSUndefinedAttributeType NS_SWIFT_NAME(undefinedAttributeType) = 0,
  NSInteger16AttributeType NS_SWIFT_NAME(integer16AttributeType) = 100,
  NSInteger32AttributeType NS_SWIFT_NAME(integer32AttributeType) = 200,
  NSInteger64AttributeType NS_SWIFT_NAME(integer64AttributeType) = 300,
  NSDecimalAttributeType NS_SWIFT_NAME(decimalAttributeType) = 400,
  NSDoubleAttributeType NS_SWIFT_NAME(doubleAttributeType) = 500,
  NSFloatAttributeType NS_SWIFT_NAME(floatAttributeType) = 600,
  NSStringAttributeType NS_SWIFT_NAME(stringAttributeType) = 700,
  NSBooleanAttributeType NS_SWIFT_NAME(booleanAttributeType) = 800,
  NSDateAttributeType NS_SWIFT_NAME(dateAttributeType) = 900,
  NSBinaryDataAttributeType NS_SWIFT_NAME(binaryDataAttributeType) = 1000,
  NSUUIDAttributeType NS_SWIFT_NAME(UUIDAttributeType) = 1100,
  NSURIAttributeType NS_SWIFT_NAME(URIAttributeType) = 1200,
  NSTransformableAttributeType NS_SWIFT_NAME(transformableAttributeType) = 1800,
  NSObjectIDAttributeType NS_SWIFT_NAME(objectIDAttributeType) = 2000,
  NSCompositeAttributeType NS_SWIFT_NAME(compositeAttributeType) = 2100,
};
typedef NS_ENUM(NSUInteger, NSDeleteRule) {
  NSNoActionDeleteRule, NSNullifyDeleteRule, NSCascadeDeleteRule, NSDenyDeleteRule
};
@interface NSPropertyDescription : NSObject
@property (copy) NSString *name;
@property (readonly, nullable, weak) NSEntityDescription *entity;
@property (getter=isOptional) BOOL optional;
@property (getter=isTransient) BOOL transient;
@property (copy, nullable) NSString *renamingIdentifier;
@property (nullable, copy) NSDictionary *userInfo;
@property (getter=isIndexedBySpotlight) BOOL indexedBySpotlight;
@property (readonly, copy) NSArray<NSPredicate *> *validationPredicates;
@property (readonly, copy) NSArray *validationWarnings;
- (void)setValidationPredicates:(nullable NSArray<NSPredicate *> *)validationPredicates
         withValidationWarnings:(nullable NSArray<NSString *> *)validationWarnings;
@end
@interface NSAttributeDescription : NSPropertyDescription
@property NSAttributeType attributeType;
@property (nullable, copy) NSString *attributeValueClassName;
@property (nullable, copy) NSString *valueTransformerName;
@property BOOL allowsExternalBinaryDataStorage;
@property (nullable, strong) id defaultValue;
@end
@interface NSCompositeAttributeDescription : NSAttributeDescription
@property (copy) NSArray<NSAttributeDescription *> *elements;
@end
@interface NSDerivedAttributeDescription : NSAttributeDescription  // its value is made at each save
@property (strong, nullable) NSExpression *derivationExpression;
@end
typedef NS_ENUM(NSUInteger, NSFetchIndexElementType) { NSFetchIndexElementTypeBinary, NSFetchIndexElementTypeRTree };
@class NSFetchIndexDescription;
@interface NSFetchIndexElementDescription : NSObject <NSCopying>
- (instancetype)initWithProperty:(NSPropertyDescription *)property collationType:(NSFetchIndexElementType)collationType;
@property (readonly, nullable) NSPropertyDescription *property;
@property (readonly, nullable) NSString *propertyName;
@property NSFetchIndexElementType collationType;
@property (getter=isAscending) BOOL ascending;
@property (nonatomic, readonly, weak, nullable) NSFetchIndexDescription *indexDescription;
@end
@interface NSFetchIndexDescription : NSObject <NSCopying>  // an index makes a store faster, not different: here it is only kept
- (instancetype)initWithName:(NSString *)name elements:(nullable NSArray<NSFetchIndexElementDescription *> *)elements;
@property (copy) NSString *name;
@property (copy) NSArray<NSFetchIndexElementDescription *> *elements;
@property (nonatomic, readonly, weak, nullable) NSEntityDescription *entity;
@property (copy, nullable) NSPredicate *partialIndexPredicate;
@end
@interface NSRelationshipDescription : NSPropertyDescription
@property (nullable, weak) NSEntityDescription *destinationEntity;
@property (nullable, weak) NSRelationshipDescription *inverseRelationship;
@property NSUInteger minCount, maxCount;
@property (readonly, getter=isToMany) BOOL toMany;
@property (getter=isOrdered) BOOL ordered;
@property NSDeleteRule deleteRule;
@end
@interface NSEntityDescription : NSObject
@property (readonly, copy) NSData *versionHash;
@property (copy, nullable) NSString *managedObjectClassName;
@property (nonatomic, copy) NSArray<__kindof NSPropertyDescription *> *properties;
@property (readonly, copy) NSDictionary<NSString *, __kindof NSPropertyDescription *> *propertiesByName;
@property (readonly, copy) NSDictionary<NSString *, NSAttributeDescription *> *attributesByName;
@property (readonly, copy) NSDictionary<NSString *, NSRelationshipDescription *> *relationshipsByName;
+ (nullable NSEntityDescription *)entityForName:(NSString *)entityName
                         inManagedObjectContext:(NSManagedObjectContext *)context;
+ (__kindof NSManagedObject *)insertNewObjectForEntityForName:(NSString *)entityName
                                       inManagedObjectContext:(NSManagedObjectContext *)context;
@property (nullable, copy) NSString *name;
@property (getter=isAbstract) BOOL abstract;
@property (nonatomic, copy) NSArray<NSEntityDescription *> *subentities;
@property (readonly, copy) NSDictionary<NSString *, NSEntityDescription *> *subentitiesByName;
@property (readonly, nullable, weak) NSEntityDescription *superentity;
@property (nullable, copy) NSDictionary *userInfo;
@property (nullable, copy) NSString *renamingIdentifier;
@property (copy) NSArray<NSArray<id> *> *uniquenessConstraints;
@property (nonatomic, copy) NSArray<NSFetchIndexDescription *> *indexes;
@property (nonatomic, strong, nullable) NSExpression *coreSpotlightDisplayNameExpression;
- (BOOL)isKindOfEntity:(NSEntityDescription *)entity;
- (NSArray<NSRelationshipDescription *> *)relationshipsWithDestinationEntity:(NSEntityDescription *)entity;
@end
// What a fetch hands out: objects, their ids, dictionaries or a count.
@protocol NSFetchRequestResult <NSObject>
@end
@interface NSNumber (NSFetchedResultSupport) <NSFetchRequestResult>
@end
@interface NSDictionary (NSFetchedResultSupport) <NSFetchRequestResult>
@end
@interface NSManagedObjectID : NSObject <NSCopying, NSFetchRequestResult>
@property (readonly) NSEntityDescription *entity;
@property (readonly, nullable) NSPersistentStore *persistentStore;
@property (readonly, getter=isTemporaryID) BOOL temporaryID;
- (NSURL *)URIRepresentation;
@end
@interface NSManagedObject : NSObject <NSFetchRequestResult>
+ (NSEntityDescription *)entity;
+ (NSFetchRequest *)fetchRequest;
- (instancetype)initWithEntity:(NSEntityDescription *)entity insertIntoManagedObjectContext:(nullable NSManagedObjectContext *)context;
@property (readonly, nonatomic, getter=isInserted) BOOL inserted;
@property (readonly, nonatomic, getter=isUpdated) BOOL updated;
@property (readonly, nonatomic, getter=isDeleted) BOOL deleted;
@property (readonly, nonatomic, getter=isFault) BOOL fault;
@property (readonly, nonatomic) BOOL hasChanges;
- (nullable id)primitiveValueForKey:(NSString *)key;
- (void)setPrimitiveValue:(nullable id)value forKey:(NSString *)key;
- (NSDictionary<NSString *, id> *)changedValues;
- (NSDictionary<NSString *, id> *)changedValuesForCurrentEvent;
- (NSDictionary<NSString *, id> *)committedValuesForKeys:(nullable NSArray<NSString *> *)keys;
@property (readonly, nonatomic) BOOL hasPersistentChangedValues;
@property (nonatomic, readonly) NSUInteger faultingState;
- (BOOL)hasFaultForRelationshipNamed:(NSString *)key;
- (NSArray<NSManagedObjectID *> *)objectIDsForRelationshipNamed:(NSString *)key;
- (void)willAccessValueForKey:(nullable NSString *)key;
- (void)didAccessValueForKey:(nullable NSString *)key;
- (BOOL)validateValue:(id _Nullable *_Nonnull)value forKey:(NSString *)key error:(NSError **)error;
- (BOOL)validateForInsert:(NSError **)error;
- (BOOL)validateForUpdate:(NSError **)error;
- (BOOL)validateForDelete:(NSError **)error;
- (void)willTurnIntoFault;
- (void)didTurnIntoFault;
- (void)awakeFromInsert;
- (void)awakeFromFetch;
- (void)willSave;
- (void)didSave;
- (void)prepareForDeletion;
- (instancetype)initWithContext:(NSManagedObjectContext *)moc;
@property (nullable, nonatomic, readonly, weak) NSManagedObjectContext *managedObjectContext;
@property (nonatomic, readonly) NSManagedObjectID *objectID;
@property (nonatomic, readonly, strong) NSEntityDescription *entity;
@end
typedef NS_OPTIONS(NSUInteger, NSFetchRequestResultType) {
  NSManagedObjectResultType = 0, NSManagedObjectIDResultType = 1, NSDictionaryResultType = 2, NSCountResultType = 4,
};
typedef NS_ENUM(NSUInteger, NSPersistentStoreRequestType) {
  NSFetchRequestType = 1, NSSaveRequestType, NSBatchUpdateRequestType, NSBatchDeleteRequestType, NSBatchInsertRequestType, NSPersistentHistoryRequestType = 8
};
@interface NSPersistentStoreRequest : NSObject <NSCopying>
@property (nullable, copy) NSArray<NSPersistentStore *> *affectedStores;
@property (readonly) NSPersistentStoreRequestType requestType;
@end
@interface NSPersistentStoreResult : NSObject
@end
@interface NSFetchRequest<__covariant ResultType : id<NSFetchRequestResult>> : NSPersistentStoreRequest
+ (instancetype)fetchRequestWithEntityName:(NSString *)entityName;
- (instancetype)initWithEntityName:(NSString *)entityName;
@property (nullable, nonatomic) NSEntityDescription *entity;
@property (nullable, nonatomic, readonly) NSString *entityName;
@property (nullable, nonatomic) NSPredicate *predicate;
@property (nullable, nonatomic) NSArray<NSSortDescriptor *> *sortDescriptors;
@property (nonatomic) NSFetchRequestResultType resultType;
@property (nonatomic) BOOL returnsObjectsAsFaults;
@property (nonatomic, nullable, copy) NSArray *propertiesToFetch;
@property (nonatomic) NSUInteger fetchLimit, fetchOffset, fetchBatchSize;
@property (nonatomic) BOOL includesSubentities, includesPropertyValues, includesPendingChanges, returnsDistinctResults,
    shouldRefreshRefetchedObjects;
@property (nonatomic, nullable, copy) NSArray<NSString *> *relationshipKeyPathsForPrefetching;
@property (nonatomic, nullable, copy) NSArray *propertiesToGroupBy;
@property (nonatomic, nullable, strong) NSPredicate *havingPredicate;
- (nullable NSArray<ResultType> *)execute:(NSError **)error;
@end
typedef NS_ENUM(NSUInteger, NSBatchInsertRequestResultType) {
  NSBatchInsertRequestResultTypeStatusOnly, NSBatchInsertRequestResultTypeObjectIDs, NSBatchInsertRequestResultTypeCount
};
typedef NS_ENUM(NSUInteger, NSBatchUpdateRequestResultType) {
  NSStatusOnlyResultType, NSUpdatedObjectIDsResultType, NSUpdatedObjectsCountResultType
};
typedef NS_ENUM(NSUInteger, NSBatchDeleteRequestResultType) {
  NSBatchDeleteResultTypeStatusOnly, NSBatchDeleteResultTypeObjectIDs, NSBatchDeleteResultTypeCount
};
@interface NSBatchInsertRequest : NSPersistentStoreRequest
+ (instancetype)batchInsertRequestWithEntityName:(NSString *)name
                               dictionaryHandler:(BOOL (^)(NSMutableDictionary<NSString *, id> *dictionary))handler;
+ (instancetype)batchInsertRequestWithEntityName:(NSString *)name
                            managedObjectHandler:(BOOL (^)(NSManagedObject *object))handler;
- (instancetype)initWithEntity:(NSEntityDescription *)entity
             dictionaryHandler:(BOOL (^)(NSMutableDictionary<NSString *, id> *dictionary))handler;
- (instancetype)initWithEntity:(NSEntityDescription *)entity managedObjectHandler:(BOOL (^)(NSManagedObject *object))handler;
- (instancetype)initWithEntityName:(NSString *)name
                 dictionaryHandler:(BOOL (^)(NSMutableDictionary<NSString *, id> *dictionary))handler;
- (instancetype)initWithEntityName:(NSString *)name managedObjectHandler:(BOOL (^)(NSManagedObject *object))handler;
@property (nullable, copy) BOOL (^dictionaryHandler)(NSMutableDictionary<NSString *, id> *obj);
@property (nullable, copy) BOOL (^managedObjectHandler)(NSManagedObject *obj);
+ (instancetype)batchInsertRequestWithEntityName:(NSString *)name objects:(NSArray<NSDictionary<NSString *, id> *> *)objects;
- (instancetype)initWithEntityName:(NSString *)name objects:(NSArray<NSDictionary<NSString *, id> *> *)objects;
- (instancetype)initWithEntity:(NSEntityDescription *)entity objects:(NSArray<NSDictionary<NSString *, id> *> *)objects;
@property (readonly, nullable) NSEntityDescription *entity;
@property (readonly, copy) NSString *entityName;
@property (nullable, copy) NSArray<NSDictionary<NSString *, id> *> *objectsToInsert;
@property NSBatchInsertRequestResultType resultType;
@end
@interface NSBatchInsertResult : NSPersistentStoreResult
@property (readonly, nullable) id result;
@property (readonly) NSBatchInsertRequestResultType resultType;
@end
@interface NSBatchUpdateRequest : NSPersistentStoreRequest
+ (instancetype)batchUpdateRequestWithEntityName:(NSString *)name;
- (instancetype)initWithEntityName:(NSString *)name;
- (instancetype)initWithEntity:(NSEntityDescription *)entity;
@property (readonly, nullable) NSEntityDescription *entity;
@property (readonly, copy) NSString *entityName;
@property (nullable) NSPredicate *predicate;
@property (nullable, copy) NSDictionary *propertiesToUpdate;
@property BOOL includesSubentities;
@property NSBatchUpdateRequestResultType resultType;
@end
@interface NSBatchUpdateResult : NSPersistentStoreResult
@property (readonly, nullable) id result;
@property (readonly) NSBatchUpdateRequestResultType resultType;
@end
@interface NSBatchDeleteRequest : NSPersistentStoreRequest
- (instancetype)initWithFetchRequest:(NSFetchRequest *)fetch;
- (instancetype)initWithObjectIDs:(NSArray<NSManagedObjectID *> *)objects;
@property (readonly, copy) NSFetchRequest *fetchRequest;
@property NSBatchDeleteRequestResultType resultType;
@end
@interface NSBatchDeleteResult : NSPersistentStoreResult
@property (readonly, nullable) id result;
@property (readonly) NSBatchDeleteRequestResultType resultType;
@end
@interface NSManagedObjectModel : NSObject <NSCopying>
@property (nonatomic, copy) NSArray<NSEntityDescription *> *entities;
+ (nullable NSManagedObjectModel *)mergedModelFromBundles:(nullable NSArray<NSBundle *> *)bundles;
+ (nullable NSManagedObjectModel *)mergedModelFromBundles:(nullable NSArray<NSBundle *> *)bundles
                                         forStoreMetadata:(NSDictionary<NSString *, id> *)metadata;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url;
@property (readonly, copy) NSDictionary<NSString *, NSEntityDescription *> *entitiesByName;
@property (readonly, copy) NSDictionary<NSString *, NSData *> *entityVersionHashesByName;
@property (readonly, copy) NSString *versionChecksum;
+ (nullable NSManagedObjectModel *)modelByMergingModels:(nullable NSArray<NSManagedObjectModel *> *)models;
@property (readonly, strong) NSArray<NSString *> *configurations;
- (nullable NSArray<NSEntityDescription *> *)entitiesForConfiguration:(nullable NSString *)configuration;
- (void)setEntities:(NSArray<NSEntityDescription *> *)entities forConfiguration:(NSString *)configuration;
@property (copy) NSSet *versionIdentifiers;
@property (readonly, copy) NSDictionary<NSString *, NSFetchRequest *> *fetchRequestTemplatesByName;
- (nullable NSFetchRequest *)fetchRequestTemplateForName:(NSString *)name;
- (void)setFetchRequestTemplate:(nullable NSFetchRequest *)request forName:(NSString *)name;
- (nullable NSFetchRequest *)fetchRequestFromTemplateWithName:(NSString *)name
                                        substitutionVariables:(NSDictionary<NSString *, id> *)variables;
- (BOOL)isConfiguration:(nullable NSString *)configuration
    compatibleWithStoreMetadata:(NSDictionary<NSString *, id> *)metadata;
@end
@interface NSExpressionDescription : NSPropertyDescription
@property (nullable, strong) NSExpression *expression;
@property NSAttributeType expressionResultType;
@end
@interface NSFetchedPropertyDescription : NSPropertyDescription
@property (nullable, strong) NSFetchRequest *fetchRequest;
@end
@interface NSConstraintConflict : NSObject
- (instancetype)initWithConstraint:(NSArray<NSString *> *)constraint databaseObject:(nullable NSManagedObject *)object
                 databaseSnapshot:(nullable NSDictionary *)snapshot conflictingObjects:(NSArray<NSManagedObject *> *)objects
             conflictingSnapshots:(NSArray<NSDictionary *> *)snapshots;
@property (readonly, copy) NSArray<NSString *> *constraint;
@property (readonly, copy) NSDictionary<NSString *, id> *constraintValues;
@property (readonly, nullable) NSManagedObject *databaseObject;
@property (readonly, nullable, copy) NSDictionary *databaseSnapshot;
@property (readonly, copy) NSArray<NSManagedObject *> *conflictingObjects;
@property (readonly, copy) NSArray<NSDictionary *> *conflictingSnapshots;
@end
// An object that was changed here and, since it was read, by somebody else.
@interface NSMergeConflict : NSObject
- (instancetype)initWithSource:(NSManagedObject *)source newVersion:(NSUInteger)newVersion oldVersion:(NSUInteger)oldVersion
                cachedSnapshot:(nullable NSDictionary<NSString *, id> *)cached
             persistedSnapshot:(nullable NSDictionary<NSString *, id> *)persisted;
@property (readonly, strong) NSManagedObject *sourceObject;
@property (readonly, strong, nullable) NSDictionary<NSString *, id> *objectSnapshot, *cachedSnapshot, *persistedSnapshot;
@property (readonly) NSUInteger newVersionNumber, oldVersionNumber;
@end
@interface NSQueryGenerationToken : NSObject <NSCopying>
@property (class, readonly, strong) NSQueryGenerationToken *currentQueryGenerationToken NS_SWIFT_NAME(current);
@end
@interface NSPersistentHistoryToken : NSObject <NSCopying, NSSecureCoding>
@end
typedef NS_ENUM(NSInteger, NSPersistentHistoryResultType) {
  NSPersistentHistoryResultTypeStatusOnly, NSPersistentHistoryResultTypeObjectIDs, NSPersistentHistoryResultTypeCount,
  NSPersistentHistoryResultTypeTransactionsOnly, NSPersistentHistoryResultTypeChangesOnly, NSPersistentHistoryResultTypeTransactionsAndChanges
};
typedef NS_ENUM(NSInteger, NSPersistentHistoryChangeType) {
  NSPersistentHistoryChangeTypeInsert, NSPersistentHistoryChangeTypeUpdate, NSPersistentHistoryChangeTypeDelete
};
@class NSPersistentHistoryTransaction;
@interface NSPersistentHistoryChange : NSObject <NSFetchRequestResult>
+ (NSFetchRequest *)fetchRequest;
@property (readonly) int64_t changeID;
@property (readonly) NSPersistentHistoryChangeType changeType;
@property (readonly) NSManagedObjectID *changedObjectID;
@property (readonly, weak, nullable) NSPersistentHistoryTransaction *transaction;
@property (readonly, nullable, copy) NSSet<NSPropertyDescription *> *updatedProperties;
@property (readonly, nullable, copy) NSDictionary *tombstone;
@end
@interface NSPersistentHistoryTransaction : NSObject <NSFetchRequestResult>
+ (NSFetchRequest *)fetchRequest;
- (NSNotification *)objectIDNotification;
@property (readonly, nullable, copy) NSString *author, *contextName;
@property (readonly, copy) NSString *storeID, *bundleID, *processID;
@property (readonly) int64_t transactionNumber;
@property (readonly) NSDate *timestamp;
@property (readonly) NSPersistentHistoryToken *token;
@property (readonly, nullable, copy) NSArray<NSPersistentHistoryChange *> *changes;
@end
@interface NSPersistentHistoryChangeRequest : NSPersistentStoreRequest
+ (instancetype)fetchHistoryAfterToken:(nullable NSPersistentHistoryToken *)token NS_SWIFT_NAME(fetchHistory(after:));
+ (instancetype)fetchHistoryAfterTransaction:(nullable NSPersistentHistoryTransaction *)transaction NS_SWIFT_NAME(fetchHistory(after:));
+ (instancetype)fetchHistoryAfterDate:(NSDate *)date NS_SWIFT_NAME(fetchHistory(after:));
+ (instancetype)fetchHistoryWithFetchRequest:(NSFetchRequest *)fetchRequest NS_SWIFT_NAME(fetchHistory(withFetch:));
+ (instancetype)deleteHistoryBeforeToken:(nullable NSPersistentHistoryToken *)token NS_SWIFT_NAME(deleteHistory(before:));
+ (instancetype)deleteHistoryBeforeTransaction:(nullable NSPersistentHistoryTransaction *)transaction NS_SWIFT_NAME(deleteHistory(before:));
+ (instancetype)deleteHistoryBeforeDate:(NSDate *)date NS_SWIFT_NAME(deleteHistory(before:));
@property (readonly, nullable) NSPersistentHistoryToken *token;
@property (nullable, strong) NSFetchRequest *fetchRequest;
@property NSPersistentHistoryResultType resultType;
@end
@interface NSPersistentHistoryResult : NSPersistentStoreResult
@property (readonly, nullable) id result;
@property (readonly) NSPersistentHistoryResultType resultType;
@end
typedef NS_ENUM(NSUInteger, NSEntityMappingType) {
  NSUndefinedEntityMappingType, NSCustomEntityMappingType, NSAddEntityMappingType, NSRemoveEntityMappingType,
  NSCopyEntityMappingType, NSTransformEntityMappingType
};
@interface NSPropertyMapping : NSObject
@property (nullable, copy) NSString *name;
@property (nullable, strong) NSExpression *valueExpression;
@property (nullable, strong) NSDictionary *userInfo;
@end
@interface NSEntityMapping : NSObject
@property (null_resettable, copy) NSString *name;
@property NSEntityMappingType mappingType;
@property (nullable, copy) NSString *sourceEntityName, *destinationEntityName, *entityMigrationPolicyClassName;
@property (nullable, copy) NSData *sourceEntityVersionHash, *destinationEntityVersionHash;
@property (nullable, strong) NSArray<NSPropertyMapping *> *attributeMappings, *relationshipMappings;
@property (nullable, strong) NSExpression *sourceExpression;
@property (nullable, strong) NSDictionary *userInfo;
@end
@interface NSMappingModel : NSObject
+ (nullable NSMappingModel *)mappingModelFromBundles:(nullable NSArray<NSBundle *> *)bundles
                                      forSourceModel:(nullable NSManagedObjectModel *)sourceModel
                                    destinationModel:(nullable NSManagedObjectModel *)destinationModel;
+ (nullable instancetype)inferredMappingModelForSourceModel:(NSManagedObjectModel *)source
    destinationModel:(NSManagedObjectModel *)destination error:(NSError **)error;
- (nullable instancetype)initWithContentsOfURL:(nullable NSURL *)url;
@property (null_resettable, strong) NSArray<NSEntityMapping *> *entityMappings;
@property (readonly, copy) NSDictionary<NSString *, NSEntityMapping *> *entityMappingsByName;
@end
@interface NSMigrationManager : NSObject
- (instancetype)initWithSourceModel:(NSManagedObjectModel *)sourceModel destinationModel:(NSManagedObjectModel *)destinationModel;
@property (readonly) NSManagedObjectModel *sourceModel, *destinationModel;
@property (readonly) NSManagedObjectContext *sourceContext, *destinationContext;
@property (readonly) NSMappingModel *mappingModel;
@property (readonly) NSEntityMapping *currentEntityMapping;
@property (readonly) float migrationProgress;
@property BOOL usesStoreSpecificMigrationManager;
@property (nullable, copy) NSDictionary *userInfo;
- (void)reset;
- (void)cancelMigrationWithError:(NSError *)error;
- (nullable NSEntityDescription *)sourceEntityForEntityMapping:(NSEntityMapping *)mapping;
- (nullable NSEntityDescription *)destinationEntityForEntityMapping:(NSEntityMapping *)mapping;
- (void)associateSourceInstance:(NSManagedObject *)source withDestinationInstance:(NSManagedObject *)destination
               forEntityMapping:(NSEntityMapping *)mapping;
- (NSArray<__kindof NSManagedObject *> *)destinationInstancesForEntityMappingNamed:(NSString *)name
    sourceInstances:(nullable NSArray<__kindof NSManagedObject *> *)sources
    NS_SWIFT_NAME(destinationInstances(forEntityMappingName:sourceInstances:));
- (NSArray<__kindof NSManagedObject *> *)sourceInstancesForEntityMappingNamed:(NSString *)name
    destinationInstances:(nullable NSArray<__kindof NSManagedObject *> *)destinations
    NS_SWIFT_NAME(sourceInstances(forEntityMappingName:destinationInstances:));
- (BOOL)migrateStoreFromURL:(NSURL *)sourceURL type:(NSString *)sourceType options:(nullable NSDictionary *)sourceOptions
           withMappingModel:(nullable NSMappingModel *)mappingModel toDestinationURL:(NSURL *)destinationURL
            destinationType:(NSString *)destinationType destinationOptions:(nullable NSDictionary *)destinationOptions error:(NSError **)error;
@end
FOUNDATION_EXPORT NSString *const NSMigrationManagerKey, *const NSMigrationSourceObjectKey, *const NSMigrationDestinationObjectKey,
    *const NSMigrationEntityMappingKey, *const NSMigrationPropertyMappingKey, *const NSMigrationEntityPolicyKey;
static const NSExpressionType NSFetchRequestExpressionType = (NSExpressionType)21;
@interface NSFetchRequestExpression : NSExpression
+ (NSExpression *)expressionForFetch:(NSExpression *)fetch context:(NSExpression *)context countOnly:(BOOL)countFlag;
@property (readonly) NSExpression *requestExpression, *contextExpression;
@property (readonly, getter=isCountOnlyRequest) BOOL countOnlyRequest;
@end
@interface NSEntityMigrationPolicy : NSObject
- (BOOL)beginEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error;
- (BOOL)createDestinationInstancesForSourceInstance:(NSManagedObject *)object entityMapping:(NSEntityMapping *)mapping
                                           manager:(NSMigrationManager *)manager error:(NSError **)error;
- (BOOL)endInstanceCreationForEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error;
- (BOOL)createRelationshipsForDestinationInstance:(NSManagedObject *)object entityMapping:(NSEntityMapping *)mapping
                                         manager:(NSMigrationManager *)manager error:(NSError **)error;
- (BOOL)endRelationshipCreationForEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error;
- (BOOL)performCustomValidationForEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error;
- (BOOL)endEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error;
@end
@interface NSPersistentStore : NSObject  // apps inherit from NSAtomicStore and NSIncrementalStore only
- (instancetype)initWithPersistentStoreCoordinator:(nullable NSPersistentStoreCoordinator *)root configurationName:(nullable NSString *)name
                                               URL:(NSURL *)url options:(nullable NSDictionary *)options NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (readonly, copy) NSString *type;
@property (nullable, strong) NSURL *URL;
@property (null_resettable, copy) NSString *identifier;
@property (readonly, copy) NSString *configurationName;
@property (readonly, nullable, strong) NSDictionary *options;
@property (nonatomic, readonly, nullable, weak) NSPersistentStoreCoordinator *persistentStoreCoordinator;
@property (getter=isReadOnly) BOOL readOnly;
@property (nonatomic, null_resettable, strong) NSDictionary<NSString *, id> *metadata;
+ (nullable NSDictionary<NSString *, id> *)metadataForPersistentStoreWithURL:(NSURL *)url error:(NSError **)error;
+ (BOOL)setMetadata:(nullable NSDictionary<NSString *, id> *)metadata forPersistentStoreWithURL:(NSURL *)url error:(NSError **)error;
- (BOOL)loadMetadata:(NSError **)error;
- (void)didAddToPersistentStoreCoordinator:(NSPersistentStoreCoordinator *)coordinator;
- (void)willRemoveFromPersistentStoreCoordinator:(nullable NSPersistentStoreCoordinator *)coordinator;
+ (Class)migrationManagerClass;
@end

// ---- Stores of the app's own: register the class for a type, and add a store of that type ----
@interface NSAtomicStoreCacheNode : NSObject
- (instancetype)initWithObjectID:(NSManagedObjectID *)moid NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, strong, readonly) NSManagedObjectID *objectID;
@property (nonatomic, strong, nullable) NSMutableDictionary<NSString *, id> *propertyCache;
- (nullable id)valueForKey:(NSString *)key;  // of a relationship a node, or a collection of them
- (void)setValue:(nullable id)value forKey:(NSString *)key;
@end
@interface NSAtomicStore : NSPersistentStore  // its objects are all in memory
- (instancetype)initWithPersistentStoreCoordinator:(nullable NSPersistentStoreCoordinator *)coordinator configurationName:(nullable NSString *)configurationName
                                               URL:(NSURL *)url options:(nullable NSDictionary *)options NS_DESIGNATED_INITIALIZER;
// To be overridden.
- (BOOL)load:(NSError **)error;
- (BOOL)save:(NSError **)error;
- (NSAtomicStoreCacheNode *)newCacheNodeForManagedObject:(NSManagedObject *)managedObject;
- (void)updateCacheNode:(NSAtomicStoreCacheNode *)node fromManagedObject:(NSManagedObject *)managedObject;
- (id)newReferenceObjectForManagedObject:(NSManagedObject *)managedObject;
- (void)willRemoveCacheNodes:(NSSet<__kindof NSAtomicStoreCacheNode *> *)cacheNodes;
// To be called.
- (NSSet<__kindof NSAtomicStoreCacheNode *> *)cacheNodes;
- (void)addCacheNodes:(NSSet<__kindof NSAtomicStoreCacheNode *> *)cacheNodes;
- (nullable NSAtomicStoreCacheNode *)cacheNodeForObjectID:(NSManagedObjectID *)objectID;
- (NSManagedObjectID *)objectIDForEntity:(NSEntityDescription *)entity referenceObject:(id)data;  // a string or a number
- (id)referenceObjectForObjectID:(NSManagedObjectID *)objectID;
@end
@interface NSIncrementalStoreNode : NSObject
- (instancetype)initWithObjectID:(NSManagedObjectID *)objectID withValues:(NSDictionary<NSString *, id> *)values version:(uint64_t)version;
- (void)updateWithValues:(NSDictionary<NSString *, id> *)values version:(uint64_t)version;
@property (nonatomic, strong, readonly) NSManagedObjectID *objectID;
@property (nonatomic, readonly) uint64_t version;
- (nullable id)valueForPropertyDescription:(NSPropertyDescription *)prop;
@end
@interface NSIncrementalStore : NSPersistentStore  // it is asked for what somebody needs
// To be overridden, with -loadMetadata:.
- (nullable id)executeRequest:(NSPersistentStoreRequest *)request withContext:(nullable NSManagedObjectContext *)context error:(NSError **)error;
- (nullable NSIncrementalStoreNode *)newValuesForObjectWithID:(NSManagedObjectID *)objectID withContext:(NSManagedObjectContext *)context error:(NSError **)error;
- (nullable id)newValueForRelationship:(NSRelationshipDescription *)relationship forObjectWithID:(NSManagedObjectID *)objectID
                           withContext:(nullable NSManagedObjectContext *)context error:(NSError **)error;
- (nullable NSArray<NSManagedObjectID *> *)obtainPermanentIDsForObjects:(NSArray<NSManagedObject *> *)array error:(NSError **)error;
+ (id)identifierForNewStoreAtURL:(NSURL *)storeURL;
- (void)managedObjectContextDidRegisterObjectsWithIDs:(NSArray<NSManagedObjectID *> *)objectIDs;
- (void)managedObjectContextDidUnregisterObjectsWithIDs:(NSArray<NSManagedObjectID *> *)objectIDs;
// To be called.
- (NSManagedObjectID *)newObjectIDForEntity:(NSEntityDescription *)entity referenceObject:(id)data;  // a string or a number
- (id)referenceObjectForObjectID:(NSManagedObjectID *)objectID;
@end
@interface NSPersistentStoreCoordinator : NSObject
- (instancetype)initWithManagedObjectModel:(NSManagedObjectModel *)model;
@property (readonly) NSManagedObjectModel *managedObjectModel;
@property (readonly) NSArray<__kindof NSPersistentStore *> *persistentStores;
- (nullable __kindof NSPersistentStore *)addPersistentStoreWithType:(NSString *)storeType
                                                      configuration:(nullable NSString *)configuration
                                                                URL:(nullable NSURL *)storeURL
                                                            options:(nullable NSDictionary *)options
                                                              error:(NSError **)error;
- (void)addPersistentStoreWithDescription:(NSPersistentStoreDescription *)storeDescription
                        completionHandler:(void (^)(NSPersistentStoreDescription *, NSError *_Nullable))block;
- (BOOL)removePersistentStore:(NSPersistentStore *)store error:(NSError **)error;
- (nullable NSPersistentStore *)persistentStoreForURL:(NSURL *)URL;
- (nullable NSPersistentHistoryToken *)currentPersistentHistoryTokenFromStores:(nullable NSArray *)stores;
- (NSURL *)URLForPersistentStore:(NSPersistentStore *)store;
- (BOOL)setURL:(NSURL *)url forPersistentStore:(NSPersistentStore *)store;
@property (class, readonly, strong) NSDictionary<NSString *, NSValue *> *registeredStoreTypes;
+ (void)registerStoreClass:(nullable Class)storeClass forStoreType:(NSString *)storeType;
+ (BOOL)setMetadata:(nullable NSDictionary<NSString *, id> *)metadata forPersistentStoreOfType:(NSString *)storeType URL:(NSURL *)url
            options:(nullable NSDictionary *)options error:(NSError **)error;
- (void)setMetadata:(nullable NSDictionary<NSString *, id> *)metadata forPersistentStore:(NSPersistentStore *)store;
- (NSDictionary<NSString *, id> *)metadataForPersistentStore:(NSPersistentStore *)store;
- (nullable NSManagedObjectID *)managedObjectIDForURIRepresentation:(NSURL *)url;
+ (nullable NSDictionary<NSString *, id> *)metadataForPersistentStoreOfType:(NSString *)storeType URL:(NSURL *)url
                                                                    options:(nullable NSDictionary *)options error:(NSError **)error;
- (nullable NSPersistentStore *)migratePersistentStore:(NSPersistentStore *)store toURL:(NSURL *)URL
                                               options:(nullable NSDictionary *)options withType:(NSString *)storeType error:(NSError **)error;
- (BOOL)destroyPersistentStoreAtURL:(NSURL *)url withType:(NSString *)storeType options:(nullable NSDictionary *)options error:(NSError **)error;
- (BOOL)replacePersistentStoreAtURL:(NSURL *)destinationURL destinationOptions:(nullable NSDictionary *)destinationOptions
         withPersistentStoreFromURL:(NSURL *)sourceURL sourceOptions:(nullable NSDictionary *)sourceOptions
                          storeType:(NSString *)storeType error:(NSError **)error;
@property (nullable, copy) NSString *name;
- (void)performBlock:(void (^)(void))block NS_SWIFT_NAME(perform(_:));
- (void)performBlockAndWait:(NS_NOESCAPE void (^)(void))block;
@end
typedef NS_ENUM(NSUInteger, NSManagedObjectContextConcurrencyType) {
  NSPrivateQueueConcurrencyType NS_SWIFT_NAME(privateQueueConcurrencyType) = 0x01,
  NSMainQueueConcurrencyType NS_SWIFT_NAME(mainQueueConcurrencyType) = 0x02,
};
typedef NS_ENUM(NSUInteger, NSMergePolicyType) {
  NSErrorMergePolicyType, NSMergeByPropertyStoreTrumpMergePolicyType, NSMergeByPropertyObjectTrumpMergePolicyType,
  NSOverwriteMergePolicyType, NSRollbackMergePolicyType
};
@interface NSMergePolicy : NSObject
- (instancetype)initWithMergeType:(NSMergePolicyType)ty;
@property (readonly) NSMergePolicyType mergeType;
- (BOOL)resolveConflicts:(NSArray *)list error:(NSError **)error;
- (BOOL)resolveOptimisticLockingVersionConflicts:(NSArray<NSMergeConflict *> *)list error:(NSError **)error;
- (BOOL)resolveConstraintConflicts:(NSArray<NSConstraintConflict *> *)list error:(NSError **)error;
@property (class, readonly, strong) NSMergePolicy *errorMergePolicy, *mergeByPropertyStoreTrumpMergePolicy,
    *mergeByPropertyObjectTrumpMergePolicy, *overwriteMergePolicy, *rollbackMergePolicy;
@end
@interface NSManagedObjectContext : NSObject
@property (nullable, copy) NSString *transactionAuthor;
@property (readonly, nullable, nonatomic) NSQueryGenerationToken *queryGenerationToken;
- (BOOL)setQueryGenerationFromToken:(nullable NSQueryGenerationToken *)generation error:(NSError **)error;
- (nullable __kindof NSPersistentStoreResult *)executeRequest:(NSPersistentStoreRequest *)request error:(NSError **)error;
+ (void)mergeChangesFromRemoteContextSave:(NSDictionary *)changeNotificationData
                            intoContexts:(NSArray<NSManagedObjectContext *> *)contexts;
@property (nonatomic, readonly, copy) NSSet<NSManagedObject *> *registeredObjects, *insertedObjects, *updatedObjects, *deletedObjects;
- (nullable NSManagedObject *)objectRegisteredForID:(NSManagedObjectID *)objectID;
- (__kindof NSManagedObject *)objectWithID:(NSManagedObjectID *)objectID;
- (nullable __kindof NSManagedObject *)existingObjectWithID:(NSManagedObjectID *)objectID error:(NSError **)error;
- (void)refreshObject:(NSManagedObject *)object mergeChanges:(BOOL)flag;
- (void)refreshAllObjects;
- (BOOL)obtainPermanentIDsForObjects:(NSArray<NSManagedObject *> *)objects error:(NSError **)error;
- (void)assignObject:(id)object toPersistentStore:(NSPersistentStore *)store;
- (void)detectConflictsForObject:(NSManagedObject *)object;
@property (nonatomic, readonly, strong) NSMutableDictionary *userInfo;
@property (nonatomic) BOOL shouldDeleteInaccessibleFaults, propagatesDeletesAtEndOfEvent, retainsRegisteredObjects;
@property NSTimeInterval stalenessInterval;
- (void)processPendingChanges;
- (void)mergeChangesFromContextDidSaveNotification:(NSNotification *)notification;
- (instancetype)initWithConcurrencyType:(NSManagedObjectContextConcurrencyType)ct;
@property (nonatomic, readonly) NSManagedObjectContextConcurrencyType concurrencyType;
@property (nullable) NSPersistentStoreCoordinator *persistentStoreCoordinator;
@property (nullable) NSManagedObjectContext *parentContext;
@property (nullable, copy) NSString *name;
@property (nullable) NSUndoManager *undoManager;
@property (nonatomic, readonly) BOOL hasChanges;
@property (nonatomic) BOOL automaticallyMergesChangesFromParent;
@property id mergePolicy;
- (void)performBlock:(void (^)(void))block NS_SWIFT_NAME(perform(_:));
- (void)performBlockAndWait:(NS_NOESCAPE void (^)(void))block;
- (nullable NSArray *)executeFetchRequest:(NSFetchRequest *)request error:(NSError **)error;
- (NSUInteger)countForFetchRequest:(NSFetchRequest *)request error:(NSError **)error
    __attribute__((swift_error(nonnull_error)));
- (void)insertObject:(NSManagedObject *)object;
- (void)deleteObject:(NSManagedObject *)object;
- (void)undo;
- (void)redo;
- (void)reset;
- (void)rollback;
- (BOOL)save:(NSError **)error;
@end
FOUNDATION_EXPORT id NSErrorMergePolicy, NSMergeByPropertyObjectTrumpMergePolicy,
    NSMergeByPropertyStoreTrumpMergePolicy, NSOverwriteMergePolicy, NSRollbackMergePolicy;
@interface NSPersistentStoreDescription : NSObject <NSCopying>
+ (instancetype)persistentStoreDescriptionWithURL:(NSURL *)URL;
- (instancetype)initWithURL:(NSURL *)url;
@property (nonatomic, copy) NSString *type;
@property (nonatomic, copy, nullable) NSURL *URL;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSObject *> *options;
@property (nonatomic, copy, nullable) NSString *configuration;
@property (nonatomic) BOOL shouldAddStoreAsynchronously;
@property (nonatomic) BOOL shouldMigrateStoreAutomatically;
@property (nonatomic) BOOL shouldInferMappingModelAutomatically;
- (void)setOption:(nullable NSObject *)option forKey:(NSString *)key;
@end
@interface NSPersistentContainer : NSObject
+ (instancetype)persistentContainerWithName:(NSString *)name;
+ (instancetype)persistentContainerWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model;
+ (NSURL *)defaultDirectoryURL;
- (instancetype)initWithName:(NSString *)name;
- (instancetype)initWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model;
@property (copy, readonly) NSString *name;
@property (readonly) NSManagedObjectContext *viewContext;
@property (readonly) NSManagedObjectModel *managedObjectModel;
@property (readonly) NSPersistentStoreCoordinator *persistentStoreCoordinator;
@property (copy) NSArray<NSPersistentStoreDescription *> *persistentStoreDescriptions;
- (void)loadPersistentStoresWithCompletionHandler:(void (^)(NSPersistentStoreDescription *, NSError *_Nullable))block;
- (NSManagedObjectContext *)newBackgroundContext NS_RETURNS_RETAINED;
- (void)performBackgroundTask:(void (^)(NSManagedObjectContext *))block;
@end
// ---- Fetches that come later ----
@interface NSPersistentStoreAsynchronousResult : NSPersistentStoreResult
@property (strong, readonly) NSManagedObjectContext *managedObjectContext;
@property (strong, readonly, nullable) NSError *operationError;
@property (strong, readonly, nullable) NSProgress *progress;
- (void)cancel;
@end
@class NSAsynchronousFetchResult<ResultType : id<NSFetchRequestResult>>;
typedef void (^NSPersistentStoreAsynchronousFetchResultCompletionBlock)(NSAsynchronousFetchResult *result);
@interface NSAsynchronousFetchRequest<ResultType : id<NSFetchRequestResult>> : NSPersistentStoreRequest
- (instancetype)initWithFetchRequest:(NSFetchRequest<ResultType> *)request
                     completionBlock:(nullable void (^)(NSAsynchronousFetchResult<ResultType> *))blk;
@property (strong, readonly) NSFetchRequest<ResultType> *fetchRequest;
@property (strong, readonly, nullable) NSPersistentStoreAsynchronousFetchResultCompletionBlock completionBlock;
@property (nonatomic) NSInteger estimatedResultCount;
@end
@interface NSAsynchronousFetchResult<ResultType : id<NSFetchRequestResult>> : NSPersistentStoreAsynchronousResult
@property (strong, readonly) NSAsynchronousFetchRequest<ResultType> *fetchRequest;
@property (strong, readonly, nullable) NSArray<ResultType> *finalResult;
@end
@interface NSSaveChangesRequest : NSPersistentStoreRequest
- (instancetype)initWithInsertedObjects:(nullable NSSet<NSManagedObject *> *)insertedObjects
                         updatedObjects:(nullable NSSet<NSManagedObject *> *)updatedObjects
                         deletedObjects:(nullable NSSet<NSManagedObject *> *)deletedObjects
                          lockedObjects:(nullable NSSet<NSManagedObject *> *)lockedObjects;
@property (strong, readonly, nullable) NSSet<__kindof NSManagedObject *> *insertedObjects, *updatedObjects, *deletedObjects, *lockedObjects;
@end

// ---- Migration in stages ----
FOUNDATION_EXPORT NSString *const NSPersistentStoreStagedMigrationManagerOptionKey, *const NSPersistentStoreDeferredLightweightMigrationOptionKey,
    *const NSPersistentStoreModelVersionChecksumKey;
@interface NSManagedObjectModelReference : NSObject
- (instancetype)initWithModel:(NSManagedObjectModel *)model versionChecksum:(NSString *)versionChecksum;
- (instancetype)initWithFileURL:(NSURL *)fileURL versionChecksum:(NSString *)versionChecksum;
- (instancetype)initWithEntityVersionHashes:(NSDictionary *)versionHash inBundle:(nullable NSBundle *)bundle
                            versionChecksum:(NSString *)versionChecksum;
- (instancetype)initWithName:(NSString *)modelName inBundle:(nullable NSBundle *)bundle versionChecksum:(NSString *)versionChecksum;
@property (strong, readonly) NSManagedObjectModel *resolvedModel;
@property (strong, readonly) NSString *versionChecksum;
@end
@interface NSMigrationStage : NSObject
@property (nonatomic, copy, null_resettable) NSString *label;
@end
@interface NSLightweightMigrationStage : NSMigrationStage
- (instancetype)initWithVersionChecksums:(NSArray<NSString *> *)versionChecksums;
@property (strong, readonly) NSArray<NSString *> *versionChecksums;
@end
@class NSStagedMigrationManager;
@interface NSCustomMigrationStage : NSMigrationStage
- (instancetype)initWithCurrentModelReference:(NSManagedObjectModelReference *)currentModel
                           nextModelReference:(NSManagedObjectModelReference *)nextModel;
@property (strong, readonly) NSManagedObjectModelReference *currentModel, *nextModel;
@property (copy, nullable) BOOL (^willMigrateHandler)(NSStagedMigrationManager *manager, NSCustomMigrationStage *stage, NSError **error);
@property (copy, nullable) BOOL (^didMigrateHandler)(NSStagedMigrationManager *manager, NSCustomMigrationStage *stage, NSError **error);
@end
@interface NSStagedMigrationManager : NSObject
- (instancetype)initWithMigrationStages:(NSArray<__kindof NSMigrationStage *> *)stages;
@property (strong, readonly) NSArray<__kindof NSMigrationStage *> *stages;
@property (strong, readonly, nullable) NSPersistentContainer *container;  // in a handler: with the store as it is then
@end

// ---- Core Spotlight ----
FOUNDATION_EXPORT NSString *const NSCoreDataCoreSpotlightExporter;
FOUNDATION_EXPORT NSNotificationName const NSCoreDataCoreSpotlightDelegateIndexDidUpdateNotification;
@class CSSearchableItemAttributeSet, CSSearchableIndex;
@interface NSCoreDataCoreSpotlightDelegate : NSObject
- (instancetype)initForStoreWithDescription:(NSPersistentStoreDescription *)description coordinator:(NSPersistentStoreCoordinator *)psc;
- (instancetype)initForStoreWithDescription:(NSPersistentStoreDescription *)description model:(NSManagedObjectModel *)model;
@property (readonly, getter=isIndexingEnabled) BOOL indexingEnabled;
- (NSString *)domainIdentifier;
- (nullable NSString *)indexName;
- (void)startSpotlightIndexing;
- (void)stopSpotlightIndexing;
- (void)deleteSpotlightIndexWithCompletionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (nullable CSSearchableItemAttributeSet *)attributeSetForObject:(NSManagedObject *)object;
- (void)searchableIndex:(CSSearchableIndex *)searchableIndex
    reindexAllSearchableItemsWithAcknowledgementHandler:(void (^)(void))acknowledgementHandler;
- (void)searchableIndex:(CSSearchableIndex *)searchableIndex
    reindexSearchableItemsWithIdentifiers:(NSArray<NSString *> *)identifiers
                   acknowledgementHandler:(void (^)(void))acknowledgementHandler;
@end

// ---- A container that would be in iCloud ---- As on a device without an account: the stores are there and nothing is sent.
typedef NS_ENUM(NSInteger, NSPersistentCloudKitContainerEventType) {
  NSPersistentCloudKitContainerEventTypeSetup, NSPersistentCloudKitContainerEventTypeImport, NSPersistentCloudKitContainerEventTypeExport
};
typedef NS_ENUM(NSInteger, NSPersistentCloudKitContainerEventResultType) {
  NSPersistentCloudKitContainerEventResultTypeEvents, NSPersistentCloudKitContainerEventResultTypeCountEvents
};
typedef NS_OPTIONS(NSUInteger, NSPersistentCloudKitContainerSchemaInitializationOptions) {
  NSPersistentCloudKitContainerSchemaInitializationOptionsNone = 0,
  NSPersistentCloudKitContainerSchemaInitializationOptionsDryRun = 1 << 1,
  NSPersistentCloudKitContainerSchemaInitializationOptionsPrintSchema = 1 << 2,
};
FOUNDATION_EXPORT NSNotificationName const NSPersistentCloudKitContainerEventChangedNotification;
FOUNDATION_EXPORT NSString *const NSPersistentCloudKitContainerEventUserInfoKey;
@interface NSPersistentCloudKitContainerOptions : NSObject
- (instancetype)initWithContainerIdentifier:(NSString *)containerIdentifier;
@property (copy, readonly) NSString *containerIdentifier;
@property (nonatomic) NSInteger databaseScope;
@end
@interface NSPersistentStoreDescription (NSPersistentCloudKitContainerAdditions)
@property (strong, nullable) NSPersistentCloudKitContainerOptions *cloudKitContainerOptions;
@end
@interface NSPersistentCloudKitContainer : NSPersistentContainer
- (BOOL)initializeCloudKitSchemaWithOptions:(NSPersistentCloudKitContainerSchemaInitializationOptions)options error:(NSError **)error;
- (nullable id)recordForManagedObjectID:(NSManagedObjectID *)managedObjectID;
- (NSDictionary *)recordsForManagedObjectIDs:(NSArray<NSManagedObjectID *> *)managedObjectIDs;
- (nullable id)recordIDForManagedObjectID:(NSManagedObjectID *)managedObjectID;
- (NSDictionary *)recordIDsForManagedObjectIDs:(NSArray<NSManagedObjectID *> *)managedObjectIDs;
- (BOOL)canUpdateRecordForManagedObjectWithID:(NSManagedObjectID *)objectID;
- (BOOL)canDeleteRecordForManagedObjectWithID:(NSManagedObjectID *)objectID;
- (BOOL)canModifyManagedObjectsInStore:(NSPersistentStore *)store;
- (nullable NSArray *)fetchSharesInPersistentStore:(nullable NSPersistentStore *)persistentStore error:(NSError **)error;
- (nullable NSDictionary *)fetchSharesMatchingObjectIDs:(NSArray<NSManagedObjectID *> *)objectIDs error:(NSError **)error;
@end
@interface NSPersistentCloudKitContainerEvent : NSObject <NSCopying>  // none is made here
@property (nonatomic, readonly) NSUUID *identifier;
@property (nonatomic, readonly) NSString *storeIdentifier;
@property (nonatomic, readonly) NSPersistentCloudKitContainerEventType type;
@property (nonatomic, readonly) NSDate *startDate;
@property (nonatomic, readonly, nullable) NSDate *endDate;
@property (nonatomic, readonly) BOOL succeeded;
@property (nonatomic, readonly, nullable) NSError *error;
@end
@interface NSPersistentCloudKitContainerEventResult : NSPersistentStoreResult
@property (strong, readonly, nullable) id result;
@property (readonly) NSPersistentCloudKitContainerEventResultType resultType;
@end
@interface NSPersistentCloudKitContainerEventRequest : NSPersistentStoreRequest
@property NSPersistentCloudKitContainerEventResultType resultType;
+ (instancetype)fetchEventsAfterDate:(NSDate *)date;
+ (instancetype)fetchEventsAfterEvent:(nullable NSPersistentCloudKitContainerEvent *)event;
+ (instancetype)fetchEventsMatchingFetchRequest:(NSFetchRequest *)fetchRequest;
+ (NSFetchRequest *)fetchRequestForEvents;
@end
@protocol NSFetchedResultsSectionInfo
@property (nonatomic, readonly) NSString *name;
@property (nullable, nonatomic, readonly) NSString *indexTitle;
@property (nonatomic, readonly) NSUInteger numberOfObjects;
@property (nullable, nonatomic, readonly) NSArray *objects;
@end
typedef NS_ENUM(NSUInteger, NSFetchedResultsChangeType) {
  NSFetchedResultsChangeInsert = 1,
  NSFetchedResultsChangeDelete = 2,
  NSFetchedResultsChangeMove = 3,
  NSFetchedResultsChangeUpdate = 4,
} NS_SWIFT_NAME(NSFetchedResultsChangeType);
@class NSFetchedResultsController, NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>;
@protocol NSFetchedResultsControllerDelegate <NSObject>
@optional
- (void)controllerWillChangeContent:(NSFetchedResultsController *)controller;
- (void)controllerDidChangeContent:(NSFetchedResultsController *)controller;
- (void)controller:(NSFetchedResultsController *)controller
    didChangeObject:(id)anObject
        atIndexPath:(nullable NSIndexPath *)indexPath
      forChangeType:(NSFetchedResultsChangeType)type
       newIndexPath:(nullable NSIndexPath *)newIndexPath;
- (void)controller:(NSFetchedResultsController *)controller
    didChangeSection:(id<NSFetchedResultsSectionInfo>)sectionInfo
             atIndex:(NSUInteger)sectionIndex
       forChangeType:(NSFetchedResultsChangeType)type;
- (nullable NSString *)controller:(NSFetchedResultsController *)controller sectionIndexTitleForSectionName:(NSString *)sectionName;
- (void)controller:(NSFetchedResultsController *)controller
    didChangeContentWithSnapshot:(NSDiffableDataSourceSnapshot *)snapshot;
- (void)controller:(NSFetchedResultsController *)controller
    didChangeContentWithDifference:(NSOrderedCollectionDifference<NSManagedObjectID *> *)diff;
@end
@interface NSFetchedResultsController<ResultType : id<NSFetchRequestResult>> : NSObject
- (instancetype)initWithFetchRequest:(NSFetchRequest<ResultType> *)fetchRequest
                managedObjectContext:(NSManagedObjectContext *)context
                  sectionNameKeyPath:(nullable NSString *)sectionNameKeyPath
                           cacheName:(nullable NSString *)name;
- (BOOL)performFetch:(NSError **)error;
@property (nullable, nonatomic, readonly, copy) NSString *sectionNameKeyPath, *cacheName;
@property (nonatomic, readonly) NSFetchRequest<ResultType> *fetchRequest;
@property (nonatomic, readonly) NSManagedObjectContext *managedObjectContext;
@property (nullable, nonatomic, weak) id<NSFetchedResultsControllerDelegate> delegate;
@property (nullable, nonatomic, readonly) NSArray<ResultType> *fetchedObjects;
- (ResultType)objectAtIndexPath:(NSIndexPath *)indexPath;
- (nullable NSIndexPath *)indexPathForObject:(ResultType)object;
@property (nullable, nonatomic, readonly) NSArray<id<NSFetchedResultsSectionInfo>> *sections;
+ (void)deleteCacheWithName:(nullable NSString *)name;
@property (nonatomic, readonly) NSArray<NSString *> *sectionIndexTitles;
- (nullable NSString *)sectionIndexTitleForSectionName:(NSString *)sectionName;
- (NSInteger)sectionForSectionIndexTitle:(NSString *)title atIndex:(NSInteger)sectionIndex;
@end
NS_ASSUME_NONNULL_END
#endif
