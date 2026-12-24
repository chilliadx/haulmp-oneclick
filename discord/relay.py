#!/usr/bin/env python3
"""Linux side of the HaulMP Discord bridge.

Listens on 127.0.0.1 for haulmp-discord.exe and forwards to the Discord app's
own local socket. Prints "port:token" once; only programs that know the token
get through. Messages are not stored or logged. Stops with its parent. MIT.
"""
import glob
import hmac
import os
import secrets
import socket
import sys
import threading
import time

PLACES = ("", "app/com.discordapp.Discord", ".flatpak/com.discordapp.Discord/xdg-run",
          "app/dev.vencord.Vesktop", ".flatpak/dev.vencord.Vesktop/xdg-run",
          "snap.discord", "snap.discord-canary")


def discord():
    base = os.environ.get("XDG_RUNTIME_DIR") or "/run/user/%d" % os.getuid()
    for place in PLACES:
        for path in sorted(glob.glob(os.path.join(glob.escape(base), place, "discord-ipc-[0-9]"))):
            s = socket.socket(socket.AF_UNIX)
            s.settimeout(3)
            try:
                s.connect(path)
                s.settimeout(None)
                return s
            except OSError:
                s.close()
    return None


def pump(src, dst):
    try:
        while data := src.recv(4096):
            dst.sendall(data)
    except OSError:
        pass
    for s in (src, dst):
        try:
            s.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass


def serve(game, token):
    with game:
        game.settimeout(5)
        got = b""
        try:
            while len(got) < len(token) + 1:
                part = game.recv(len(token) + 1 - len(got))
                if not part:
                    return
                got += part
        except OSError:
            return
        if not hmac.compare_digest(got[:-1], token):
            return
        game.settimeout(None)
        if got[-1:] == b"C":  # held open so the Windows side ends when we do
            game.recv(1)
            return
        app = discord()
        if app is None:
            return
        with app:
            back = threading.Thread(target=pump, args=(app, game), daemon=True)
            back.start()
            pump(game, app)
            back.join()


def main():
    parent = os.getppid()
    token = secrets.token_hex(16).encode()
    with socket.create_server(("127.0.0.1", 0)) as server:
        print("%d:%s" % (server.getsockname()[1], token.decode()), flush=True)
        server.settimeout(1)
        while os.getppid() == parent:
            try:
                game, _ = server.accept()
            except TimeoutError:
                continue
            except OSError:
                time.sleep(1)
                continue
            threading.Thread(target=serve, args=(game, token), daemon=True).start()


if __name__ == "__main__":
    sys.exit(main())
