import json
import subprocess
from types import SimpleNamespace

import pytest
from langchain_core.messages import AIMessage

from session_ai import claude_cli, transcript
from session_ai.claude_cli import ClaudeCode, ClaudeError
from session_ai.graph import open_reviews
from session_ai.summary import Summary, write_summary

SUMMARY = {"asked": "Filtr qo'shish", "done": ["Filtr qo'shildi"], "left": []}


def write(tmp_path, *entries, tail=""):
    path = tmp_path / "s.jsonl"
    path.write_text("\n".join(json.dumps(e) for e in entries) + tail, encoding="utf-8")
    return path


def user(content, **extra):
    return {"type": "user", "message": {"content": content}, **extra}


def assistant(*blocks):
    return {"type": "assistant", "message": {"content": list(blocks)}}


@pytest.fixture
def claude(monkeypatch):
    """`claude` o'rniga tayyor javob beradi va qanday chaqirilganini eslab qoladi."""
    fake = SimpleNamespace(calls=[], reply={"subtype": "success", "result": "salom"}, stdout=None)

    def run(args, **kwargs):
        fake.calls.append((args, kwargs))
        return SimpleNamespace(stdout=fake.stdout or json.dumps(fake.reply), stderr="")

    monkeypatch.setattr(subprocess, "run", run)
    monkeypatch.setattr(claude_cli, "find_claude", lambda: "claude.exe")
    return fake


def test_conversation_keeps_only_what_people_and_claude_said(tmp_path):
    path = write(
        tmp_path,
        user("Filtr qo'sh<system-reminder>ichki</system-reminder>"),
        assistant({"type": "text", "text": "Boshladim"}, {"type": "tool_use", "name": "Edit", "input": {"file_path": "a.dart"}}),
        user([{"type": "tool_result", "content": "juda uzun natija"}]),
        user("ichki eslatma", isMeta=True),
        user("<command-name>/clear</command-name>"),
        user("yordamchi agentniki", isSidechain=True),
        user("boshqa agentdan xabar", origin={"kind": "agent"}),
        {"type": "attachment", "attachment": {"type": "queued_command", "commandMode": "prompt", "prompt": "yana tugma ham"}},
        tail='\n{"type": "user", "mess',
    )
    assert transcript.read_conversation(path).split("\n\n") == [
        "FOYDALANUVCHI: Filtr qo'sh",
        "CLAUDE: Boshladim",
        "[vosita: Edit a.dart]",
        "FOYDALANUVCHI: yana tugma ham",
    ]


def test_long_conversation_keeps_start_and_end(tmp_path):
    path = write(tmp_path, user("BOSHI"), user("x" * 200_000), user("OXIRI"))
    text = transcript.read_conversation(path)
    assert text.startswith("FOYDALANUVCHI: BOSHI") and text.endswith("OXIRI")
    assert len(text) < transcript.HEAD_CHARS + transcript.TAIL_CHARS + 100


def test_summary_goes_through_stdin_without_tools_or_api_key(claude, monkeypatch):
    monkeypatch.setenv("ANTHROPIC_API_KEY", "x")
    claude.reply = {"subtype": "success", "structured_output": SUMMARY, "usage": {"input_tokens": 2, "output_tokens": 3}}
    # Suhbatdagi {qavs} shablon o'zgaruvchisi deb tushunilmasligi kerak
    assert write_summary(ClaudeCode(), "FOYDALANUVCHI: {a} ber") == Summary(**SUMMARY)
    (args, kwargs), = claude.calls
    assert args[args.index("--tools") + 1] == ""
    assert "--no-session-persistence" in args
    assert "{a} ber" in kwargs["input"] and not any("{a} ber" in a for a in args)
    assert "ANTHROPIC_API_KEY" not in kwargs["env"]


def test_plain_chat_returns_text_and_usage(claude):
    claude.reply["usage"] = {"input_tokens": 2, "cache_creation_input_tokens": 5, "output_tokens": 3}
    message = ClaudeCode().invoke("salom")
    assert isinstance(message, AIMessage) and message.content == "salom"
    assert message.usage_metadata["total_tokens"] == 10


@pytest.mark.parametrize(
    ("stdout", "expected"),
    [
        ('{"subtype": "success", "is_error": true, "result": "Limit tugadi"}', "Limit tugadi"),
        ("Not logged in", "Not logged in"),
        ('{"subtype": "success", "result": "matn"}', "formatda emas"),
    ],
)
def test_failures_become_readable_errors(claude, stdout, expected):
    claude.stdout = stdout
    with pytest.raises(ClaudeError, match=expected):
        write_summary(ClaudeCode(), "x")


@pytest.fixture
def review(claude, monkeypatch, tmp_path):
    """Modelning navbatdagi javoblarini beradi va har safar bazani qaytadan ochadi, xuddi alohida jarayondek."""
    path = write(tmp_path, user("Filtr qo'sh"))

    def call(action, *replies):
        queue = list(replies)

        def run(args, **kwargs):
            claude.calls.append((args, kwargs))
            return SimpleNamespace(stdout=json.dumps({"subtype": "success", "structured_output": queue.pop(0)}), stderr="")

        monkeypatch.setattr(subprocess, "run", run)
        with open_reviews(ClaudeCode(), tmp_path / "ai.db") as reviews:
            result = action(reviews, path)
        assert not queue
        return result

    return call


def verdict(finished, *problems):
    return {"problems": list(problems), "finished": finished, "reason": "Filtr ishlayapti"}


def test_finished_work_waits_for_the_user_even_after_restart(review):
    steps = []
    result = review(lambda r, path: r.run("s1", path, 7, steps.append), SUMMARY, verdict(True))
    assert steps == ["write", "check", "confirm"]
    assert result["awaiting"] and result["confirmed"] is None and result["since"] == 7

    assert review(lambda r, _: r.all()) == {"s1": result}
    answered = review(lambda r, _: r.answer("s1", True))
    assert answered["confirmed"] is True and not answered["awaiting"]
    assert review(lambda r, _: r.answer("s1", False))["confirmed"] is False  # fikrini o'zgartirdi
    with pytest.raises(ClaudeError):
        review(lambda r, _: r.answer("boshqa", True))


def test_unfinished_work_asks_nothing(review):
    result = review(lambda r, path: r.run("s1", path, 1), SUMMARY, verdict(False))
    assert not result["awaiting"] and result["verdict"]["finished"] is False


def test_wrong_summary_is_rewritten_once(review, claude):
    fixed = {**SUMMARY, "done": []}
    result = review(
        lambda r, path: r.run("s1", path, 1), SUMMARY, verdict(True, "Filtr qo'shilmagan"), fixed, verdict(False, "yana")
    )
    assert "Filtr qo'shilmagan" in claude.calls[2][1]["input"]
    assert result["summary"] == fixed


def test_new_run_forgets_the_old_answer(review):
    review(lambda r, path: r.run("s1", path, 1), SUMMARY, verdict(True))
    review(lambda r, _: r.answer("s1", False))
    result = review(lambda r, path: r.run("s1", path, 2), SUMMARY, verdict(True))
    assert result["awaiting"] and result["confirmed"] is None and result["since"] == 2


def test_interrupted_run_is_not_listed(review):
    with pytest.raises(IndexError):
        review(lambda r, path: r.run("s1", path, 1), SUMMARY)
    assert review(lambda r, _: r.all()) == {}


def test_conversation_is_not_stored(review, tmp_path):
    review(lambda r, path: r.run("s1", path, 1), SUMMARY, verdict(True))
    assert b"FOYDALANUVCHI" not in (tmp_path / "ai.db").read_bytes()
