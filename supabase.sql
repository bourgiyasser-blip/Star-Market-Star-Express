-- =====================================================================
-- Star Express : base de données partagée (Supabase)
-- À coller une seule fois dans Supabase > SQL Editor > New query > Run.
-- Le script peut être relancé sans risque : il ne supprime aucune donnée.
-- =====================================================================

-- 1. Les gérants autorisés (leur e-mail de connexion)
create table if not exists public.admins (email text primary key);
alter table public.admins enable row level security;  -- personne ne lit cette table depuis le site

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins
                 where lower(email) = lower(coalesce(auth.jwt() ->> 'email', '')));
$$;
grant execute on function public.is_admin() to anon, authenticated;

-- 2. Les tables
create table if not exists public.products (
  id    text primary key,
  seq   bigint generated always as identity,
  ean   text,
  name  text not null,
  cat   text not null default 'À classer',
  fmt   text not null default '',
  price integer not null default 0 check (price >= 0),
  stock integer not null default 0 check (stock >= 0),
  img   text,
  art   jsonb,
  at    bigint,
  ex    smallint not null default 0
);
create index if not exists products_ean on public.products (ean);

create table if not exists public.orders (
  no    bigint generated always as identity primary key,
  at    bigint not null default (extract(epoch from now()) * 1000)::bigint,
  name  text not null,
  tel   text not null,
  mode  text not null check (mode in ('Livraison', 'Retrait')),
  addr  text not null default '',
  pay   text not null check (pay in ('wave', 'om', 'djamo', 'cash')),
  paid  smallint not null default 0,
  st    text not null default 'Nouvelle' check (st in ('Nouvelle', 'Prête', 'Terminée', 'Annulée')),
  fee   integer not null default 0,
  it    jsonb not null,
  ex    smallint not null default 0
);

create table if not exists public.messages (
  id   uuid primary key default gen_random_uuid(),
  at   bigint not null default (extract(epoch from now()) * 1000)::bigint,
  name text not null check (length(name) between 1 and 100),
  tel  text not null check (length(tel) between 1 and 30),
  msg  text not null check (length(msg) between 1 and 2000)
);

create table if not exists public.settings (
  id    int primary key default 1 check (id = 1),
  tel   text not null default '',
  hours text not null default '',
  addr  text not null default '',
  wave  text not null default '',
  om    text not null default '',
  djamo text not null default '',
  fee   integer not null default 1000 check (fee >= 0),
  low   integer not null default 5 check (low >= 0)
);
insert into public.settings (id) values (1) on conflict do nothing;

-- 3. Qui peut faire quoi
grant usage on schema public to anon, authenticated;
grant select on public.products, public.settings to anon, authenticated;
grant insert on public.messages to anon, authenticated;
grant select, insert, update, delete on public.products, public.orders, public.messages, public.settings to authenticated;
alter table public.products enable row level security;
alter table public.orders   enable row level security;
alter table public.messages enable row level security;
alter table public.settings enable row level security;

drop policy if exists "produits visibles par tous" on public.products;
create policy "produits visibles par tous" on public.products for select to anon, authenticated using (true);
drop policy if exists "produits gérés par le gérant" on public.products;
create policy "produits gérés par le gérant" on public.products for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- les clients ne créent une commande que par la fonction place_order plus bas
drop policy if exists "commandes gérées par le gérant" on public.orders;
create policy "commandes gérées par le gérant" on public.orders for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "tout le monde peut écrire" on public.messages;
create policy "tout le monde peut écrire" on public.messages for insert to anon, authenticated with check (true);
drop policy if exists "messages lus par le gérant" on public.messages;
create policy "messages lus par le gérant" on public.messages for select to authenticated using (public.is_admin());
drop policy if exists "messages supprimés par le gérant" on public.messages;
create policy "messages supprimés par le gérant" on public.messages for delete to authenticated using (public.is_admin());

drop policy if exists "réglages visibles par tous" on public.settings;
create policy "réglages visibles par tous" on public.settings for select to anon, authenticated using (true);
drop policy if exists "réglages modifiés par le gérant" on public.settings;
create policy "réglages modifiés par le gérant" on public.settings for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- 4. Passer une commande : vérifie le stock, reprend les prix de la base, retire les quantités
create or replace function public.place_order(items jsonb, c_name text, c_tel text, c_mode text, c_addr text, c_pay text)
returns public.orders language plpgsql security definer set search_path = public as $$
declare
  x jsonb; p public.products; q int; lines jsonb := '[]'::jsonb; f int; o public.orders;
