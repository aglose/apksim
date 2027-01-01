# Bluetooth headphones and serial devices

Connect simulated headphones, a headset or a serial (RFCOMM) device to the app, in a running instance and in
instrumented tests, on both engines. For Bluetooth LE peripherals see [Bluetooth LE](ble.md).

```bash
apksim --control 7400 app.apk
python3 scripts/drive.py 7400 'bluetooth connect 00:11:22:33:44:55 battery=70 name=Swim Buds'
python3 scripts/drive.py 7400 'bluetooth disconnect 00:11:22:33:44:55'
```

In a test, the same commands go through the shell: `uiAutomation.executeShellCommand("apksim bluetooth connect ...")`. Each
test starts with nothing paired. With [`--engine art`](art.md) `executeShellCommand` throws an `IOException` with the message of
a command that failed.

## The `bluetooth` command

| Command | What happens |
| --- | --- |
| `bluetooth connect ADDR [profiles=a2dp,hfp] [battery=N] [uuids=UUID,...] [class=HEX] [name=NAME]` | The device is paired and connects. Without `profiles=` it is a headset with both; `profiles=none` is a device without audio. `name=` comes last, as a name has spaces. A device connecting again needs only its address. |
| `bluetooth pair ADDR [...]` | The device is paired and does not connect. Everything but `battery=` as above. |
| `bluetooth disconnect ADDR` | The device goes, as when it is switched off. It stays paired, its battery level is unknown again, and its serial sockets end. |
| `bluetooth battery ADDR N` | The battery level of a connected device changes. |
| `bluetooth forget ADDR` | Its pairing is removed. |
| `bluetooth devices` | The paired devices, one after another: `1 device; 00:11:22:33:44:55 "Swim Buds" connected (a2dp hfp), battery 70`. |
| `bluetooth off` | Every device disconnects before the adapter is off. |

## What the app sees

- **Broadcasts**, in a device's order: `ACL_CONNECTED`, then the steps of each profile and of the adapter
  (`CONNECTION_STATE_CHANGED`). When it goes, `AUDIO_BECOMING_NOISY` comes first, which a media app pauses on (not when media stays on
  other headphones), and
  `ACL_DISCONNECTED` last. An app that targets Android 12 or later gets those about a device only with `BLUETOOTH_CONNECT`.
- **The device**: `getBondedDevices`, its name, class, service UUIDs and battery level.
- **Profiles**: `getProfileProxy` for `A2DP` and `HEADSET` gives a proxy that lists the connected devices;
  `getProfileConnectionState` follows.
- **Audio**: `AudioManager.getDevices` has a `TYPE_BLUETOOTH_A2DP` and a `TYPE_BLUETOOTH_SCO` output, an
  `AudioDeviceCallback` hears of them, media is routed to the headphones (`getAudioDevicesForAttributes`), a call can be sent to
  the headset (`setCommunicationDevice`), `isBluetoothA2dpOn` is true, and `MediaRouter` has the headphones' route. The sound still comes from the computer.

## Serial sockets

`createRfcommSocketToServiceRecord`, the insecure one and `createUsingSocketSettings` connect when the device is connected and has the service among its
`uuids=` (four digits are enough for a standard one: `1101` is the serial port). Otherwise `connect()` throws the
`IOException` of a device that does not answer. The hidden `createRfcommSocket(channel)`, which some apps fall back to, is taken
to mean the serial port, whatever the channel. The test plays the device:

| Command | What happens |
| --- | --- |
| `bluetooth rfcomm` | The open sockets: `1 socket; 3 00:11:22:33:44:55 00001101-...` |
| `bluetooth rfcomm send ADDR HEX` | The app reads these bytes, on its newest socket to the device; `ADDR#3` names one. |
| `bluetooth rfcomm close ADDR` | The device closes the socket. What it sent before can still be read. |

A control connection that sends `rfcommwatch` is told what the app does, a line each: `rfcomm open 3 ADDR UUID`,
`rfcomm write 3 ADDR UUID HEX`, `rfcomm close 3 ADDR UUID`, and `rfcomm refused ADDR UUID` for a `connect()` that failed.
A write of more than 65,536 bytes is several lines.
`scripts/bluetooth-check.py` is a small example.

After the end of the link a read throws, or returns -1 for an app that targets Android 17, as `BluetoothSocket` does there.

## Not done

- Discovery (`startDiscovery` finds nothing), and pairing a device from the app: a device is paired by `bluetooth pair` or `connect`.
- `BluetoothServerSocket`: nothing connects to the app. L2CAP channels, and the hidden `createScoSocket`.
- `rfcomm` and `rfcommwatch` reach the sockets of the app's main process. Its other processes know the devices too.
- The microphone of a headset as an audio input, `startBluetoothSco` and its broadcasts, codecs, LE Audio, the media keys.
- Other profiles, such as `HID_DEVICE`.
- `restart` and a new launch start with nothing paired. A process of the app that starts later hears the connection again.
- With `--engine art`: the headphones' route in `MediaRouter`.
- The computer's own Bluetooth devices.
