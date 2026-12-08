-- ===== Тайный Санта | Дед Мороз онлайн (08.12.2026) =====
-- Таблицы с приставкой ts_ в проекте Supabase «Золотые номера».
-- Все записи только через Edge Function ts (ключ service_role). У anon доступа нет.

create table if not exists public.ts_users (
  tg          bigint primary key,
  name        text not null default 'Участник',
  username    text,
  can_dm      boolean not null default false,
  src         text,
  created_at  timestamptz not null default now(),
  seen_at     timestamptz not null default now()
);

create table if not exists public.ts_games (
  id          bigserial primary key,
  code        text not null unique check (code ~ '^[a-z0-9]{8}$'),
  owner       bigint not null references public.ts_users(tg),
  title       text not null check (char_length(title) between 1 and 60),
  budget      text check (budget is null or char_length(budget) <= 40),
  xdate       date,
  status      text not null default 'open' check (status in ('open', 'drawn')),
  created_at  timestamptz not null default now(),
  drawn_at    timestamptz
);
create index if not exists ts_games_owner on public.ts_games (owner);

create table if not exists public.ts_members (
  game_id     bigint not null references public.ts_games(id) on delete cascade,
  tg          bigint not null references public.ts_users(tg),
  wish        text not null default '' check (char_length(wish) <= 600),
  gives_to    bigint,
  joined_at   timestamptz not null default now(),
  primary key (game_id, tg)
);
create index if not exists ts_members_tg on public.ts_members (tg);

-- переписка Санты (giver) и его получателя: q — вопрос Санты, a — ответ получателя
create table if not exists public.ts_msgs (
  id          bigserial primary key,
  game_id     bigint not null references public.ts_games(id) on delete cascade,
  giver       bigint not null,
  kind        text not null check (kind in ('q', 'a')),
  body        text not null check (char_length(body) between 1 and 400),
  author      bigint not null,
  created_at  timestamptz not null default now()
);
create index if not exists ts_msgs_game on public.ts_msgs (game_id, giver, id);
create index if not exists ts_msgs_author on public.ts_msgs (author, created_at);

alter table public.ts_users   enable row level security;
alter table public.ts_games   enable row level security;
alter table public.ts_members enable row level security;
alter table public.ts_msgs    enable row level security;
revoke all on public.ts_users, public.ts_games, public.ts_members, public.ts_msgs from anon, authenticated;
grant all on public.ts_users, public.ts_games, public.ts_members, public.ts_msgs to service_role;
grant usage, select on sequence public.ts_games_id_seq, public.ts_msgs_id_seq to service_role;

-- ---------- служебное ----------
create or replace function public.ts_err(e text) returns jsonb language sql immutable as $$ select jsonb_build_object('error', e) $$;

create or replace function public.ts_touch(p_tg bigint, p_name text, p_username text, p_src text)
returns void language sql security definer set search_path = public as $$
  insert into ts_users (tg, name, username, src)
  values (p_tg, coalesce(nullif(left(p_name, 30), ''), 'Участник'), p_username, nullif(left(p_src, 20), ''))
  on conflict (tg) do update set name = excluded.name, username = excluded.username, seen_at = now();
$$;

create or replace function public.ts_set_dm(p_tg bigint, p_ok boolean)
returns void language sql security definer set search_path = public as $$
  update ts_users set can_dm = p_ok where tg = p_tg;
$$;

