#!/usr/bin/env python3
"""A bounded integration test on one disposable process. Never changes AeroSpace's state."""
import argparse
import datetime
import json
import os
import pathlib
import shutil
import signal
import statistics
import subprocess
import tempfile
import time
import uuid

from check_mcp import check_isolated_control
from trial_client import DEFAULT, ROOT, connect, endpoint, packet

FIXTURE = ROOT / ".build/TrialWindows"
BACKUPS = pathlib.Path.home() / "Library/Application Support/Airframe/Backups"
CONFIG = """{
  'config-version': 2,
  'start-at-login': false,
  'auto-reload-config': true,
  'show-reload-hud': false,
  desks: { enabled: true, names: ['Home', 'Work'], 'follow-native-spaces': false },
  'center-focus': { percent: 60, 'small-percent': 60 },
  'persistent-workspaces': ['3', 'C'],
  'startup-workspace': 'C',
  'workspace-to-monitor-force-assignment': { '3': ['main'], 'C': ['main'] },
  'default-root-container-layout': 'tiles',
  'default-root-container-orientation': 'horizontal',
  'single-window-aspect-ratio': '16 9',
  'apply-aspect-to-accordion': 'all',
  'accordion-padding': 5,
  gaps: { inner: { horizontal: 7, vertical: 7 }, outer: { top: 8, bottom: 8, left: 8, right: 40 } },
  effects: { enabled: true, 'duration-ms': 180 },
  mode: { main: { binding: {} } },
}
"""


def run(*cmd):
    return subprocess.run(cmd, text=True, capture_output=True, timeout=5)


def stop(process):
    if process is not None and process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=4)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            raise


def read_inventory(path):
    subprocess.run([FIXTURE, "--inventory", path], timeout=5, check=True)
    data = json.loads(path.read_bytes())
    return {(r["pid"], r["id"]): r["bounds"] for r in data["frames"]}


def ensure_idle(client):
    if endpoint().exists() and run(client, "status").returncode == 0:
        raise SystemExit("Airframe is running. No test windows created.")
    aerospace = shutil.which("aerospace")
    if aerospace:
        result = run(aerospace, "list-modes", "--current")
        if not result.returncode or not any(msg in result.stderr for msg in ("server is disabled", "not running", "not responding")):
            raise RuntimeError("Cannot confirm AeroSpace is paused. No trial started.")


def system_reduces_motion():
    # Ask the same AppKit API as the manager. Do not write to Accessibility preferences.
    result = subprocess.run(
        ["xcrun", "swift", "-e", "import AppKit; print(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)"],
        text=True, capture_output=True, check=True, timeout=30,
    )
    assert result.stdout.strip() in {"true", "false"}, result
    return result.stdout.strip() == "true"


def history(events):
    # The fixture appends each report with a newline. Ignore any in-progress write.
    return events.read_bytes().split(b"\n")[:-1]


