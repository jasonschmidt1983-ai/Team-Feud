-- Team Feud: phones follow the round (applied to Supabase as migration "team_feud_follow_round", 2026-12-16).
alter table public.tf_games add column if not exists cur_round text, add column if not exists cur_turn int;

-- Host publishes the round being played (round id from the questions list) and the team in play.
create or replace function public.tf_set_round(p_code text, p_secret text, p_round text, p_turn int)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if length(coalesce(p_round,'')) > 64 then raise exception 'bad round'; end if;
  update public.tf_games set cur_round = p_round, cur_turn = p_turn, updated_at = now()
   where code = p_code and secret_hash = public.tf_hash(p_secret);
  return found;
end $$;

-- Phones already poll this every 1.5 seconds; it now also carries the round and team in play.
create or replace function public.tf_faceoff_state(p_code text, p_token text default null)
returns json language sql stable security definer set search_path = '' as $$
  select case when g.code is null then json_build_object('rid', 0, 'active', false)
  when f.code is null then json_build_object('rid', 0, 'active', false, 'round', g.cur_round, 'turn', g.cur_turn)
  else json_build_object(
    'rid', f.rid, 'active', f.active, 'round', g.cur_round, 'turn', g.cur_turn,
    'go_ms', round(extract(epoch from (f.go_at - clock_timestamp())) * 1000),
    'picks', (select jsonb_agg(jsonb_build_object('name', x->>'name', 'team', (x->>'team')::int)) from jsonb_array_elements(f.picks) x),
    'picked', coalesce(p_token is not null and exists (select 1 from jsonb_array_elements(f.picks) x where x->>'token' = p_token), false),
    'order', (select coalesce(json_agg(json_build_object('name', x->>'name', 'team', (x->>'team')::int,
                 'ms', round(extract(epoch from (b.at - f.go_at)) * 1000)) order by b.at), '[]')
              from public.tf_buzzes b join jsonb_array_elements(f.picks) x on x->>'token' = b.token
              where b.code = f.code and b.rid = f.rid and b.at is not null),
    'mine', (select case when b.at is not null then 'buzzed' when b.early_at is not null then 'early' end
             from public.tf_buzzes b where b.code = f.code and b.rid = f.rid and b.token = p_token)
  ) end
  from (select 1) one
  left join public.tf_games g on g.code = upper(p_code)
  left join public.tf_faceoffs f on f.code = g.code
$$;

revoke all on function public.tf_set_round(text,text,text,int) from public;
grant execute on function public.tf_set_round(text,text,text,int) to anon, authenticated;
