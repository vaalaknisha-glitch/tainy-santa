-- ===== Тайный Санта: исключения пар, напоминания, «Угадай своего Санту» (08.12.2026) =====
-- Применять после 01-schema.sql и 02-reports.sql. Повторный запуск безопасен.

alter table public.ts_games add column if not exists reveal  boolean not null default false; -- угадайка открыта организатором досрочно
alter table public.ts_games add column if not exists rem_at   timestamptz;                   -- напоминание «скоро обмен» отправлено
alter table public.ts_games add column if not exists guess_at timestamptz;                   -- приглашение в угадайку отправлено

-- пары, которые не должны дарить друг другу (в обе стороны), a < b
create table if not exists public.ts_excl (
  game_id bigint not null references public.ts_games(id) on delete cascade,
  a bigint not null, b bigint not null,
  primary key (game_id, a, b), check (a < b)
);
-- догадки «кто мой Санта»: одна попытка
create table if not exists public.ts_guess (
  game_id bigint not null references public.ts_games(id) on delete cascade,
  tg bigint not null, guess bigint not null,
  created_at timestamptz not null default now(),
  primary key (game_id, tg)
);
alter table public.ts_excl  enable row level security;
alter table public.ts_guess enable row level security;
revoke all on public.ts_excl, public.ts_guess from anon, authenticated;
grant all on public.ts_excl, public.ts_guess to service_role;

create or replace function public.ts_today() returns date language sql stable as $$ select (now() at time zone 'Europe/Moscow')::date $$;

-- угадайка открыта: организатор открыл досрочно или день обмена уже прошёл
-- (25.12: в сам день обмена не открываем, иначе Санту видно до вручения подарков)
create or replace function public.ts_guess_open(g ts_games) returns boolean language sql stable as $$
  select g.status = 'drawn' and (g.reveal or (g.xdate is not null and g.xdate < ts_today())) $$;

