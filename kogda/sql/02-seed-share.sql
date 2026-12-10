-- ===== «когда?» 02: стартовые точки и картинки для «поделиться» (10.12.2026) =====
-- Стартовые точки помечены seed = true и в отчёт kd_report не входят.
alter table public.kd_taps add column if not exists seed boolean not null default false;

insert into public.kd_taps(h, seed, at)
select md5(random()::text || g) || md5(random()::text || clock_timestamp()), true, now() - (g * interval '37 minutes')
from generate_series(1, 27) g
where (select count(*) from public.kd_taps where seed) = 0;

drop view if exists public.kd_report;
create view public.kd_report as
select (select count(*) from kd_taps where not seed) as dots,
       (select count(*) from kd_taps where not seed and at >= date_trunc('day', now() at time zone 'Europe/Moscow') at time zone 'Europe/Moscow') as dots_today,
       (select count(*) from kd_taps where seed) as seed_dots,
       (select coalesce(sum(stars), 0) from kd_dons) as stars,
       (select count(*) from kd_dons) as donations;
revoke all on public.kd_report from anon, authenticated;

-- публичная папка для картинок «поделиться» (пишет только функция kd)
insert into storage.buckets (id, name, public) values ('kd', 'kd', true) on conflict (id) do nothing;
