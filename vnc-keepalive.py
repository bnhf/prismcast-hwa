#!/usr/bin/env python3
"""Minimal headless VNC client that connects to weston's VNC backend
with VeNCrypt PLAIN auth and stays connected. This keeps the weston
display "live" so Chrome extensions can initialize properly."""

import socket
import struct
import sys
import time

def connect(host, port, username, password):
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.settimeout(10)
    sock.connect((host, port))

    # RFB version handshake
    server_version = sock.recv(12)
    sock.sendall(b"RFB 003.008\n")

    # Security types
    num_types = struct.unpack("!B", sock.recv(1))[0]
    if num_types == 0:
        # Connection failed
        reason_len = struct.unpack("!I", sock.recv(4))[0]
        reason = sock.recv(reason_len).decode()
        raise Exception(f"Server refused: {reason}")

    types = sock.recv(num_types)

    # Look for VeNCrypt (19) or None (1)
    if 1 in types:
        # No auth needed
        sock.sendall(struct.pack("!B", 1))
    elif 19 in types:
        # VeNCrypt
        sock.sendall(struct.pack("!B", 19))

        # VeNCrypt version
        ver = sock.recv(2)
        sock.sendall(struct.pack("!BB", 0, 2))  # version 0.2

        # Server ack
        ack = struct.unpack("!B", sock.recv(1))[0]
        if ack != 0:
            raise Exception("VeNCrypt version rejected")

        # Sub-auth types
        num_sub = struct.unpack("!B", sock.recv(1))[0]
        sub_types = struct.unpack(f"!{num_sub}I", sock.recv(num_sub * 4))

        # Prefer Plain (256)
        if 256 in sub_types:
            sock.sendall(struct.pack("!I", 256))
        else:
            raise Exception(f"No supported sub-auth: {sub_types}")

        # Send username + password (Plain auth)
        user_bytes = username.encode("utf-8")
        pass_bytes = password.encode("utf-8")
        sock.sendall(struct.pack("!II", len(user_bytes), len(pass_bytes)))
        sock.sendall(user_bytes)
        sock.sendall(pass_bytes)
    else:
        raise Exception(f"No supported security type: {list(types)}")

    # Security result
    result = struct.unpack("!I", sock.recv(4))[0]
    if result != 0:
        raise Exception("Authentication failed")

    # ClientInit — shared flag
    sock.sendall(struct.pack("!B", 1))

    # ServerInit — read framebuffer params
    header = sock.recv(24)
    width, height = struct.unpack("!HH", header[:4])
    name_len = struct.unpack("!I", header[20:24])[0]
    name = sock.recv(name_len).decode()

    print(f"Connected: {name} ({width}x{height})", flush=True)

    # Stay connected — just keep the socket alive
    sock.settimeout(None)
    return sock


def main():
    host = sys.argv[1] if len(sys.argv) > 1 else "localhost"
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 5900
    username = sys.argv[3] if len(sys.argv) > 3 else "prismcast"
    password = sys.argv[4] if len(sys.argv) > 4 else "prismcast"

    for attempt in range(10):
        try:
            sock = connect(host, port, username, password)
            # Block forever (until container stops)
            while True:
                data = sock.recv(4096)
                if not data:
                    break
            break
        except Exception as e:
            print(f"VNC keepalive attempt {attempt + 1}: {e}", flush=True)
            time.sleep(2)
    else:
        print("VNC keepalive: giving up after 10 attempts", flush=True)
        sys.exit(1)


if __name__ == "__main__":
    main()
