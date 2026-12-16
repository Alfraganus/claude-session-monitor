"""Ilova chaqiradigan buyruqlar.

    check SESSIYA SUHBAT.jsonl --since N   xulosa yozadi va tekshiradi
    answer SESSIYA yes|no                  "tugadimi" savoliga foydalanuvchi javobi
    list                                   oldingi natijalar
    ask SAVOL                              hamma sessiyalar bo'yicha savol-javob
    eval                                   hukm aniqligi: siz bergan javoblar bilan solishtiradi
    key                                    Anthropic API kalitini stdin'dan o'qib saqlaydi
    reset                                  kalit va qidiruv indeksini o'chiradi
    langsmith on|off|status                kuzatuvni yoqish (kalit so'raydi) yoki o'chirish

eval va langsmith terminal uchun, qolganlari ilova uchun. Ularda stdout'ning har qatori bitta JSON:
{"step": "..."} (check va ask), oxirida {"ok": ...} yoki {"error": "..."}.
"""

import argparse
import getpass
import json
import os
import sys
from pathlib import Path
from typing import Any

from langchain_core.exceptions import OutputParserException
from langchain_core.language_models import BaseChatModel
from langsmith.utils import LangSmithError

from . import observe
from .ask import ask
from .claude_cli import ClaudeCode, ClaudeError
from .evaluate import cases, evaluate
from .graph import Reviews, open_reviews
from .index import open_index


def say(**message: Any) -> None:
    print(json.dumps(message, ensure_ascii=False), flush=True)


def execute(args: argparse.Namespace, reviews: Reviews) -> Any:
    match args.command:
        case "check":
            return reviews.run(args.session, args.path, args.since, lambda step: say(step=step))
        case "answer":
            return reviews.answer(args.session, args.answer == "yes")
        case "list":
            return reviews.all()


def run_ask(question: str, index_path: Path, model: BaseChatModel, observer: observe.Observer) -> dict[str, Any]:
    with open_index(index_path) as index:
        say(step="sync")
        index.sync(Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "projects")
        return ask(question, model, index, observer, lambda step: say(step=step))


def run_eval(model: BaseChatModel, reviews: Reviews, observer: observe.Observer) -> None:
    todo = cases(reviews.labelled())
    if not todo:
        raise ClaudeError("Hali solishtiradigan javob yo'q. Ilovada AI xulosadan keyin \"Ha\" yoki \"Yo'q\" ni bosing.")
    print(f"{len(todo)} ta sessiya qayta tekshirilyapti, bu Claude limitidan yechiladi...", flush=True)
    results = evaluate(model, todo, observer.client)
    wrong = [(case, verdict) for case, verdict in results if verdict["finished"] != case.finished]
    for case, verdict in wrong:
        print(f"\nXato: {case.session}\n  siz: {_word(case.finished)}, AI: {_word(verdict['finished'])}. {verdict['reason']}")
    if results:
        right = len(results) - len(wrong)
        print(f"\nAniqlik: {right}/{len(results)} ({right / len(results):.0%})")
    if len(results) < len(todo):
        print(f"{len(todo) - len(results)} ta sessiya xato tufayli tekshirilmadi.")


def _word(finished: bool) -> str:
    return "tugagan" if finished else "tugamagan"


def langsmith(action: str, url: str | None) -> None:
    if action == "on":
        observe.save_key(getpass.getpass("LangSmith API kaliti (yozganingiz ko'rinmaydi): ").strip(), url)
    elif action == "off":
        observe.forget_key()
    print("LangSmith kuzatuvi yoqilgan." if observe.is_on() else "LangSmith kuzatuvi o'chiq.")


def read_model(source: str, name: str | None) -> BaseChatModel:
    if source == "api":
        from .claude_api import api_model  # anthropic kutubxonasi faqat kerak bo'lganda yuklanadi

        return api_model(name) if name else api_model()
    return ClaudeCode(model=name) if name else ClaudeCode()


def run(args: argparse.Namespace) -> None:
    if args.command == "key":
        from . import claude_api

        claude_api.save_key(sys.stdin.readline().strip())
        return say(ok={})
    if args.command == "reset":
        from . import claude_api

        claude_api.forget_key()
        args.index.unlink(missing_ok=True)
        return say(ok={})
    if args.command == "langsmith":
        return langsmith(args.action, args.url)

    observer = observe.Observer.from_saved_key()
    # list va answer modelni chaqirmaydi, ular kalitsiz ham ishlashi kerak
    asks_claude = args.command in ("check", "ask", "eval")
    model = read_model(args.source, args.model) if asks_claude else ClaudeCode()
    with open_reviews(model, args.db, observer) as reviews:
        if args.command == "ask":
            say(ok=run_ask(args.question, args.index, model, observer))
        elif args.command == "eval":
            run_eval(model, reviews, observer)
        else:
            say(ok=execute(args, reviews))


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    # Bular yoqilgan bo'lsa, LangChain suhbat matnini o'zi LangSmith'ga yuborardi
    for name in ("LANGSMITH_TRACING", "LANGSMITH_TRACING_V2", "LANGCHAIN_TRACING", "LANGCHAIN_TRACING_V2"):
        os.environ.pop(name, None)
    parser = argparse.ArgumentParser(prog="session_ai")
    parser.add_argument("--db", type=Path, default=Path.home() / ".claude-session-monitor-ai.db")
    parser.add_argument("--index", type=Path, default=Path.home() / ".claude-session-monitor-index.db")
    parser.add_argument("--source", choices=["claude", "api"], default="claude", help="Claude Code hisobi yoki API kalit")
    parser.add_argument("--model")
    commands = parser.add_subparsers(dest="command", required=True)
    check = commands.add_parser("check")
    check.add_argument("session")
    check.add_argument("path", type=Path)
    check.add_argument("--since", type=int, default=0)
    answer = commands.add_parser("answer")
    answer.add_argument("session")
    answer.add_argument("answer", choices=["yes", "no"])
    commands.add_parser("list")
    question = commands.add_parser("ask")
    question.add_argument("question")
    commands.add_parser("key")
    commands.add_parser("reset")
    commands.add_parser("eval")
    tracing = commands.add_parser("langsmith")
    tracing.add_argument("action", choices=["on", "off", "status"])
    tracing.add_argument("--url", help="o'zingiz o'rnatgan LangSmith manzili")
    args = parser.parse_args()

    try:
        run(args)
        return 0
    except (ClaudeError, LangSmithError, OSError) as e:
        message = str(e)
    except OutputParserException:
        message = "Claude javobi kerakli formatda emas. Qayta urinib ko'ring."
    except Exception as e:
        # anthropic'ni tekshirish uchun import qilmaymiz: u yuklanmagan bo'lsa, xato undan emas
        if not (sys.modules.get("anthropic") and isinstance(e, sys.modules["anthropic"].AnthropicError)):
            raise
        from .claude_api import readable

        message = readable(e)
    if args.command in ("eval", "langsmith"):
        print(f"Xato: {message}")
    else:
        say(error=message)
    return 1


if __name__ == "__main__":
    sys.exit(main())
