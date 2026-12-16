"""LangSmith kuzatuvi. Suhbat, xulosa va xato matni hech qachon yuborilmaydi.

LangSmith'ga matn ko'p joydan kiradi: kirish, chiqish, xato, metadata, hodisalar, git ma'lumoti. Ularni bittalab
yashirish o'rniga ruxsat ro'yxati ishlatiladi: shu fayldagi ro'yxatlarda bo'lmagan narsa tashlab yuboriladi.
"""

import re
import sys
import uuid
from collections.abc import Iterator
from contextlib import contextmanager
from typing import Any

import keyring
from langchain_core.tracers import LangChainTracer
from langsmith import Client, tracing_context
from langsmith.utils import LangSmithAuthError, LangSmithError

from .claude_cli import ClaudeError

PROJECT = "session-monitor"
REGIONS = ("https://api.smith.langchain.com", "https://eu.api.smith.langchain.com")
_SERVICE = "session-monitor-langsmith"  # Windows Credential Manager'dagi nomi

# Faqat son yoki ha/yo'q bo'lsa o'tadi, matn bu nomlar ostida ham o'tmaydi
_FACTS = {"finished", "confirmed", "found", "searches", "writes", "since", "input_tokens", "output_tokens", "total_tokens"}
_RUN_FIELDS = {
    "id", "trace_id", "dotted_order", "parent_run_id", "start_time", "end_time", "status",
    "session_id", "session_name", "project_name", "reference_example_id",
}  # fmt: skip
_METADATA = {"ls_provider", "ls_model_name", "ls_model_type", "langgraph_node", "langgraph_step", "thread_id"}


def _facts(value: Any) -> dict[str, Any]:
    """Ichma-ich ma'lumotdan faqat sonli faktlarni yig'adi."""
    found: dict[str, Any] = {}
    items = value.items() if isinstance(value, dict) else enumerate(value) if isinstance(value, list | tuple) else ()
    for key, item in items:
        if key in _FACTS and isinstance(item, bool | int | float):
            found[key] = item
        elif key == "problems" and isinstance(item, list):
            found["problems"] = len(item)
        else:
            found |= _facts(getattr(item, "__dict__", item))
    return found


def _outputs(value: Any) -> dict[str, Any]:
    facts = _facts(value)
    tokens = {k: facts.pop(k) for k in ("input_tokens", "output_tokens", "total_tokens") if k in facts}
    return facts | ({"usage_metadata": tokens} if tokens else {})


def _error(text: str | None) -> str | None:
    """Faqat xato turi: matnida suhbatdan parcha bo'lishi mumkin."""
    if not text or text.startswith("GraphInterrupt"):  # foydalanuvchi javobini kutish xato emas
        return None
    kind = re.match(r"[A-Za-z]{1,40}(Error|Exception|Interrupt|Expired)\b", text)
    return kind[0] if kind else "Error"


def _fields(fields: dict[str, Any]) -> dict[str, Any]:
    clean = {k: v for k, v in fields.items() if k in _RUN_FIELDS}
    if "outputs" in fields:
        clean["outputs"] = _outputs(fields["outputs"])
    if "error" in fields:
        clean["error"] = _error(fields["error"])
    metadata = (fields.get("extra") or {}).get("metadata") or {}
    clean["extra"] = {"metadata": {k: v for k, v in metadata.items() if k in _METADATA}}
    return clean


