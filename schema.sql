-- =====================================================================
--  JOC DE LA PASTANAGA — Esquema Supabase (Postgres)
--  Enganxa tot aquest fitxer a: Supabase > SQL Editor > New query > Run
--
--  Seguretat: les taules tenen RLS activat SENSE polítiques de lectura,
--  així que ningú pot llegir els objectius directament. Tot passa per
--  funcions RPC (security definer) que validen el token o la contrasenya.
--  Només la taula "events" és pública (per al feed i el temps real).
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- TAULES ----------
create table if not exists settings (
  id int primary key default 1 check (id = 1),
  admin_hash text not null,
  status text not null default 'setup' check (status in ('setup','running','finished')),
  winner_id uuid
);
insert into settings (admin_hash)
values (extensions.crypt('Joc-Pastanaga-Gosol', extensions.gen_salt('bf')))
on conflict (id) do nothing;

create table if not exists players (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  house text not null default 'Sense casa',
  age int,
  token text unique not null default encode(extensions.gen_random_bytes(15), 'hex'),
  pin text unique not null,
  death_code text not null default lpad(floor(random()*1000)::int::text, 3, '0'),
  alive boolean not null default true,
  target_id uuid references players(id) on delete set null,
  kills int not null default 0,
  killed_by uuid references players(id) on delete set null,
  death_reason text,
  died_at timestamptz,
  fail_count int not null default 0,
  lock_until timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists events (
  id bigserial primary key,
  type text not null,              -- start | kill | withdraw | win
  how text,                        -- code | self
  killer_id uuid references players(id) on delete cascade,
  victim_id uuid references players(id) on delete cascade,
  hunter_id uuid,
  reverted boolean not null default false,
  ts timestamptz not null default now()
);

alter table settings enable row level security;
alter table players  enable row level security;
alter table events   enable row level security;
drop policy if exists "events publics" on events;
create policy "events publics" on events for select using (true);
-- Temps real: els clients escolten canvis a "events" i refresquen via RPC
alter publication supabase_realtime add table events;

-- ---------- HELPERS (no exposats) ----------
create or replace function _admin(pw text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not exists (select 1 from settings where admin_hash = crypt(pw, admin_hash)) then
    raise exception 'Contrasenya d''admin incorrecta';
  end if;
end $$;

create or replace function _new_pin() returns text
language plpgsql security definer set search_path = public as $$
declare p text;
begin
  loop
    p := lpad(floor(random()*1000000)::int::text, 6, '0');
    exit when not exists (select 1 from players where pin = p);
  end loop;
  return p;
end $$;

create or replace function _check_end() returns void
language plpgsql security definer set search_path = public as $$
declare n int; w uuid;
begin
  if (select status from settings) <> 'running' then return; end if;
  select count(*) into n from players where alive;
  if n <= 1 then
    select id into w from players where alive limit 1;
    update players set target_id = null where id = w;
    update settings set status = 'finished', winner_id = w where id = 1;
    insert into events (type, killer_id) values ('win', w);
  end if;
end $$;

-- A (k) mata B (v): l'objectiu de B passa a A
create or replace function _kill(k uuid, v uuid, p_how text) returns void
language plpgsql security definer set search_path = public as $$
declare vt uuid;
begin
  if (select status from settings) <> 'running' then raise exception 'El joc no està en marxa'; end if;
  select target_id into vt from players where id = v and alive;
  if not found then raise exception 'Jugador no vàlid'; end if;
  if not exists (select 1 from players where id = k and alive and target_id = v) then
    raise exception 'Aquest jugador no és el teu objectiu';
  end if;
  update players set target_id = vt, kills = kills + 1 where id = k;
  update players set alive = false, target_id = null, killed_by = k, death_reason = 'kill', died_at = now() where id = v;
  insert into events (type, how, killer_id, victim_id) values ('kill', p_how, k, v);
  perform _check_end();
end $$;

create or replace function _cycle_check() returns json
language plpgsql security definer set search_path = public as $$
declare n int; first_id uuid; cur uuid; i int := 0; seen uuid[] := '{}';
begin
  if (select status from settings) <> 'running' then
    return json_build_object('ok', true, 'msg', 'El joc no està en marxa');
  end if;
  select count(*) into n from players where alive;
  select id into first_id from players where alive limit 1;
  cur := first_id;
  while cur is not null and not (cur = any(seen)) loop
    if not exists (select 1 from players where id = cur and alive) then
      return json_build_object('ok', false, 'msg', 'Un objectiu apunta a un jugador mort');
    end if;
    seen := seen || cur; i := i + 1;
    select target_id into cur from players where id = cur;
  end loop;
  if i = n and cur = first_id then
    return json_build_object('ok', true, 'msg', 'Cicle únic correcte amb ' || n || ' jugadors vius');
  end if;
  return json_build_object('ok', false, 'msg', 'ERROR: el cicle té ' || i || ' de ' || n || ' jugadors (hi ha sub-bucles)');
end $$;

-- ---------- RPC JUGADORS ----------
create or replace function login_pin(p_pin text) returns text
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  select token into t from players where pin = trim(p_pin);
  if t is null then raise exception 'PIN incorrecte'; end if;
  return t;
end $$;

create or replace function player_me(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
declare p players; s settings;
begin
  select * into p from players where token = p_token;
  if not found then return null; end if;
  select * into s from settings where id = 1;
  return json_build_object(
    'status', s.status,
    'me', json_build_object('name', p.name, 'house', p.house, 'age', p.age, 'alive', p.alive, 'kills', p.kills,
                            'deathCode', p.death_code, 'deathReason', p.death_reason, 'diedAt', p.died_at),
    'target', case when p.alive and s.status = 'running'
                   then (select json_build_object('name', name, 'house', house, 'age', age) from players where id = p.target_id) end,
    'killer', (select json_build_object('name', name, 'house', house, 'age', age) from players where id = p.killed_by),
    'winner', (select json_build_object('name', name, 'house', house, 'age', age) from players where id = s.winner_id),
    'isWinner', coalesce(s.winner_id = p.id, false));
end $$;

-- Retorna {ok:true} o {error:'...'} (així els intents fallits es guarden)
create or replace function player_kill(p_token text, p_code text) returns json
language plpgsql security definer set search_path = public as $$
declare k players; v players;
begin
  perform pg_advisory_xact_lock(4242);
  select * into k from players where token = p_token;
  if not found then return json_build_object('error', 'Sessió no vàlida'); end if;
  if k.lock_until > now() then
    return json_build_object('error', 'Massa intents fallits. Espera ' || ceil(extract(epoch from k.lock_until - now())) || ' s');
  end if;
  if not k.alive then return json_build_object('error', 'Estàs eliminat'); end if;
  select * into v from players where id = k.target_id;
  if not found then return json_build_object('error', 'No tens cap objectiu'); end if;
  if trim(p_code) <> v.death_code then
    update players set
      lock_until = case when fail_count + 1 >= 5 then now() + interval '60 seconds' else lock_until end,
      fail_count = case when fail_count + 1 >= 5 then 0 else fail_count + 1 end
    where id = k.id;
    return json_build_object('error', 'Codi incorrecte');
  end if;
  update players set fail_count = 0 where id = k.id;
  perform _kill(k.id, v.id, 'code');
  return json_build_object('ok', true);
end $$;

create or replace function player_self_death(p_token text) returns void
language plpgsql security definer set search_path = public as $$
declare p players; h uuid;
begin
  perform pg_advisory_xact_lock(4242);
  select * into p from players where token = p_token and alive;
  if not found then raise exception 'No estàs viu al joc'; end if;
  select id into h from players where alive and target_id = p.id and id <> p.id;
  if h is null then raise exception 'No s''ha trobat el teu assassí'; end if;
  perform _kill(h, p.id, 'self');
end $$;

create or replace function public_stats() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'status', s.status,
    'winner', (select json_build_object('name', name, 'house', house) from players where id = s.winner_id),
    'total',  (select count(*) from players),
    'alive',  (select count(*) from players where alive),
    'ranking', coalesce((select json_agg(r) from (
        select name, house, age, kills, alive from players where kills > 0
        order by kills desc, alive desc, name limit 20) r), '[]'::json),
    'houses', coalesce((select json_agg(h) from (
        select house, count(*) as total, count(*) filter (where alive) as alive, sum(kills) as kills
        from players group by house
        order by count(*) filter (where alive) desc, sum(kills) desc) h), '[]'::json),
    'feed', coalesce((select json_agg(f) from (
        select e.type, e.how, e.ts,
          case when k.id is not null then json_build_object('name', k.name, 'house', k.house) end as killer,
          case when v.id is not null then json_build_object('name', v.name, 'house', v.house) end as victim
        from events e
        left join players k on k.id = e.killer_id
        left join players v on v.id = e.victim_id
        where not e.reverted
        order by e.ts desc, e.id desc limit 50) f), '[]'::json))
  from settings s where s.id = 1;
$$;

-- ---------- RPC ADMIN ----------
create or replace function admin_state(pw text) returns json
language plpgsql security definer set search_path = public as $$
declare s settings;
begin
  perform _admin(pw);
  select * into s from settings where id = 1;
  return json_build_object(
    'status', s.status, 'winnerId', s.winner_id, 'cycle', _cycle_check(),
    'players', coalesce((select json_agg(x order by x.created_at) from (
        select p.id, p.name, p.house, p.age, p.token, p.pin, p.death_code as "deathCode", p.alive, p.kills,
               p.death_reason as "deathReason", p.created_at, t.name as "targetName", k.name as "killerName"
        from players p left join players t on t.id = p.target_id left join players k on k.id = p.killed_by) x), '[]'::json),
    'events', coalesce((select json_agg(x) from (
        select e.id, e.type, e.how, e.ts, e.reverted, k.name as "killerName", v.name as "victimName",
               coalesce(v.alive, false) as "victimAlive"
        from events e left join players k on k.id = e.killer_id left join players v on v.id = e.victim_id
        order by e.ts desc, e.id desc limit 300) x), '[]'::json));
end $$;

create or replace function admin_add_players(pw text, p_list json) returns int
language plpgsql security definer set search_path = public as $$
declare r json; nid uuid; h uuid; ht uuid; cnt int := 0; st text;
begin
  perform _admin(pw);
  perform pg_advisory_xact_lock(4242);
  select status into st from settings where id = 1;
  if (select count(*) from players) + json_array_length(p_list) > 200 then
    raise exception 'Màxim 200 jugadors';
  end if;
  for r in select * from json_array_elements(p_list) loop
    if coalesce(trim(r->>'name'), '') = '' then continue; end if;
    insert into players (name, house, age, pin)
    values (trim(r->>'name'), coalesce(nullif(trim(r->>'house'), ''), 'Sense casa'),
            case when (r->>'age') ~ '^\d+$' then (r->>'age')::int end, _new_pin())
    returning id into nid;
    if st = 'running' then   -- inserir al cicle: h -> nou -> antic objectiu de h
      select id, coalesce(target_id, id) into h, ht from players where alive and id <> nid order by random() limit 1;
      if h is not null then
        update players set target_id = ht where id = nid;
        update players set target_id = nid where id = h;
      end if;
    end if;
    cnt := cnt + 1;
  end loop;
  return cnt;
end $$;

create or replace function admin_delete_player(pw text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _admin(pw);
  if (select status from settings) = 'running' then raise exception 'Amb el joc en marxa, fes servir "Retirar"'; end if;
  delete from players where id = p_id;
end $$;

-- ⭐ Sorteig: un únic cicle hamiltonià  j[i] -> j[(i+1) % N]
create or replace function admin_start(pw text) returns void
language plpgsql security definer set search_path = public as $$
declare ids uuid[]; n int;
begin
  perform _admin(pw);
  perform pg_advisory_xact_lock(4242);
  select array_agg(id order by random()) into ids from players;
  n := coalesce(array_length(ids, 1), 0);
  if n < 3 then raise exception 'Calen almenys 3 jugadors per començar'; end if;
  update players set alive = true, kills = 0, killed_by = null, death_reason = null, died_at = null,
         fail_count = 0, lock_until = null, target_id = null,
         death_code = lpad(floor(random()*1000)::int::text, 3, '0')
  where true;
  for i in 1..n loop
    update players set target_id = ids[(i % n) + 1] where id = ids[i];
  end loop;
  delete from events where true;
  update settings set status = 'running', winner_id = null where id = 1;
  insert into events (type) values ('start');
end $$;

create or replace function admin_reset(pw text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _admin(pw);
  update players set alive = true, kills = 0, killed_by = null, death_reason = null, died_at = null,
         target_id = null, fail_count = 0, lock_until = null where true;
  delete from events where true;
  update settings set status = 'setup', winner_id = null where id = 1;
end $$;

create or replace function admin_wipe(pw text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _admin(pw);
  delete from events where true;
  delete from players where true;
  update settings set status = 'setup', winner_id = null where id = 1;
end $$;

-- ⭐ Abandonament: el caçador hereta l'objectiu del retirat
create or replace function admin_withdraw(pw text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare p players; h uuid;
begin
  perform _admin(pw);
  perform pg_advisory_xact_lock(4242);
  if (select status from settings) <> 'running' then raise exception 'El joc no està en marxa'; end if;
  select * into p from players where id = p_id and alive;
  if not found then raise exception 'Jugador no vàlid'; end if;
  select id into h from players where alive and target_id = p.id and id <> p.id;
  if h is not null then update players set target_id = p.target_id where id = h; end if;
  update players set alive = false, target_id = null, death_reason = 'withdraw', died_at = now(), killed_by = null where id = p.id;
  insert into events (type, victim_id, hunter_id) values ('withdraw', p.id, h);
  perform _check_end();
end $$;

-- ⭐ Revertir: la víctima torna al cicle just després del seu assassí
create or replace function admin_revert(pw text, p_event bigint) returns void
language plpgsql security definer set search_path = public as $$
declare e events; v players; s settings; h uuid; ht uuid;
begin
  perform _admin(pw);
  perform pg_advisory_xact_lock(4242);
  select * into e from events where id = p_event and not reverted and type in ('kill', 'withdraw');
  if not found then raise exception 'Esdeveniment no vàlid'; end if;
  select * into v from players where id = e.victim_id;
  if not found then raise exception 'El jugador ja no existeix'; end if;
  if v.alive then raise exception 'Aquest jugador ja és viu'; end if;
  select * into s from settings where id = 1;
  if s.status = 'finished' then
    update players set target_id = id where id = s.winner_id;
    update settings set status = 'running', winner_id = null where id = 1;
    update events set reverted = true where type = 'win' and not reverted;
  elsif s.status <> 'running' then
    raise exception 'El joc no està en marxa';
  end if;
  h := case when e.type = 'kill' then e.killer_id else e.hunter_id end;
  if h is null or not exists (select 1 from players where id = h and alive) then
    select id into h from players where alive order by random() limit 1;
  end if;
  select coalesce(target_id, id) into ht from players where id = h;
  update players set alive = true, killed_by = null, death_reason = null, died_at = null, target_id = ht where id = v.id;
  update players set target_id = v.id where id = h;
  if e.type = 'kill' then update players set kills = greatest(kills - 1, 0) where id = e.killer_id; end if;
  update events set reverted = true where id = e.id;
end $$;

create or replace function admin_set_password(pw text, p_new text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  perform _admin(pw);
  if length(coalesce(p_new, '')) < 4 then raise exception 'Mínim 4 caràcters'; end if;
  update settings set admin_hash = crypt(p_new, gen_salt('bf')) where id = 1;
end $$;

-- ---------- PERMISOS ----------
revoke all on function _admin(text), _new_pin(), _check_end(), _kill(uuid, uuid, text), _cycle_check()
  from public, anon, authenticated;
grant execute on function login_pin(text), player_me(text), player_kill(text, text), player_self_death(text),
  public_stats(), admin_state(text), admin_add_players(text, json), admin_delete_player(text, uuid),
  admin_start(text), admin_reset(text), admin_wipe(text), admin_withdraw(text, uuid),
  admin_revert(text, bigint), admin_set_password(text, text)
  to anon, authenticated;
