# HealthKit

Written from the public documentation. The declarations in `sdk/include/HealthKit` were drafted from its pages and
compared with them name by name, in Objective-C and in Swift. `overlays/HealthKit` holds what Swift alone has: types by
their identifiers, `requestAuthorization(toShare:read:) async`, the query descriptors.

## The store

`Library/.apksim/health.log` in the app's container: a log that is only added to, read at the first use. An app that does not
use HealthKit reads nothing. It holds samples of every documented quantity (with its units, whether it sums, and what it may
be measured in) and category type, correlations, workouts with their events, activities and samples, series and routes, and what
was deleted, for anchored queries. The app's own samples have the app as their source; those of the control command have "Health".

    --health "set biologicalSex 1; add StepCount 4200 count -3600 0"     at launch, once for a container
    health add HeartRate 64                                            as a control command
    health add SleepAnalysis 3 2026-01-31T23:00:00Z 2026-02-01T06:30:00Z
    health workout 37 -1800 0 250 5000                                 running, 250 kcal, 5 km
    health steps 500 | heart-rate 64 | energy 40 | distance 800        now, or over the last minute
    health ecg [BPM [CLASSIFICATION]]                                  half a minute of an electrocardiogram
    health record [dstu2|r4] {"resourceType": "Immunization", "id": "1"}   a clinical record: a FHIR resource
    health medication Ibuprofen 200 mg form=tablet nickname=Ibu schedule=1 code=SYSTEM|CODE [archived=1]
    health dose Ibu status=taken amount=2 [unit=mg] [scheduled=DATE planned=1]
    health status | clear | grant | deny

`--health` counts as said before anything else: before the app's first question about rights and before other `health` commands.
A record that cannot be read (damage, or a type of a newer runner) is left out with a line in the log, and stays in the file.
A correlation holds the store's own samples. One of them that is deleted leaves it, and a newer version (`HKMetadataKeySyncIdentifier`)
takes the old one's place there and in workouts; a newer correlation takes the parts that came with the old one with it.

A type is called as in the documentation, without `HKQuantityTypeIdentifier`. A date is ISO 8601 or seconds from now.

## Rights

Asking shows a sheet of ours with a switch for each type, to write and to read. As on a device nothing tells an app that it may
not read: it sees only its own samples. Before it has asked, reading and writing fail with "authorization not determined"; without
the text in Info.plist asking raises an exception. `permission grant|revoke|reset health` and `--permissions` answer for all.

Clinical records have a sheet of their own after the first, and their own text in Info.plist. Medication and prescriptions are allowed one by
one (`requestPerObjectReadAuthorizationForType:`): asked for in the ordinary way they are refused, as documented.
`NSHealthRequiredReadAuthorizationTypeIdentifiers` makes a refusal of one of the records it names an error.

## Queries and workouts

Sample, statistics, statistics collection, anchored, observer, source, correlation, activity summary, series and route queries, with
sort descriptors, limits, the predicates that go with what is there (in a format of the app's own, the documented key paths but those
for the statistics of a workout, which are a gap), and the updates of those that go on. A sample that
crosses the border between two days is shared out by time. `HKLiveWorkoutBuilder` has no sensors: its data source collects what
comes into the store and ended while the session ran, not in a pause or before, so the control command drives it.

## Samples of more than one value

`HKMoreSamples.m`: heartbeat series, states of mind, the assessments GAD-7 and PHQ-9, audiograms, and prescriptions for glasses and contact lenses are
made, saved and read back. An electrocardiogram comes from `health ecg` only, as no app can save one; its curve is made up. `HKActivityRingView`
(HealthKitUI) draws a day's three rings. `apps/CheckServices` covers these.

## Documents

`HKDocuments.m`: a CDA document is read when its sample is made: its title, the names of the patient, the author and the custodian, and its date, which counts
before the sample's own. What the format wants at least once must be there, else `HKDetailedCDAValidationErrorKey` says what is missing; the whole schema is
not checked. `HKDocumentQuery` gives the summary or the XML too, all in one batch. `apps/CheckHealthStore` covers it.

## Records, medication, files and efforts

`HKRecords.m`: a clinical record keeps its resource as it was given, and its name and type come from it. `supportsHealthRecords` says yes as
soon as there is one. Medication is a list beside the store, and a dose is a sample that refers to it. An `HKAttachmentStore` keeps pictures and
PDFs with the app's own prescriptions, in `Library/.apksim/health-files`. An effort score is related to a workout or one of its activities by a
record of the log, so an anchor of `HKWorkoutEffortRelationshipQuery` holds over a restart. `apps/CheckServices` covers these too.

## Not there

- Workout zones: outside of Swift the documentation has only a date of them. The query for verifiable records (SMART Health Cards) answers "authorization denied", as it does for an app
  without Apple's entitlement.
- `enableBackgroundDelivery` succeeds with a gap: nothing wakes an app. Mirroring to a watch answers that there is none.
- The limits of the walking steadiness and breathing disturbance classes, which are not documented.

## Guessed

The documentation does not say these; the code calls them UNDOCUMENTED: the unit of a few newer types (effort scores, breathing
disturbances, RMSSD, hip), the strings of the metadata keys, which source counts where two overlap (the phone's, then the one that
began first), the weight of a reading of one moment beside those that last (as the mean of those), which samples a live workout takes (by their
end), the resting rate in `splitTotalEnergy` (1 kcal a minute), the earliest date,
the classes of a mood (seven of equal width), the most heartbeats of a series (65536), and which way a prism's angle turns,
the strings and numbers of FHIR releases, forms of medication and the state of a dose, that a medication that may be read brings its doses, that a score
which is not in the store is saved when it is related, and which of several scores is the most relevant (the newest that a person gave).

`apps/CheckHealth` uses it as a fitness app does: refusing and allowing, live totals, a workout with a pause and a route,
values and units, and the same data after a restart. `apps/CheckHealthStore` goes through correlations, versions, deletions, pauses,
anchors over a restart and a damaged file. Nothing was compared with a device.
