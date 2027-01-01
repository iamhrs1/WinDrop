"""Plays the PC, so that the iPhone app can be checked in the simulator, which has no Bluetooth.
Connects the app, then shares a photo, a large file that is broken off once in the middle, two documents with the same
name, a damaged picture and one whose name is too long for the iPhone, and two folders of the same name,
one of them with many small files. What should be in the Files app afterwards is written to <folder>/expected.
Usage: pc.py <certificate.pem> <key.pem> <certificate.der> <photo.jpg> <folder>"""
import base64, hashlib, hmac, json, os, random, socketserver, ssl, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

certificate, private, der, photo, folder = sys.argv[1:]
PORT = 8791
once, lasting = os.urandom(16), os.urandom(16)
noise = random.Random(1)
with open(photo, "rb") as f:
    files = {1: ("Photo Ä.jpg", f.read()), 2: ("Big.bin", noise.randbytes(40_000_000)), 3: ("Report.txt", b"one"), 4: ("Report.txt", b"two"), 5: ("Broken.jpg", b"not a picture"), 6: ("長" * 100 + ".txt", b"long name")}
expected = {"Photo Ä.jpg": files[1][1], "Big.bin": files[2][1], "Report.txt": b"one", "Report 2.txt": b"two", "Broken.jpg": files[5][1], "長" * 78 + ".txt": b"long name"}
places = {}     # where files of folders belong: number -> what the list says about it


def add(folder, root, kept, path, content):
    """kept is the name the folder should get on the iPhone. Without content it is an empty folder."""
    number = len(files) + 1
    files[number] = (path.split("/")[-1], content or b"")
    places[number] = {"f": folder, "r": root, "p": path, "d": content is None}
    if content is not None:
        expected[f"{kept}/{path}"] = content


for path, content in (("a.txt", b"a"), ("days/Day 1.txt", b"first"), ("days/empty", None), (".hidden", b"h")):
    add(1001, "Trip 1.5", "Trip 1.5", path, content)
for n in range(300):
    add(1002, "Trip 1.5", "Trip 1.5 2", f"small/{n}.txt", str(n).encode())
small = []      # when the small files were asked for
began, paired, accepted, over, logged = (threading.Event() for _ in range(5))
begun = time.monotonic()
waiting = dict(files)
broken, resumed, problems, asked, slow, lists = [], [], [], [], [], []


def token(key):
    return "Bearer " + hmac.new(key, b"token", hashlib.sha256).hexdigest().upper()


def note(text):
    print(f"{time.monotonic() - begun:6.1f} {text}", flush=True)


