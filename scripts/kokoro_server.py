"""Petalpal's local Kokoro voice server.

Started by Petalpal; prints its port on the first line, then serves
POST / {"text", "voice", "speed"} -> 24 kHz mono 16-bit WAV.
Exits when Petalpal closes its stdin, so it never outlives the app.
Only listens on 127.0.0.1.
"""
import io, json, os, sys, threading, wave
from http.server import BaseHTTPRequestHandler, HTTPServer

import numpy as np
from kokoro_onnx import Kokoro

HERE = os.path.dirname(os.path.abspath(__file__))
kokoro = Kokoro(os.path.join(HERE, "kokoro.onnx"), os.path.join(HERE, "voices.bin"))


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            samples, rate = kokoro.create(req["text"], voice=req.get("voice", "af_heart"),
                                          speed=float(req.get("speed", 1.0)), lang="en-us")
            pcm = (np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes()
            buf = io.BytesIO()
            with wave.open(buf, "wb") as w:
                w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate); w.writeframes(pcm)
            self.reply(200, "audio/wav", buf.getvalue())
        except Exception as e:  # report instead of crashing the server
            self.reply(500, "text/plain", str(e).encode())

    def do_GET(self):
        self.reply(200, "application/json", json.dumps(sorted(kokoro.get_voices())).encode())

    def reply(self, code, kind, body):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


def exit_when_parent_goes():
    sys.stdin.read()
    os._exit(0)


server = HTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=exit_when_parent_goes, daemon=True).start()
print(server.server_address[1], flush=True)
server.serve_forever()
