"""Checks discord/relay.py against a pretend Discord. Never contacts a real one."""
import os, pathlib, socket, subprocess, sys, tempfile, threading

relay = pathlib.Path(__file__).resolve().parent.parent / "discord" / "relay.py"
with tempfile.TemporaryDirectory() as tmp:
    env = {"XDG_RUNTIME_DIR": tmp, "PATH": "/usr/bin:/bin"}
    p = subprocess.Popen([sys.executable, "-I", str(relay)], stdout=subprocess.PIPE, text=True, env=env)
    port, token = p.stdout.readline().strip().split(":")

    def dial(tok, role):
        s = socket.create_connection(("127.0.0.1", int(port)), 5)
        s.sendall(tok.encode() + role)
        return s

    def closed(s):
        try:
            return s.recv(1) == b""
        except ConnectionResetError:
            return True

    try:
        assert closed(dial("0" * 32, b"G")), "wrong token accepted"
        assert closed(dial(token, b"G")), "should close when Discord is not running"
        control = dial(token, b"C")
        for place in ("", "app/com.discordapp.Discord", ".flatpak/dev.vencord.Vesktop/xdg-run"):
            d = os.path.join(tmp, place)
            os.makedirs(d, exist_ok=True)
            path = os.path.join(d, "discord-ipc-0")
            srv = socket.socket(socket.AF_UNIX)
            srv.bind(path)
            srv.listen()
            srv.settimeout(5)
            game = dial(token, b"G")
            app, _ = srv.accept()
            big = os.urandom(200000)
            for a, b in ((game, app), (app, game)):
                threading.Thread(target=a.sendall, args=(big,)).start()
                got = b""
                while len(got) < len(big):
                    got += b.recv(65536)
                assert got == big, "data changed"
            app.close()
            assert closed(game), "game side should close with Discord"
            srv.close()
            os.unlink(path)
        control.settimeout(5)
        p.terminate()
        assert closed(control), "control should close with the relay"
    finally:
        p.kill()
        p.wait()
print("relay ok")
