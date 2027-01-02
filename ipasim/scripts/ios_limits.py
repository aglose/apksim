"""How long the macOS E2E scripts give the coresim runner to answer, from the limits it is built with."""
import re
from pathlib import Path

HEADER = Path(__file__).resolve().parent.parent / "native/ios/coresim/sim_limits.h"
# Options the E2E scripts do not use, calls within a total, and commands after startup.
ELSEWHERE = {"SIM_KEYCHAIN_MS", "SIM_UNINSTALL_MS", "SIM_DIET_CALL_MS", "SIM_READY_CALL_MS",
             "SIM_QUEUE_MS", "SIM_RELAUNCH_MS", "SIM_APP_REPLY_MS", "SIM_STUCK_MS", "SIM_STUCK_PS_MS"}
# Killing what hangs, unpacking and starting processes on a Mac at a load average of 600.
MARGIN_SECONDS = 120.0
# As for controls, give a frame or the end of a run another 10 s for scheduling, encoding and cleanup.
REPLY_MARGIN_SECONDS = 10.0


def limits() -> dict:
    return {k: int(v) for k, v in re.findall(r"^#define (SIM_\w+) (\d+)\b", HEADER.read_text(encoding="utf-8"), re.M)}


class _Reader(dict):
    """The limits, and which of them were asked for."""

    def __init__(self):
        super().__init__(limits())
        self.used = set()

    def __getitem__(self, key):
        self.used.add(key)
        return super().__getitem__(key)


def install_ms(v) -> int:
    return v["SIM_INSTALL_ATTEMPTS"] * v["SIM_INSTALL_LIMIT_MS"] + (v["SIM_INSTALL_ATTEMPTS"] - 1) * v["SIM_INSTALL_PAUSE_MS"]


def _start_ms(v, cold: bool) -> int:
    # list runtimes, devicetypes (when the runtime omits them) and devices. Each script owns its pool, so nobody
    # can take the device between create and lock. Even a booted device repeats bootstatus and listapps if the
    # previous listapps timed out: boot_device still let the install go ahead, without setting APKSIM_SIM_READY.
    pool = 3 * v["SIM_LIST_MS"] + v["SIM_BOOTSTATUS_MS"] + v["SIM_READY_LIMIT_MS"] + v["SIM_XCODE_MS"]
    if cold:
        # A simulator that does not boot without its background services is shut down and booted with them.
        # Only the real-world test writes the two proxy settings. Neither script uses --fresh on a reused device.
        pool += v["SIM_CREATE_MS"] + 2 * v["SIM_BOOT_MS"] + v["SIM_SLIM_BOOTSTATUS_MS"] + v["SIM_SHUTDOWN_MS"] + 2 * v["SIM_PROXY_MS"]
    else:
        # The smoke test left dark appearance, location and biometrics set. apply_initial undoes each separately.
        pool += 3 * v["SIM_CONTROL_MS"]
    # sim_capture_create can probe dimensions with a screenshot. main asks for the container again if
    # sim_controls_create could not cache a readable path.
    return (pool + v["SIM_DIET_LISTS"] * v["SIM_DIET_LIST_MS"] + v["SIM_DIET_BATCH_MS"] + v["SIM_DIET_TOTAL_MS"] + install_ms(v)
            + v["SIM_SHOT_MS"] + 2 * v["SIM_CONTAINER_MS"]
            + v["SIM_LAUNCH_ATTEMPTS"] * v["SIM_LAUNCH_LIMIT_MS"] + v["SIM_APP_WINDOW_MS"])


def warm_start_seconds() -> float:
    """A launch in a pool whose simulator is booted."""
    return _start_ms(limits(), cold=False) / 1000.0 + MARGIN_SECONDS


def cold_start_seconds() -> float:
    """A launch that creates its simulator, including the proxy used by the real-world test."""
    return _start_ms(limits(), cold=True) / 1000.0 + MARGIN_SECONDS


def queued_reply_seconds() -> float:
    """Even redraw and quit can wait behind another command before answering."""
    return limits()["SIM_QUEUE_MS"] / 1000.0 + REPLY_MARGIN_SECONDS


def stream_seconds() -> float:
    """One frame on the simctl screenshot fallback."""
    return limits()["SIM_SHOT_MS"] / 1000.0 + REPLY_MARGIN_SECONDS


def _shutdown_ms(v) -> int:
    # main joins the capture thread (one screenshot in flight), drains the server, then destroys the controls
    # and terminates the app. If locked, unlock_device presses Home twice before asking for the lock state.
    protocol = (HEADER.parent.parent / "common/ios_protocol.c").read_text(encoding="utf-8")
    drain = int(re.search(r"^#define APKSIM_DESTROY_WAIT_MS (\d+)\b", protocol, re.M)[1])
    home = 2 * (2 * 3000 + 40 + 1000)  # down and up HID sends, time held, then sleep(1)
    return v["SIM_SHOT_MS"] + drain + home + v["SIM_LOCKSTATE_MS"] + v["SIM_TERMINATE_MS"]


def shutdown_seconds() -> float:
    """After the quit reply, or after SIGTERM once the server is up."""
    return _shutdown_ms(limits()) / 1000.0 + REPLY_MARGIN_SECONDS


def not_counted() -> set:
    """Limits of the header that neither the sums nor ELSEWHERE know."""
    v = _Reader()
    _start_ms(v, cold=False)
    _start_ms(v, cold=True)
    _shutdown_ms(v)
    return {k for k in v if k.endswith("_MS")} - v.used - ELSEWHERE


if __name__ == "__main__":
    # Check how often a limit counts, independently of its current value or the size of the margin.
    def budgets(v):
        return _start_ms(v, cold=False), _start_ms(v, cold=True), _shutdown_ms(v)

    v = limits()
    before = budgets(v)
    for name, expected in {
        # warm, cold, shutdown
        "SIM_LIST_MS": (3, 3, 0),
        "SIM_CONTAINER_MS": (2, 2, 0),
        "SIM_DIET_LIST_MS": (3, 3, 0),
        "SIM_DIET_BATCH_MS": (1, 1, 0),
        "SIM_SHOT_MS": (1, 1, 1),
        "SIM_BOOTSTATUS_MS": (1, 1, 0),
        "SIM_SLIM_BOOTSTATUS_MS": (0, 1, 0),
        "SIM_BOOT_MS": (0, 2, 0),
        "SIM_SHUTDOWN_MS": (0, 1, 0),
        "SIM_READY_LIMIT_MS": (1, 1, 0),
        "SIM_PROXY_MS": (0, 2, 0),
        "SIM_CONTROL_MS": (3, 0, 0),
        "SIM_LOCKSTATE_MS": (0, 0, 1),
        "SIM_TERMINATE_MS": (0, 0, 1),
    }.items():
        bumped = v.copy()
        bumped[name] += 1
        counts = tuple(b - a for a, b in zip(before, budgets(bumped)))
        assert counts == expected, (name, counts, expected)
    assert stream_seconds() * 1000 > v["SIM_SHOT_MS"]
    assert queued_reply_seconds() * 1000 > v["SIM_QUEUE_MS"]
    assert shutdown_seconds() * 1000 > before[2]
    print(f"coresim waits in seconds: cold {cold_start_seconds()}, warm {warm_start_seconds()}, "
          f"stream {stream_seconds()}, shutdown {shutdown_seconds()}")
