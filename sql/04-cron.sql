-- ===== Тайный Санта: ежедневный запуск рассылок (10:00 МСК = 07:00 UTC) =====
-- Нужны расширения pg_cron и pg_net (в Supabase есть на Free). Повторный запуск пересоздаёт задачу.
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.unschedule(jobid) from cron.job where jobname = 'ts-daily';
select cron.schedule('ts-daily', '0 7 * * *',
  $$ select net.http_get(url := 'https://lokrgzsjmexsvesjfjud.supabase.co/functions/v1/ts/cron', timeout_milliseconds := 60000) $$);
select jobid, jobname, schedule from cron.job where jobname = 'ts-daily';