def check_root_geometry(command, events, middle, frame_ids, reduce_motion):
    """Measure actual NSWindow geometry before joining a pair into a group."""
    l, m, r = frame_ids
    command("balance-sizes")
    time.sleep(.38)
    original = json.loads(history(events)[-1])["frames"]
    a, b, c = (original[key] for key in frame_ids)
    assert a[0] + a[2] < b[0] and b[0] + b[2] < c[0], original
    assert a[1] == b[1] == c[1] and a[3] == b[3] == c[3], original
    width = c[0] + c[2] - a[0]
    print("Three horizontal tiles · Reduce Motion", reduce_motion, "· frames", original, flush=True)

    def transition(args, interrupt=None):
        rows = history(events)
        start = json.loads(rows[-1])["frames"][m][2]
        command(*args)
        if interrupt:
            if not reduce_motion:
                # Issue the next resize while actual frames are between endpoints.
                low, high = sorted((start, start + int(args[2])))
                deadline = time.monotonic() + 1
                while True:
                    midflight = history(events)
                    widths = [json.loads(row)["frames"][m][2] for row in midflight[len(rows):]]
                    if len({w for w in widths if low < w < high}) > 1 and low < widths[-1] < high:
                        # The second command must also animate. Don't count frames
                        # from the first transition toward that assertion.
                        start = widths[-1]
                        rows = midflight
                        break
                    if time.monotonic() >= deadline:
                        raise AssertionError(("No in-flight resize to interrupt", args, start, widths))
                    time.sleep(.004)
            command(*interrupt)

        # Cover the full 180 ms transition and any stale completion from the interrupted one.
        time.sleep(.38)
        rows_after = history(events)
        final = json.loads(rows_after[-1])["frames"]
        end = final[m][2]
        low, high = sorted((start, end))
        widths = {json.loads(row)["frames"][m][2] for row in rows_after[len(rows):]}
        steps = sorted(value for value in widths if low < value < high)
        print("AX", args, "then " + str(interrupt) if interrupt else "", "· width", start, "→", end,
              "· intermediate widths", len(steps), flush=True)
        if not reduce_motion:
            assert len(steps) > 1, (args, interrupt, start, end, steps)
        return final

    grow = ("resize", "width", "+100", "--window-id", middle)
    shrink = ("resize", "width", "-100", "--window-id", middle)
    resized = transition(grow)
    for key, delta in [(l, -50), (m, 100), (r, -50)]:
        assert abs(resized[key][2] - original[key][2] - delta) <= 1, (original, resized)
    balanced = transition(("balance-sizes",))
    assert balanced == original, (original, balanced)
    doubled = transition(grow, grow)
    assert abs(doubled[m][2] - b[2] - 200) <= 1, (original, doubled)
    restored = transition(shrink, shrink)
    assert restored == original, (original, restored)
    reversed_early = transition(grow, shrink)
    assert reversed_early == original, (original, reversed_early)

    for layout in ("v_tiles", "h_accordion"):
        changed = transition(("layout", "--root", layout))
        first, second, third = (changed[key] for key in frame_ids)
        if layout == "v_tiles":
            assert first[1] == a[1] and third[1] + third[3] == a[1] + a[3], (changed, original)
            assert first[1] + first[3] < second[1] and second[1] + second[3] < third[1], changed
            assert all(abs(frame[2] - width) <= 2 for frame in changed.values()), changed
        else:
            # The root accordion can be aspect-capped on a wide screen.
            assert max(frame[0] for frame in changed.values()) < min(frame[0] + frame[2] for frame in changed.values()), changed
        restored = transition(("layout", "--root", "h_tiles"))
        assert restored == original, (layout, original, restored)

    full = transition(("fullscreen", "on", "--window-id", middle))
    assert abs(full[m][0] - a[0]) <= 1 and abs(full[m][2] - width) <= 2, full
    assert abs(full[m][1] - a[1]) <= 1 and abs(full[m][3] - a[3]) <= 1, full
    restored = transition(("fullscreen", "off", "--window-id", middle))
    assert restored == original, (original, restored)
    for verb in ("move", "swap"):
        for direction in ("left", "right"):
            rows = history(events)
            start = json.loads(rows[-1])["frames"][m][0]
            command(verb, direction, "--window-id", middle)
            time.sleep(.36)
            moved = history(events)
            final = json.loads(moved[-1])["frames"]
            end = final[m][0]
            assert end == (a[0] if direction == "left" else b[0]), (verb, direction, final)
            positions = {json.loads(row)["frames"][m][0] for row in moved[len(rows):]}
            intermediate = {x for x in positions if min(start, end) < x < max(start, end)}
            if not reduce_motion:
                assert len(intermediate) > 1, (verb, direction, positions)
            print("AX", verb, direction, "· intermediate positions", len(intermediate), flush=True)
        assert final == original, (verb, original, final)
    print("Resize, interruptions, balance, moves, swaps, layouts and fullscreen restored the exact split.", flush=True)


