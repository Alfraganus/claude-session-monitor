"""AI hukmining aniqligi: "tugadimi" savoliga siz bergan javoblar bilan solishtiradi.

LangSmith'dagi dataset'ga faqat sessiya id'si, vaqti va ha/yo'q yoziladi. Suhbatni har safar shu kompyuter o'qiydi.
"""

import uuid
from collections.abc import Iterable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from langchain_core.language_models import BaseChatModel
from langchain_core.runnables.config import ContextThreadPoolExecutor
from langgraph.checkpoint.memory import InMemorySaver
from langsmith import Client
from langsmith.utils import LangSmithNotFoundError

from .graph import State, build_graph, new_state

DATASET = "session-monitor-finished"
PARALLEL = 3


@dataclass
class Case:
    session: str
    path: Path
    until: int
    finished: bool  # sizning javobingiz

    @property
    def id(self) -> uuid.UUID:
        return uuid.uuid5(uuid.NAMESPACE_URL, f"{self.session}/{self.until}")


def cases(labelled: dict[str, State]) -> list[Case]:
    """Claude Code eski suhbatlarni o'chirib turadi, ular tashlab ketiladi."""
    found = [Case(i, Path(s["path"]), s.get("until") or 0, s["confirmed"]) for i, s in labelled.items()]
    return [c for c in found if c.path.exists()]


def evaluate(model: BaseChatModel, todo: list[Case], client: Client | None) -> list[tuple[Case, dict[str, Any]]]:
    """Har bir suhbatni joriy promptlar bilan qayta tekshiradi va hukmni qaytaradi."""
    graph = build_graph(model, InMemorySaver())
    verdicts: dict[str, dict[str, Any]] = {}

    def review(case: Case) -> dict[str, Any]:
        state = graph.invoke(new_state(case.path, case.until, case.until), {"configurable": {"thread_id": case.session}})
        verdicts[case.session] = state["verdict"]
        return {"finished": state["verdict"]["finished"]}

    if client:
        by_session = {c.session: c for c in todo}
        client.evaluate(
            lambda inputs: review(by_session[inputs["session"]]),
            data=_upload(client, todo),
            evaluators=[_correct],
            experiment_prefix="tugadimi",
            max_concurrency=PARALLEL,
            disable_evaluator_tracing=True,
        )
    else:
        # Oddiy ThreadPoolExecutor'ga "kuzatuv o'chiq" belgisi o'tmaydi
        with ContextThreadPoolExecutor(PARALLEL) as pool:
            list(pool.map(review, todo))
    return [(c, verdicts[c.session]) for c in todo if c.session in verdicts]


def _correct(outputs: dict[str, Any], reference_outputs: dict[str, Any]) -> dict[str, Any]:
    return {"key": "verdict_correct", "score": outputs.get("finished") == reference_outputs["finished"]}


def _upload(client: Client, todo: list[Case]) -> Iterable[Any]:
    try:
        dataset = client.read_dataset(dataset_name=DATASET)
    except LangSmithNotFoundError:
        dataset = client.create_dataset(DATASET, description="Sessiya tugaganmi: foydalanuvchi javoblari, matnsiz")
    existing = {e.id: e for e in client.list_examples(dataset_id=dataset.id)}
    for case in todo:
        outputs = {"finished": case.finished}
        if case.id not in existing:
            inputs = {"session": case.session, "until": case.until}
            client.create_example(inputs=inputs, outputs=outputs, dataset_id=dataset.id, example_id=case.id)
        elif existing[case.id].outputs != outputs:
            client.update_example(case.id, outputs=outputs)
    return list(client.list_examples(dataset_id=dataset.id, example_ids=[c.id for c in todo]))
