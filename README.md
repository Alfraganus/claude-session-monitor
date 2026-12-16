# Sessiya monitori

Claude Code sessiyalarini jonli ko'rsatadi: qaysi biri sizni kutyapti, qaysi biri ishlayapti, qaysi biri bo'sh.

**Windows ilovasi** [app/](app/) papkasida (Flutter). Quyidagilar brauzerda ochiladigan oldingi variant haqida.

Ishga tushirish: `monitor.cmd` ni ikki marta bosing yoki `node server.js`, keyin http://localhost:4317.
Faqat Node.js kerak, `npm install` shart emas. Test: `node --test`.

- Faqat o'qiydi, sessiyalarga hech narsa yubormaydi. Server faqat shu kompyuterdan ochiladi.
- Oxirgi 7 kundagi sessiyalar chiqadi. O'zgartirish: `MONITOR_DAYS=30`. Port: `PORT=5000`.
- Ruxsat so'rovi (permission prompt) kutayotgan sessiya "Ishlayapti"da qolishi mumkin: Claude Code buni suhbat yozuviga yozmaydi.
- Ma'lumot `~/.claude` ichidagi ichki fayllardan olinadi. Claude Code yangilanib format o'zgarsa, `sessions.js` ni moslash kerak bo'ladi.