-- ---------- исключения ----------
create or replace function public.ts_excl_set(p_tg bigint, p_code text, p_a bigint, p_b bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; x bigint := least(p_a, p_b); y bigint := greatest(p_a, p_b);
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if g.owner <> p_tg then return ts_err('not_owner'); end if;
  if g.status <> 'open' then return ts_err('drawn'); end if;
  if not p_on then delete from ts_excl where game_id = g.id and a = x and b = y; return jsonb_build_object('ok', true); end if;
  if x = y then return ts_err('bad_pair'); end if;
  if (select count(*) from ts_members where game_id = g.id and tg in (x, y)) <> 2 then return ts_err('not_member'); end if;
  if (select count(*) from ts_excl where game_id = g.id) >= 50 then return ts_err('limit'); end if;
  insert into ts_excl (game_id, a, b) values (g.id, x, y) on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- жеребьёвка с учётом исключений: один круг, до 3000 попыток ----------
create or replace function public.ts_draw(p_tg bigint, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; ids bigint[]; n int; i int; tries int := 0; bad boolean;
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if g.owner <> p_tg then return ts_err('not_owner'); end if;
  if g.status <> 'open' then return ts_err('drawn'); end if;
  loop
    tries := tries + 1;
    select array_agg(tg order by random()) into ids from ts_members where game_id = g.id;
    n := coalesce(array_length(ids, 1), 0);
    if n < 3 then return ts_err('few'); end if;
    select exists (
      select 1 from generate_series(1, n) k join ts_excl e on e.game_id = g.id
       and e.a = least(ids[k], ids[case when k = n then 1 else k + 1 end])
       and e.b = greatest(ids[k], ids[case when k = n then 1 else k + 1 end])) into bad;
    exit when not bad;
    if tries >= 3000 then return ts_err('excl'); end if;
  end loop;
  for i in 1..n loop
    update ts_members set gives_to = ids[case when i = n then 1 else i + 1 end] where game_id = g.id and tg = ids[i];
  end loop;
  update ts_games set status = 'drawn', drawn_at = now() where id = g.id;
  return jsonb_build_object('ok', true, 'title', g.title, 'pairs', (
    select jsonb_agg(jsonb_build_object('tg', m.tg, 'dm', u.can_dm, 'to', r.name))
    from ts_members m join ts_users u on u.tg = m.tg join ts_users r on r.tg = m.gives_to
    where m.game_id = g.id));
end $$;

-- ---------- угадайка ----------
create or replace function public.ts_reveal(p_tg bigint, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games;
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if g.owner <> p_tg then return ts_err('not_owner'); end if;
  if g.status <> 'drawn' then return ts_err('not_drawn'); end if;
  update ts_games set reveal = true where id = g.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ts_guess_set(p_tg bigint, p_code text, p_guess bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games;
begin
  select * into g from ts_games where code = p_code;
  if not found then return ts_err('not_found'); end if;
  if not ts_guess_open(g) then return ts_err('guess_closed'); end if;
  if not exists (select 1 from ts_members where game_id = g.id and tg = p_tg) then return ts_err('not_member'); end if;
  if p_guess = p_tg or not exists (select 1 from ts_members where game_id = g.id and tg = p_guess) then return ts_err('bad_pair'); end if;
  insert into ts_guess (game_id, tg, guess) values (g.id, p_tg, p_guess) on conflict do nothing;
  if not found then return ts_err('guessed'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- состояние игры (дополнено исключениями и угадайкой) ----------
create or replace function public.ts_game(p_tg bigint, p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare g ts_games; me ts_members; santa bigint; res jsonb; gs ts_guess;
begin
  select * into g from ts_games where code = p_code;
  if not found then return ts_err('not_found'); end if;
  select * into me from ts_members where game_id = g.id and tg = p_tg;
  res := jsonb_build_object(
    'code', g.code, 'title', g.title, 'budget', g.budget, 'xdate', g.xdate, 'status', g.status,
    'is_owner', g.owner = p_tg, 'is_member', me.tg is not null,
    'owner_name', (select name from ts_users where tg = g.owner),
    'members', (select coalesce(jsonb_agg(jsonb_build_object('id', u.tg::text, 'name', u.name, 'wish', m.wish <> '', 'owner', u.tg = g.owner, 'me', u.tg = p_tg) order by m.joined_at), '[]'::jsonb)
                from ts_members m join ts_users u on u.tg = m.tg where m.game_id = g.id));
  if me.tg is null then return res; end if;
  res := res || jsonb_build_object('my_wish', me.wish);
  if g.owner = p_tg and g.status = 'open' then
    res := res || jsonb_build_object('excl', (select coalesce(jsonb_agg(jsonb_build_object('a', e.a::text, 'b', e.b::text)), '[]'::jsonb)
      from ts_excl e where e.game_id = g.id
       and exists (select 1 from ts_members m where m.game_id = g.id and m.tg = e.a)
       and exists (select 1 from ts_members m where m.game_id = g.id and m.tg = e.b)));
  end if;
  if g.status = 'drawn' then
    select tg into santa from ts_members where game_id = g.id and gives_to = p_tg;
    select * into gs from ts_guess where game_id = g.id and tg = p_tg;
    res := res || jsonb_build_object(
      'target', (select jsonb_build_object('name', u.name, 'username', u.username, 'wish', m.wish)
                 from ts_members m join ts_users u on u.tg = m.tg where m.game_id = g.id and m.tg = me.gives_to),
      'to_target', (select coalesce(jsonb_agg(jsonb_build_object('k', kind, 'b', body, 't', created_at) order by id), '[]'::jsonb)
                    from ts_msgs where game_id = g.id and giver = p_tg),
      'from_santa', (select coalesce(jsonb_agg(jsonb_build_object('k', kind, 'b', body, 't', created_at) order by id), '[]'::jsonb)
                     from ts_msgs where game_id = g.id and giver = santa),
      'closed_target', exists (select 1 from ts_reports r where r.game_id = g.id and r.giver = p_tg),
      'closed_santa', exists (select 1 from ts_reports r where r.game_id = g.id and r.giver = santa),
      'guess_open', ts_guess_open(g),
      'guess', case when gs.tg is null then null else jsonb_build_object(
          'mine', (select name from ts_users where tg = gs.guess),
          'santa', (select name from ts_users where tg = santa),
          'ok', gs.guess = santa) end,
      'guess_stats', (select jsonb_build_object('n', count(*), 'ok', count(*) filter (where q.guess = m.tg))
                      from ts_guess q join ts_members m on m.game_id = q.game_id and m.gives_to = q.tg where q.game_id = g.id));
  end if;
  return res;
end $$;

-- ---------- рассылки по расписанию (вызывает /ts/cron раз в день) ----------
-- rem: обмен через 1–2 дня; guess: день обмена прошёл, зовём угадывать. Каждую игру помечаем, чтобы не слать дважды.
create or replace function public.ts_due()
returns jsonb language plpgsql security definer set search_path = public as $$
declare rem jsonb; gss jsonb; t date := ts_today();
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
  return jsonb_build_object('rem', rem, 'guess', gss);
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('ts_today', 'ts_guess_open', 'ts_excl_set', 'ts_draw', 'ts_reveal', 'ts_guess_set', 'ts_game', 'ts_due') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
end $$;