def check_group_zoom_edges(command, events, windows, native):
    """Check actual AppKit bounds, including the lower tile near a monitor seam."""
    left, middle, right = windows

    def frames():
        time.sleep(.38)
        return json.loads(history(events)[-1])["frames"]

    original = frames()
    x, y, _, height = original[native[left]]
    end = original[native[right]]
    right_edge = end[0] + end[2]
    command("focus", "--window-id", right)
    command("join-with", "left", "--window-id", right)
    command("layout", "v_tiles", "--window-id", right)
    command("balance-sizes")
    command("desk", "mode", "scrolling", "--workspace", "C", "--columns", 3)
    current = json.loads(command("snapshot"))
    groups = next(space["groups"] for space in current["workspaces"] if space["name"] == "C")
    top, bottom = groups[1]["windows"]
    assert {top, bottom} == {middle, right}, groups
    command("focus", "--window-id", top)

    def verify_split(data, start):
        a, b = data[native[top]], data[native[bottom]]
        assert a[0] == b[0] == start and a[2] == b[2] == right_edge - start, data
        assert a[1] == y and b[1] + b[3] == y + height, data
        assert a[1] + a[3] + 7 == b[1] and abs(a[3] - b[3]) <= 1, data

    split = frames()
    sidebar = split[native[left]]
    start = sidebar[0] + sidebar[2] + 7
    verify_split(split, start)
    for tabbed in (True, False):
        command("column", "tabs")
        before = frames()
        if tabbed:
            tab = before[native[top]]
            assert tab[0] == start and tab[0] + tab[2] == right_edge and tab[1] + tab[3] == y + height, before
        else:
            assert before == split, (before, split)
        for _ in range(2):
            command("group-zoom", "on", "--window-id", top)
            verify_split(frames(), x)
            command("group-zoom", "off")
            after = frames()
            for key in ([left, top] if tabbed else windows):
                assert after[native[key]] == before[native[key]], (before, after)

    command("focus", "--window-id", right)
    command("column", "pop-right")
    command("desk", "mode", "config", "--workspace", "C")
    command("balance-sizes")
    command("focus", "--window-id", middle)
    restored = frames()
    assert restored == original, (original, restored)
    print("Group Zoom · stack, tabs, right and bottom edges and exact restore passed.", flush=True)

    # Move the left tile into the pair on the right, then extract each
    # window on its original side. The selected tab must fill the strip
    # immediately, even when adding it reduces the usable height.
    command("focus", "--window-id", right)
    command("column", "tab-left")
    pair = frames()
    tab_y = pair[native[right]][1]
    assert tab_y > y and pair[native[right]] == [start, tab_y, right_edge - start, y + height - tab_y], pair
    command("focus", "--window-id", left)
    command("move", "right")
    for index, selected in enumerate((left, middle, right, left)):
        if index:
            command("focus", "--window-id", selected)
        visible = frames()
        assert visible[native[selected]] == [x, tab_y, right_edge - x, y + height - tab_y], visible
    command("column", "pop-left")
    after = frames()
    assert after[native[left]] == sidebar and after[native[right]] == pair[native[right]], (after, pair)
    command("focus", "--window-id", right)
    command("column", "pop-right")
    after = frames()
    assert after == original, (original, after)
    # The surviving middle tile must recognize its former partner even
    # after normalizing away the tab container.
    command("join-with", "left")
    rejoined = frames()
    assert rejoined[native[right]] == pair[native[right]], (rejoined, pair)
    snapshot = json.loads(command("snapshot"))
    assert snapshot["focusedWindow"] == right, snapshot
    assert {w["id"] for w in snapshot["windows"] if w["suppressedByZoom"]} == {middle}, snapshot
    command("column", "pop-right")
    after = frames()
    assert after == original, (original, after)
    # The middle tile should accept a different tab, too. The former
    # right-hand tab stays on its own and keeps the full display height.
    command("focus", "--window-id", left)
    command("join-with", "right")
    replacement = frames()
    assert replacement[native[left]] == [x, tab_y, sidebar[2], y + height - tab_y], replacement
    assert replacement[native[right]] == [start, y, right_edge - start, height], replacement
    snapshot = json.loads(command("snapshot"))
    assert snapshot["focusedWindow"] == left, snapshot
    assert {w["id"] for w in snapshot["windows"] if w["suppressedByZoom"]} == {middle}, snapshot
    # Restore a plain split before the following accordion checks.
    command("column", "tabs")
    split_again = frames()
    assert split_again[native[left]][0] == split_again[native[middle]][0] == x, split_again
    assert split_again[native[left]][1] != split_again[native[middle]][1], split_again
    command("desk", "mode", "scrolling", "--workspace", "C", "--columns", 3)
    command("column", "pop-left")
    command("desk", "mode", "config", "--workspace", "C")
    command("balance-sizes")
    command("focus", "--window-id", middle)
    after = frames()
    assert after == original, (original, after)
    print("Three tiled tabs · joins, selection, pop-out, original and replacement tabs passed.", flush=True)


