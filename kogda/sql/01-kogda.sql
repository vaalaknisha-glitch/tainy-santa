-- ===== «когда?» (10.12.2026) =====
-- Таблицы kd_ в проекте Supabase «Золотые номера». Пишет только Edge Function kd (service_role).
-- Кто нажал, НЕ хранится: вместо Telegram id — необратимая метка HMAC(секрет, id).

create table if not exists public.kd_taps (
  h   text primary key check (char_length(h) = 64),
  n   bigserial unique,
  at  timestamptz not null default now()
);
create table if not exists public.kd_dons (
  id     bigserial primary key,
  stars  int not null check (stars > 0),
  at     timestamptz not null default now()
);
alter table public.kd_taps enable row level security;
alter table public.kd_dons enable row level security;
revoke all on public.kd_taps, public.kd_dons from anon, authenticated;
grant all on public.kd_taps, public.kd_dons to service_role;
grant usage, select on sequence public.kd_taps_n_seq, public.kd_dons_id_seq to service_role;

-- состояние: сколько точек и какая моя (0 — ещё не нажимал)
create or replace function public.kd_state(p_h text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'total', (select count(*) from kd_taps),
    'me', coalesce((select n from kd_taps where h = p_h), 0),
    'last', coalesce((select max(n) from kd_taps), 0));
$$;

-- нажатие: один раз на человека
create or replace function public.kd_tap(p_h text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_rc int := 0;
begin
  insert into kd_taps(h) values (p_h) on conflict (h) do nothing;
  get diagnostics v_rc = row_count;
  return kd_state(p_h) || jsonb_build_object('new', v_rc > 0);
end $$;

create or replace function public.kd_don(p_stars int)
returns void language sql security definer set search_path = public as $$
  insert into kd_dons(stars) values (p_stars);
$$;

-- отчёт для Ивана: select * from kd_report;
create or replace view public.kd_report as
select (select count(*) from kd_taps) as dots,
       (select count(*) from kd_taps where at >= date_trunc('day', now() at time zone 'Europe/Moscow') at time zone 'Europe/Moscow') as dots_today,
       (select coalesce(sum(stars), 0) from kd_dons) as stars,
       (select count(*) from kd_dons) as donations;
revoke all on public.kd_report from anon, authenticated;

revoke all on function public.kd_state(text), public.kd_tap(text), public.kd_don(int) from public, anon, authenticated;
grant execute on function public.kd_state(text), public.kd_tap(text), public.kd_don(int) to service_role;
