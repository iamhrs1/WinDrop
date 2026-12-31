"""Plays the PC, so that the iPhone app can be checked in the simulator, which has no Bluetooth.
Offers a photo and two made-up files: "live" is broken off once in the middle, "ios" is left to iOS's own download.
Usage: pc.py <certificate.pem> <key.pem> <certificate.der> <photo.jpg> <folder for the start values>"""
import base64, hashlib, hmac, json, os, random, socketserver, ssl, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

certificate, private, der, photo, folder = sys.argv[1:]
PORT = 8791
key = os.urandom(16)
token = hmac.new(key, b"token", hashlib.sha256).hexdigest().upper()
noise = random.Random(1).randbytes(40_000_000)
with open(photo, "rb") as f:
    offers = {"live": noise, "ios": noise, "photo": f.read()}
finished = {o: threading.Event() for o in offers}
heard = {o: threading.Event() for o in offers}
begun = time.monotonic()
broken, resumed, problems, said = [], [], [], []


def note(text):
    print(f"{time.monotonic() - begun:6.1f} {text}", flush=True)


class PC(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, status, value=None):
        body = b"" if value is None else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def allowed(self):
        if self.headers.get("Authorization") == "Bearer " + token:
            return True
        problems.append("wrong token")
        self.reply(401)
        return False

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        if not self.allowed():
            return
        if self.path == "/answer":
            said.append(body["o"] + " " + body["e"])
            heard[body["o"]].set()
            return self.reply(204)
        problem = body.get("x") or (None if body.get("h") == hashlib.sha256(offers[body["o"]]).hexdigest() else "wrong content")
        if problem:
            problems.append(body["o"] + ": " + problem)
        if body["o"] == "photo" and body.get("p") != "saved":
            problems.append("photo: " + str(body.get("p")))
        for line in body["log"]:
            print("PHONE " + line, flush=True)
            if "calculates like the PC: false" in line:
                problems.append("the app calculates differently from the PC")
        self.reply(200, {"problem": problem})
        finished[body["o"]].set()

    def do_GET(self):
        if not self.allowed():
            return
        offer = self.path.split("/")[-1]
        data = offers[offer]
        start = 0
        if (self.headers.get("Range") or "").startswith("bytes="):
            start = int(self.headers["Range"][6:].split("-")[0])
        if start:
            resumed.append(start)
        self.send_response(206 if start else 200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", '"' + offer + '"')
        self.send_header("Last-Modified", "Wed, 01 Jan 2020 00:00:00 GMT")
        self.send_header("Content-Length", str(len(data) - start))
        if start:
            self.send_header("Content-Range", f"bytes {start}-{len(data) - 1}/{len(data)}")
        self.end_headers()
        if offer == "live" and not broken:
            broken.append(offer)
            self.wfile.write(data[: len(data) // 2])
            self.close_connection = True
            return
        self.wfile.write(data[start:])

    def log_message(self, text, *values):
        note(text % values)


class Server(ThreadingHTTPServer):
    def server_bind(self):
        # The original also looks up this computer's name, which takes half a minute on GitHub's Macs.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


server = Server(("127.0.0.1", PORT), PC)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(certificate, private)
server.socket = context.wrap_socket(server.socket, server_side=True)
threading.Thread(target=server.serve_forever, daemon=True).start()

with open(der, "rb") as f:
    pairing = key + hashlib.sha256(f.read()).digest()
with open(os.path.join(folder, "code"), "w") as f:
    f.write("windrop://pair?d=" + base64.urlsafe_b64encode(pairing).decode().rstrip("="))
for o in offers:
    offer = {"o": o, "a": f"127.0.0.1:{PORT}", "n": "Test.jpg" if o == "photo" else "Test.bin", "b": len(offers[o]), "v": "ios" if o == "ios" else "live"}
    with open(os.path.join(folder, o), "w") as f:
        f.write(base64.b64encode(json.dumps(offer).encode()).decode())
note("READY")

for o in offers:
    # The first start in a new simulator can take minutes, so the time counts from the first sign of the app.
    if not heard[o].wait(360):
        problems.append(o + " never started")
    elif not finished[o].wait(120):
        problems.append(o + " never finished")
    note("FINISHED " + o)
if not any(resumed):
    problems.append("the broken download didn't go on where it stopped")
print(f"RESULT resumed at {resumed}, said {said}, problems {problems}", flush=True)
sys.exit(1 if problems else 0)
