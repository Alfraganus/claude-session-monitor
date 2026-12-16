"""Claude Code suhbat yozuvidan (jsonl) modelga beriladigan matnni yig'adi. Faylga hech narsa yozmaydi."""

import json
import re
from collections.abc import Iterable, Iterator
from datetime import datetime
from pathlib import Path
from typing import Any

# Uzun suhbatda boshi (topshiriq) va oxiri (natija) muhim, o'rtasi tushirib qoldiriladi
HEAD_CHARS = 20_000
TAIL_CHARS = 100_000


def read_conversation(path: Path, until: int | None = None) -> str:
    """[until] (ms) berilsa, suhbatning o'sha paytdagi holati qaytadi."""
    turns = "\n\n".join(text for at, text in turns_of(entries(path)) if not until or at <= until)
    if len(turns) <= HEAD_CHARS + TAIL_CHARS:
        return turns
    return f"{turns[:HEAD_CHARS]}\n\n[... suhbatning o'rtasi tushirib qoldirildi ...]\n\n{turns[-TAIL_CHARS:]}"


def last_time(path: Path) -> int:
    """Suhbatdagi oxirgi yozuv vaqti (ms)."""
    return max(map(_time, entries(path)), default=0)


def turns_of(lines: Iterable[dict[str, Any]]) -> Iterator[tuple[int, str]]:
    """Suhbatdagi gaplar va vositalar: (vaqti ms, matni)."""
    readers = {"user": _user, "assistant": _assistant, "attachment": _queued}
    for entry in lines:
        read = readers.get(str(entry.get("type")))
        if read and not entry.get("isSidechain"):
            for text in read(entry):
                yield _time(entry), text


def entries(path: Path) -> Iterator[dict[str, Any]]:
    with path.open(encoding="utf-8", errors="replace") as lines:
        for line in lines:
            try:
                entry = json.loads(line)
            except json.JSONDecodeError:
                continue  # yozilayotgan oxirgi qator
            if isinstance(entry, dict):
                yield entry


def _time(entry: dict[str, Any]) -> int:
    try:
        return int(datetime.fromisoformat(entry["timestamp"]).timestamp() * 1000)
    except (KeyError, TypeError, ValueError):
        return 0


def _user(entry: dict[str, Any]) -> Iterator[str]:
    if entry.get("isMeta") or entry.get("isCompactSummary") or not _human(entry):
        return
    if text := _clean(_text(_content(entry))):
        yield f"FOYDALANUVCHI: {text}"


def _queued(entry: dict[str, Any]) -> Iterator[str]:
    """Claude ishlab turganda yuborilgan xabar."""
    a = entry.get("attachment")
    if not isinstance(a, dict) or a.get("type") != "queued_command" or a.get("commandMode") != "prompt":
        return
    if not a.get("isMeta") and _human(a) and (text := _clean(_text(a.get("prompt")))):
        yield f"FOYDALANUVCHI: {text}"


def _assistant(entry: dict[str, Any]) -> Iterator[str]:
    for block in _blocks(_content(entry)):
        if block.get("type") == "text" and (text := str(block.get("text") or "").strip()):
            yield f"CLAUDE: {text}"
        elif block.get("type") == "tool_use":
            args = block.get("input") if isinstance(block.get("input"), dict) else {}
            detail = args.get("description") or args.get("file_path") or args.get("recap") or ""
            yield f"[vosita: {block.get('name')} {str(detail)[:300]}".rstrip() + "]"


def _content(entry: dict[str, Any]) -> Any:
    message = entry.get("message")
    return message.get("content") if isinstance(message, dict) else None


def _blocks(content: Any) -> list[dict[str, Any]]:
    return [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []


def _text(content: Any) -> str:
    if isinstance(content, str):
        return content
    return "\n".join(str(b.get("text") or "") for b in _blocks(content) if b.get("type") == "text")


def _human(entry: dict[str, Any]) -> bool:
    origin = entry.get("origin")
    return not isinstance(origin, dict) or origin.get("kind") == "human"


def _clean(text: str) -> str:
    text = re.sub(r"<system-reminder>.*?</system-reminder>", "", text, flags=re.DOTALL).strip()
    return "" if re.match(r"<[a-z-]+[ >]", text) and not text.startswith("<pasted_content") else text