class PC(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 60

    def setup(self):
        # In the thread of this connection. Otherwise one that is slow to begin would keep all others waiting.
        opened = time.monotonic()
        self.request.do_handshake()
        if time.monotonic() - opened > 2:
            note("slow to begin a connection")
        super().setup()

    def reply(self, status, value=None):
        body = b"" if value is None else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("WinDrop-Version", "9.8")
        self.end_headers()
        self.wfile.write(body)

    def allowed(self, key):
        if self.headers.get("WinDrop-Folders") != "1":
            problems.append("doesn't say that it can take folders")
        if not (self.headers.get("WinDrop-Version") or "").startswith("2."):
            problems.append("doesn't say its version")
        if self.headers.get("Authorization") == token(key):
            return True
        problems.append("wrong token for " + self.path)
        self.reply(401)
        return False

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        began.set()
        if not self.allowed(once if self.path == "/pair" else lasting):
            return
        if self.path == "/pair":
            return self.reply(200, {"key": base64.b64encode(lasting).decode()})
        if self.path == "/paired":
            self.reply(204)
            return paired.set()
        if self.path == "/answer":
            if body == {"o": "files", "e": "accepted"}:
                accepted.set()
        elif self.path == "/done":
            waiting.pop(body["i"], None)
            if body.get("x"):
                problems.append(f"{files[body['i']][0]}: {body}")
        elif self.path == "/log":
            for line in body["lines"]:
                print("PHONE " + line, flush=True)
                if " slow: " in line:
                    slow.append(line)
                if "calculates like the PC: false" in line:
                    problems.append("the app calculates differently from the PC")
                if "reads the end of the signature: false" in line:
                    problems.append("the app can't read how long it is signed")
            logged.set()
        self.reply(204)

    def do_GET(self):
        if not self.allowed(lasting):
            return
        if not accepted.is_set():
            problems.append("asked for files before accepting")
            return self.reply(403)
        if self.path == "/list":
            lists.append(len(waiting))
            self.reply(200, {"files": [{"i": i, "n": n, "b": len(d), **places.get(i, {})} for i, (n, d) in waiting.items()]})
            if not waiting:
                over.set()
            return
        i = int(self.path.split("/")[-1])
        data = files[i][1]
        if i in places:
            small.append(time.monotonic())
            if places[i]["d"]:
                problems.append("asked for an empty folder")
        start = 0
        if (self.headers.get("Range") or "").startswith("bytes="):
            start = int(self.headers["Range"][6:].split("-")[0])
            resumed.append(start)
        self.send_response(206 if start else 200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", f'"mark{i}"')
        self.send_header("Last-Modified", "Wed, 01 Jan 2020 00:00:00 GMT")
        self.send_header("Content-Length", str(len(data) - start))
        if start:
            self.send_header("Content-Range", f"bytes {start}-{len(data) - 1}/{len(data)}")
        self.end_headers()
        if i == 2 and not broken:
            broken.append(i)
            self.wfile.write(data[: len(data) // 2])
            self.close_connection = True
            return
        self.wfile.write(data[start:])

    def log_message(self, text, *values):
        asked.append(time.monotonic())
        note(text % values)


class Server(ThreadingHTTPServer):
    def server_bind(self):
        # The original also looks up this computer's name, which takes half a minute on GitHub's Macs.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


server = Server(("127.0.0.1", PORT), PC)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(certificate, private)
server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
threading.Thread(target=server.serve_forever, daemon=True).start()


def write(name, text):
    with open(os.path.join(folder, name), "w", encoding="utf-8") as f:
        f.write(text)


def offer(**values):
    return base64.b64encode(json.dumps({"a": f"127.0.0.1:{PORT}", **values}).encode()).decode()


with open(der, "rb") as f:
    write("code", "windrop://pair?d=" + base64.urlsafe_b64encode(once + hashlib.sha256(f.read()).digest()).decode().rstrip("="))
write("pair", offer(o="pair", v="pair"))
write("files", offer(o="files", v="files", k="item", c=8, b=sum(len(d) for _, d in files.values()), n=""))
write("left-offer", offer(o="left", v="files", k="file", c=1, b=3, n="Left.txt"))
write("huge-offer", offer(o="huge", v="files", k="file", c=1, b=10**15, n="Huge.bin"))
write("expected", "".join(f"{hashlib.sha256(d).hexdigest()}  {n}\n" for n, d in expected.items()))
note("READY")

# The first start in a new simulator can take minutes, so the time counts from the first sign of the app.
for event, seconds, text in ((began, 360, "the app never started"), (paired, 30, "never connected"), (over, 120, "the share never finished"), (logged, 20, "the log never came")):
    if not event.wait(seconds):
        problems.append(text)
        break
if 20_000_000 not in resumed:
    problems.append("the broken download didn't go on where it stopped")
if len(lists) > 3:
    problems.append("asked for the list too often")
pause = max((b - a for a, b in zip(asked, asked[1:])), default=0)
print(f"RESULT {len(small)} small files in {small[-1] - small[0] if small else 0:.1f} s, lists with {lists} files, longest pause {pause:.1f} s, slow {slow}, resumed at {resumed}, not fetched {list(waiting)}, problems {problems}", flush=True)
sys.exit(1 if problems else 0)
