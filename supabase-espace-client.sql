-- =====================================================================
-- Star Express : ESPACE CLIENT
-- À coller une seule fois dans Supabase > SQL Editor > New query > Run,
-- APRÈS le fichier supabase.sql. Peut être relancé sans risque.
--
-- Les clients se connectent avec leur numéro de téléphone et un code
-- secret à 4 chiffres. Ils ne lisent jamais les tables directement :
-- tout passe par les fonctions ci-dessous, qui ne montrent à chacun
-- que ses propres commandes et adresses.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- 1. Les tables
create table if not exists public.clients (
  id         uuid primary key default gen_random_uuid(),
  tel        text not null unique,                      -- chiffres seulement, sans 221
  pin        text not null,                             -- code chiffré (jamais lisible)
  prenom     text not null default '' check (length(prenom) <= 60),
  nom        text not null default '' check (length(nom) <= 60),
  pay        text not null default 'wave' check (pay in ('wave', 'om', 'djamo', 'cash')),
  addrs      jsonb not null default '[]'::jsonb,        -- la première est l'adresse par défaut
  fails      int not null default 0,
  lock_until timestamptz,
  at         bigint not null default (extract(epoch from now()) * 1000)::bigint
);
alter table public.clients enable row level security;  -- aucune lecture directe

create table if not exists public.client_sessions (
  token  text primary key,                              -- empreinte du jeton, pas le jeton
  client uuid not null references public.clients(id) on delete cascade,
  at     timestamptz not null default now()
);
alter table public.client_sessions enable row level security;

alter table public.orders add column if not exists client uuid references public.clients(id) on delete set null;
alter table public.orders add column if not exists gps text not null default '';
create index if not exists orders_client on public.orders (client);

-- 2. Outils internes (pas appelables depuis le site)
create or replace function public.cl_tel(t text) returns text
language sql immutable set search_path = public as $$
  select case when d ~ '^221[0-9]{9}$' then substr(d, 4) else d end
  from (select regexp_replace(regexp_replace(coalesce(t, ''), '\D', '', 'g'), '^00', '') as d) s;
$$;

create or replace function public.cl_gps(g text) returns text
language sql immutable set search_path = public as $$
  select case when coalesce(g, '') ~ '^-?[0-9]{1,2}\.[0-9]{1,7},-?[0-9]{1,3}\.[0-9]{1,7}$' then g else '' end;
$$;

create or replace function public.cl_profile(c public.clients) returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object('tel', c.tel, 'prenom', c.prenom, 'nom', c.nom, 'pay', c.pay, 'addrs', c.addrs);
$$;

create or replace function public.cl_me(tok text) returns public.clients
language plpgsql stable security definer set search_path = public as $$
declare c public.clients;
begin
  select k.* into c from public.client_sessions s join public.clients k on k.id = s.client
   where s.token = encode(extensions.digest(coalesce(tok, ''), 'sha256'), 'hex');
  if not found then raise exception 'session'; end if;
  return c;
end $$;

