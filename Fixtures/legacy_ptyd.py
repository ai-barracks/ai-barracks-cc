#!/usr/bin/env python3
"""Stand-in for a revision-1 PTY daemon (2.0.0-beta.1) for the self-tests
R7-01a and PS-03c: it never answers HELLO, answers LIST with ALIVE live
sessions (a negative ALIVE: never answers LIST either), and exits (removing
its socket) on SHUTDOWN.
usage: legacy_ptyd.py SOCKET ALIVE [--ended N] [--lists N] [--grace SECONDS]
  --ended  also lists N ended sessions, as one kept for its last output
  --lists  is gone by the time the Nth LIST is answered
  --grace  keeps serving that long after SHUTDOWN, as the real daemon does
"""

import argparse
import json
import os
import socket
import struct
import sys
import threading
import uuid

HEADER = struct.Struct(">B16sI")
LIST, SHUTDOWN, SESSIONS = 6, 8, 105


def leave(path):
    if os.path.exists(path):
        os.unlink(path)


def quit_after(grace, path):
    def stop():
        leave(path)
        os._exit(0)
    threading.Timer(grace, stop).start()


def serve(conn, sessions, lists, options):
    """The LISTs left to answer; 0 once this daemon is to be gone."""
    buffer = b""
    conn.settimeout(3)
    try:
        while True:
            chunk = conn.recv(4096)
            if not chunk:
                return lists
            buffer += chunk
            while len(buffer) >= HEADER.size:
                kind, _, length = HEADER.unpack_from(buffer)
                if len(buffer) < HEADER.size + length:
                    break
                buffer = buffer[HEADER.size + length:]
                if kind == LIST and sessions is not None:
                    lists -= 1
                    if lists == 0:
                        leave(options.socket)
                    payload = json.dumps(sessions).encode()
                    conn.sendall(HEADER.pack(SESSIONS, bytes(16), len(payload)) + payload)
                    if lists == 0:
                        return 0
                elif kind == SHUTDOWN and options.grace > 0:
                    quit_after(options.grace, options.socket)
                elif kind == SHUTDOWN:
                    return 0
    except (socket.timeout, OSError):
        return lists
    finally:
        conn.close()


def session(alive):
    return {"id": str(uuid.uuid4()).upper(), "pid": os.getpid(), "alive": alive, "startedAt": 0.0}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("socket")
    parser.add_argument("alive", type=int)
    parser.add_argument("--ended", type=int, default=0)
    parser.add_argument("--lists", type=int, default=-1)
    parser.add_argument("--grace", type=float, default=0)
    options = parser.parse_args()
    leave(options.socket)
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(options.socket)
    server.listen(8)
    listed = [session(True) for _ in range(options.alive)] + [session(False) for _ in range(options.ended)]
    lists = options.lists
    while lists != 0:
        conn, _ = server.accept()
        lists = serve(conn, listed if options.alive >= 0 else None, lists, options)
    server.close()
    leave(options.socket)
    return 0


if __name__ == "__main__":
    sys.exit(main())
