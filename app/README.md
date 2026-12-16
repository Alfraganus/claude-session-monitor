# Sessiya monitori (Windows ilovasi)

Claude Code sessiyalarini jonli ko'rsatadigan Flutter ilovasi. Ishlashi uchun Node.js kerak emas.

O'rnatish: [Releases](https://github.com/Alfraganus/claude-session-monitor/releases) dagi `SessiyaMonitori-Setup-*-x64.exe`.
Administrator huquqi kerak emas. O'chirish: Windows sozlamalari, "Installed apps".

## Yangi versiya chiqarish

1. `pubspec.yaml` dagi `version` ni oshiring, commit va push qiling (`main`).
2. `.\installer\build_installer.ps1 -Publish` - test, yig'ish va GitHub Releases'ga chiqarish. Inno Setup 6, Python 3.12+ va `gh` kerak.

O'rnatilgan ilova ochilganda va har 6 soatda yangi relizni tekshiradi, fonda yuklab oladi va SHA-256 ni solishtiradi.
Keyin "Yangilash" tugmasi chiqadi. Bosilmasa, ilova yopilganda o'rnatiladi.

Faqat installer yig'ish: `.\installer\build_installer.ps1`, natija `installer/Output/` da.

Test: `flutter test`.

- `lib/data/` - `~/.claude` ichidagi yozuvlarni o'qish (alohida isolate'da) va holatni aniqlash.
- `lib/ui/` - interfeys. Ranglar `theme.dart` da.
- Klaviatura: yuqoriga/pastga - sessiya tanlash, Ctrl+F - qidiruv, Esc - tozalash yoki orqaga.
- Oxirgi 7 kun ko'rinadi, o'zgartirish: `MONITOR_DAYS=30` muhit o'zgaruvchisi.

AI yordamchi (ixtiyoriy, boshida o'chiq): sessiyaga xulosa yozadi, ish rostdan tugaganmi, tekshiradi va eski suhbatlar
bo'yicha savolga javob beradi. "AI xulosa" birinchi bosilganda qaysi hisobdan ishlashini so'raydi: kompyuterdagi
Claude Code yoki Anthropic API kaliti. Faqat so'ralganda ishlaydi, shunda suhbat matni Anthropic'ga yuboriladi.
Kodi [`ai/`](../ai/README.md) da, o'rnatuvchiga tayyor dastur bo'lib qo'shiladi. Manba kodidan ishga tushirish:

```powershell
flutter run -d windows "--dart-define=AI_DIR=$(Resolve-Path ..\ai)"
```

Holatlar:

- **Sizni kutyapti** - Claude savol bergan, javobi savol bilan tugagan yoki xato bilan to'xtagan.
- **Jarayonda** - hozir ishlayapti.
- **Chala qolgan** - to'xtatilgan yoki javobsiz uzilgan.
- **Javob tayyor** - Claude javob bergan, lekin ish tugagani noma'lum.
- **Yakunlanganlar** - siz "Yakunlandi" deb belgilagansiz. Yangi topshiriq berilsa, belgi o'zi bekor bo'ladi.
  Belgilar `%USERPROFILE%\.claude-session-monitor.json` faylida saqlanadi.
