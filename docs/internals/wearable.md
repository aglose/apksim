# The Wearable Data Layer

Agent reference notes, moved out of AGENTS.md so they are read only when needed.

`--experimental-gms-wearable` answers unmodified `play-services-wearable` clients (issue 1026). It is a pilot outside
`work/apksim.jar`, in `experimental/gms-wearable/`; how it is loaded, the binder route and the measured cost are in
`external-service-trace-note.md`. `WearablePilot` is the binder, the nodes and the messages; `SafeParcels` reads and writes Play
services' parcels without its classes. Transaction codes and field numbers are the client library's, the same in 18.2.0 and 20.0.1.

Two instances are paired with `-Dapksim.experimental.wearablePeer=listen:PATH` and `connect:PATH`, a Unix socket with one
line per change. A line names its target node, and the listening instance passes on those for others. The nodes' ids are
`phone-1` (listening), `watch-1` (connecting) and `local-1` (alone); a second watch needs its own, with
`-Dapksim.experimental.wearableNodeId=watch-2`. The listening instance turns away an id that is taken (its log says "ignoring
duplicate node id") and drops that connection's lines, so it cannot change the first one's items.

Limits and status codes are Play services' own, measured on Wear OS 5.1 and 6.0 emulators with the released client, unless
marked as a guess here.

## Data items
`WearableData` holds this node's items with their assets, and copies of its peers'.
- **Events:** a put or delete reaches this node's listeners and every peer's, one at a time in order, on a thread of its own
  (`WearablePilot.deliver`). A put with the same data and assets is not an event, so apps put a timestamp in, as on a device. A
  deleted item's event has no data. A listener with a URI filter is matched by its `IntentFilter`, as a device does.
- **Queries:** `getDataItem` needs a node in the URI (13 without), `getDataItems` and `deleteDataItems` take `wear:/path` and
  `wear://*/path`, exact or prefix. Another scheme is 8 for a query.
- **Assets:** the client passes the bytes in a descriptor, and an item then holds references by the SHA-1 of the bytes. An
  asset put as a reference (`PutDataRequest.createFromDataItem`) must be one this node has seen; reading an unknown one is 4005.
- **Sizes:** an item's data is at most 102,384 bytes (4003 beyond). A query's answer is split over cursor windows
  (`writeHolder`), which cross the Parcel by `ShadowSimCursorWindow` (robolectric-overrides.md).
- **Reconnecting:** a node that connects sends its items and the list of them (`OWN`), so a peer drops those deleted meanwhile.
- **Not done:** items live in memory, so a restarted app starts without them (a device keeps them); under `--instrument` a run's
  tests share them. An asset's bytes are kept until the process ends. A peer's item deleted here while that peer was away comes
  back when it returns. `setUrgent` changes nothing: everything is sent at once. A device connects only apps of the same package
  name and signing certificate; here the paired instances share data and messages whatever apps they run.

## Capabilities and nodes
`WearableCapabilities`: the app's `android_wear_capabilities` resource, what it adds and removes as it runs, and what each connected
peer has told (`CAP`, on connecting and after a change). A capability's nodes include this one when it has it, as on a device.
- `addLocalCapability` of one already there, or of `""`, is 4006; `removeLocalCapability` of one not there is 4007.
- A listener is told when a peer gains or loses a capability, comes or goes; not when this node's own change (a guess: not measured).
- `FILTER_ALL` and `FILTER_REACHABLE` are the same: a node is known while it is connected.
- `getCompanionPackageForNode` is 10 on a watch and for an unknown node, and names the Pixel Watch app on a phone; that app is not
  installed here. `getNodeId`, which takes a Bluetooth address, is always 13.
- **Not done:** a capability added at run time is forgotten when the process ends.

The broker's answer lists the features the client may ask for (`writeConnectionInfo`). The client does not make a call whose
feature is missing, and its task then never ends: with 20.0.1 that is every message. A new call may need its feature added.
A call the pilot does not know gets no answer either, and is logged with its code ("no answer to call").

## Messages and requests
A message to this node's own id is delivered to it. One of more than 1,040,160 bytes is 8, one to an unknown node 4000.
`WearableRequests` is `sendRequest` (`REQ` and `RSP` lines): the other app's `RpcService`s are asked first, then its services with a
`REQUEST_RECEIVED` filter for the path, then those with a `MESSAGE_RECEIVED` one, until one answers. No answer, a failed one or
a null task is 15 after a minute, and a request to an unknown node never ends (the log says so), both as on a device.
A message's `MessageOptions` (its priority, 18.x only) change nothing: everything is sent at once.
**Not done:** a request has no size limit here; a device's was not measured.

## Channels
`WearableChannels` is `ChannelClient`, with `CHAN` lines (open, data, end of data, close). The app's end of a stream is a real pipe's
(`RemoteFds.pipe`), and a thread each way carries the bytes. A channel has one token on both nodes. The behaviour follows
android-simulator's `ChannelPipes`. None of it, neither codes nor the order of events, has been compared with a device; the points marked
as guesses are those android-simulator does not settle either.
- **Opening:** the peer's callbacks and `CHANNEL_EVENT` services are told, the opener is not. A channel to an unknown node is 13. One to
  this node opens, and its output is its own input.
- **Ending:** closing the output ends the peer's input, with `onOutputClosed` here and `onInputClosed` there. Closing the channel tells of
  each side still open, then of the channel (3 here, 2 on the peer, 1 when the peer left). A stream still open then throws
  `ChannelIOException` with the reason: the reader's once it has read what had arrived, the writer's at its next write.
- **Files:** `sendFile` ends when the last byte is written to the socket, `receiveFile` at once, and `onInputClosed` comes when the file is
  written. That holds when the sender closes the channel right after, so the channel's own end is then told last. A file that
  cannot be written ends the input with 3 and 8, also when the sender had sent it all, and so the channel if it is still open.
- **An input taken late:** the normal end of an input is told only once the app has it all, so an app that never takes it is not told.
  When the peer closes a channel whose input came whole, `getInputStream` or `receiveFile` still works. An app that has not taken it,
  or not read a stream to its end, a second after the close is told of the output's and the channel's end then, and of the
  input's when it has it (a guess).
- A call for a channel that is not open is 8, and closing one succeeds. A second `getInputStream` or `getOutputStream` is 13 (a guess).
- An app that closes the channel without waiting for `onOutputClosed` can lose what it wrote last.
- **Not done:** there is no flow control: what a peer sends waits in memory until the app reads it, so a slow reader does
  not slow the writer. An input kept for an app that never takes it stays in memory until the process ends.

## Activities on the other node
`WearableActivities` is `RemoteActivityHelper.startRemoteActivity` of androidx.wear's remote-interactions ("open on phone"). That
library is no Play services client: it broadcasts `REMOTE_INTENT`, with the intent and a `ResultReceiver`, to the companion app, on a
phone the one `getCompanionPackageForNode` names. The app is not installed here, so the pilot takes the broadcast and sends its
action, link and categories as fields of their own (`ACT`): an `intent:` URI changes a link whose scheme has a character such as `_`.
By the helper's documentation nothing else crosses: no extras, package or component. The other node starts it as another app would,
and its answer (`OPENED`) completes the helper's future.
- **Which node:** the one named. Without one, a watch's first peer; a phone's helper asks for each watch by itself.
- **What is refused:** anything but `ACTION_VIEW` of a link with `CATEGORY_BROWSABLE`, which the helper asks for too. Both nodes check, as
  an app can send the broadcast, and a node the line, without the helper. More categories cross as they are.
- **What fails:** a node that is not connected or leaves before it answers, and a link that no activity there takes (with `CATEGORY_DEFAULT`) or only
  ones that are not exported; an exported one opens even if another matches better. Web and Play Store links with no activity of the app succeed, as a device has a browser and a Play Store.
- `availabilityStatus` is `STATUS_UNKNOWN`: a watch's comes from the Wear SDK, whose version is 0 here.
- A failure is logged without the link or the exception's message: a sign-in's callback may carry a credential.
- **Not done:** the other instance's window is not brought to the front. None of it has been compared with a device.

## Listener services
`WearableServices` finds the app's `WearableListenerService`s for an event through its manifest's filters, binds them (the runtime's
`BoundServices` creates them as a device does) and calls the same `IWearableListener` the live listeners have. The library
refuses a caller that is not Play services, so calls are made with the pilot package's uid. A service is unbound, and so
destroyed, 10 s after its last event (the time is a guess), and not before its request is answered. One with the old `BIND_LISTENER`
filter is told of peers that connect and disconnect, and of nothing else. One that is not exported gets nothing, as on a
device, where Play services has another uid (the log says so once).
**Not done:** an app that is not running is not started: each instance runs its app from the launch on.

## Checks
`scripts/wearable-pilot-check.sh` (by hand, about a minute). `WearableInstrumentTest` is the client in one app with no peer.
`PairedTest` is a watch run against a phone instance with `MainActivity` open: the test tells the phone what to call by messages to
`/do/COMMAND` (`Commands`), and `again` is a second run against the same phone. `activitiesOnThePeer` and `activitiesTheHelperRefuses` run with `--device watch` and
`--start-activities`, the other tests with neither. Test bodies run on the main thread here, so
they wait with `Waits`, which lets the main looper run. The script runs the unpaired calls and
both classes with the fixture built for the 20.0.1 client too (`-PwearableClient=20.0.1`), which found the feature list missing.
`messageWithPriority` is skipped with that client, which has no `MessageOptions`; any other skipped test fails the script. Its instances
pick their own control ports.
By hand too: Google's DataLayer sample (wear-os-samples) as a phone and a watch: its counts,
the service's replies, the start message and the camera capability all cross.
