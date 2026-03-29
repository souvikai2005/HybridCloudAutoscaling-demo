from http.server import BaseHTTPRequestHandler, HTTPServer
import socket
import json

ROLE = "LOCAL VM"

def get_ip():
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/info":
            response = {
                "role": ROLE,
                "hostname": socket.gethostname(),
                "ip": get_ip()
            }
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(response).encode())
            return

        if self.path == "/" or self.path == "/index.html":
            html = f"""<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <title>Hybrid Cloud Demo</title>
  <style>
    body {{
      font-family: Arial, sans-serif;
      margin: 40px;
      background: #f7f7f7;
      color: #222;
    }}
    .card {{
      background: white;
      padding: 24px;
      border-radius: 12px;
      box-shadow: 0 2px 10px rgba(0,0,0,0.08);
      max-width: 700px;
    }}
    h1 {{
      margin-top: 0;
    }}
    .badge {{
      display: inline-block;
      padding: 6px 12px;
      border-radius: 999px;
      background: #e8f0fe;
      margin-bottom: 16px;
      font-weight: bold;
    }}
    .row {{
      margin: 10px 0;
      font-size: 18px;
    }}
  </style>
</head>
<body>
  <div class="card">
    <h1>Hybrid Cloud Bursting Demo</h1>
    <div class="badge">Serving from: {ROLE}</div>
    <div class="row"><b>Hostname:</b> <span id="hostname">loading...</span></div>
    <div class="row"><b>IP Address:</b> <span id="ip">loading...</span></div>
  </div>

  <script>
    fetch('/info')
      .then(r => r.json())
      .then(data => {{
        document.getElementById('hostname').innerText = data.hostname;
        document.getElementById('ip').innerText = data.ip;
      }})
      .catch(() => {{
        document.getElementById('hostname').innerText = 'unavailable';
        document.getElementById('ip').innerText = 'unavailable';
      }});
  </script>
</body>
</html>"""
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            self.wfile.write(html.encode())
            return

        self.send_response(404)
        self.end_headers()

if __name__ == "__main__":
    server = HTTPServer(("0.0.0.0", 8000), Handler)
    print("Serving local demo app on port 8000")
    server.serve_forever()