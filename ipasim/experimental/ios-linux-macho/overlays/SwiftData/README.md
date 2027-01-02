# SwiftData in the runner

An Xcode build already contains the code that the `@Model` macro generated. This module supplies the runtime
interfaces that code uses. It does not provide a compiler plug-in. `apps/CheckSwiftData` declares a model by hand.
`swift/fixtures/CheckSwiftDataModel` uses the macro, a predicate, sorting, a date and an inverse relationship with
cascade deletion. The latter builds with Xcode independently of SwiftUI.

A container retains its main context, including unsaved edits and the autosave setting. The context keeps the
underlying store alive independently. If a caller keeps only the main context, asking for its container produces
a new handle to that same store. A context materializes at most one instance of a model for each identifier and
loads related models when their properties are read. Call `fetch` again on
`ModelContext._apxModelsDidChange` to include pending edits in a query. The notification's object is the context.
A compound operation can issue several notifications, so schedule the refresh after the operation. `willSave` and
`didSave` bracket a successful save. The latter's user info contains sets of identifiers, keyed by
`ModelContext.NotificationKey` raw values. The SwiftUI overlay owns `@Query` and the scene's container modifier.

A disk store is a JSON archive of format `apksim.swiftdata.1`. The default file is
`Library/Application Support/default.apx-swiftdata` in the app's home. There is no Core Data dependency or
compatibility with device store files. The archive includes a schema version and field types. Rows have a UUID,
entity name, JSON-encoded attribute values and ordered arrays of related identifiers. The runner rejects
incompatible stores. Under the store lock a save compares only the rows it edits or deletes with their original
values. Non-overlapping changes from other contexts survive the save and refresh already registered objects.
Edits of separate properties of one row are both kept; two of the same property conflict. A container reads the file again before a fetch and a save
when another container, of this process or another, has written it. The file is replaced atomically, but two
processes that save in the same instant are not coordinated.

The schema follows relationships recursively from the root types, including arrays and optional arrays.
An unset optional array is nil on a new model until its first save. Once saved, a model without links returns
an empty array for that relationship. Clearing a populated array removes inverse links. This matches a macOS
test with a shelf and books. Only arrays are implemented for to-many relationships.
The Xcode check supplies each end alone, then both for the disk store and its relaunch. The subset here assumes
a single configuration and Codable attributes. There is no custom backing store, CloudKit, undo manager or
transformable property implementation.

A new model with the unique value of a stored one, or the unique combination of `#Unique`, updates the stored row, as
documented. Two nil values are not equal. A relationship without `inverse:` gets the one of the other model that
can be its other end if there is exactly one.

A schema that only adds optional or defaulted properties, or drops properties or models, opens an older file, and
the file takes the new schema. Any other difference needs a `SchemaMigrationPlan`, whose lightweight and custom
stages run from the version of the file to that of the container; without one, opening fails with
`loadIssueModelContainer` and a gap. Type names in the file hold no addresses, so private and local model types
are the same ones in the next launch.

`DataStoreConfiguration` is there for `ModelConfiguration` alone. `DataStore`, with which apps bring stores of their own, is not, and a container that is asked for
such a one throws with a gap. A container whose configuration says `allowsSave: false` migrates an older file in memory only.

A no-action delete rule reports a gap and nullifies the reference. The main context schedules
autosave on the next main queue turn. A context refreshes on fetch, and the main context also in the turn after another
context of its container saved. `save()` throws for a conflict, and the context must roll back before retrying. Autosave, whose
errors nobody hears, has no conflicts: the main context's values win, but what another context deleted stays deleted. Identity uses a UUID from construction, including before the first save. These are runner
choices, and the timing and conflict behavior have not been compared with a device.

The implementation follows Apple's public descriptions of [PersistentModel](https://developer.apple.com/documentation/swiftdata/persistentmodel),
[BackingData](https://developer.apple.com/documentation/swiftdata/backingdata) and
[ModelContext](https://developer.apple.com/documentation/swiftdata/modelcontext). The import lists of the two
Notebook builds and the separate Xcode check exercise the binary interface independently of the local compiler.
