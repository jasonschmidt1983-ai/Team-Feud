-- Team Feud database setup (applied to Supabase as migration "team_feud_setup").
-- Tables are only reachable through the tf_ functions below.
create table public.tf_games(
  code text primary key,
  secret_hash text not null,
  questions jsonb not null default '[]',
  teams jsonb not null default '[]',
  open boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.tf_players(
  code text not null references public.tf_games(code) on delete cascade,
  token text not null,
  name text not null,
  team int not null default 0,
  answers jsonb not null default '{}',
  updated_at timestamptz not null default now(),
  primary key(code, token)
);
alter table public.tf_games enable row level security;
alter table public.tf_players enable row level security;
revoke all on public.tf_games, public.tf_players from anon, authenticated;

create or replace function public.tf_hash(p text) returns text language sql immutable
set search_path = '' as $$ select encode(extensions.digest(p,'sha256'),'hex') $$;

create or replace function public.tf_create_game(p_questions jsonb, p_teams jsonb)
returns json language plpgsql security definer set search_path = '' as $$
declare v_code text; v_secret text; i int := 0;
begin
  if jsonb_typeof(p_questions) <> 'array' or jsonb_typeof(p_teams) <> 'array'
     or length(p_questions::text) > 20000 or jsonb_array_length(p_teams) not between 2 and 6 then
    raise exception 'bad game';
  end if;
  loop
    v_code := (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random()*24)::int, 1), '') from generate_series(1,4));
    exit when not exists (select 1 from public.tf_games where code = v_code);
    i := i + 1; if i > 20 then raise exception 'no code'; end if;
  end loop;
  v_secret := encode(extensions.gen_random_bytes(18), 'hex');
  insert into public.tf_games(code, secret_hash, questions, teams) values (v_code, public.tf_hash(v_secret), p_questions, p_teams);
  return json_build_object('code', v_code, 'secret', v_secret);
end $$;

create or replace function public.tf_get_game(p_code text)
returns json language sql stable security definer set search_path = '' as $$
  select json_build_object('questions', questions, 'teams', teams, 'open', open)
  from public.tf_games where code = upper(p_code)
$$;

create or replace function public.tf_update_game(p_code text, p_secret text, p_questions jsonb, p_teams jsonb, p_open boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if length(p_questions::text) > 20000 or jsonb_array_length(p_teams) not between 2 and 6 then raise exception 'bad game'; end if;
  update public.tf_games set questions = p_questions, teams = p_teams, open = p_open, updated_at = now()
   where code = p_code and secret_hash = public.tf_hash(p_secret);
  return found;
end $$;

create or replace function public.tf_submit(p_code text, p_token text, p_name text, p_team int, p_answers jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
declare g public.tf_games;
begin
  select * into g from public.tf_games where code = upper(p_code);
  if not found then raise exception 'no game'; end if;
  if not g.open then raise exception 'closed'; end if;
  if length(p_token) not between 16 and 64 or length(trim(p_name)) not between 1 and 40
     or p_team < 0 or p_team >= jsonb_array_length(g.teams)
     or jsonb_typeof(p_answers) <> 'object' or length(p_answers::text) > 8000 then
    raise exception 'bad answer';
  end if;
  insert into public.tf_players(code, token, name, team, answers) values (g.code, p_token, trim(p_name), p_team, p_answers)
  on conflict (code, token) do update set name = excluded.name, team = excluded.team, answers = excluded.answers, updated_at = now();
  return true;
end $$;

create or replace function public.tf_get_player(p_code text, p_token text)
returns json language sql stable security definer set search_path = '' as $$
  select json_build_object('name', name, 'team', team, 'answers', answers)
  from public.tf_players where code = upper(p_code) and token = p_token
$$;

create or replace function public.tf_list_players(p_code text, p_secret text)
returns json language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(json_build_object('id', p.token, 'name', p.name, 'team', p.team, 'a', p.answers) order by p.name), '[]'::json)
  from public.tf_players p join public.tf_games g on g.code = p.code
  where g.code = p_code and g.secret_hash = public.tf_hash(p_secret)
$$;

create or replace function public.tf_set_team(p_code text, p_secret text, p_token text, p_team int)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.tf_games where code = p_code and secret_hash = public.tf_hash(p_secret)) then return false; end if;
  update public.tf_players set team = p_team, updated_at = now() where code = p_code and token = p_token;
  return found;
end $$;

revoke all on function public.tf_hash(text) from public, anon, authenticated;
revoke all on function public.tf_create_game(jsonb, jsonb), public.tf_get_game(text), public.tf_update_game(text,text,jsonb,jsonb,boolean),
  public.tf_submit(text,text,text,int,jsonb), public.tf_get_player(text,text), public.tf_list_players(text,text), public.tf_set_team(text,text,text,int) from public;
grant execute on function public.tf_create_game(jsonb, jsonb), public.tf_get_game(text), public.tf_update_game(text,text,jsonb,jsonb,boolean),
  public.tf_submit(text,text,text,int,jsonb), public.tf_get_player(text,text), public.tf_list_players(text,text), public.tf_set_team(text,text,text,int) to anon, authenticated;