class TextFreeClient(Client):
    """Ruxsat ro'yxatidan o'tgan maydonlarnigina yuboradigan LangSmith mijozi."""

    def __init__(self, **kwargs: Any) -> None:
        super().__init__(omit_traced_runtime_info=True, **kwargs)

    def create_run(self, name: str, inputs: dict[str, Any], run_type: Any, **kwargs: Any) -> None:
        super().create_run(name, _facts(inputs), run_type, **_fields(kwargs))

    def update_run(self, run_id: Any, **kwargs: Any) -> None:
        super().update_run(run_id, name=kwargs.get("name"), run_type=kwargs.get("run_type"), **_fields(kwargs))

    # evaluate() loyiha metadatasiga git muallifi, emaili va repo manzilini qo'shadi
    def create_project(self, project_name: str, **kwargs: Any) -> Any:
        allowed = {"description", "reference_dataset_id", "upsert"}
        return super().create_project(project_name, **{k: v for k, v in kwargs.items() if k in allowed})

    def update_project(self, project_id: Any, **kwargs: Any) -> Any:
        return super().update_project(project_id, end_time=kwargs.get("end_time"))


class Observer:
    """Kuzatuv. Kalit kiritilmagan bo'lsa, hech narsa yubormaydi."""

    def __init__(self, client: Client | None) -> None:
        self.client = client

    @classmethod
    def from_saved_key(cls) -> "Observer":
        key = keyring.get_password(_SERVICE, "api_key")
        if not key:
            return cls(None)
        return cls(TextFreeClient(api_url=keyring.get_password(_SERVICE, "url") or REGIONS[0], api_key=key, timeout_ms=10_000))

    @contextmanager
    def trace(self) -> Iterator[tuple[str | None, dict[str, Any]]]:
        """Ichidagi graf chaqiruvini yozib boradi. Yozuv id'si va chaqiruvga qo'shiladigan sozlamani beradi."""
        if not self.client:
            yield None, {}
            return
        run_id = uuid.uuid4()
        with tracing_context(enabled=True, client=self.client, project_name=PROJECT):
            yield str(run_id), {"run_id": run_id, "callbacks": [LangChainTracer(project_name=PROJECT, client=self.client)]}

    def feedback(self, trace: str | None, correct: bool) -> None:
        """Foydalanuvchi AI hukmiga qo'shildimi. Fikrini o'zgartirsa, eski baho almashadi."""
        if not self.client or not trace:
            return
        try:
            self.client.create_feedback(
                session_id=self.client.read_project(project_name=PROJECT).id,
                trace_id=trace,
                run_id=trace,
                key="verdict_correct",
                score=correct,
                feedback_id=uuid.uuid5(uuid.UUID(trace), "verdict_correct"),
                stop_after_attempt=2,
                extend_trace_retention=False,  # aks holda yozuv pulli, uzoq saqlanadigan turga o'tadi
            )
        except LangSmithError as e:
            print(f"LangSmith'ga baho yuborilmadi: {e}", file=sys.stderr)  # javobning o'zi saqlangan

    def close(self) -> None:
        if self.client:
            self.client.flush(timeout=5)  # internet bo'lmasa ham ilova uzoq kutmasin


def save_key(key: str, url: str | None = None) -> None:
    """Kalitni tekshirib, Credential Manager'ga yozadi. Kalit faqat o'z hududida ishlaydi, [url] berilmasa, hammasi sinaladi."""
    if not key:
        raise ClaudeError("Kalit kiritilmadi, hech narsa saqlanmadi.")
    for region in [url] if url else REGIONS:
        try:
            next(iter(Client(api_url=region, api_key=key).list_projects(limit=1)), None)
        except LangSmithError as e:
            # Begona hudud kalitiga 403 keladi, kutubxonada uning alohida turi yo'q
            if isinstance(e, LangSmithAuthError) or "403 Client Error" in str(e):
                continue
            raise
        keyring.set_password(_SERVICE, "api_key", key)
        keyring.set_password(_SERVICE, "url", region)
        return
    raise ClaudeError("LangSmith bu kalitni qabul qilmadi, u saqlanmadi. Kalit to'liq nusxalanganini tekshiring.")


def forget_key() -> None:
    for name in ("api_key", "url"):
        if keyring.get_password(_SERVICE, name):
            keyring.delete_password(_SERVICE, name)


def is_on() -> bool:
    return bool(keyring.get_password(_SERVICE, "api_key"))
