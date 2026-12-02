#!/usr/bin/env python3
"""Deterministic OpenAI-compatible inference fixture for the R0 CI smoke test only."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


PLAN = {
    "title": "Create a bounded R0 smoke artifact",
    "summary": "Analyze the request, draft a text artifact, and validate its structure.",
    "steps": [
        {
            "id": "analyze",
            "title": "Analyze request",
            "description": "Identify the requested deliverable and constraints.",
            "kind": "analyze",
            "depends_on": [],
        },
        {
            "id": "draft",
            "title": "Draft the artifact",
            "description": "Produce the requested text content.",
            "kind": "draft",
            "depends_on": ["analyze"],
        },
        {
            "id": "validate",
            "title": "Validate the artifact",
            "description": "Check the content against the requested constraints.",
            "kind": "validate",
            "depends_on": ["draft"],
        },
    ],
}

RESULT = {
    "result_markdown": (
        "# R0 Smoke Artifact\n\n"
        "This deterministic CI fixture exercised the local OpenAI-compatible protocol. "
        "It is not a real language-model inference result.\n"
    ),
    "completed_step_ids": ["analyze", "draft", "validate"],
    "blocked_step_ids": [],
}


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/v1/chat/completions":
            self.send_error(404)
            return
        try:
            request = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
            system = request["messages"][0]["content"]
            if "USH_R0_PLAN_V1" in system:
                content = PLAN
            elif "USH_R0_EXECUTION_V1" in system:
                content = RESULT
            else:
                self.send_error(400)
                return
            payload = json.dumps({
                "id": "r0-ci-fixture",
                "object": "chat.completion",
                "choices": [{
                    "index": 0,
                    "message": {"role": "assistant", "content": json.dumps(content)},
                    "finish_reason": "stop",
                }],
                "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
            }).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        except (KeyError, TypeError, ValueError):
            self.send_error(400)

    def log_message(self, _format, *_args):
        return


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 18081), Handler).serve_forever()
