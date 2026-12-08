-- ===== Тайный Санта: жалобы и блок анонимной переписки (08.12.2026) =====
-- Переписка пары (giver → его получатель) закрывается, если любая сторона пожаловалась.
-- Просмотр жалоб вручную: select * from ts_reports_view;
create table if not exists public.ts_reports (
  id          bigserial primary key,
  game_id     bigint not null references public.ts_games(id) on delete cascade,
  giver       bigint not null,
  by_tg       bigint not null,
  created_at  timestamptz not null default now(),
  unique (game_id, giver, by_tg)
);
alter table public.ts_reports enable row level security;
revoke all on public.ts_reports from anon, authenticated;
grant all on public.ts_reports to service_role;
grant usage, select on sequence public.ts_reports_id_seq to service_role;

-- p_kind 'q': я Санта и жалуюсь на ответы получателя; 'a': я получатель и жалуюсь на вопросы своего Санты
create or replace function public.ts_report_pair(p_tg bigint, p_code text, p_kind text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; giver bigint;
begin
  select * into g from ts_games where code = p_code;
  if not found then return ts_err('not_found'); end if;
  if p_kind = 'q' then select tg into giver from ts_members where game_id = g.id and tg = p_tg and gives_to is not null;
  elsif p_kind = 'a' then select tg into giver from ts_members where game_id = g.id and gives_to = p_tg;
  else return ts_err('bad_kind'); end if;
  if giver is null then return ts_err('not_member'); end if;
  insert into ts_reports (game_id, giver, by_tg) values (g.id, giver, p_tg) on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ts_say(p_tg bigint, p_code text, p_kind text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; giver bigint; dest bigint; n int; gv bigint;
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
  gv := giver;
  if exists (select 1 from ts_reports r where r.game_id = g.id and r.giver = gv) then return ts_err('blocked'); end if;
  insert into ts_msgs (game_id, giver, kind, body, author) values (g.id, giver, p_kind, left(btrim(p_body), 400), p_tg);
  return jsonb_build_object('ok', true, 'dest', dest, 'dm', (select can_dm from ts_users where tg = dest), 'title', g.title);
end $$;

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
                     from ts_msgs where game_id = g.id and giver = santa),
      'closed_target', exists (select 1 from ts_reports r where r.game_id = g.id and r.giver = p_tg),
      'closed_santa', exists (select 1 from ts_reports r where r.game_id = g.id and r.giver = santa));
  end if;
  return res;
end $$;

create or replace view public.ts_reports_view as
select r.created_at, g.code, g.title, r.giver, r.by_tg,
       (select string_agg(kind || ': ' || body, E'\n' order by id) from public.ts_msgs m where m.game_id = r.game_id and m.giver = r.giver) as dialog
from public.ts_reports r join public.ts_games g on g.id = r.game_id order by r.created_at desc;
revoke all on public.ts_reports_view from anon, authenticated;

revoke all on function public.ts_report_pair(bigint, text, text), public.ts_say(bigint, text, text, text), public.ts_game(bigint, text) from public, anon, authenticated;
grant execute on function public.ts_report_pair(bigint, text, text), public.ts_say(bigint, text, text, text), public.ts_game(bigint, text) to service_role;
