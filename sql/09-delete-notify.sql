-- 09: при удалении игры возвращаем участников (кроме организатора) с can_dm, чтобы бот им написал.
create or replace function public.ts_delete(p_tg bigint, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g ts_games; who jsonb;
begin
  select * into g from ts_games where code = p_code for update;
  if not found then return ts_err('not_found'); end if;
  if g.owner <> p_tg then return ts_err('not_owner'); end if;
  select coalesce(jsonb_agg(m.tg), '[]'::jsonb) into who
    from ts_members m join ts_users u on u.tg = m.tg where m.game_id = g.id and m.tg <> g.owner and u.can_dm;
  delete from ts_games where id = g.id;
  return jsonb_build_object('ok', true, 'title', g.title, 'to', who,
    'owner', (select name from ts_users where tg = g.owner));
end $$;
revoke all on function public.ts_delete(bigint, text) from public, anon, authenticated;
grant execute on function public.ts_delete(bigint, text) to service_role;
