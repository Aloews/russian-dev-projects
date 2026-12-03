"""Deterministic Ollama-compatible HTTP fixture for CI; never used in deployments."""

http_server = __import__(
    "http.server",
    fromlist=["BaseHTTPRequestHandler", "ThreadingHTTPServer"],
)

PLAN_CONTENT = (
    '{"summary":"A bounded plan used to verify model-adapter and PostgreSQL persistence contracts.",'
    '"steps":['
    '{"id":"inspect","title":"Inspect the requested scope",'
    '"objective":"Identify the current implementation and constraints relevant to the task.",'
    '"depends_on":[],"acceptance_criteria":["The task scope is represented by a concrete first step."],'
    '"max_cost_micros":0},'
    '{"id":"verify","title":"Verify the persisted result",'
    '"objective":"Read the task and plan back from PostgreSQL and check the declared criteria.",'
    '"depends_on":["inspect"],'
    '"acceptance_criteria":["The saved plan can be read again after the request completes."],'
    '"max_cost_micros":0}'
    ']}'
)


class Handler(http_server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/healthz":
            self.send_error(404)
            return
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")

    def do_POST(self):
        if self.path != "/api/chat":
            self.send_error(404)
            return
        length = int(self.headers.get("Content-Length", "0"))
        request_body = self.rfile.read(length)
        if length <= 0 or b'"model"' not in request_body or b'"messages"' not in request_body:
            self.send_error(400)
            return
        escaped = PLAN_CONTENT.replace("\\", "\\\\").replace('"', '\\"')
        body = ('{"message":{"content":"' + escaped + '"}}').encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, _format, *_args):
        return


if __name__ == "__main__":
    http_server.ThreadingHTTPServer(("127.0.0.1", 11434), Handler).serve_forever()
