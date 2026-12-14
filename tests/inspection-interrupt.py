"""Interrupt only the reader. Reap its probes even on a failed assertion."""
import ctypes
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

# Adopt orphaned probes so a container's PID 1 cannot leave zombies behind.
PR_SET_CHILD_SUBREAPER = 36
if ctypes.CDLL(None).prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0):
    raise RuntimeError("could not become a child subreaper")

expected = int(sys.argv[2])
reader = subprocess.Popen([sys.argv[1], "status", "--repo", "demo", "--json"],
                          start_new_session=True, stdout=subprocess.DEVNULL)
try:
    # The source launcher may compile first. Its runtime blocks on one Git
    # process at a time, and the first probe can belong to any of the rooms.
    deadline = time.monotonic() + 60
    while True:
        files = [p for p in Path(".").glob("c?.pid") if p.stat().st_size]
        if len(files) >= expected:
            break
        if reader.poll() is not None or time.monotonic() >= deadline:
            raise AssertionError(f"expected {expected} concurrent status probes")
        time.sleep(.02)
    probes = {int(path.read_text()) for path in files}
    if len(probes) != expected or any(os.getpgid(pid) != reader.pid for pid in probes):
        raise AssertionError("unexpected probe PIDs")
    # Wait for the exec, so an early shell exit cannot satisfy the check.
    while any(Path(f"/proc/{pid}/comm").read_text().strip() != "sleep" for pid in probes):
        if time.monotonic() >= deadline:
            raise AssertionError("probes did not reach sleep")
        time.sleep(.02)
    reader.terminate()
    if reader.wait(timeout=3) != -signal.SIGTERM:
        raise AssertionError("reader did not terminate on SIGTERM")
    deadline = time.monotonic() + 2
    while probes and time.monotonic() < deadline:
        for pid in probes.copy():
            if os.waitpid(pid, os.WNOHANG)[0]:
                probes.remove(pid)
        if probes:
            time.sleep(.02)
    if probes:
        raise AssertionError(f"status probes survived SIGTERM of reader: {probes}")
finally:
    try:
        os.killpg(reader.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    reader.wait()
    while True:
        try:
            os.wait()
        except ChildProcessError:
            break
