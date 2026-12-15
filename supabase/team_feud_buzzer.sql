-- Team Feud buzzer face-off (applied to Supabase as migration "team_feud_buzzer", 2026-12-16).
-- Tables are only reachable through the tf_ functions below.
create table public.tf_faceoffs(
  code text primary key references public.tf_games(code) on delete cascade,
  rid int not null default 0,
  picks jsonb not null default '[]',      -- [{token,name,team}]
  go_at timestamptz,
  active boolean not null default false,
  updated_at timestamptz not null default now()
);
create table public.tf_buzzes(
  code text not null references public.tf_games(code) on delete cascade,
  rid int not null,
  token text not null,
  early_at timestamptz,
  at timestamptz,
  primary key(code, rid, token)
);
alter table public.tf_faceoffs enable row level security;
alter table public.tf_buzzes enable row level security;
revoke all on public.tf_faceoffs, public.tf_buzzes from anon, authenticated;

-- Host starts a face-off: one random player per team, buzzers open after a 3 second countdown.
create or replace function public.tf_faceoff_start(p_code text, p_secret text)
returns json language plpgsql security definer set search_path = '' as $$
declare g public.tf_games; v_picks jsonb; v_rid int; v_go timestamptz;
begin
  select * into g from public.tf_games where code = p_code and secret_hash = public.tf_hash(p_secret);
  if not found then raise exception 'not host'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('token', token, 'name', name, 'team', team) order by team), '[]')
    into v_picks
    from (select distinct on (team) token, name, team from public.tf_players
          where code = g.code order by team, random()) p;
  if jsonb_array_length(v_picks) < 2 then raise exception 'need players on two teams'; end if;
  v_go := clock_timestamp() + interval '3 seconds';
  insert into public.tf_faceoffs(code, rid, picks, go_at, active) values (g.code, 1, v_picks, v_go, true)
  on conflict (code) do update set rid = public.tf_faceoffs.rid + 1, picks = excluded.picks, go_at = excluded.go_at, active = true, updated_at = now()
  returning rid into v_rid;
  delete from public.tf_buzzes where code = g.code and rid < v_rid;
  return json_build_object('rid', v_rid, 'go_ms', round(extract(epoch from (v_go - clock_timestamp())) * 1000),
    'picks', (select jsonb_agg(jsonb_build_object('name', x->>'name', 'team', (x->>'team')::int)) from jsonb_array_elements(v_picks) x));
end $$;

create or replace function public.tf_faceoff_end(p_code text, p_secret text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  update public.tf_faceoffs f set active = false, updated_at = now()
   from public.tf_games g where g.code = f.code and f.code = p_code and g.secret_hash = public.tf_hash(p_secret);
  return found;
end $$;

-- Anyone with the code sees who is in the face-off and who buzzed first (names only, never tokens).
-- With a player token it also says whether that player is picked and their own status.
create or replace function public.tf_faceoff_state(p_code text, p_token text default null)
returns json language sql stable security definer set search_path = '' as $$
  select case when f.code is null then json_build_object('rid', 0, 'active', false) else json_build_object(
    'rid', f.rid, 'active', f.active,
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
  from (select 1) one left join public.tf_faceoffs f on f.code = upper(p_code)
$$;

-- A picked player taps the buzzer. The server clock decides the order.
-- Tapping before the countdown ends locks that player out for 1 second.
create or replace function public.tf_buzz(p_code text, p_token text, p_rid int)
returns text language plpgsql security definer set search_path = '' as $$
declare f public.tf_faceoffs; b public.tf_buzzes; v_now timestamptz := clock_timestamp();
begin
  select * into f from public.tf_faceoffs where code = upper(p_code);
  if not found or not f.active or f.rid <> p_rid then return 'closed'; end if;
  if not exists (select 1 from jsonb_array_elements(f.picks) x where x->>'token' = p_token) then return 'not picked'; end if;
  select * into b from public.tf_buzzes where code = f.code and rid = f.rid and token = p_token;
  if found and b.at is not null then return 'buzzed'; end if;
  if v_now < f.go_at then
    insert into public.tf_buzzes(code, rid, token, early_at) values (f.code, f.rid, p_token, v_now)
    on conflict (code, rid, token) do update set early_at = v_now;
    return 'early';
  end if;
  if found and b.early_at is not null and v_now < b.early_at + interval '1 second' then return 'locked'; end if;
  insert into public.tf_buzzes(code, rid, token, at) values (f.code, f.rid, p_token, v_now)
  on conflict (code, rid, token) do update set at = v_now;
  return 'buzzed';
end $$;

revoke all on function public.tf_faceoff_start(text,text), public.tf_faceoff_end(text,text),
  public.tf_faceoff_state(text,text), public.tf_buzz(text,text,int) from public;
grant execute on function public.tf_faceoff_start(text,text), public.tf_faceoff_end(text,text),
  public.tf_faceoff_state(text,text), public.tf_buzz(text,text,int) to anon, authenticated;