-- ---------- создать игру ----------
create or replace function public.ts_create(p_tg bigint, p_title text, p_budget text, p_date date, p_wish text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c text; gid bigint; n int;
begin
  select count(*) into n from ts_games where owner = p_tg and created_at > now() - interval '1 day';
  if n >= 10 then return ts_err('too_many'); end if;
  if coalesce(btrim(p_title), '') = '' then return ts_err('no_title'); end if;
  loop
    c := array_to_string(array(select substr('abcdefghjkmnpqrstuvwxyz23456789', 1 + floor(random() * 31)::int, 1) from generate_series(1, 8)), '');
    exit when not exists (select 1 from ts_games where code = c);
  end loop;
  insert into ts_games (code, owner, title, budget, xdate)
  values (c, p_tg, left(btrim(p_title), 60), nullif(left(btrim(coalesce(p_budget, '')), 40), ''), p_date)
  returning id into gid;
  insert into ts_members (game_id, tg, wish) values (gid, p_tg, left(coalesce(p_wish, ''), 600));
  return jsonb_build_object('code', c);
end $$;

-- ---------- вступить / выйти / убрать / удалить ----------
create or replace function public.ts_join(p_tg bigint, p_code text, p_wish text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; n int;
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if exists (select 1 from ts_members where game_id = g.id and tg = p_tg) then
    update ts_members set wish = left(coalesce(p_wish, ''), 600) where game_id = g.id and tg = p_tg and p_wish is not null;
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  if g.status <> 'open' then return ts_err('drawn'); end if;
  select count(*) into n from ts_members where game_id = g.id;
  if n >= 100 then return ts_err('full'); end if;
  insert into ts_members (game_id, tg, wish) values (g.id, p_tg, left(coalesce(p_wish, ''), 600));
  return jsonb_build_object('ok', true, 'owner', g.owner, 'count', n + 1, 'title', g.title);
end $$;

create or replace function public.ts_wish(p_tg bigint, p_code text, p_wish text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; santa bigint;
begin
  select * into g from ts_games where code = p_code;
  if not found then return ts_err('not_found'); end if;
  update ts_members set wish = left(coalesce(p_wish, ''), 600) where game_id = g.id and tg = p_tg;
  if not found then return ts_err('not_member'); end if;
  select tg into santa from ts_members where game_id = g.id and gives_to = p_tg;
  return jsonb_build_object('ok', true, 'santa', santa, 'title', g.title, 'drawn', g.status = 'drawn');
end $$;

create or replace function public.ts_leave(p_tg bigint, p_code text, p_who bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; who bigint := coalesce(p_who, p_tg);
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if g.status <> 'open' then return ts_err('drawn'); end if;
  if who <> p_tg and g.owner <> p_tg then return ts_err('not_owner'); end if;
  if who = g.owner then return ts_err('owner_cant_leave'); end if;
  delete from ts_members where game_id = g.id and tg = who;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ts_delete(p_tg bigint, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games;
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if g.owner <> p_tg then return ts_err('not_owner'); end if;
  delete from ts_games where id = g.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ts_edit(p_tg bigint, p_code text, p_title text, p_budget text, p_date date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games;
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if g.owner <> p_tg then return ts_err('not_owner'); end if;
  if coalesce(btrim(p_title), '') = '' then return ts_err('no_title'); end if;
  update ts_games set title = left(btrim(p_title), 60), budget = nullif(left(btrim(coalesce(p_budget, '')), 40), ''), xdate = p_date where id = g.id;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- жеребьёвка: случайный порядок, каждый дарит следующему (один круг, без пар «друг другу») ----------
create or replace function public.ts_draw(p_tg bigint, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; ids bigint[]; n int; i int;
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if g.owner <> p_tg then return ts_err('not_owner'); end if;
  if g.status <> 'open' then return ts_err('drawn'); end if;
  select array_agg(tg order by random()) into ids from ts_members where game_id = g.id;
  n := coalesce(array_length(ids, 1), 0);
  if n < 3 then return ts_err('few'); end if;
  for i in 1..n loop
    update ts_members set gives_to = ids[case when i = n then 1 else i + 1 end] where game_id = g.id and tg = ids[i];
  end loop;
  update ts_games set status = 'drawn', drawn_at = now() where id = g.id;
  return jsonb_build_object('ok', true, 'title', g.title, 'pairs', (
    select jsonb_agg(jsonb_build_object('tg', m.tg, 'dm', u.can_dm, 'to', r.name))
    from ts_members m join ts_users u on u.tg = m.tg join ts_users r on r.tg = m.gives_to
    where m.game_id = g.id));
end $$;

-- ---------- анонимная переписка ----------
-- p_kind 'q': Санта пишет получателю; 'a': получатель отвечает своему Санте
create or replace function public.ts_say(p_tg bigint, p_code text, p_kind text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; giver bigint; dest bigint; n int;
begin
  if coalesce(btrim(p_body), '') = '' then return ts_err('empty'); end if;
  select * into g from ts_games where code = p_code;
  if not found then return ts_err('not_found'); end if;
  if g.status <> 'drawn' then return ts_err('not_drawn'); end if;
  select count(*) into n from ts_msgs where author = p_tg and created_at > now() - interval '1 day';
  if n >= 40 then return ts_err('limit'); end if;
  if p_kind = 'q' then
    select tg, gives_to into giver, dest from ts_members where game_id = g.id and tg = p_tg;
  elsif p_kind = 'a' then
    select tg into giver from ts_members where game_id = g.id and gives_to = p_tg;
    dest := giver;
  else return ts_err('bad_kind'); end if;
  if giver is null or dest is null then return ts_err('not_member'); end if;
  insert into ts_msgs (game_id, giver, kind, body, author) values (g.id, giver, p_kind, left(btrim(p_body), 400), p_tg);
  return jsonb_build_object('ok', true, 'dest', dest, 'dm', (select can_dm from ts_users where tg = dest), 'title', g.title);
end $$;

-- ---------- просмотр ----------
create or replace function public.ts_my(p_tg bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'code', g.code, 'title', g.title, 'status', g.status, 'xdate', g.xdate, 'owner', g.owner = p_tg,
    'count', (select count(*) from ts_members x where x.game_id = g.id)) order by g.created_at desc), '[]'::jsonb)
  from ts_members m join ts_games g on g.id = m.game_id where m.tg = p_tg;
$$;

create or replace function public.ts_game(p_tg bigint, p_code text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare g ts_games; me ts_members; santa bigint; res jsonb;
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
  if g.status = 'drawn' then
    select tg into santa from ts_members where game_id = g.id and gives_to = p_tg;
    res := res || jsonb_build_object(
      'target', (select jsonb_build_object('name', u.name, 'username', u.username, 'wish', m.wish)
                 from ts_members m join ts_users u on u.tg = m.tg where m.game_id = g.id and m.tg = me.gives_to),
      'to_target', (select coalesce(jsonb_agg(jsonb_build_object('k', kind, 'b', body, 't', created_at) order by id), '[]'::jsonb)
                    from ts_msgs where game_id = g.id and giver = p_tg),
      'from_santa', (select coalesce(jsonb_agg(jsonb_build_object('k', kind, 'b', body, 't', created_at) order by id), '[]'::jsonb)
                     from ts_msgs where game_id = g.id and giver = santa));
  end if;
  return res;
end $$;

-- отчёт для владельца (SQL Editor): select * from ts_report;
create or replace view public.ts_report as
select (select count(*) from ts_users) as users,
       (select count(*) from ts_users where created_at > now() - interval '1 day') as users_24h,
       (select count(*) from ts_games) as games,
       (select count(*) from ts_games where status = 'drawn') as drawn,
       (select count(*) from ts_members) as members,
       (select round(avg(c), 1) from (select count(*) c from ts_members group by game_id) z) as avg_size;
revoke all on public.ts_report from anon, authenticated;

create or replace view public.ts_report_src as
select coalesce(src, '-') as src, count(*) as users from public.ts_users group by 1 order by 2 desc;
revoke all on public.ts_report_src from anon, authenticated;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'ts\_%' loop
    execute 'revoke all on function ' || f || ' from public, anon, authenticated';
    execute 'grant execute on function ' || f || ' to service_role';
  end loop;
end $$;
