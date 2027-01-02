# Core Data for small test stores

The SQLite store holds a revisioned property list. Row changes and history
commit together. Use a fresh store created by this implementation. Apple SQLite
stores and compiled mapping models have different formats.

The model, each entity and the store metadata expose version hashes. Each
hash describes the name and persistent columns of one entity in the runner's
format. Property declaration order does not affect it. A store reports only
its configuration's entities, including when read before opening the store.
The hashes are specific to this format and cannot identify Apple's stores.
A container subclass can choose where its SQLite file goes by overriding
`defaultDirectoryURL`.

Before a coordinator loads its first store, a fetch sees the context's pending
inserts unless `includesPendingChanges` is off. This follows a macOS Core Data
probe. A save still needs a loaded store.

## Several contexts and containers

A save writes the rows of its own objects. If the store moved on since the
context read it, the save builds them again on the new snapshot, and only an
object that both changed is a conflict, which the context's merge policy
settles. Batch operations do the same. A merge refreshes objects with local
changes too: the changed properties keep their local values, the others take
those of the store, and the next save is no conflict. Members added to and
removed from a to-many relationship are applied to the members in the store.

A container opened on a file that another one writes, in this process or
another, reads the file again before a fetch or save when its revision changed.
`NSPersistentStoreRemoteChangeNotificationPostOptionKey` posts the notification
for writers in this process.

Private queues are entered in place by a thread that already waits for them, so
a parent's block may call `performBlockAndWait:` on a child that saves.

A context with an undo manager registers direct insertions, deletions and
managed property edits. Undo and redo use that manager's grouping and can be
disabled for imports. Reset and rollback clear actions for that context.
Undo restores only the relationship members still attached to the context.
Store-level batches, merges from other contexts and uniqueness conflict
resolution do not register undo. If an undo handler throws, the manager
restores the outer group and clears its playback flags before propagating
the exception. CheckFormat exercises recovery with another undo and redo.

Uniqueness constraints, from a model in code or a compiled one, are checked
when a root context saves. Without a merge policy the save fails with
`NSManagedObjectConstraintMergeError`; the policies keep one object and delete
the other. Rows inserted by one batch update the row that they clash with if the
context has an object trump policy.

## Several stores

A coordinator can have stores for configurations of its model, as
`NSPersistentStoreDescription.configuration` names them. A new object goes to
the first store whose configuration has its entity, or to the one it was
assigned to; fetches read all stores, or the `affectedStores` of the request.
Each store is written on its own, so a save that fails in the second one leaves
the first one saved, and so does a batch request, which changes every store that
has the entity. A history request puts the transactions of all stores with a
history in order of time, and a token remembers a place in each of them.

## Stores of an app

`NSAtomicStore` and `NSIncrementalStore` (`AppStores.m`), registered with `registerStoreClass:forStoreType:`, work under
the same contexts. An atomic store gives all its cache nodes in `load:`, and `save:` comes after its nodes were made
and updated. An incremental store is asked for fetches, values, relationships and permanent IDs, as each is needed, and gets
an `NSSaveChangesRequest`. Not with either: history, batch requests, generations and migration, which only the SQLite store has (a gap for
migration, the documented errors for the others). A store reads the objects themselves, so during a save they have the
values that the merge policy gave them; one that fails puts theirs back. Objects of a child context get their reference
when the root context saves. Version hashes that a store sets in `loadMetadata:` have to be those of the model. With the two options for automatic
migration an older file loads as well if entities only got properties that are optional or have a default, which the nodes of an
atomic store get; anything else is a gap. For that the file has to keep all of the store's `metadata`.

UNDOCUMENTED, so chosen: a new object's node is updated once more after all nodes of a save exist, so that new objects can
name each other; a fetch over several stores asks each, then adds what is pending in the context; to-many relationships
are read together with the object's row; a store class in `registeredStoreTypes` is an `NSValue` around the class;
hashes that are set later, in `load:`, are not compared; an object that was deleted in the store and is saved again gets its
old reference, if no other object has it; an incremental store of an older version may not lack a value that is required, as
its rows are not here to be changed.

## History and snapshots

Enable `NSPersistentHistoryTrackingKey` before opening the store. Root saves
and batch operations record changed object IDs, updated field names, author,
context, timestamp and process metadata. Empty saves add no transaction.
[History requests](https://developer.apple.com/documentation/coredata/nspersistenthistorychangerequest)
can read after a date, token or transaction, or prune entries strictly before
one. Tokens support secure coding and carry the store identity. A transaction's
object ID notification can be passed to the context merge API. A change fetched
on its own carries transaction metadata without the sibling changes.

The implementation does not watch other processes, emit remote notifications or preserve deleted values as tombstones.
A disabled store rejects history requests.

If automatic migration removes an empty entity, its old object IDs still carry
the entity name. Updates retain the names of removed fields. These historical
descriptions contain no inferred types and do not appear in the new model.
History grows with saves and is read and rewritten with the snapshot. Prune
it when the consumer no longer needs it.

[Query generations](https://developer.apple.com/documentation/coredata/nsquerygenerationtoken)
pin a root context to an in-process snapshot. A batch writes to the store
while the context keeps reading its pinned snapshot. Reset, merge and a
successful save (even with no edits) advance the pin. A save checks edited
objects against their committed values and preserves unrelated writes.
Refresh previously registered objects separately when repinning.

## Properties and migration

Fetched properties are fetched once, until their object is refreshed, with `FETCH_SOURCE` and
`FETCHED_PROPERTY` substitutions. Dictionary fetches evaluate named row
expressions or aggregate the selected rows with sum, count, average, minimum
or maximum. Offset and limit apply before aggregation. Mixed aggregate and
row projections fail, except with `propertiesToGroupBy`, which gives a row for
each group and takes a `havingPredicate`.

Validation rules of a model in code run before a save. Those in a compiled
model are read where they are plain predicates; others report a gap.
Entities inherit properties, constraints and rules from their superentity, and
a fetch includes subentities unless asked not to. Transformable attributes use
their value transformer, by default the secure keyed archive.

[Explicit migration](https://developer.apple.com/documentation/coredata/nsmigrationmanager)
goes from an existing source to a new destination SQLite URL, with an inferred
mapping or one made in code. `Migration.m` carries out entity mappings in their
three stages, value expressions with `$source`, `$manager` and `$entityPolicy`,
and the callbacks of entity migration policies. The copy starts with a fresh
identity and history. Compiled mapping models (`.cdm`) are not read, and automatic
migration only infers; both report a gap.
The manager consumes a [cancellation error](https://developer.apple.com/documentation/coredata/nsmigrationmanager/cancelmigrationwitherror%28_%3A%29)
once. This implementation permits retrying with the same manager after
cancellation. A macOS probe returned a failure without an error on retry,
so use a fresh manager for portable code.

## Checks

Run `python3 build.py frameworks CheckCoreData` followed by
`python3 tests/run.py CheckCoreData` inside the lab container. The fixture
reopens its store in a separate process and checks history filtering, token
coding, pruning, pinned reads across batches, save conflicts, saves of several
contexts and coordinators, constraints, validation, inheritance, nested queue
calls, 10,000 inserts, results controller snapshots and differences, fetched
properties, aggregate projections, history after entity removal, migration
cancellation and retry, and the existing context and batch behavior. CheckDataMore
has mappings in code, entity policies, merge policies of the app, delayed delete rules
and batches and history over two stores. CheckLeftovers has an atomic and an incremental store. The CheckLedger variants exercise Swift callers.
