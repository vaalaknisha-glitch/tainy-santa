# Тайный Санта | Дед Мороз онлайн

Telegram Mini App: жеребьёвка подарков для чатов друзей, коллег, класса, семьи. Бот: [@tainy_santa_igra_bot](https://t.me/tainy_santa_igra_bot).

- `index.html` — приложение (GitHub Pages), без сборки.
- `supabase/functions/ts/index.ts` — Edge Function `ts` (Verify JWT: OFF), секрет `TS_BOT_TOKEN`. Маршруты: `POST /ts` (приложение), `/ts/hook` (вебхук), `/ts/setup` (вебхук, описание, кнопка меню), `/ts/avatar` (аватар бота).
- `sql/01-schema.sql` — таблицы `ts_*` (Supabase, проект «Золотые номера»). Отчёт: `select * from ts_report;`, источники: `select * from ts_report_src;`.
- Ссылка на игру: `https://t.me/tainy_santa_igra_bot?startapp=g_<код>`; метки источников: `?startapp=s_<площадка>`.
- При каждом релизе менять вместе `BUILD` в `index.html` и `version.txt`.
