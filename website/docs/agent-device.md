---
description: "Use agent-device, Callstack's command line for AI agents, with apksim instead of an Android emulator: open, press, fill, record and take screenshots over adb."
title: "agent-device: let an AI agent drive apksim"
---

# agent-device

[agent-device](https://github.com/callstack/agent-device) is a command line that lets AI agents use mobile apps. On
Android it works through adb, so it can drive an apksim instance like any other device. It needs no plugin, and no
change on either side.

You need `adb` and Node 22.12 or newer.

```bash
npm install -g agent-device
apksim --adb emulator app.apk
```

The launch prints a serial such as `emulator-5554`. Use it, and your app's package name, in another terminal:

```bash
agent-device open com.example.app --platform android --serial emulator-5554
agent-device press 'text="Sign in"' --settle
agent-device fill 'editable=true' "Kyoto" --settle
agent-device screenshot screen.png
agent-device close
```

`open` prints the screen's elements with references such as `@e5`, and `--settle` prints what an action changed.

For checks without a window, add `--headless`. With `--adb auto` instead of `--adb emulator`, run
`adb connect localhost:PORT` with the printed port and use `localhost:PORT` as the serial.

## What works

| Command | On apksim |
| --- | --- |
| `open`, `open --relaunch`, `close`, `apps` | Yes. An instance runs one app: the one you launched |
| `snapshot`, `press`, `fill`, `scroll`, `wait`, `is` | Yes |
| `screenshot`, `record start`, `record stop` | Yes. Recordings are H.264 movies |
| `orientation` | Yes |

apksim's CI checks these with agent-device 0.22.23. Its other commands are not checked.

## Limits

- It works with the default engine. With [`--engine art`](art.md), commands that read or change the screen, such as `snapshot`, `press` and `fill`, do not work yet.
- Other apps and the system's Settings app are not there to open.
- For anything Android has no command for, such as a slow network, use `adb shell apksim CMD` with a
  [control command](automation.md).

apksim also has an [MCP server](mcp.md) of its own, which needs neither adb nor Node.
