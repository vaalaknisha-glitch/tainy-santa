# когда?

Telegram Mini App: одно слово «когда?». Нажал — твоя точка улетает в общее небо (одна на человека). Цифр нет, только точки.

- Страница: `kogda/index.html` → https://vaalaknisha-glitch.github.io/tainy-santa/kogda/
- Сервер: `supabase/functions/kd/index.ts` (проект «Золотые номера», Verify JWT OFF, секрет `KD_BOT_TOKEN`)
- База: `kogda/sql/01-kogda.sql` (таблицы `kd_*`). Кто нажал — не хранится, только HMAC-метка.
- После деплоя: открыть `/functions/v1/kd/setup` и `/functions/v1/kd/avatar`.
- Отчёт: `select * from kd_report;`
- Демо в браузере: `kogda/?demo=900`