begin
  if c_mode not in ('Livraison', 'Retrait') or c_pay not in ('wave', 'om', 'djamo', 'cash') then raise exception 'invalide'; end if;
  if length(trim(coalesce(c_name, ''))) = 0 or length(regexp_replace(coalesce(c_tel, ''), '\D', '', 'g')) < 9 then raise exception 'coordonnees'; end if;
  if c_mode = 'Livraison' and length(trim(coalesce(c_addr, ''))) = 0 then raise exception 'adresse'; end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 or jsonb_array_length(items) > 100 then raise exception 'vide'; end if;
  for x in select value from jsonb_array_elements(items) order by value ->> 'id' loop
    q := (x ->> 'q')::int;
    if q is null or q < 1 or q > 999 then raise exception 'quantite'; end if;
    select * into p from public.products where id = x ->> 'id' for update;
    if not found or p.price < 1 then raise exception 'indisponible|%', coalesce(p.name, 'Un produit'); end if;
    if p.stock < q then raise exception 'stock|%|%', p.name, p.stock; end if;
    update public.products set stock = stock - q where id = p.id;
    lines := lines || jsonb_build_object('id', p.id, 'name', p.name, 'price', p.price, 'q', q);
  end loop;
  select case when c_mode = 'Livraison' then s.fee else 0 end into f from public.settings s where s.id = 1;
  insert into public.orders (name, tel, mode, addr, pay, fee, it)
  values (left(trim(c_name), 100), left(trim(c_tel), 30), c_mode,
          case when c_mode = 'Livraison' then left(trim(c_addr), 300) else '' end, c_pay, coalesce(f, 0), lines)
  returning * into o;
  return o;
end $$;
revoke all on function public.place_order(jsonb, text, text, text, text, text) from public;
grant execute on function public.place_order(jsonb, text, text, text, text, text) to anon, authenticated;

-- 5. Annuler une commande : remet les quantités en stock (gérant seulement)
create or replace function public.cancel_order(o_no bigint) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; x jsonb;
begin
  if not public.is_admin() then raise exception 'interdit'; end if;
  select * into o from public.orders where no = o_no for update;
  if not found or o.st = 'Annulée' then return; end if;
  update public.orders set st = 'Annulée' where no = o_no;
  if o.ex = 0 then
    for x in select value from jsonb_array_elements(o.it) loop
      update public.products set stock = stock + (x ->> 'q')::int where id = x ->> 'id';
    end loop;
  end if;
end $$;
revoke all on function public.cancel_order(bigint) from public;
grant execute on function public.cancel_order(bigint) to authenticated;

-- 6. Photos des produits : visibles par tous, ajoutées par le gérant
insert into storage.buckets (id, name, public) values ('photos', 'photos', true) on conflict (id) do nothing;
drop policy if exists "photos ajoutées par le gérant" on storage.objects;
create policy "photos ajoutées par le gérant" on storage.objects for insert to authenticated with check (bucket_id = 'photos' and public.is_admin());
drop policy if exists "photos modifiées par le gérant" on storage.objects;
create policy "photos modifiées par le gérant" on storage.objects for update to authenticated using (bucket_id = 'photos' and public.is_admin());
drop policy if exists "photos supprimées par le gérant" on storage.objects;
create policy "photos supprimées par le gérant" on storage.objects for delete to authenticated using (bucket_id = 'photos' and public.is_admin());
drop policy if exists "photos lues par le gérant" on storage.objects;
create policy "photos lues par le gérant" on storage.objects for select to authenticated using (bucket_id = 'photos' and public.is_admin());

-- 7. Alerte en direct des nouvelles commandes dans Gestion
do $$ begin
  alter publication supabase_realtime add table public.orders, public.messages, public.products;
exception when duplicate_object then null; end $$;

-- 8. VOTRE COMPTE GÉRANT : remplacez l'e-mail ci-dessous par celui que vous créez
--    dans Authentication > Users, puis lancez cette ligne.
insert into public.admins (email) values ('votre-email@exemple.com') on conflict do nothing;