create or replace function public.cl_session(cid uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t text := encode(extensions.gen_random_bytes(24), 'hex'); c public.clients;
begin
  insert into public.client_sessions (token, client) values (encode(extensions.digest(t, 'sha256'), 'hex'), cid);
  -- 10 appareils connectés au plus par client
  delete from public.client_sessions where client = cid and token not in
    (select token from public.client_sessions where client = cid order by at desc limit 10);
  select * into c from public.clients where id = cid;
  return jsonb_build_object('token', t, 'me', public.cl_profile(c));
end $$;

revoke all on function public.cl_me(text), public.cl_session(uuid), public.cl_profile(public.clients),
  public.cl_tel(text), public.cl_gps(text) from public, anon, authenticated;

-- 3. Créer son compte
create or replace function public.client_signup(c_tel text, c_pin text, c_prenom text, c_nom text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t text := public.cl_tel(c_tel); c public.clients;
begin
  if length(t) < 9 or length(t) > 15 then return jsonb_build_object('error', 'tel'); end if;
  if coalesce(c_pin, '') !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'pin'); end if;
  if length(trim(coalesce(c_prenom, ''))) = 0 then return jsonb_build_object('error', 'nom'); end if;
  if exists (select 1 from public.clients where tel = t) then return jsonb_build_object('error', 'existe'); end if;
  insert into public.clients (tel, pin, prenom, nom)
  values (t, extensions.crypt(c_pin, extensions.gen_salt('bf', 8)), left(trim(c_prenom), 60), left(trim(coalesce(c_nom, '')), 60))
  returning * into c;
  return public.cl_session(c.id);
end $$;

-- 4. Se connecter : 5 essais, puis attente de 15 min, 30 min, 1 h... (24 h au plus)
create or replace function public.client_login(c_tel text, c_pin text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.clients; f int;
begin
  select * into c from public.clients where tel = public.cl_tel(c_tel) for update;
  if not found then return jsonb_build_object('error', 'inconnu'); end if;
  if c.lock_until > now() then
    return jsonb_build_object('error', 'bloque', 'min', ceil(extract(epoch from c.lock_until - now()) / 60));
  end if;
  if c.pin <> extensions.crypt(coalesce(c_pin, ''), c.pin) then
    f := c.fails + 1;
    if f % 5 = 0 then
      update public.clients set fails = f,
        lock_until = now() + least(interval '24 hours', interval '15 minutes' * power(2, f / 5 - 1))
       where id = c.id;
      return jsonb_build_object('error', 'bloque', 'min',
        ceil(extract(epoch from least(interval '24 hours', interval '15 minutes' * power(2, f / 5 - 1))) / 60));
    end if;
    update public.clients set fails = f where id = c.id;
    return jsonb_build_object('error', 'code', 'left', 5 - f % 5);
  end if;
  update public.clients set fails = 0, lock_until = null where id = c.id;
  return public.cl_session(c.id);
end $$;

create or replace function public.client_logout(tok text) returns void
language sql security definer set search_path = public as $$
  delete from public.client_sessions where token = encode(extensions.digest(coalesce(tok, ''), 'sha256'), 'hex');
$$;

-- 5. Son profil et ses commandes (les 100 dernières)
create or replace function public.client_data(tok text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c public.clients := public.cl_me(tok);
begin
  return jsonb_build_object('me', public.cl_profile(c), 'orders', coalesce(
    (select jsonb_agg(to_jsonb(o) - 'client' order by o.no desc)
       from (select * from public.orders where client = c.id order by no desc limit 100) o), '[]'::jsonb));
end $$;

-- 6. Modifier son profil, son paiement préféré et ses adresses (10 au plus)
create or replace function public.client_save(tok text, d jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.clients := public.cl_me(tok); a jsonb := '[]'::jsonb; x jsonb;
begin
  if jsonb_typeof(d -> 'addrs') = 'array' then
    if jsonb_array_length(d -> 'addrs') > 10 then raise exception 'trop'; end if;
    for x in select value from jsonb_array_elements(d -> 'addrs') loop
      if jsonb_typeof(x) <> 'object' or length(trim(coalesce(x ->> 'q', ''))) = 0 then continue; end if;
      a := a || jsonb_build_array(jsonb_build_object(
        'id',  left(coalesce(x ->> 'id', ''), 24),
        'nom', left(trim(coalesce(x ->> 'nom', '')), 40),
        'q',   left(trim(x ->> 'q'), 120),
        'det', left(trim(coalesce(x ->> 'det', '')), 200),
        'gps', public.cl_gps(x ->> 'gps')));
    end loop;
  else
    a := c.addrs;
  end if;
  update public.clients set
    prenom = case when length(trim(coalesce(d ->> 'prenom', ''))) > 0 then left(trim(d ->> 'prenom'), 60) else prenom end,
    nom    = coalesce(left(trim(d ->> 'nom'), 60), nom),
    pay    = case when d ->> 'pay' in ('wave', 'om', 'djamo', 'cash') then d ->> 'pay' else pay end,
    addrs  = a
  where id = c.id returning * into c;
  return public.cl_profile(c);
end $$;

create or replace function public.client_pin(tok text, c_old text, c_new text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.clients := public.cl_me(tok);
begin
  if c.pin <> extensions.crypt(coalesce(c_old, ''), c.pin) then return jsonb_build_object('error', 'code'); end if;
  if coalesce(c_new, '') !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'pin'); end if;
  update public.clients set pin = extensions.crypt(c_new, extensions.gen_salt('bf', 8)) where id = c.id;
  return jsonb_build_object('ok', true);
end $$;

-- 7. Commander depuis son compte : mêmes vérifications que place_order, plus le lien au compte et la position GPS
create or replace function public.client_order(tok text, items jsonb, c_name text, c_tel text, c_mode text, c_addr text, c_gps text, c_pay text)
returns public.orders language plpgsql security definer set search_path = public as $$
declare c public.clients := public.cl_me(tok); o public.orders;
begin
  o := public.place_order(items, c_name, c_tel, c_mode, c_addr, c_pay);
  update public.orders set client = c.id, gps = case when c_mode = 'Livraison' then public.cl_gps(c_gps) else '' end
   where no = o.no returning * into o;
  update public.clients set pay = c_pay where id = c.id;
  return o;
end $$;

-- 8. Annuler sa commande tant qu'elle n'est ni prête ni payée (le stock revient)
create or replace function public.client_cancel(tok text, o_no bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.clients := public.cl_me(tok); o public.orders; x jsonb;
begin
  select * into o from public.orders where no = o_no and client = c.id for update;
  if not found or o.st <> 'Nouvelle' or o.paid = 1 then return jsonb_build_object('error', 'tard'); end if;
  update public.orders set st = 'Annulée' where no = o_no;
  if o.ex = 0 then
    for x in select value from jsonb_array_elements(o.it) loop
      update public.products set stock = stock + (x ->> 'q')::int where id = x ->> 'id';
    end loop;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- 9. Pour le gérant : la liste des clients, et un nouveau code pour un client qui l'a oublié
create or replace function public.admin_clients() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'interdit'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'at', at) || public.cl_profile(c) order by at desc)
                     from public.clients c), '[]'::jsonb);
end $$;

create or replace function public.admin_client_pin(cid uuid) returns text
language plpgsql security definer set search_path = public as $$
declare p text := lpad((floor(random() * 10000))::int::text, 4, '0');
begin
  if not public.is_admin() then raise exception 'interdit'; end if;
  update public.clients set pin = extensions.crypt(p, extensions.gen_salt('bf', 8)), fails = 0, lock_until = null where id = cid;
  if not found then raise exception 'introuvable'; end if;
  delete from public.client_sessions where client = cid;   -- déconnecte les anciens appareils
  return p;
end $$;

-- 10. Qui peut appeler quoi
revoke all on function public.client_signup(text, text, text, text), public.client_login(text, text),
  public.client_logout(text), public.client_data(text), public.client_save(text, jsonb),
  public.client_pin(text, text, text), public.client_order(text, jsonb, text, text, text, text, text, text),
  public.client_cancel(text, bigint), public.admin_clients(), public.admin_client_pin(uuid) from public;
grant execute on function public.client_signup(text, text, text, text), public.client_login(text, text),
  public.client_logout(text), public.client_data(text), public.client_save(text, jsonb),
  public.client_pin(text, text, text), public.client_order(text, jsonb, text, text, text, text, text, text),
  public.client_cancel(text, bigint) to anon, authenticated;
grant execute on function public.admin_clients(), public.admin_client_pin(uuid) to authenticated;
revoke execute on function public.admin_clients(), public.admin_client_pin(uuid) from anon;

-- Rafraîchit la liste des fonctions vue par le site
notify pgrst, 'reload schema';
