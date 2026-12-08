-- ===== Напоминание организатора «напиши желание» (op nudge), раз в сутки на игру (08.12.2026) =====
alter table public.ts_games add column if not exists nudge_at date;

create or replace function public.ts_nudge(p_tg bigint, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; n int; who jsonb;
begin
  select * into g from ts_games where code = p_code;
  if not found then return jsonb_build_object('error', 'not_found'); end if;
  if g.owner <> p_tg then return jsonb_build_object('error', 'not_owner'); end if;
  if g.nudge_at = ts_today() then return jsonb_build_object('error', 'nudged_today'); end if;
  select count(*), coalesce(jsonb_agg(m.tg) filter (where u.can_dm), '[]'::jsonb) into n, who
    from ts_members m join ts_users u on u.tg = m.tg
   where m.game_id = g.id and m.tg <> g.owner and btrim(m.wish) = '';
  if n = 0 then return jsonb_build_object('error', 'no_one'); end if;
  update ts_games set nudge_at = ts_today() where id = g.id;
  return jsonb_build_object('ok', true, 'title', g.title, 'n', n, 'to', who);
end $$;
revoke all on function public.ts_nudge(bigint, text) from public, anon, authenticated;
grant execute on function public.ts_nudge(bigint, text) to service_role;
