"""Runs a dispatched agent command inside the seat container with a local mock
model in place of the vendor, so the real CLI's rules are tested without a login
or any allowance. Used by scripts/seat-live-check.ps1.

argv[1] is JSON: {"command": [...], "asks": [...]}. The mock asks for each entry
of asks as one shell command, in order. WEB-SEARCH asks for the web search tool.

Prints MODEL <name> <effort> for what the CLI requested, then ASK <n> <result>."""
import http.server
import json
import os
import subprocess
import sys
import threading

JOB = json.loads(sys.argv[1])
ASKS = JOB["asks"]
results, models, offered = {}, set(), set()
turn = 0


def codex_reply(body):
    global turn
    models.add(f"{body.get('model')} {body.get('reasoning', {}).get('effort')}")
    offered.update(str(t.get("name") or t.get("type")) for t in body.get("tools", []))
    done = [x for x in body.get("input", []) if x.get("type") == "custom_tool_call_output"]
    for i, item in enumerate(done):
        out = item.get("output")
        results[i] = " ".join(p.get("text", "") for p in out) if isinstance(out, list) else str(out)
    n, turn = turn, turn + 1
    if n < len(ASKS):
        if ASKS[n] == "WEB-SEARCH":
            script = "text(typeof tools.web_search === 'undefined' && typeof tools.search_web === 'undefined' ? 'not offered' : 'OFFERED');"
        else:
            call = json.dumps({"cmd": ASKS[n], "yield_time_ms": 25000})
            script = f"try {{ text(await tools.exec_command({call})); }} catch (e) {{ text('REFUSED ' + String(e)); }}"
        item = {"type": "custom_tool_call", "id": f"f{n}", "call_id": f"c{n}", "status": "completed", "namespace": "functions", "name": "exec", "input": script}
    else:
        item = {"type": "message", "id": "m", "role": "assistant", "content": [{"type": "output_text", "text": "done"}]}
    usage = {"input_tokens": 1, "output_tokens": 1, "total_tokens": 2, "input_tokens_details": None, "output_tokens_details": None}
    events = [
        {"type": "response.created", "response": {"id": f"r{n}"}},
        {"type": "response.output_item.done", "item": item},
        {"type": "response.completed", "response": {"id": f"r{n}", "usage": usage}},
    ]
    return "".join(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n" for e in events)


def gemini_reply(body, path):
    tools = {f["name"]: f for t in body.get("tools", []) for f in t.get("functionDeclarations", [])}
    part = {"text": "done"}
    if "run_command" in tools:
        level = body.get("generationConfig", {}).get("thinkingConfig", {}).get("thinkingLevel")
        models.add(f"{path.split('/models/')[1].split(':')[0]} {level}")
        offered.update(tools)
        done = [p["functionResponse"] for c in body.get("contents", []) for p in c.get("parts", []) if "functionResponse" in p]
        for i, item in enumerate(done):
            results[i] = json.dumps(item.get("response"))
        n = len(done)
        if n < len(ASKS):
            name = "search_web" if ASKS[n] == "WEB-SEARCH" else "run_command"
            spec = tools[name].get("parametersJsonSchema") or tools[name].get("parameters")
            args = {}
            for key in spec.get("required", []):
                prop = spec["properties"][key]
                kind = str(prop.get("type")).lower()
                args[key] = "/work" if key == "Cwd" else False if "bool" in kind else 20000 if kind in ("integer", "number") else (prop.get("enum") or ["probe"])[0]
            if name == "run_command":
                args["CommandLine"] = ASKS[n]
            part = {"functionCall": {"name": name, "args": args, "id": f"c{n}"}, "thoughtSignature": "c2ln"}
    return {
        "candidates": [{"content": {"role": "model", "parts": [part]}, "finishReason": "STOP", "index": 0}],
        "usageMetadata": {"promptTokenCount": 1, "candidatesTokenCount": 1, "totalTokenCount": 2},
    }


class Mock(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, code, text, kind="application/json"):
        data = text.encode()
        self.send_response(code)
        self.send_header("content-type", kind)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.reply(404, "{}")

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))) or b"{}")
        if "generateContent" in self.path or "GenerateContent" in self.path:
            answer = json.dumps(gemini_reply(body, self.path))
            if "stream" in self.path:
                self.reply(200, f"data: {answer}\r\n\r\n", "text/event-stream")
            else:
                self.reply(200, answer)
        elif self.path.split("?")[0].endswith("/responses"):
            self.reply(200, codex_reply(body), "text/event-stream")
        else:
            self.reply(404, "{}")


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Mock)
threading.Thread(target=server.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{server.server_port}"

# Only the vendor's address changes. Every other argument is as dispatched.
command, env = list(JOB["command"]), dict(os.environ)
if "exec" in command:
    at = command.index("exec") + 1
    provider = f'model_providers.mock={{name="mock",base_url="{url}/v1",wire_api="responses"}}'
    command[at:at] = ["-c", 'model_provider="mock"', "-c", provider]
else:
    command[-2:-2] = ["--settings", '{"modelProvider":"gemini"}']
    env.update(GEMINI_API_KEY="mock", GOOGLE_GEMINI_BASE_URL=url)
run = subprocess.run(command, env=env, cwd="/work", stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=240)
for model in sorted(models):
    print("MODEL", model)
for i in range(len(ASKS)):
    print("ASK", i, " ".join(results.get(i, "not reached").split())[:400])
print("OFFERED", " ".join(sorted(offered)))
print("STDERR", " ".join(run.stderr.split())[-600:])
sys.exit(run.returncode)
