"""LangChain uchun `claude -p` modeli. API kalit kerak emas: foydalanuvchining Claude Code'dagi kirishi ishlatiladi."""

import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Any

from langchain_core.language_models import BaseChatModel
from langchain_core.messages import AIMessage, BaseMessage, HumanMessage, SystemMessage
from langchain_core.output_parsers import PydanticOutputParser
from langchain_core.outputs import ChatGeneration, ChatResult
from langchain_core.runnables import Runnable
from pydantic import BaseModel


class ClaudeError(Exception):
    """Foydalanuvchiga ko'rsatsa bo'ladigan xato."""


def find_claude() -> str:
    # .cmd o'ramasi emas, aynan .exe: cmd.exe JSON ichidagi qo'shtirnoqlarni buzadi
    if found := shutil.which("claude.exe"):
        return found
    native = Path.home() / ".local" / "bin" / "claude.exe"
    if native.exists():
        return str(native)
    raise ClaudeError("Claude Code topilmadi. Uni o'rnatib, bir marta tizimga kiring.")


class ClaudeCode(BaseChatModel):
    """Bitta savol, bitta javob. Vositalar, sozlamalar va pluginlar o'chiq, suhbat diskka yozilmaydi."""

    model: str = "sonnet"
    timeout: int = 180

    @property
    def _llm_type(self) -> str:
        return "claude-code-cli"

    @property
    def _identifying_params(self) -> dict[str, Any]:
        return {"model": self.model}

    def _generate(
        self,
        messages: list[BaseMessage],
        stop: list[str] | None = None,
        run_manager: Any = None,
        *,
        json_schema: dict[str, Any] | None = None,
        **kwargs: Any,
    ) -> ChatResult:
        if stop:
            raise ValueError("claude -p `stop` ni qo'llamaydi")
        if not all(isinstance(m, SystemMessage | HumanMessage) for m in messages):
            raise ValueError("Faqat system va human xabarlar qo'llanadi")
        system = "\n\n".join(m.text for m in messages if isinstance(m, SystemMessage))
        prompt = "\n\n".join(m.text for m in messages if isinstance(m, HumanMessage))

        args = [find_claude(), "-p", "--model", self.model, "--output-format", "json"]
        args += ["--tools", "", "--restricted", "--safe-mode", "--strict-mcp-config", "--no-session-persistence"]
        if system:
            args += ["--system-prompt", system]
        if json_schema:
            args += ["--json-schema", json.dumps(json_schema)]

        reply = self._run(args, prompt)
        content = json.dumps(reply["structured_output"], ensure_ascii=False) if json_schema else reply["result"]
        usage = reply.get("usage", {})
        tokens_in = sum(
            usage.get(k, 0) for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")
        )
        tokens_out = usage.get("output_tokens", 0)
        message = AIMessage(
            content,
            usage_metadata={
                "input_tokens": tokens_in,
                "output_tokens": tokens_out,
                "total_tokens": tokens_in + tokens_out,
            },
            response_metadata={"model_name": self.model, "duration_ms": reply.get("duration_ms")},
        )
        return ChatResult(generations=[ChatGeneration(message=message)])

    def _run(self, args: list[str], prompt: str) -> dict[str, Any]:
        # Muhitda kalit bo'lsa, claude obuna o'rniga o'sha kalitdan pul yechadi
        env = {k: v for k, v in os.environ.items() if k not in ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN")}
        try:
            done = subprocess.run(
                args,
                input=prompt,
                capture_output=True,
                encoding="utf-8",
                errors="replace",
                timeout=self.timeout,
                cwd=tempfile.gettempdir(),
                env=env,
                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
            )
        except subprocess.TimeoutExpired:
            raise ClaudeError(f"Claude {self.timeout} soniyada javob bermadi.") from None
        try:
            reply = json.loads(done.stdout)
        except json.JSONDecodeError:
            detail = (done.stderr or done.stdout).strip()[:300]
            raise ClaudeError(f"Claude kutilmagan javob qaytardi. {detail}".strip()) from None
        if reply.get("is_error") or reply.get("subtype") != "success":
            raise ClaudeError(str(reply.get("result") or reply.get("subtype") or "Claude xato qaytardi.")[:300])
        if "--json-schema" in args and reply.get("structured_output") is None:
            raise ClaudeError("Claude javobi kerakli formatda emas.")
        return reply

    def with_structured_output(self, schema: type[BaseModel], **kwargs: Any) -> Runnable:  # type: ignore[override]
        return self.bind(json_schema=schema.model_json_schema()) | PydanticOutputParser(pydantic_object=schema)
