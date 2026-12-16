"""API kalit varianti: so'rov tuzilishi va xatolar soxta Anthropic serverida tekshiriladi."""

import io
import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest

from session_ai import __main__ as cli
from session_ai import claude_api
from session_ai.ask import Plan
from session_ai.claude_cli import ClaudeError
from session_ai.summary import Summary, write_summary

SUMMARY = {"asked": "Filtr", "done": [], "left": []}


@pytest.fixture
def server(monkeypatch):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self):
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            fake.requests.append((self.path, self.headers.get("Authorization"), json.loads(body) if body else None))
            payload = json.dumps(fake.body).encode()
            self.send_response(fake.status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        do_GET = do_POST = reply

    fake = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    fake.requests, fake.status, fake.body = [], 200, {}
    fake.saved = {"api_key": "kalit"}
    threading.Thread(target=fake.serve_forever, daemon=True).start()
    monkeypatch.setenv("ANTHROPIC_BASE_URL", f"http://127.0.0.1:{fake.server_port}")
    monkeypatch.setattr(claude_api.keyring, "get_password", lambda _, name: fake.saved.get(name))
    monkeypatch.setattr(claude_api.keyring, "set_password", lambda _, name, value: fake.saved.update({name: value}))
    monkeypatch.setattr(claude_api.keyring, "delete_password", lambda _, name: fake.saved.pop(name))
    yield fake
    fake.shutdown()
    fake.server_close()


def answer(value):
    return {
        "id": "msg_1", "type": "message", "role": "assistant", "model": claude_api.MODEL, "stop_reason": "end_turn",
        "stop_sequence": None, "content": [{"type": "text", "text": json.dumps(value)}],
        "usage": {"input_tokens": 10, "output_tokens": 5},
    }  # fmt: skip


def test_request_asks_for_json_without_forcing_a_tool(server):
    server.body = answer(SUMMARY)
    assert write_summary(claude_api.api_model(), "FOYDALANUVCHI: {a} ber") == Summary(**SUMMARY)
    (path, key, body), = server.requests
    assert path.startswith("/v1/messages") and key == "Bearer kalit" and body["model"] == "claude-sonnet-5-5"
    assert body["output_config"]["format"]["type"] == "json_schema"
    assert not {"tool_choice", "tools", "temperature", "top_p", "top_k", "thinking"} & body.keys()


def test_dates_survive_the_schema(server):
    server.body = answer({"terms": ["tolov"], "after": "2026-03-05", "before": None})
    plan = claude_api.api_model().with_structured_output(Plan).invoke("5-martda?")
    assert plan.after.day == 5 and plan.before is None


def run_cli(monkeypatch, capsys, *args, stdin=""):
    monkeypatch.setattr(sys, "argv", ["session_ai", *args])
    monkeypatch.setattr(sys, "stdin", io.StringIO(stdin))
    monkeypatch.setattr(sys.stdout, "reconfigure", lambda **_: None, raising=False)
    code = cli.main()
    return code, json.loads(capsys.readouterr().out.splitlines()[-1])


def test_key_is_saved_only_after_anthropic_accepts_it(server, monkeypatch, capsys):
    server.saved.clear()
    server.status, server.body = 401, {"type": "error", "error": {"type": "authentication_error", "message": "x"}}
    code, reply = run_cli(monkeypatch, capsys, "key", stdin="xato\n")
    assert code == 1 and "qabul qilmadi" in reply["error"] and not server.saved
    server.status, server.body = 200, {"data": [], "has_more": False, "first_id": None, "last_id": None}
    assert run_cli(monkeypatch, capsys, "key", stdin=" togri \n") == (0, {"ok": {}})
    assert server.saved == {"api_key": "togri"}


def test_reset_removes_key_and_index(server, monkeypatch, capsys, tmp_path):
    index = tmp_path / "index.db"
    index.write_text("suhbatlar")
    assert run_cli(monkeypatch, capsys, "--index", str(index), "reset") == (0, {"ok": {}})
    assert not server.saved and not index.exists()


def test_missing_key_and_api_errors_are_explained(server, monkeypatch):
    server.status = 400
    server.body = {"type": "error", "error": {"type": "invalid_request_error", "message": "Your credit balance is too low"}}
    with pytest.raises(claude_api.anthropic.BadRequestError) as e:
        write_summary(claude_api.api_model(), "x")
    assert "mablag'" in claude_api.readable(e.value)
    server.saved.clear()
    with pytest.raises(ClaudeError, match="kiritilmagan"):
        claude_api.api_model()
