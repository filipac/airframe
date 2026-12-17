#!/usr/bin/env python3
"""Exercise a short-lived Airframe observer. Never request window control."""
import argparse
import json
import os
import pathlib
import subprocess
import time
import uuid

from trial_client import DEFAULT, connect, endpoint, packet


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin", type=pathlib.Path, default=DEFAULT)
    parser.add_argument("--isolated", action="store_true", help="Observe using a private test socket")
    args = parser.parse_args()
    os.environ.pop("AIRFRAME_TEST_RUN", None)
    if args.isolated:
        os.environ["AIRFRAME_TEST_RUN"] = str(uuid.uuid4())
    client = args.bin.resolve() / "airframe"
    exe = args.bin.resolve() / "AirframeApp"

    def run(*cmd):
        return subprocess.run(cmd, capture_output=True, timeout=5, text=True)

    def cli(*cmd):
        result = run(client, *cmd)
        assert not result.returncode, result.stderr
        return json.loads(result.stdout)

    if run(client, "status").returncode == 0:
        raise SystemExit("Another instance of Airframe is running.")
    observer = subprocess.Popen([exe, "--observe"])
    try:
        until = time.monotonic() + 5
        while observer.poll() is None and time.monotonic() < until:
            if run(client, "status").returncode == 0:
                break
            time.sleep(.04)
        assert observer.poll() is None, observer.returncode
        status = cli("status", "--json")
        assert status["role"] == "observing" and status["schema"] == 1
        # A standalone query must work while a manager owns the socket.
        login = run(exe, "--login-item", "status")
        assert login.returncode == 0 and "Airframe login item" in login.stdout
        for flags in (["--trial"], ["--observe"], ["--check-config"]):
            result = run(exe, *flags, "--login-item", "sync")
            assert result.returncode == 2 and "Usage:" in result.stderr
        if args.isolated:
            assert run(exe, "--login-item", "sync").returncode == 2
        assert run(exe, "--observe", "--restore-layout", "/dev/null").returncode == 2
        snapshot = cli("snapshot", "--json")
        assert snapshot["status"] == status and snapshot["revision"] > 0
        assert snapshot["windows"] == snapshot["workspaces"] == []
        second = run(exe, "--observe")
        assert second.returncode == 2 and "already running" in second.stderr, second
        assert cli("status") == status
        with connect() as sock:
            stale = packet(sock, ["snapshot"], str(uuid.uuid4()))
            assert stale["exitCode"] == 2 and "restarted" in stale["stderr"]
            for command in [["enable", "on"], ["group-zoom"], ["reload-config"], ["list-modes"],
                            ["status", "extra"], ["subscribe", "focus-changed"]]:
                assert packet(sock, command)["exitCode"] == 2
            assert "desk-preview" not in status["capabilities"]
            for query in (["snapshot", "--restart", "--json"], ["snapshot", "--desk", "Work", "--json"], ["status", "--desk", "Home", "--json"],
                         ["snapshot", "--desk"], ["snapshot", "--desk", "Work", "--all"]):
                assert packet(sock, query, status["instance"])["exitCode"] == 2
            assert json.loads(packet(sock, ["snapshot"], status["instance"])["stdout"]) == snapshot
            event = packet(sock, ["subscribe", "state-changed"])
            assert event["_event"] == "state-changed" and event["revision"] == snapshot["revision"], event
            assert event["instance"] == status["instance"]
        assert cli("status") == status
        print("Observer passed. Verified", len(snapshot["monitors"]), "displays, read-only commands, "
              "single instance, restart detection and initial subscription.")
    finally:
        if observer.poll() is None:
            observer.terminate()
            try:
                observer.wait(timeout=3)
            except subprocess.TimeoutExpired:
                observer.kill()
                observer.wait()
                raise
        if args.isolated:
            for file in [endpoint(), endpoint().parent / "manager.lock"]:
                file.unlink(missing_ok=True)
            if endpoint().parent.exists():
                endpoint().parent.rmdir()


if __name__ == "__main__":
    main()
