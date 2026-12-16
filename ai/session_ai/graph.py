"""Sessiyani tekshirish grafi.

    write -> check -> confirm (sizdan javob kutadi)
      ^________|   xulosada xato topilsa, bir marta qayta yoziladi

Holat SQLite'da saqlanadi (thread = sessiya), shuning uchun tasdiq kutayotgan savol ilova yopilsa ham yo'qolmaydi.
Suhbat matni holatga yozilmaydi: har bir qadam uni fayldan qayta o'qiydi.
"""

from collections.abc import Callable, Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Any, TypedDict

from langchain_core.language_models import BaseChatModel
from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.checkpoint.sqlite import SqliteSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.types import Command, interrupt
from langsmith import tracing_context

from .claude_cli import ClaudeError
from .observe import Observer
from .summary import Summary, check_summary, write_summary
from .transcript import last_time, read_conversation

MAX_WRITES = 2


class State(TypedDict):
    path: str
    since: int  # ilovadagi sessiya vaqti: o'zgarsa, xulosa eskirgan
    until: int  # suhbatning shu paytgacha bo'lgan qismi o'qiladi
    writes: int
    summary: dict[str, Any] | None
    verdict: dict[str, Any] | None
    confirmed: bool | None  # foydalanuvchi javobi
    trace: str | None  # LangSmith'dagi yozuv id'si


def new_state(path: Path, since: int, until: int, trace: str | None = None) -> State:
    return State(
        path=str(path),
        since=since,
        until=until,
        writes=0,
        summary=None,
        verdict=None,
        confirmed=None,
        trace=trace,
    )


def _conversation(state: State) -> str:
    if text := read_conversation(Path(state["path"]), state["until"]):
        return text
    raise ClaudeError("Bu sessiyada xulosa qiladigan suhbat yo'q.")


def build_graph(model: BaseChatModel, saver: BaseCheckpointSaver) -> CompiledStateGraph:
    def write(state: State) -> dict[str, Any]:
        draft = state["summary"] and Summary(**state["summary"])
        problems = "\n".join(f"- {p}" for p in state["verdict"]["problems"]) if state["verdict"] else ""
        summary = write_summary(model, _conversation(state), draft, problems)
        return {"summary": summary.model_dump(), "writes": state["writes"] + 1}

    def check(state: State) -> dict[str, Any]:
        return {"verdict": check_summary(model, _conversation(state), Summary(**state["summary"])).model_dump()}

    def after_check(state: State) -> str:
        if state["verdict"]["problems"] and state["writes"] < MAX_WRITES:
            return "write"
        return "confirm" if state["verdict"]["finished"] else END

    def confirm(state: State) -> dict[str, Any]:
        return {"confirmed": interrupt(state["verdict"]["reason"])}

    graph = StateGraph(State)
    graph.add_node("write", write)
    graph.add_node("check", check)
    graph.add_node("confirm", confirm)
    graph.add_edge(START, "write")
    graph.add_edge("write", "check")
    graph.add_conditional_edges("check", after_check, ["write", "confirm", END])
    graph.add_edge("confirm", END)
    return graph.compile(checkpointer=saver)


class Reviews:
    """Grafning ilovaga kerakli amallari."""

    def __init__(self, model: BaseChatModel, saver: SqliteSaver, observer: Observer) -> None:
        self._saver = saver
        self._observer = observer
        self._graph = build_graph(model, saver)

    def run(self, session: str, path: Path, since: int, on_step: Callable[[str], None] = lambda _: None) -> dict[str, Any]:
        with self._observer.trace() as (trace, config):
            start = new_state(path, since, last_time(path), trace)
            for event in self._graph.stream(start, _thread(session) | config | {"run_name": "review"}, stream_mode="tasks"):
                if "triggers" in event:  # qadam boshlandi (tugaganda `result` keladi)
                    on_step(event["name"])
        return self.get(session)

    def answer(self, session: str, finished: bool) -> dict[str, Any]:
        """Savolga javob. AI "tugamagan" degan ishni foydalanuvchi yakunlasa yoki fikrini o'zgartirsa ham shu yerga keladi."""
        state = self._graph.get_state(_thread(session))
        if not state.values.get("verdict"):
            raise ClaudeError("Bu sessiya hali tekshirilmagan.")
        if state.interrupts:
            self._graph.invoke(Command(resume=finished), _thread(session))
        else:
            self._graph.update_state(_thread(session), {"confirmed": finished}, as_node="confirm")
        self._observer.feedback(state.values.get("trace"), finished == state.values["verdict"]["finished"])
        return self.get(session)

    def get(self, session: str) -> dict[str, Any]:
        snapshot = self._graph.get_state(_thread(session))
        keys = ("since", "summary", "verdict", "confirmed")
        return {k: snapshot.values.get(k) for k in keys} | {"awaiting": bool(snapshot.interrupts)}

    def labelled(self) -> dict[str, State]:
        """Foydalanuvchi "tugadi" yoki "tugamadi" degan sessiyalar."""
        return {
            i: values
            for i in self.all()
            if (values := self._graph.get_state(_thread(i)).values).get("confirmed") is not None
        }

    def all(self) -> dict[str, dict[str, Any]]:
        """Oxirigacha tekshirilgan sessiyalar. Yarmida uzilganlari kirmaydi."""
        self._saver.setup()
        ids = [row[0] for row in self._saver.conn.execute("SELECT DISTINCT thread_id FROM checkpoints")]
        done = {i: self._graph.get_state(_thread(i)) for i in ids}
        return {i: self.get(i) for i, s in done.items() if s.interrupts or not s.next}


def _thread(session: str) -> dict[str, Any]:
    return {"configurable": {"thread_id": session}}


@contextmanager
def open_reviews(model: BaseChatModel, db: Path, observer: Observer | None = None) -> Iterator[Reviews]:
    observer = observer or Observer(None)
    # Muhitdagi LANGSMITH_TRACING hisobga olinmaydi: u yoqilgan bo'lsa, suhbat matni ham ketib qolardi
    with tracing_context(enabled=False), SqliteSaver.from_conn_string(str(db)) as saver:
        try:
            yield Reviews(model, saver, observer)
        finally:
            observer.close()
