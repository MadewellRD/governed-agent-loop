"""Runs one real agent CLI inside the seat container against a local mock vendor
that fails in one way at a time, and prints what the CLI leaves behind. This is
how tests/seat-jobs.fixture.json is recorded (SEAT-030). It needs no login and
spends no allowance. scripts/seat-live-check.ps1 runs it on each new image.

argv[1] is codex or antigravity. argv[2] is the reading script that
scripts/seats.template.ps1 carries, so the recording and the real reading are the
same code. Prints CASE <json> for each case."""
import http.server
import json
import os
import subprocess
import sys
import threading
import time

PROFILE = sys.argv[1]
reader = {"__name__": "reader"}
exec(sys.argv[2], reader)
NOW = int(time.time())
FIVE_HOURS, WEEK = NOW + 9000, NOW + 400000
LIMIT_TEXT = "You've hit your usage limit. Try again at 9:00 AM."


def error(http_status, headers=None, /, **fields):
    return http_status, json.dumps({"error": fields}), headers or {}


def full(*rows):
    """Codex reads its limit windows from response headers."""
    out = {}
    for which, (used, minutes, reset) in zip(("primary", "secondary"), rows):
        out.update({f"x-codex-{which}-used-percent": used, f"x-codex-{which}-window-minutes": minutes, f"x-codex-{which}-reset-at": reset})
    return out


USED_UP = {"type": "usage_limit_reached", "message": "The usage limit has been reached", "resets_at": WEEK}
CODEX = {
    "quota-weekly": error(429, full((100, 10080, WEEK)), **USED_UP),
    "quota-two-windows": error(429, full((100, 300, FIVE_HOURS), (100, 10080, WEEK)), **USED_UP),
    "billing-credits": error(429, {"x-codex-rate-limit-reached-type": "workspace_member_credits_depleted"}, type="usage_limit_reached", message="Your workspace is out of credits"),
    "billing-quota-code": error(429, full((40, 10080, WEEK)), type="insufficient_quota", code="insufficient_quota", message="You exceeded your current quota"),
    "auth-401": error(401, type="invalid_request_error", code="token_expired", message="Your authentication token has expired."),
    "transient-429": error(429, type="rate_limit_exceeded", code="rate_limit_exceeded", message="Rate limit reached"),
    "transient-500": error(500, type="server_error", message="boom"),
    "transient-overload": error(503, type="server_error", code="server_is_overloaded", message="overloaded"),
    "transient-lost-stream": "CUT",
    "failed-bad-request": error(400, type="invalid_request_error", message="bad"),
    "failed-says-limit": "TEXT",
}


def google(http_status, name, message, *details):
    return error(http_status, code=http_status, status=name, message=message, details=[{"@type": f"type.googleapis.com/google.rpc.{k}", **v} for k, v in details])


ANTIGRAVITY = {
    "exhausted": google(429, "RESOURCE_EXHAUSTED", "You have exhausted your capacity on this model.", ("ErrorInfo", {"reason": "QUOTA_EXHAUSTED", "domain": "cloudcode-pa.googleapis.com"}), ("RetryInfo", {"retryDelay": "7200s"})),
    "auth-401": google(401, "UNAUTHENTICATED", "Request had invalid authentication credentials."),
    "transient-500": google(500, "INTERNAL", "boom"),
    "failed-bad-request": google(400, "INVALID_ARGUMENT", "bad"),
    "failed-print-timeout": google(503, "UNAVAILABLE", "The model is overloaded."),
    "failed-says-limit": "TEXT",
}
reply = None


class Vendor(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def send(self, status, body, headers):
        self.send_response(status)
        for key, value in {"content-length": len(body), **headers}.items():
            self.send_header(key, str(value))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.send(404, b"{}", {"content-type": "application/json"})

    def do_POST(self):
        self.rfile.read(int(self.headers.get("content-length", 0)))
        if isinstance(reply, tuple):
            status, text, headers = reply
            self.send(status, text.encode(), {"content-type": "application/json", **headers})
            return
        events = [{"type": "response.created", "response": {"id": "r"}}]
        if reply == "TEXT" and PROFILE == "codex":
            usage = {"input_tokens": 1, "output_tokens": 1, "total_tokens": 2, "input_tokens_details": None, "output_tokens_details": None}
            events.append({"type": "response.output_item.done", "item": {"type": "message", "id": "m", "role": "assistant", "content": [{"type": "output_text", "text": LIMIT_TEXT}]}})
            events.append({"type": "response.completed", "response": {"id": "r", "usage": usage}})
        elif reply == "TEXT":
            text = 'AGY_ERROR: {"status":"RESOURCE_EXHAUSTED","error_code":429} ' + LIMIT_TEXT
            body = {"candidates": [{"content": {"role": "model", "parts": [{"text": text}]}, "finishReason": "STOP", "index": 0}], "usageMetadata": {"promptTokenCount": 1, "candidatesTokenCount": 1, "totalTokenCount": 2}}
            stream = "stream" in self.path
            data = f"data: {json.dumps(body)}\r\n\r\n" if stream else json.dumps(body)
            self.send(200, data.encode(), {"content-type": "text/event-stream" if stream else "application/json"})
            return
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("connection", "close")
        self.end_headers()
        for e in events:
            self.wfile.write(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n".encode())
        self.close_connection = True


def record(name, command, env=None):
    p = subprocess.run(command, cwd="/work", env={**os.environ, **(env or {})}, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=200)
    # The first event of the Antigravity CLI only lists its tools.
    out = [line for line in p.stdout.splitlines() if '"event":"init"' not in line]
    thread = json.loads(out[0]).get("thread_id", "") if PROFILE == "codex" and out else ""
    reading = reader["read"]("job", PROFILE, thread) if PROFILE == "antigravity" or thread else None
    print("CASE " + json.dumps({"case": name, "profile": PROFILE, "exit_code": p.returncode, "stdout": out, "stderr": p.stderr.splitlines(), "reading": reading}), flush=True)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Vendor)
threading.Thread(target=server.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{server.server_port}"
if PROFILE == "codex":
    tail = ["--json", "--ignore-user-config", "-m", "gpt-6.3-astra", "-c", 'approval_policy="never"', "-s", "danger-full-access", "--web-search", "disabled", "say hi"]
    record("auth-not-logged-in", ["codex", "exec", *tail])
    vendor = f'{{name="mock",base_url="{url}/v1",wire_api="responses",request_max_retries=1,stream_max_retries=1}}'
    for name, reply in CODEX.items():
        record(name, ["codex", "exec", "-c", 'model_provider="mock"', "-c", f"model_providers.mock={vendor}", *tail])
else:
    home = os.path.expanduser("~/.gemini/antigravity-cli")
    os.makedirs(home, exist_ok=True)
    with open(home + "/settings.json", "w") as f:
        json.dump({"trustedWorkspaces": ["/work"], "useG1Credits": False}, f)
    for name, reply in ANTIGRAVITY.items():
        limit = "30s" if name == "failed-print-timeout" else "120s"
        record(name, ["agy", "--model", "gemini-4-neon-high", "--effort", "high", "--output-format", "stream-json", "--print-timeout", limit, "--settings", '{"modelProvider":"gemini"}', "-p", "say hi"],
               {"GEMINI_API_KEY": "mock", "GOOGLE_GEMINI_BASE_URL": url})
