import json
from datetime import date
from types import SimpleNamespace

import pytest
from langchain_core.language_models import BaseChatModel
from langchain_core.runnables import RunnableLambda

from session_ai.ask import Answer, Plan, ask
from session_ai.index import CHUNK_CHARS, open_index
from session_ai.observe import Observer


def line(text, day=1, **extra):
    return {"type": "user", "timestamp": f"2026-03-{day:02}T12:00:00Z", "cwd": "C:\\ish", "message": {"content": text}, **extra}


@pytest.fixture
def projects(tmp_path):
    def write(name, *lines):
        path = tmp_path / "projects" / "ish" / f"{name}.jsonl"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("\n".join(json.dumps(x) for x in lines), "utf-8")
        return path

    write("a", line("To'lovlarni tekshir", 1), {"type": "custom-title", "customTitle": "Octo integratsiya"})
    write("b", line("Logotipni chizib ber", 5))
    write("c", line("To'lov skripti", 5, entrypoint="sdk-cli"))
    return SimpleNamespace(root=tmp_path / "projects", write=write, db=tmp_path / "index.db")


@pytest.fixture
def index(projects):
    with open_index(projects.db) as index:
        index.sync(projects.root)
        yield index


def found(hits):
    return [h.session for h in hits]


def test_search_ignores_suffixes_apostrophes_and_scripts(index):
    for word in ("to'lov", "toʻlov", "TOLOV", "octo"):  # oxirgisi sarlavhadan
        assert found(index.search([word])) == ["a"]
    assert index.search(["tolov"])[0].title == "Octo integratsiya"
    assert index.search(["yo'q narsa"]) == index.search(["ab"]) == []


def test_search_text_is_not_query_syntax(index):
    assert index.search(['x" OR "logotip', "AND", "NEAR("]) == []


def test_index_follows_changes_and_deletions(index, projects):
    path = projects.write("b", line("Muqovani chizib ber", 6))
    index.sync(projects.root)
    assert index.search(["logotip"]) == [] and found(index.search(["muqova"])) == ["b"]
    path.unlink()
    index.sync(projects.root)
    assert index.search(["muqova"]) == []


def test_long_turn_is_split_and_one_session_does_not_fill_results(index, projects):
    projects.write("uzun", line("valyuta kursi " * 2000))
    projects.write("qisqa", line("valyuta"))
    index.sync(projects.root)
    hits = index.search(["valyuta"])
    assert found(hits).count("uzun") == 6 and "qisqa" in found(hits)  # 5 ta mosi va oxirgisi
    assert all(len(h.text) <= CHUNK_CHARS for h in hits)


def test_ending_of_a_matching_session_is_included(index, projects):
    projects.write("reja", line("Kursni saytdan olamiz", 7), line("Fikrim o'zgardi, API ishlat", 8))
    index.sync(projects.root)
    assert [h.text for h in index.search(["saytdan"])] == [
        "FOYDALANUVCHI: Kursni saytdan olamiz",
        "FOYDALANUVCHI: Fikrim o'zgardi, API ishlat",
    ]


class Scripted(BaseChatModel):
    """Navbatdagi tayyor javoblarni beradi va so'rovlarni eslab qoladi."""

    replies: list
    prompts: list = []

    @property
    def _llm_type(self):
        return "scripted"

    def _generate(self, *args, **kwargs):
        raise NotImplementedError

    def with_structured_output(self, schema, **kwargs):
        def reply(prompt):
            self.prompts.append(prompt.to_string())
            answer = self.replies.pop(0)
            assert isinstance(answer, schema)
            return answer

        return RunnableLambda(reply)


def plan(*terms, after=None, before=None):
    return Plan(terms=list(terms), after=after, before=before)


def test_answer_links_to_the_sessions_it_used(index):
    steps = []
    model = Scripted(replies=[plan("to'lov", "logotip"), Answer(found=True, answer="Octo'da", sources=[99, 1, 1])])
    result = ask("to'lov qayerda?", model, index, Observer(None), steps.append)
    assert steps == ["plan", "search", "answer"]
    source, = result["sources"]
    assert result["answer"] == "Octo'da" and source["title"] and source["cwd"] == "C:\\ish"
    assert f"sessiya: {source['title']}" in model.prompts[1].split("[2]")[0]  # 1-raqamli bo'lak


def test_second_search_uses_other_words(index):
    model = Scripted(replies=[plan("yoqolgan"), plan("logotip"), Answer(found=True, answer="Chizilgan", sources=[1])])
    assert ask("belgi?", model, index, Observer(None))["sources"][0]["session"] == "b"
    assert "boshqalarini ber: yoqolgan" in model.prompts[1]


def test_gives_up_after_two_searches(index):
    model = Scripted(replies=[plan("yoqolgan"), plan("topilmas")])
    assert ask("?", model, index, Observer(None)) == {
        "found": False,
        "answer": "Bu haqda eski suhbatlardan hech narsa topilmadi.",
        "sources": [],
    }


def test_question_about_a_day_needs_no_words(index):
    day = date(2026, 3, 5)
    model = Scripted(replies=[plan(after=day, before=day), Answer(found=True, answer="Logotip", sources=[1])])
    ask("5-martda nima qildim?", model, index, Observer(None))
    assert "Logotipni" in model.prompts[1] and "To'lovlarni" not in model.prompts[1]
