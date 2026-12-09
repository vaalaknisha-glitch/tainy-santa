-- 08: напоминание организатору провести жеребьёвку (игра не тянется, а дата обмена близко).
-- Решение Ивана 09.12: через сутки после 3-го участника, не чаще раза в день. Максимум 3 DM:
-- 1) через 24 ч после 3-го участника; 2) за 0–7 дней до обмена (без даты: через 3 дня после 1-го); 3) за 0–2 дня.
-- Только игры в наборе, 3+ участника, организатор разрешил боту писать.
create or replace function public.third_join(p_game bigint) returns timestamptz language sql stable set search_path = public as $$
  select joined_at from ts_members where game_id = p_game order by joined_at offset 2 limit 1 $$;
revoke all on function public.third_join(bigint) from public, anon, authenticated;
grant execute on function public.third_join(bigint) to service_role;
alter table public.ts_games add column if not exists drem_n int not null default 0;
alter table public.ts_games add column if not exists drem_at timestamptz;

create or replace function public.ts_due()
returns jsonb language plpgsql security definer set search_path = public as $$
declare rem jsonb; gss jsonb; drw jsonb; t date := ts_today();
begin
  with x as (
    update ts_games set rem_at = now()
     where status = 'drawn' and rem_at is null and xdate between t + 1 and t + 2 and drawn_at < now() - interval '6 hours'
    returning id, code, title, xdate)
  select coalesce(jsonb_agg(jsonb_build_object('code', x.code, 'title', x.title, 'days', x.xdate - t,
           'to', (select coalesce(jsonb_agg(m.tg), '[]'::jsonb) from ts_members m join ts_users u on u.tg = m.tg where m.game_id = x.id and u.can_dm))), '[]'::jsonb)
    into rem from x;
  with x as (
    update ts_games set guess_at = now()
     where status = 'drawn' and guess_at is null and xdate is not null and xdate < t and xdate >= t - 7
    returning id, code, title)
  select coalesce(jsonb_agg(jsonb_build_object('code', x.code, 'title', x.title,
           'to', (select coalesce(jsonb_agg(m.tg), '[]'::jsonb) from ts_members m join ts_users u on u.tg = m.tg
                  where m.game_id = x.id and u.can_dm and not exists (select 1 from ts_guess q where q.game_id = x.id and q.tg = m.tg)))), '[]'::jsonb)
    into gss from x;
  with x as (
    update ts_games g set drem_n = g.drem_n + 1, drem_at = now()
     where g.status = 'open'
       and (select count(*) from ts_members m where m.game_id = g.id) >= 3
       and exists (select 1 from ts_users u where u.tg = g.owner and u.can_dm)
       and ( (g.drem_n = 0 and (third_join(g.id) < now() - interval '24 hours'
                                or (g.xdate - t <= 2 and third_join(g.id) < now() - interval '2 hours')))
          or (g.drem_n = 1 and g.drem_at < now() - interval '20 hours'
              and ((g.xdate - t between 0 and 7) or (g.xdate is null and g.drem_at < now() - interval '3 days')))
          or (g.drem_n = 2 and g.drem_at < now() - interval '20 hours' and g.xdate - t between 0 and 2) )
    returning g.id, g.code, g.title, g.owner, g.xdate, g.drem_n)
  select coalesce(jsonb_agg(jsonb_build_object('code', x.code, 'title', x.title, 'owner', x.owner, 'stage', x.drem_n,
           'days', x.xdate - t, 'stage', x.drem_n, 'n', (select count(*) from ts_members m where m.game_id = x.id))), '[]'::jsonb)
    into drw from x;
  return jsonb_build_object('rem', rem, 'guess', gss, 'draw', drw);
end $$;
revoke all on function public.ts_due() from public, anon, authenticated;
grant execute on function public.ts_due() to service_role;
