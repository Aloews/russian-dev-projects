"""Deterministic Ollama-compatible HTTP fixture for CI; never used in deployments."""

http_server = __import__(
    "http.server",
    fromlist=["BaseHTTPRequestHandler", "ThreadingHTTPServer"],
)
time_module = __import__("time")
import re
WORKER_ATTEMPT_ONE_SEEN = False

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

EXECUTION_CONTENT = (
    '{"summary":"R0 worker completed a bounded generation task.",'
    '"step_results":['
    '{"id":"inspect","result":"Inspected the persisted task and plan."},'
    '{"id":"verify","result":"Generated the requested text artifact and checked its bounded structure."}'
    '],'
    '"artifacts":[{"path":"artifacts/result.md","content_type":"text/markdown",'
    '"content":"# R0 worker result\\n\\nR0 worker completed and persisted this artifact."}]}'
)


class Handler(http_server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
            return
        if self.path == "/worker-attempt-one" and WORKER_ATTEMPT_ONE_SEEN:
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"seen")
            return
        self.send_error(404)

    def do_POST(self):
        if self.path != "/api/chat":
            self.send_error(404)
            return
        length = int(self.headers.get("Content-Length", "0"))
        request_body = self.rfile.read(length)
        if length <= 0 or b'"model"' not in request_body or b'"messages"' not in request_body:
            self.send_error(400)
            return
        if b"USH_R0_EXECUTION" in request_body:
            if b"attempt_no=1" in request_body:
                global WORKER_ATTEMPT_ONE_SEEN
                WORKER_ATTEMPT_ONE_SEEN = True
                time_module.sleep(15)
            elif b"attempt_no=2" in request_body:
                # The test worker lease is five seconds. This request must outlive
                # the lease once and still complete, proving heartbeat renewal.
                time_module.sleep(7)
            response_content = EXECUTION_CONTENT
            marker_match = re.search(rb"USH_E2E_ARTIFACT_[a-f0-9]{32}", request_body)
            if marker_match:
                marker = marker_match.group(0).decode("ascii")
                response_content = response_content.replace(
                    "R0 worker completed and persisted this artifact.",
                    f"R0 worker completed and persisted this artifact.\\\\n\\\\n{marker}",
                )
        else:
            response_content = PLAN_CONTENT
        escaped = response_content.replace("\\", "\\\\").replace('"', '\\"')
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
