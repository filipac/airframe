"""Local, framed IPC for integration tests."""
import json
import os
import pathlib
import socket
import struct
import uuid

ENDPOINT = pathlib.Path.home() / "Library/Caches/dev.pacurar.airframe/manager.sock"
ROOT = pathlib.Path(__file__).resolve().parents[1]
DEFAULT = ROOT / "dist/Airframe.app/Contents/MacOS"


def recv_bytes(client, count):
    data = b""
    while len(data) < count:
        part = client.recv(count - len(data))
        if not part:
            raise RuntimeError("unexpected disconnect")
        data += part
    return data


def packet(client, args, instance=None, expected_revision=None):
    data = json.dumps(dict(args=args, instance=instance, stdin="", windowId=None, workspace=None,
                           expectedRevision=expected_revision)).encode()
    client.sendall(struct.pack("=I", len(data)) + data)
    size, = struct.unpack("=I", recv_bytes(client, 4))
    assert 0 < size <= 16_777_216
    return json.loads(recv_bytes(client, size))


def endpoint():
    if run_id := os.environ.get("AIRFRAME_TEST_RUN"):
        return ENDPOINT.parent / ("t-" + str(uuid.UUID(run_id)).upper()[:16]) / ENDPOINT.name
    return ENDPOINT


def connect():
    client = socket.socket(socket.AF_UNIX)
    client.settimeout(2)
    client.connect(str(endpoint()))
    client.sendall(struct.pack("=I", 1))
    assert struct.unpack("=I", recv_bytes(client, 4)) == (1,)
    return client
