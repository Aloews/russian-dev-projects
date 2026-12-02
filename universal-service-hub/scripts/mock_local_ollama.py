#!/usr/bin/env python3
"""Contract fixture for CI. This is not a real model and is never enabled in deployments."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


PLAN = {
    "summary": "A bounded plan used to verify model-adapter and PostgreSQL persistence contracts.",
    "steps": [
        {
            "id": "inspect",
            "title": "Inspect the requested scope",
            "objective": "Identify the current implementation and constraints relevant to the task.",
            "depends_on": [],
            "acceptance_criteria": ["The task scope is represented by a concrete first step."],
            "max_cost_micros": 0,
        },
        {
            "id": "verify",
            "title": "Verify the persisted result",
            "objective": "Read the task and plan back from PostgreSQL and check the declared criteria.",
            "depends_on": ["inspect"],
            "acceptance_criteria": ["The saved plan can be read again after the request completes."],
            "max_cost_micros": 0,
        },
    ],
}


class Handler(BaseHTTPRequestHandler):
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
        request = json.loads(self.rfile.read(length))
        if not request.get("model") or request.get("stream") is not False or len(request.get("messages", [])) != 2:
            self.send_error(400)
            return
        body = json.dumps({"message": {"content": json.dumps(PLAN)}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, _format, *_args):
        return


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 11434), Handler).serve_forever()
