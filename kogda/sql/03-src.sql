-- ===== «когда?» 03: метки источников ?startapp=s_<площадка> (10.12.2026) =====
-- Хранится только метка площадки, без tg id.
alter table public.kd_taps add column if not exists src text;
create table if not exists public.kd_opens (
  d    date not null default (now() at time zone 'Europe/Moscow')::date,
  src  text not null default '',
  n    int  not null default 0,
  primary key (d, src)
);
alter table public.kd_opens enable row level security;
revoke all on public.kd_opens from anon, authenticated;
grant all on public.kd_opens to service_role;

create or replace function public.kd_open(p_src text)
returns void language sql security definer set search_path = public as $$
  insert into kd_opens(src, n) values (coalesce(p_src, ''), 1)
  on conflict (d, src) do update set n = kd_opens.n + 1;
$$;

create or replace function public.kd_tap2(p_h text, p_src text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_rc int := 0;
begin
  insert into kd_taps(h, src) values (p_h, nullif(p_src, '')) on conflict (h) do nothing;
  get diagnostics v_rc = row_count;
  return kd_state(p_h) || jsonb_build_object('new', v_rc > 0);
end $$;

-- отчёт по площадкам: select * from kd_report_src;
create or replace view public.kd_report_src as
select coalesce(nullif(o.src, ''), '(без метки)') as src, o.opens, coalesce(t.taps, 0) as taps
from (select src, sum(n) as opens from kd_opens group by src) o
left join (select coalesce(src, '') as src, count(*) as taps from kd_taps where not seed group by 1) t on t.src = o.src
order by o.opens desc;
revoke all on public.kd_report_src from anon, authenticated;

revoke all on function public.kd_open(text), public.kd_tap2(text, text) from public, anon, authenticated;
grant execute on function public.kd_open(text), public.kd_tap2(text, text) to service_role;
