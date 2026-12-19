---
description: "Overview of apksim's MCP server for AI agents, scripted Bluetooth LE peripherals, Health Connect records, and scenes that run several linked app instances."
title: "AI agents, Bluetooth LE, Health Connect and scenes"
---

# Agents, Bluetooth LE and scenes

```bash
apksim mcp --apps builds/                               # an MCP server over stdio; agents may launch APKs from builds/
apksim --ble heart-rate app.apk                         # a scripted peripheral the app can scan for and connect to
apksim --health week app.apk                            # Health Connect with a week of steps, heart rate and sleep
scripts/scene.py testapks/composeapp/scenes/board.json  # several instances, one script, one shared backend
```

- **MCP server:** `apksim mcp` lets an agent launch an APK, tap, type and swipe, and read the screen as a short list
    of nodes; every action is settled and answered with what changed since the last answer, not the whole tree. See
    [the MCP server guide](mcp.md).
- **Bluetooth LE peripherals:** `--ble FILE|PRESET` (repeatable) and the `ble` command play the device's Bluetooth
    stack against scripted peripherals: advertisements the app's scanner finds, GATT services it discovers, reads,
    writes, notifications, bonding, MTU and PHY, in a running instance and in a test run. An emulator has no Bluetooth
    LE at all. See [the Bluetooth LE guide](ble.md).
- **Health Connect:** `--health FILE|PRESET` (repeatable) and the `health` command give the platform's Health Connect
    service records to answer with: AndroidX's `HealthConnectClient` finds it available, asks for its permissions as
    runtime permissions, and reads, writes, aggregates and follows changes of every record type, in a running instance
    (kept with the data slot) and in a test run. See [the Health Connect guide](health-connect.md).
- **Scenes:** `scripts/scene.py` runs different roles, each its own instance with its own APK, device and options,
    through one ordered script whose steps wait on one another's state, against one shared server. See
    [the scenes guide](scenes.md).
