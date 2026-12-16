"""Hamma sessiyalar matni bo'yicha lokal qidiruv (SQLite FTS5). Hech narsa internetga chiqmaydi.

So'zlar uch harfli bo'laklar (trigram) bo'yicha indekslanadi: o'zbekcha qo'shimchalar ("to'lov" - "to'lovlarni")
va kod nomlarining bir qismi ham topiladi. Suhbat Claude papkasidan o'chirilsa, indeksdan ham o'chadi.
"""

import re
import sqlite3
from collections.abc import Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .transcript import entries, turns_of

CHUNK_CHARS = 1500
PER_SESSION = 5  # bitta uzun sessiya natijalarni egallab olmasin
ENDINGS = 4  # eng mos shuncha sessiyaning yakuni ham qo'shiladi

_SCHEMA = """
CREATE TABLE IF NOT EXISTS sessions (
  path TEXT PRIMARY KEY, size INTEGER, modified INTEGER, session TEXT, title TEXT, cwd TEXT
);
CREATE VIRTUAL TABLE IF NOT EXISTS chunks USING fts5 (
  words, text UNINDEXED, path UNINDEXED, at UNINDEXED, tokenize = 'trigram'
);
"""


@dataclass
class Hit:
    session: str
    title: str
    cwd: str
    at: int
    text: str


def normalize(text: str) -> str:
    """Qidiruv uchun: o'zbekcha apostrofning hamma ko'rinishi tashlanadi, ko'pchilik uni yozmaydi."""
    return re.sub(r"['`´ʻʼ‘’]", "", text.lower())


class Index:
    def __init__(self, db: sqlite3.Connection) -> None:
        self._db = db
        db.executescript(_SCHEMA)

    def sync(self, projects: Path) -> None:
        """Faqat o'zgargan fayllarni qayta o'qiydi."""
        known = {row[0]: row[1:] for row in self._db.execute("SELECT path, size, modified FROM sessions")}
        seen = set()
        for path in projects.glob("*/*.jsonl"):
            try:
                stat = path.stat()
                seen.add(str(path))
                if known.get(str(path)) != (stat.st_size, stat.st_mtime_ns):
                    self._add(path, stat.st_size, stat.st_mtime_ns)
            except OSError:
                continue  # fayl band yoki hozirgina o'chirilgan
        for path in known.keys() - seen:
            with self._db:
                self._remove(path)

    def _remove(self, path: str) -> None:
        self._db.execute("DELETE FROM chunks WHERE path = ?", (path,))
        self._db.execute("DELETE FROM sessions WHERE path = ?", (path,))

    def _add(self, path: Path, size: int, modified: int) -> None:
        about: dict[str, Any] = {}
        lines = _watched(entries(path), about)
        # Skriptlar ochgan sessiyalar (`claude -p`, SDK) kerak emas: birinchi bo'lakdayoq ma'lum bo'ladi
        chunks = []
        for chunk in _chunks(lines):
            if str(about.get("entrypoint")).startswith("sdk"):
                chunks = []
                break
            chunks.append(chunk)
        title = about.get("customTitle") or about.get("aiTitle") or _first_prompt(chunks)
        with self._db:
            self._remove(str(path))
            self._db.execute(
                "INSERT INTO sessions VALUES (?, ?, ?, ?, ?, ?)",
                (str(path), size, modified, path.stem, title, about.get("cwd") or ""),
            )
            self._db.executemany(
                "INSERT INTO chunks VALUES (?, ?, ?, ?)",
                [(normalize(f"{title}\n{text}"), text, str(path), at) for at, text in chunks],
            )

    def search(self, terms: list[str], after: int = 0, before: int = 1 << 62, limit: int = 16) -> list[Hit]:
        """[terms] dan istalgani uchragan bo'laklar, eng mosi birinchi. [terms] bo'sh bo'lsa, eng yangilari.

        Eng mos sessiyalarning oxirgi bo'lagi ham qo'shiladi: boshidagi reja keyin o'zgargan bo'lishi mumkin.
        """
        words = {w for t in terms if len(w := normalize(t).strip().replace('"', "")) >= 3}
        query = " OR ".join(f'"{w}"' for w in sorted(words))
        if terms and not query:
            return []
        rows = self._db.execute(
            f"""SELECT s.session, s.title, s.cwd, c.at, c.text, c.path, c.rowid FROM chunks c JOIN sessions s USING (path)
                WHERE {"chunks MATCH ? AND" if query else ""} c.at BETWEEN ? AND ?
                ORDER BY {"bm25(chunks)" if query else "c.at DESC"}""",
            (*([query] if query else []), after, before),
        )
        hits: dict[int, Hit] = {}
        used: dict[str, int] = {}
        for *fields, path, row in rows:
            if used.get(path, 0) < PER_SESSION:
                used[path] = used.get(path, 0) + 1
                hits[row] = Hit(*fields)
                if len(hits) == limit:
                    break
        for path in list(used)[:ENDINGS]:
            *fields, row = self._db.execute(
                """SELECT s.session, s.title, s.cwd, c.at, c.text, c.rowid FROM chunks c JOIN sessions s USING (path)
                   WHERE c.path = ? ORDER BY c.rowid DESC LIMIT 1""",
                (path,),
            ).fetchone()
            hits.setdefault(row, Hit(*fields))
        return list(hits.values())


@contextmanager
def open_index(path: Path) -> Iterator[Index]:
    db = sqlite3.connect(path, timeout=30)
    try:
        yield Index(db)
    finally:
        db.close()


def _watched(lines: Iterator[dict[str, Any]], about: dict[str, Any]) -> Iterator[dict[str, Any]]:
    """Yo'l-yo'lakay sessiyaning nomi, papkasi va turini yig'adi."""
    for entry in lines:
        for key in ("customTitle", "aiTitle", "cwd", "entrypoint"):
            if value := entry.get(key):
                about[key] = value
        yield entry


def _chunks(lines: Iterator[dict[str, Any]]) -> Iterator[tuple[int, str]]:
    """Ketma-ket gaplarni [CHUNK_CHARS] atrofidagi bo'laklarga yig'adi. Yangi topshiriq yangi bo'lakdan boshlanadi."""
    buffer, started = "", 0
    for at, turn in turns_of(lines):
        if buffer and (len(buffer) + len(turn) > CHUNK_CHARS or turn.startswith("FOYDALANUVCHI:")):
            yield started, buffer
            buffer = ""
        if not buffer:
            started = at
        buffer = f"{buffer}\n{turn}" if buffer else turn
        while len(buffer) > CHUNK_CHARS:
            yield started, buffer[:CHUNK_CHARS]
            buffer = buffer[CHUNK_CHARS - 150 :]  # chegarada qolgan gap yo'qolmasin
    if buffer:
        yield started, buffer


def _first_prompt(chunks: list[tuple[int, str]]) -> str:
    text = next((t for _, t in chunks if t.startswith("FOYDALANUVCHI:")), "")
    return " ".join(text.removeprefix("FOYDALANUVCHI:").split())[:90]
