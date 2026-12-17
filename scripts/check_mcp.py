#!/usr/bin/env python3
"""Exercise the actual MCP executable. Direct invocation only calls the read-only status tool."""
import argparse
import json
import os
import pathlib
import select
import subprocess
import time

from trial_client import DEFAULT


class Client:
    def __init__(self, path, control=False):
        self.binary = path
        self.control = control
        self.serial = 0

    def __enter__(self):
        args = [self.binary] + (["--allow-control"] if self.control else [])
        self.process = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
        self.buffer = b""
        try:
            hello = self.request("initialize", {
                "protocolVersion": "2025-11-25", "capabilities": {},
                "clientInfo": {"name": "AirframeSmokeTest", "version": "1.0"},
            })
            assert "tools" in hello["capabilities"], hello
            self.request("notifications/initialized", {}, notify=True)
            tools = self.request("tools/list", {})["tools"]
            self.names = {tool["name"] for tool in tools}
            assert {"airframe_status", "airframe_desktop"} <= self.names
            assert len(self.names) == (17 if self.control else 2), self.names
            assert ("airframe_move_workspace" in self.names) == self.control
            if self.control:
                move = next(t for t in tools if t["name"] == "airframe_move_workspace")
                assert set(move["inputSchema"]["required"]) == {"state", "source", "destination"}
            assert all(t["inputSchema"].get("additionalProperties") is False for t in tools)
            return self
        except BaseException:
            self.close()
            raise

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            self.process.wait(timeout=2)
        self.process.stdout.close()

    def __exit__(self, *_):
        self.close()

    def request(self, method, params, notify=False):
        self.serial += 1
        message = {"jsonrpc": "2.0", "method": method, "params": params}
        if not notify:
            message["id"] = self.serial
        self.process.stdin.write(json.dumps(message).encode() + b"\n")
        if notify:
            return
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            while b"\n" not in self.buffer:
                if not select.select([self.process.stdout], [], [], max(0, deadline - time.monotonic()))[0]:
                    raise TimeoutError(method)
                data = os.read(self.process.stdout.fileno(), 16384)
                if not data:
                    raise RuntimeError(f"MCP exited with {self.process.poll()} during {method}")
                self.buffer += data
            line, self.buffer = self.buffer.split(b"\n", 1)
            reply = json.loads(line)
            if reply.get("id") != self.serial:
                continue
            assert "error" not in reply, reply.get("error")
            return reply["result"]
        raise TimeoutError(method)

    def call(self, tool, expect_error=False, **args):
        assert tool in self.names
        result = self.request("tools/call", {"name": tool, "arguments": args})
        if expect_error:
            assert result.get("isError"), f"{tool} should have failed"
            return
        assert not result.get("isError"), result["content"]
        value = result["structuredContent"]
        assert json.loads(result["content"][0]["text"]) == value
        return value


def check_status(binary):
    for control in [False, True]:
        with Client(binary, control=control) as client:
            info = client.call("airframe_status")
            assert info["control_allowed"] == control and not info["titles_included"]
            print(f"MCP stdio · {len(client.names)} tools · {info['manager']} · titles off", flush=True)


def check_isolated_control(binary, instance, ids, target):
    """Only invoked by test-live with a PID-scoped disposable manager."""
    with Client(binary, control=True) as client:
        before = client.call("airframe_desktop")
        assert before["state"].startswith(instance + ":"), "Unexpected manager"
        assert {w["window_id"] for w in before["windows"]} == {str(w) for w in ids}
        assert all(not {"title", "pid", "nativeId"}.intersection(w) for w in before["windows"])
        args = dict(state=before["state"], window_id=str(target), enabled=True)
        changed = client.call("airframe_set_center_focus", **args)
        assert changed["accepted"]
        client.call("airframe_set_center_focus", expect_error=True, **args)
        active = client.call("airframe_desktop")
        assert any(w.get("center_focused_window_id") == str(target) for w in active["workspaces"])
        time.sleep(.25)
        restored = client.call("airframe_set_center_focus", state=active["state"], window_id=str(target), enabled=False)
        assert restored["accepted"]
        print("MCP Center Focus · redaction, stale action rejection and restore passed.", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin", type=pathlib.Path, default=DEFAULT / "airframe-mcp")
    if not __debug__:
        raise SystemExit("Enable Python assertions.")
    check_status(parser.parse_args().bin.resolve())

