#!/usr/bin/env python3
import http.server, urllib.request

API_KEY = "<YOUR_API_KEY>"
UPSTREAM = "http://127.0.0.1:18796"

class Proxy(http.server.BaseHTTPRequestHandler):
    log_message = lambda self, *a, **kw: None
    def _forward(self, data=None):
        try:
            req = urllib.request.Request(UPSTREAM + self.path, data=data, method=self.command)
            if data:
                req.add_header("Content-Type", "application/json")
            with urllib.request.urlopen(req, timeout=600) as resp:
                body = resp.read()
                self.send_response(resp.status)
                self.send_header("Content-Type", resp.headers.get("Content-Type", "application/json"))
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
        except urllib.error.HTTPError as e:
            body = e.read()
            self.send_response(e.code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except Exception as e:
            self.send_response(502)
            err = f"proxy error: {e}".encode()
            self.send_header("Content-Length", str(len(err)))
            self.end_headers()
            self.wfile.write(err)

    def do_POST(self):
        if self.headers.get("Authorization", "") != f"Bearer {API_KEY}":
            self.send_response(401)
            self.send_header("Content-Length", "12")
            self.end_headers()
            self.wfile.write(b"unauthorized")
            return
        length = int(self.headers.get("Content-Length", 0))
        data = self.rfile.read(length) if length else None
        self._forward(data)

    def do_GET(self):
        self._forward()

    def do_OPTIONS(self):
        if self.headers.get("Authorization", "") != f"Bearer {API_KEY}":
            self.send_response(401); self.end_headers(); return
        self._forward()

if __name__ == "__main__":
    print("proxy listening on 0.0.0.0:8080 → 127.0.0.1:18796")
    http.server.HTTPServer(("0.0.0.0", 8080), Proxy).serve_forever()
