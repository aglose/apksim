// How long the runner waits for each simctl call between its start and the control port, in ms. The macOS E2E scripts add
// these up (scripts/ios_limits.py) for how long they wait for the runner, so that it gives up first and says what hung.
// ios-install-check.py fails on a limit written into sim_pool.m or sim_diet.c as a number, and on one missing in that sum.
#ifndef APKSIM_SIM_LIMITS_H
#define APKSIM_SIM_LIMITS_H

// Every launch.
#define SIM_LIST_MS 120000   // each of `list runtimes` and `list devices`: the first took 28 s on a hosted Mac
#define SIM_XCODE_MS 10000   // xcode-select -p
#define SIM_PROXY_MS 15000   // each of the two writes or deletes of --ios-net-proxy
#define SIM_DIET_LIST_MS 60000
#define SIM_DIET_LISTS 3         // each: before, after the one call, after single ones
#define SIM_DIET_BATCH_MS 60000  // the one call for all services
#define SIM_DIET_CALL_MS 20000   // each of two calls for a service that it left
#define SIM_DIET_WORKERS 8       // such services at a time
#define SIM_DIET_TOTAL_MS 40000  // all of those
#define SIM_INSTALL_ATTEMPTS 3
#define SIM_INSTALL_LIMIT_MS 120000  // each attempt: the slowest one seen to work took 93 s, on a hosted Mac
#define SIM_INSTALL_PAUSE_MS 2000    // between two of them
#define SIM_LAUNCH_ATTEMPTS 2
#define SIM_LAUNCH_LIMIT_MS 120000  // each attempt, on a hosted Mac: most took under 10 s, one that worked 79, one never ended
#define SIM_STUCK_MS 15000   // into a launch until the runner looks for the app launch it waits behind, and between two looks
#define SIM_STUCK_PS_MS 5000  // the `ps` of such a look
#define SIM_APP_WINDOW_MS 30000  // from the launch until the app has a window: then the control port opens anyway
#define SIM_CONTAINER_MS 30000

// Only a launch that creates and boots its simulator.
#define SIM_CREATE_MS 60000
#define SIM_BOOT_MS 90000
#define SIM_BOOTSTATUS_MS 300000
#define SIM_SLIM_BOOTSTATUS_MS 240000  // with services disabled: then it shuts down and boots once more, with all
#define SIM_READY_LIMIT_MS 180000  // until a booted simulator answers its first question about apps
#define SIM_READY_CALL_MS 60000    // each such question

// Only with options that the E2E scripts do not use for a first launch in a pool.
#define SIM_KEYCHAIN_MS 30000
#define SIM_SHUTDOWN_MS 60000
#define SIM_TERMINATE_MS 15000
#define SIM_UNINSTALL_MS 120000  // on a hosted Mac 30 s were not enough after a restart with all services, twice

// Of a control command, over all its simctl calls: ctl.py, mcp.py and the E2E scripts wait 60 s for a reply, and have to get
// the one that says what hung. On a hosted Mac `simctl spawn notifyutil` took up to 6 s, and more than 10 once.
#define SIM_CONTROL_MS 50000
#define SIM_QUEUE_MS 25000  // of that, waiting for an earlier command to end
// A command that has stopped the app starts it again with time of its own, however long its first part took: a client can ask
// again, but an app that stays stopped is worse. ctl.py, drive.py and the E2E scripts wait longer for these commands.
#define SIM_RELAUNCH_MS 90000  // one launch on a hosted Mac took 79 s and worked
#define SIM_SHOT_MS 30000      // `simctl io screenshot`, also for a stream
#define SIM_LOCKSTATE_MS 10000  // also while the runner ends

// Of a running app, for `nodes`, `viewtree`, `tap-text`, ...: clients give the runner 15 s or more to reply.
#ifndef SIM_APP_REPLY_MS  // sim_app_test.c has a short one
#define SIM_APP_REPLY_MS 10000
#endif

#endif  // APKSIM_SIM_LIMITS_H
