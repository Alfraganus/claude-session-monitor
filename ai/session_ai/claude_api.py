"""Claude'ni API kalit bilan chaqirish: Claude Code o'rnatilmagan yoki obunasini ishlatmoqchi bo'lmaganlar uchun."""

from typing import Any

import anthropic
import keyring
from langchain_anthropic import ChatAnthropic
from langchain_core.runnables import Runnable
from pydantic import BaseModel

from .claude_cli import ClaudeError

MODEL = "claude-sonnet-5-5"
_SERVICE = "session-monitor-anthropic"  # Windows Credential Manager'dagi nomi


class ClaudeApi(ChatAnthropic):
    def with_structured_output(self, schema: type[BaseModel], **kwargs: Any) -> Runnable:  # type: ignore[override]
        # Standart usul modelni vositaga majburlaydi (tool_choice), yangi modellar buni 400 bilan rad etadi
        return super().with_structured_output(schema, method="json_schema")


def api_model(model: str = MODEL) -> ClaudeApi:
    key = keyring.get_password(_SERVICE, "api_key")
    if not key:
        raise ClaudeError("Anthropic API kaliti kiritilmagan. AI sozlamalaridan kiriting.")
    return ClaudeApi(model=model, api_key=key, max_tokens=16_000, timeout=180)


def save_key(key: str) -> None:
    if not key:
        raise ClaudeError("Kalit kiritilmadi.")
    anthropic.Anthropic(api_key=key, timeout=20).models.list(limit=1)  # bepul so'rov
    keyring.set_password(_SERVICE, "api_key", key)


def forget_key() -> None:
    if keyring.get_password(_SERVICE, "api_key"):
        keyring.delete_password(_SERVICE, "api_key")


def readable(error: anthropic.AnthropicError) -> str:
    """API xatosini foydalanuvchi tushunadigan gapga aylantiradi."""
    match error:
        case anthropic.AuthenticationError():
            return "Anthropic bu kalitni qabul qilmadi. Kalit to'liq nusxalanganini tekshiring."
        case anthropic.PermissionDeniedError():
            return "Bu kalitga kerakli modeldan foydalanish ruxsati berilmagan."
        case anthropic.RateLimitError():
            return "Anthropic API limiti tugadi. Birozdan keyin qayta urinib ko'ring."
        case anthropic.APIConnectionError():
            return "Anthropic bilan bog'lanib bo'lmadi. Internetni tekshiring."
        case anthropic.BadRequestError() if "credit balance" in str(error):
            return "Anthropic hisobingizda mablag' yetarli emas."
        case _:
            return f"Anthropic API xatosi: {str(error)[:200]}"
