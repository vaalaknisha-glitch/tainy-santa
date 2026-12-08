-- ===== Отчёты: отделяем живые игры (2+ участника) от одиночных «зевак» (08.12.2026) =====
create or replace view public.ts_report as
select (select count(*) from ts_users) as users,
       (select count(*) from ts_users where created_at > now() - interval '1 day') as users_24h,
       (select count(*) from ts_games) as games,
       (select count(*) from ts_games where status = 'drawn') as drawn,
       (select count(*) from ts_members) as members,
       (select round(avg(c), 1) from (select count(*) c from ts_members group by game_id) z) as avg_size,
       (select count(*) from (select game_id from ts_members group by game_id having count(*) = 1) z) as games_solo,
       (select count(*) from (select game_id from ts_members group by game_id having count(*) >= 2) z) as games_2plus,
       (select count(*) from (select game_id from ts_members group by game_id having count(*) >= 3) z) as games_3plus,
       (select round(avg(c), 1) from (select count(*) c from ts_members group by game_id having count(*) >= 2) z) as avg_size_live;
revoke all on public.ts_report from anon, authenticated;

-- воронка по источнику: вошли → дали писать в личку → создали игру → в их игре есть второй участник → вступили в чужую
create or replace view public.ts_report_src as
select coalesce(u.src, '-') as src, count(*) as users,
       count(*) filter (where u.can_dm) as dm_ok,
       count(*) filter (where exists (select 1 from ts_games g where g.owner = u.tg)) as creators,
       count(*) filter (where exists (select 1 from ts_games g where g.owner = u.tg and (select count(*) from ts_members m where m.game_id = g.id) >= 2)) as creators_live,
       count(*) filter (where exists (select 1 from ts_members m join ts_games g on g.id = m.game_id where m.tg = u.tg and g.owner <> u.tg)) as joiners
from public.ts_users u group by 1 order by 2 desc;
revoke all on public.ts_report_src from anon, authenticated;