def trial(bindir, fixture, events, cfg, checks, reduce_motion):
    manager = subprocess.Popen([bindir / "AirframeApp", "--trial", "--only-pid", str(fixture.pid),
                                "--config-path", cfg])
    try:
        until = time.monotonic() + 8
        while manager.poll() is None and time.monotonic() < until:
            if run(bindir / "airframe", "status").returncode == 0:
                break
            time.sleep(.04)
        if manager.poll() is not None:
            raise RuntimeError(f"Trial manager exited with {manager.returncode}")
        with connect() as sock:
            state = json.loads(packet(sock, ["snapshot"])["stdout"])
            assert state["status"]["role"] == "managing" and state["configPath"] == str(cfg)
            assert all(w["pid"] == fixture.pid for w in state["windows"]), "trial isolation failed"
            instance = state["status"]["instance"]

            def command(*args):
                if fixture.poll() is not None or manager.poll() is not None:
                    raise RuntimeError("Trial process exited")
                answer = packet(sock, list(map(str, args)), instance)
                if answer["exitCode"]:
                    raise RuntimeError(f"{args} returned {answer['stderr']}")
                return answer["stdout"]

            def snapshot():
                return json.loads(command("snapshot"))

            def workspace(state):
                return next(ws for ws in state["workspaces"] if ws["focused"])

            def sample():
                return json.loads(history(events)[-1])

            def wait_for(predicate, description, timeout=2):
                start = time.monotonic()
                while time.monotonic() - start < timeout:
                    s = snapshot()
                    if predicate(s):
                        return s
                    time.sleep(.025)
                raise AssertionError(f"{description}\n{snapshot()}\n{sample()}")

            s = wait_for(lambda s: len(s["windows"]) == 3 and all(w["title"] for w in s["windows"]), "three titled windows")
            assert all(w["pid"] == fixture.pid for w in s["windows"])
            assert {w["title"] for w in s["windows"]} == {"Browser A", "Browser B", "Editor"}
            main_id = next(display["id"] for display in s["monitors"] if display["isMain"])
            spaces = {space["name"]: space for space in s["workspaces"]}
            assert spaces["3"]["monitor"] == spaces["C"]["monitor"] == main_id, spaces
            assert workspace(s)["name"] == "C" and {w["workspace"] for w in s["windows"]} == {"C"}, s
            assert workspace(s)["layout"] == "h_tiles" and len(workspace(s)["groups"]) == 3, (workspace(s), [w["layout"] for w in s["windows"]])
            print("Startup workspace C selected over persistent 3 on the main display.", flush=True)
            native = {w["id"]: str(w["nativeId"]) for w in s["windows"]}
            left, middle, right = (g["recent"] for g in workspace(s)["groups"])
            l, m, r = [native[k] for k in (left, middle, right)]
            command("focus", "--window-id", middle)
            check_root_geometry(command, events, middle, (l, m, r), reduce_motion)
            check_group_zoom_edges(command, events, (left, middle, right), native)
            command("join-with", "left", "--window-id", middle)
            command("layout", "v_accordion", "--window-id", middle)
            command("balance-sizes")
            s = wait_for(lambda s: len(workspace(s)["groups"]) == 2, "split")
            ws = workspace(s)
            assert ws["groups"][0]["layout"] == "v_accordion" and len(ws["groups"][0]["windows"]) == 2, ws
            assert ws["groups"][1]["recent"] == right, ws
            print("Isolated split", ws["name"], [g["layout"] for g in ws["groups"]], flush=True)
            helper = bindir.parents[2] / "airframe-companion" if bindir.name == "MacOS" else bindir / "airframe-companion"
            if helper.exists():
                detected = run(helper, "manager")
                assert not detected.returncode and "Airframe" in detected.stdout and "3 windows" in detected.stdout, detected
                print(detected.stdout.strip(), flush=True)
            time.sleep(.25)
            before = sample()["frames"]
            for source, target in [("C", "3"), ("3", "C")]:
                command("move-workspace", "--workspace", source, "--", target)
                moved = wait_for(lambda state: workspace(state)["name"] == target, "move layout")
                assert {w["workspace"] for w in moved["windows"]} == {target}, moved
                assert workspace(moved)["groups"] == ws["groups"], moved
                time.sleep(.31)
                assert sample()["frames"] == before, sample()
            print("Whole workspace moved and returned with the same groups, weights and frames.", flush=True)
            width = before[r][0] + before[r][2] - before[m][0]
            assert width > before[m][2] * 1.5, before
            count = len(history(events))
            command("group-zoom", "on", "--window-id", middle)
            time.sleep(.33)
            first = wait_for(lambda s: workspace(s)["zoomed"] and sample()["frames"][m][2] >= width - 2, "browser zoom")
            assert {w["id"] for w in first["windows"] if w["suppressedByZoom"]} == {right}
            changes = [json.loads(row)["frames"][m][2] for row in history(events)[count:]]
            steps = len(set(w for w in changes if before[m][2] < w < width - 2))
            if not reduce_motion:
                assert steps > 1, ("Group Zoom", changes)
            print("Browser group width", before[m][2], "→", sample()["frames"][m][2], "· intermediate widths", steps, flush=True)
            command("focus-group", "next")
            time.sleep(.32)
            second = wait_for(lambda s: s["focusedWindow"] == right and sample()["frames"][r][2] >= width - 2, "editor zoom")
            assert workspace(second)["zoomed"] and workspace(second)["activeGroup"] == 1
            assert {w["id"] for w in second["windows"] if w["suppressedByZoom"]} == {left, middle}
            command("focus-group", "prev")
            time.sleep(.26)
            wait_for(lambda s: s["focusedWindow"] == middle and workspace(s)["zoomed"], "restore browser focus")
            command("group-zoom", "off")
            time.sleep(.34)
            after = sample()["frames"]
            assert after == before, (before, after)
            assert not workspace(snapshot())["zoomed"]
            print("Group switch, MRU and exact split restoration passed.", flush=True)

            # Target a single browser, including its accordion sibling on the same display.
            count = len(history(events))
            command("center-focus", "on", "--window-id", middle)
            time.sleep(.31)
            centered = wait_for(lambda s: workspace(s).get("centerFocusedWindow") == middle, "center focus")
            assert {w["id"] for w in centered["windows"] if w["suppressedByZoom"]} == {left, right}
            frame = sample()["frames"][m]
            assert abs(frame[2] - int(width * .6)) <= 1, (frame, width)
            assert abs(frame[0] + frame[2] / 2 - (before[m][0] + width / 2)) <= 1, (frame, before)
            assert abs(frame[3] - int(before[r][3] * .6)) <= 1, (frame, before)
            assert abs(frame[1] + frame[3] / 2 - before[r][1] - before[r][3] / 2) <= 1, (frame, before)
            sizes = {json.loads(row)["frames"][m][2] for row in history(events)[count:]}
            assert sizes
            if not reduce_motion:
                low, high = sorted((before[m][2], frame[2]))
                assert sum(low < size < high for size in sizes) > 1, ("Center Focus", sizes)
            print("Center Focus ·", frame, "·", len(sizes), "distinct widths", flush=True)
            command("center-focus", "off")
            time.sleep(.31)
            assert sample()["frames"] == before, (sample(), before)
            mcp = bindir / "airframe-mcp"
            if mcp.exists():
                check_isolated_control(mcp, instance, native.keys(), middle)
                time.sleep(.31)
                assert sample()["frames"] == before, (sample(), before)

            # Rapid interruptions. No stale completion may resize or park the incoming group.
            for _ in range(3):
                command("group-zoom", "on", "--window-id", middle)
                command("focus-group", "next")
                command("focus-group", "prev")
                command("group-zoom", "off")
            time.sleep(.42)
            assert not workspace(snapshot())["zoomed"]
            assert sample()["frames"] == before, (before, sample())
            revision = snapshot()["revision"]
            durations = []
            for _ in range(checks):
                start = time.perf_counter_ns()
                current = snapshot()
                durations.append((time.perf_counter_ns() - start) / 1e6)
                assert current["revision"] == revision, (current["revision"], revision)
            print(f"{checks} cached IPC snapshots · median {statistics.median(durations):.3f} ms · "
                  f"p95 {sorted(durations)[int(.95*(len(durations)-1))]:.3f} ms · stable revision {revision}")
            command("group-zoom", "on")
            time.sleep(.05)
            command("group-zoom", "off")
            time.sleep(.35)
            assert sample()["frames"] == before, (before, sample())

            # Real file writes with a broken interlude, immediate recovery, and a missing inode.
            def replace(text):
                incoming = cfg.with_suffix(".tmp")
                incoming.write_text(text)
                incoming.replace(cfg)

            def duration():
                return int(command("config", "--get", "effects.duration-ms"))

            replace(CONFIG.replace("180", "220").replace("right: 40", "right: 7"))
            wait_for(lambda _: duration() == 220, "atomic reload")
            time.sleep(.25)
            assert sample()["frames"][r][0] + sample()["frames"][r][2] == before[r][0] + before[r][2] + 33
            replace("{effects:{'duration-ms':12345}}")
            time.sleep(.36)
            assert duration() == 220
            cfg.write_text(CONFIG.replace("180", "250"))
            wait_for(lambda _: duration() == 250, "in-place recovery")
            cfg.unlink()
            time.sleep(.35)
            assert duration() == 250
            replace(CONFIG)
            wait_for(lambda _: duration() == 180, "recreated config")
            time.sleep(.29)
            assert sample()["frames"] == before
            print("Auto reload · atomic, invalid, in-place, delete, recreate and live gap change passed.", flush=True)

            for setting, key, value in [("enabled: false", "enabled", "false"), ("motion: 'none'", "motion", "none")]:
                replace(CONFIG.replace("effects: { enabled: true", "effects: { " + setting))
                wait_for(lambda _: command("config", "--get", "effects." + key).strip() == value, "instant mode")
                count = len(history(events))
                command("center-focus", "on", "--window-id", middle)
                time.sleep(.28)
                widths = {json.loads(row)["frames"][m][2] for row in history(events)[count:]}
                assert widths <= {before[m][2], frame[2]} and frame[2] in widths, (setting, widths)
                command("center-focus", "off")
                time.sleep(.26)
                assert sample()["frames"] == before, sample()
            replace(CONFIG)
            wait_for(lambda _: command("config", "--get", "effects.motion").strip() == "spring", "effects restored")
            print("Disabled effects and motion none both applied the final frame instantly.", flush=True)

            # A desk change acts solely on the disposable windows.
            command("focus", "--window-id", right)
            wait_for(lambda s: s["focusedWindow"] == right, "editor focus")
            stale = snapshot()["revision"]
            command("desk", "send", "Work")
            source = wait_for(lambda s: len(s["windows"]) == 2, "desk send")
            assert source["desks"]["active"] == "Home"
            assert right not in {w["id"] for w in source["windows"]}
            rejected = packet(sock, ["desk", "next"], instance, stale)
            assert rejected["exitCode"] != 0 and snapshot()["desks"]["active"] == "Home"
            command("desk", "select", "Work")
            work = wait_for(lambda s: s["desks"]["active"] == "Work" and len(s["windows"]) == 1, "select Work")
            assert work["windows"][0]["id"] == right and work["windows"][0]["workspace"] == ws["name"]
            assert next(w for w in work["workspaces"] if w["name"] == ws["name"])["monitor"] == ws["monitor"]
            command("focus", "--window-id", right)
            command("desk", "send", "Home")
            command("desk", "select", "Home")
            home = wait_for(lambda s: s["desks"]["active"] == "Home" and len(s["windows"]) == 3, "return Home")
            assert {w["id"] for w in home["windows"]} == set(native)
            print("Desk round trip · same workspace, monitor and window IDs · stale IPC action rejected.", flush=True)

            time.sleep(.35)
            command("focus", "--window-id", right)
            command("layout", "floating", "--window-id", right)
            time.sleep(.35)
            floating = sample()["frames"][r]
            direction = "left" if floating[0] > before[m][0] + 90 else "right"
            count = len(history(events))
            command("move", direction, "--window-id", right)
            time.sleep(.32)
            moved = sample()["frames"][r]
            xs = {json.loads(row)["frames"][r][0] for row in history(events)[count:]}
            assert abs(moved[0] - floating[0]) == 80 and moved[1:] == floating[1:], (moved, floating)
            if not reduce_motion:
                assert len(xs) >= 3, xs
            command("resize", "width", "+100", "--window-id", right)
            time.sleep(.32)
            resized = sample()["frames"][r]
            assert resized[2] == moved[2] + 100, (moved, resized)
            for verb in ("fullscreen", "center-focus"):
                command(verb, "on", "--window-id", right)
                time.sleep(.32)
                assert sample()["frames"][r][2] > resized[2], sample()
                command(verb, "off", "--window-id", right)
                time.sleep(.32)
                assert sample()["frames"][r] == resized, (verb, sample(), resized)
            print("Floating move, resize, fullscreen and Center Focus kept exact restoration.", flush=True)
    finally:
        stop(manager)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin", type=pathlib.Path, default=DEFAULT)
    parser.add_argument("--isolated", action="store_true", help="Use a dedicated socket and transparent, nonactivating accessory windows")
    parser.add_argument("--samples", type=int, default=200)
    args = parser.parse_args()
    if not 1 <= args.samples <= 5000 or not __debug__:
        raise SystemExit("Use 1–5000 samples and enable Python assertions.")
    os.umask(0o077)
    bindir = args.bin.resolve()
    os.environ.pop("AIRFRAME_TEST_RUN", None)
    # An accessory policy and a private socket isolate our commands, but another
    # manager can still observe the fixture at launch and adopt its windows.
    # Check the ordinary socket and process list before creating ANY NSWindow.
    ensure_idle(bindir / "airframe")
    if run("/usr/bin/pgrep", "-x", "AirframeApp").returncode != 1:
        raise SystemExit("Airframe is running or starting. No test windows created.")
    if args.isolated:
        os.environ["AIRFRAME_TEST_RUN"] = str(uuid.uuid4())
    FIXTURE.parent.mkdir(parents=True, exist_ok=True)
    source = ROOT / "scripts/fixtures/TrialWindows.swift"
    if not FIXTURE.exists() or FIXTURE.stat().st_mtime < source.stat().st_mtime:
        subprocess.run(["xcrun", "swiftc", "-O", source, "-o", FIXTURE], check=True)
    reduce_motion = system_reduces_motion()
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    backup = BACKUPS / stamp
    backup.mkdir(mode=0o700, parents=True)
    before = read_inventory(backup / "before.json")
    print("Private frame inventory", backup, "·", len(before), "visible windows", flush=True)
    with tempfile.TemporaryDirectory(prefix="airframe-test-") as directory:
        folder = pathlib.Path(directory).resolve()
        events, cfg = folder / "history.jsonl", folder / "trial.json5"
        cfg.write_text(CONFIG)
        result = run(bindir / "airframe", "doctor", "--config-path", cfg)
        assert not result.returncode, result
        fixture = subprocess.Popen([FIXTURE, events])
        try:
            until = time.monotonic() + 3
            while not (events.exists() and events.stat().st_size) and time.monotonic() < until:
                time.sleep(.02)
            assert fixture.poll() is None and events.stat().st_size
            trial(bindir, fixture, events, cfg, args.samples, reduce_motion)
        finally:
            stop(fixture)
            if args.isolated:
                folder = endpoint().parent
                for file in [endpoint(), folder / "manager.lock"]:
                    file.unlink(missing_ok=True)
                if folder.exists():
                    folder.rmdir()
            after = read_inventory(backup / "after.json")
            common = set(before).intersection(after)
            print("Pre-existing window frames unchanged", sum(before[k] == after[k] for k in common),
                  "of", len(common), "still visible.", flush=True)


if __name__ == "__main__":
    def end_trial(*_args):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, end_trial)
    main()
