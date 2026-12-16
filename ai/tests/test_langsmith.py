"""LangSmith'ga suhbatdan bir harf ham ketmasligini soxta serverga kelgan so'rovlardan tekshiradi."""

import json
import subprocess
import threading
import uuid
from datetime import UTC, datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from types import SimpleNamespace
from urllib.parse import parse_qs, urlsplit

import pytest

from langsmith import run_trees
from langsmith import utils as ls_utils

from session_ai import claude_cli, observe
from session_ai.ask import ask
from session_ai.claude_cli import ClaudeCode, ClaudeError
from session_ai.evaluate import cases, evaluate
from session_ai.graph import open_reviews
from session_ai.index import open_index
from session_ai.observe import Observer, TextFreeClient

SECRET = "MAXFIY"
SUMMARY = {"asked": f"{SECRET} so'rov", "done": [f"{SECRET} ish"], "left": [f"{SECRET} qoldi"]}


def verdict(finished, *problems):
    return {"problems": list(problems), "finished": finished, "reason": f"{SECRET} sabab"}


class FakeLangSmith(ThreadingHTTPServer):
    def __init__(self):
        super().__init__(("127.0.0.1", 0), Handler)
        self.requests = []  # (metod, yo'l, tana)
        self.datasets, self.examples = [], {}
        project = {"id": str(uuid.uuid4()), "tenant_id": str(uuid.uuid4()), "name": "session-monitor", "reference_dataset_id": None}
        self.projects = [{**project, "start_time": "2026-01-01T00:00:00Z"}]
        threading.Thread(target=self.serve_forever, daemon=True).start()

    @property
    def url(self):
        return f"http://127.0.0.1:{self.server_port}"

    @property
    def raw(self):
        return "\n".join(f"{m} {p} {b}" for m, p, b in self.requests)

    def runs(self):
        merged = {}
        for _, path, body in self.requests:
            if path == "/runs/batch":
                batch = json.loads(body)
                for run in [*(batch.get("post") or []), *(batch.get("patch") or [])]:
                    merged.setdefault(run["id"], {}).update({k: v for k, v in run.items() if v is not None})
        return list(merged.values())

    def sent(self, path):
        return [json.loads(b) for m, p, b in self.requests if p == path and m == "POST"]


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def handle_any(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8")
        s, url = self.server, urlsplit(self.path)
        s.requests.append((self.command, self.path, body))
        now = datetime.now(UTC).isoformat()
        data = json.loads(body) if body.startswith("{") else {}
        match self.command, url.path.strip("/").split("/")[0]:
            case "GET", "info":
                reply = {"batch_ingest_config": {"use_multipart_endpoint": False, "size_limit": 100, "size_limit_bytes": 10**7,
                                                 "scale_up_qsize_trigger": 1000, "scale_up_nthreads_limit": 1, "scale_down_nempty_trigger": 4}}
            case "GET", "datasets":
                reply = s.datasets
            case "POST", "datasets":
                reply = {"id": str(uuid.uuid4()), "created_at": now, **data}
                s.datasets.append(reply)
            case "GET", "examples":
                ids = parse_qs(url.query).get("id")
                reply = [e for e in s.examples.values() if not ids or e["id"] in ids]
            case "POST", "examples":
                reply = {"created_at": now, "modified_at": now, **data}
                s.examples[data["id"]] = reply
            case "PATCH", "examples":
                s.examples[url.path.split("/")[-1]].update({k: v for k, v in data.items() if v is not None})
                reply = {}
            case "POST", "sessions":
                reply = {"id": str(uuid.uuid4()), "tenant_id": str(uuid.uuid4()), "start_time": now, **data}
                s.projects.append(reply)
            case "GET", "sessions":
                name = parse_qs(url.query).get("name")
                reply = [p for p in s.projects if not name or p["name"] in name]
            case _:
                reply = {}
        payload = json.dumps(reply).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    do_GET = do_POST = do_PATCH = do_PUT = handle_any


@pytest.fixture
def server():
    with FakeLangSmith() as fake:
        yield fake
        fake.shutdown()


@pytest.fixture
def call(server, monkeypatch, tmp_path):
    """Bitta buyruqni alohida jarayondagidek bajaradi va kuzatuv yuborib bo'linguncha kutadi."""
    path = tmp_path / "s.jsonl"
    path.write_text(
        json.dumps({"type": "user", "timestamp": "2026-01-01T00:00:00Z", "message": {"content": f"{SECRET} filtr"}}), "utf-8"
    )
    # Muhitdagi sozlama bilan o'zi yoqiladigan oddiy mijoz ham shu yerga yuborsin, aks holda uni sezmay qolamiz
    monkeypatch.setenv("LANGSMITH_TRACING", "true")
    monkeypatch.setenv("LANGSMITH_ENDPOINT", server.url)
    monkeypatch.setenv("LANGSMITH_API_KEY", "begona")
    for cached in (ls_utils.get_env_var, run_trees.get_cached_client):
        getattr(cached, "cache_clear", lambda: None)()
    monkeypatch.setattr(run_trees, "_CLIENT", None)
    monkeypatch.setattr(claude_cli, "find_claude", lambda: "claude.exe")

    def run(action, replies):
        queue = list(replies)

        def claude(args, **kwargs):
            reply = queue.pop(0) if len(queue) > 1 else queue[0]
            if callable(reply):
                reply = reply(args)
            usage = {"input_tokens": 100, "output_tokens": 20}
            return SimpleNamespace(stdout=json.dumps({"subtype": "success", "usage": usage, **reply}), stderr="")

        # subprocess.run'ning o'zi emas, faqat bizniki: langsmith git ma'lumotini haqiqiy git'dan oladi
        monkeypatch.setattr(claude_cli, "subprocess", SimpleNamespace(run=claude, TimeoutExpired=subprocess.TimeoutExpired))
        client = TextFreeClient(api_url=server.url, api_key="sinov", timeout_ms=3000)
        with open_reviews(ClaudeCode(), tmp_path / "ai.db", Observer(client)) as reviews:
            return action(reviews, path, client)

    return run


def structured(value):
    return {"structured_output": value}


def test_trace_has_verdict_tokens_and_answer_but_no_text(call, server):
    replies = [structured(SUMMARY), structured(verdict(True, SECRET)), structured(SUMMARY), structured(verdict(True))]
    call(lambda r, path, _: r.run("s1", path, 7), replies)
    runs = server.runs()
    models = [r for r in runs if r["run_type"] == "llm"]
    assert len(models) == 4
    assert all(r["outputs"]["usage_metadata"]["total_tokens"] == 120 for r in models)
    assert models[0]["extra"]["metadata"]["ls_model_name"] == "sonnet"
    root, = [r for r in runs if not r.get("parent_run_id")]
    assert not any(r.get("error") for r in runs)  # javob kutish xato bo'lib ko'rinmasin
    assert root["outputs"]["finished"] is True and root["outputs"]["writes"] == 2
    assert [r["outputs"]["problems"] for r in runs if r["name"] == "check"] == [1, 0]

    call(lambda r, *_: r.answer("s1", False), [{}])
    feedback, = server.sent("/feedback")
    assert (feedback["run_id"], feedback["key"], feedback["score"]) == (root["id"], "verdict_correct", 0)
    assert SECRET not in server.raw and "s.jsonl" not in server.raw


def test_error_text_is_not_sent(call, server):
    with pytest.raises(ClaudeError, match=SECRET):
        call(lambda r, path, _: r.run("s1", path, 7), [{"is_error": True, "result": f"{SECRET} limit"}])
    assert "ClaudeError" in {r.get("error") for r in server.runs()}
    assert SECRET not in server.raw


def test_evaluation_sends_only_ids_and_answers(call, server):
    for session, answer in (("s1", True), ("s2", False)):
        call(lambda r, path, _: r.run(session, path, 7), [structured(SUMMARY), structured(verdict(True))])
        call(lambda r, *_: r.answer(session, answer), [{}])
    server.requests.clear()

    def by_schema(args):
        return structured(verdict(True) if '"finished"' in args[-1] else SUMMARY)

    for _ in range(2):  # ikkinchi marta dataset'da nusxa paydo bo'lmasligi kerak
        results = call(lambda r, _, client: evaluate(ClaudeCode(), cases(r.labelled()), client), [by_schema])
    assert {c.session: (c.finished, v["finished"]) for c, v in results} == {"s1": (True, True), "s2": (False, True)}
    assert sorted((e["inputs"]["session"], e["outputs"]["finished"]) for e in server.examples.values()) == [("s1", True), ("s2", False)]
    assert "verdict_correct" in server.raw
    for private in (SECRET, "s.jsonl", "@", "github.com"):
        assert private not in server.raw


def test_evaluation_works_without_langsmith(call, server):
    call(lambda r, path, _: r.run("s1", path, 7), [structured(SUMMARY), structured(verdict(True))])
    call(lambda r, *_: r.answer("s1", True), [{}])
    results = call(
        lambda r, *_: evaluate(ClaudeCode(), cases(r.labelled()), None), [structured(SUMMARY), structured(verdict(False))]
    )
    assert [(c.finished, v["finished"]) for c, v in results] == [(True, False)]
    run_trees.get_cached_client().flush()
    assert SECRET not in server.raw


def test_key_is_saved_only_where_it_works(server, monkeypatch):
    saved = {}
    monkeypatch.setattr(observe.keyring, "set_password", lambda _, name, value: saved.update({name: value}))

    class Regional:
        def __init__(self, api_url, api_key):
            self.ok = (api_url, api_key) == (observe.REGIONS[1], "yevropa")

        def list_projects(self, limit):
            if not self.ok:
                raise ls_utils.LangSmithError("HTTPError('403 Client Error: Forbidden')")
            return []

    monkeypatch.setattr(observe, "Client", Regional)
    for bad in ("", "xato"):
        with pytest.raises(ClaudeError, match="saqlanmadi"):
            observe.save_key(bad)
    assert saved == {}
    observe.save_key("yevropa")
    assert saved == {"api_key": "yevropa", "url": observe.REGIONS[1]}


def test_question_answer_and_found_text_are_not_sent(call, server, tmp_path):
    projects = tmp_path / "projects"
    (projects / "ish").mkdir(parents=True)

    def action(reviews, path, client):
        path.rename(projects / "ish" / path.name)
        with open_index(tmp_path / "index.db") as index:
            index.sync(projects)
            return ask(f"{SECRET} qayerda?", ClaudeCode(), index, Observer(client))

    plan = structured({"terms": [SECRET], "after": None, "before": None})
    result = call(action, [plan, structured({"found": True, "answer": f"{SECRET} shu yerda", "sources": [1]})])
    assert result["sources"][0]["session"] == "s"
    root, = [r for r in server.runs() if not r.get("parent_run_id")]
    assert root["name"] == "ask" and root["outputs"]["found"] is True
    assert SECRET not in server.raw
