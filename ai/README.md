# AI qismi

Ikki ish qiladi:

- sessiya suhbatiga xulosa yozadi (nima so'ralgan, bajarilgan, qolgan) va ish rostdan tugaganmi, tekshiradi;
- hamma eski suhbatlar bo'yicha savolga javob beradi va qaysi sessiyadan olganini ko'rsatadi.

Ikki yo'l bor:

- `--source claude` (standart): `claude -p` orqali. Kompyuteringizdagi Claude Code'ga qaysi hisob bilan kirgan bo'lsangiz,
  o'sha ishlatiladi va sarf shu obuna limitidan ketadi.
- `--source api`: Anthropic API kaliti orqali, Claude Code kerak emas. Kalit Windows Credential Manager'da saqlanadi.

Har tekshiruvga 2 ta, xato topilsa 4 ta chaqiruv ketadi.

```mermaid
flowchart LR
  write[xulosa yozish] --> check[suhbat bilan solishtirish]
  check -- "xato bor, bir marta" --> write
  check -- "tugagan" --> confirm[sizdan tasdiq kutish]
  check -- "tugamagan" --> oxiri
  confirm --> oxiri
```

Savol-javob (`ask.py`): savol qidiruv so'zlariga aylantiriladi, lokal indeksdan 20 tagacha bo'lak topiladi (eng mos sessiyalarning yakuni ham), javob shulardan
yoziladi. Topilmasa, boshqa so'zlar bilan yana bir marta qidiriladi. Odatda 2 ta chaqiruv.

Manba kodidan o'rnatish (Python 3.12+):

```powershell
python -m venv .venv
.venv\Scripts\python -m pip install -e ".[dev]"
```

Buyruqlar `session_ai/__main__.py` boshida yozilgan. Test: `.venv\Scripts\python -m pytest`.

- `claude_cli.py` - LangChain modeli (`BaseChatModel`), ichida `claude -p`. Vositalar, pluginlar va sozlamalar o'chiq,
  suhbat diskka yozilmaydi.
- `claude_api.py` - API kalit varianti (`langchain-anthropic`).
- `summary.py` - promptlar va javob tuzilishi.
- `graph.py` - LangGraph grafi. Holati `%USERPROFILE%\.claude-session-monitor-ai.db` da saqlanadi: xulosa, hukm va
  sizning javobingiz. Suhbatning o'zi yozilmaydi.
- `transcript.py` - suhbat faylini matnga aylantirish.
- `index.py` - hamma suhbatlar bo'yicha qidiruv (SQLite FTS5), `%USERPROFILE%\.claude-session-monitor-index.db`. Bu faylda
  suhbatlar matni bor. Claude Code o'chirgan suhbat indeksdan ham o'chadi, faylni o'chirsangiz, qaytadan quriladi.
- `evaluate.py` - hukm aniqligini o'lchash.
- `observe.py` - LangSmith kuzatuvi.

## Aniqlikni o'lchash

Ilovada "Ha, yakunlandi" / "Yo'q, hali bor" deb bergan javoblaringiz namuna bo'ladi. Promptni o'zgartirgach:

```powershell
.venv\Scripts\python -m session_ai eval
```

Har bir namuna qayta tekshiriladi (Claude limitidan yechiladi) va "Aniqlik: 18/20 (90%)" kabi natija chiqadi.

## LangSmith (ixtiyoriy, boshida o'chiq)

```powershell
.venv\Scripts\python -m session_ai langsmith on
```

Kalitni so'raydi va Windows Credential Manager'da saqlaydi. O'chirish: `langsmith off`. AQSh va Yevropa hududini o'zi aniqlaydi.

Yuboriladi: sessiya id'si, hukm (tugagan yoki yo'q), xatolar soni, vaqt, token soni, model nomi, xato turi va sizning
ha/yo'q javobingiz. Suhbat, savol va javoblar, xulosa, hukm sababi, fayl nomlari va git ma'lumotlari yuborilmaydi: `observe.py` faqat ruxsat
ro'yxatidagi maydonlarni o'tkazadi, `tests/test_langsmith.py` buni soxta serverga kelgan so'rovlardan tekshiradi.
