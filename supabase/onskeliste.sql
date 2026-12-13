-- Ønskelista: database for the family wish list.
-- Run the whole file once in Supabase → SQL Editor. Safe to run again.
--
-- Security model: the tables are closed (RLS on, no policies, no grants). The page can only call the
-- wish_* functions below, and every function checks the session token. wish_state() never returns
-- purchases where you are the recipient, so nobody can see what has been bought for them.

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create table if not exists wish_settings (
  id int primary key default 1 check (id = 1),
  family_code text not null
);
insert into wish_settings (id, family_code) values (1, 'BYTT-MEG') on conflict (id) do nothing;

create table if not exists wish_members (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  pw_hash text not null,
  created_at timestamptz not null default now()
);
create unique index if not exists wish_members_name_ci on wish_members (lower(name));

create table if not exists wish_sessions (
  token uuid primary key default gen_random_uuid(),
  member_id uuid not null references wish_members (id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists wish_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references wish_members (id) on delete cascade,
  title text not null,
  link text,
  note text,
  price text,
  prio boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  removed_at timestamptz
);

create table if not exists wish_purchases (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references wish_members (id) on delete cascade,
  buyer_id uuid not null references wish_members (id) on delete cascade,
  item_id uuid references wish_items (id) on delete cascade,
  title text,
  note text,
  created_at timestamptz not null default now()
);
alter table wish_items add column if not exists image text;

-- Several people may buy the same wish (it is only a hint to the others), but each person marks it once.
drop index if exists wish_purchases_one_per_item;
create unique index if not exists wish_purchases_one_per_buyer on wish_purchases (item_id, buyer_id) where item_id is not null;

alter table wish_settings enable row level security;
alter table wish_members enable row level security;
alter table wish_sessions enable row level security;
alter table wish_items enable row level security;
alter table wish_purchases enable row level security;
revoke all on wish_settings, wish_members, wish_sessions, wish_items, wish_purchases from public, anon, authenticated;

-- ---------- helpers (not callable from the page) ----------

create or replace function wish__me(p_token uuid) returns uuid
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare v uuid;
begin
  select member_id into v from wish_sessions
   where token = p_token and created_at > now() - interval '365 days';
  if v is null then
    raise exception 'Du er logget ut. Logg inn på nytt.' using errcode = '28000';
  end if;
  return v;
end $$;

create or replace function wish__clean(p text, p_max int, p_label text) returns text
language plpgsql immutable set search_path = public, pg_temp as $$
declare v text := nullif(btrim(coalesce(p, '')), '');
begin
  if v is not null and length(v) > p_max then
    raise exception '% er for lang (maks % tegn).', p_label, p_max;
  end if;
  return v;
end $$;

create or replace function wish__link(p text) returns text
language plpgsql immutable set search_path = public, pg_temp as $$
declare v text := wish__clean(p, 1000, 'Lenken');
begin
  if v is null then return null; end if;
  if v !~* '^https?://' then v := 'https://' || v; end if;
  if v ~ '\s' then raise exception 'Lenken kan ikke inneholde mellomrom.'; end if;
  return v;
end $$;

-- A picture is either a small data URL made by the page (shrunk to ~800 px) or an https link.
create or replace function wish__image(p text) returns text
language plpgsql immutable set search_path = public, pg_temp as $$
declare v text := nullif(btrim(coalesce(p, '')), '');
begin
  if v is null then return null; end if;
  if v ~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$' then
    if length(v) > 400000 then raise exception 'Bildet er for stort.'; end if;
    return v;
  end if;
  if v ~* '^https?://\S+$' and length(v) <= 1000 then return v; end if;
  raise exception 'Bildet må være et bilde eller en bildelenke.';
end $$;

-- ---------- login ----------

create or replace function wish_login(p_name text, p_password text, p_family_code text default null) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  m wish_members;
  t uuid;
begin
  if length(v_name) < 1 or length(v_name) > 40 then
    raise exception 'Skriv inn navnet ditt (maks 40 tegn).';
  end if;
  if p_password is null or length(p_password) < 4 then
    raise exception 'Passordet må ha minst 4 tegn.';
  end if;
  select * into m from wish_members where lower(name) = lower(v_name);
  if not found then
    if nullif(btrim(coalesce(p_family_code, '')), '') is null then
      return jsonb_build_object('need_code', true, 'name', v_name);
    end if;
    if not exists (select 1 from wish_settings where lower(family_code) = lower(btrim(p_family_code))) then
      raise exception 'Feil familiekode.';
    end if;
    insert into wish_members (name, pw_hash) values (v_name, crypt(p_password, gen_salt('bf', 8)))
    returning * into m;
  elsif m.pw_hash <> crypt(p_password, m.pw_hash) then
    raise exception 'Feil passord for %.', m.name;
  end if;
  insert into wish_sessions (member_id) values (m.id) returning token into t;
  return jsonb_build_object('token', t, 'me', jsonb_build_object('id', m.id, 'name', m.name));
end $$;

create or replace function wish_logout(p_token uuid) returns jsonb
language sql security definer set search_path = public, pg_temp as $$
  delete from wish_sessions where token = p_token;
  select jsonb_build_object('ok', true);
$$;

-- ---------- everything you are allowed to see ----------

create or replace function wish_state(p_token uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare me uuid := wish__me(p_token);
begin
  return jsonb_build_object(
    'me', (select jsonb_build_object('id', id, 'name', name) from wish_members where id = me),
    'members', coalesce((
      select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by (id <> me), lower(name))
      from wish_members), '[]'::jsonb),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', i.id, 'owner_id', i.owner_id, 'title', i.title, 'link', i.link, 'note', i.note,
        'price', i.price, 'image', i.image, 'prio', i.prio, 'created_at', i.created_at, 'updated_at', i.updated_at,
        'removed_at', i.removed_at) order by i.prio desc, i.created_at)
      from wish_items i
      where i.owner_id = me
         or i.removed_at is null
         or exists (select 1 from wish_purchases p where p.item_id = i.id)), '[]'::jsonb),
    -- Never the purchases for me: this is what keeps gifts secret.
    'purchases', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'recipient_id', p.recipient_id, 'buyer_id', p.buyer_id, 'buyer_name', b.name,
        'item_id', p.item_id, 'title', p.title, 'note', p.note, 'created_at', p.created_at)
        order by p.created_at)
      from wish_purchases p join wish_members b on b.id = p.buyer_id
      where p.recipient_id <> me), '[]'::jsonb)
  );
end $$;

-- ---------- my own list ----------

create or replace function wish_add_item(p_token uuid, p_title text, p_link text, p_note text, p_price text, p_prio boolean, p_image text)
returns jsonb language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare me uuid := wish__me(p_token); v_title text := wish__clean(p_title, 200, 'Ønsket'); v_id uuid;
begin
  if v_title is null then raise exception 'Skriv hva du ønsker deg.'; end if;
  if (select count(*) from wish_items where owner_id = me) >= 300 then
    raise exception 'Lista er full (maks 300 ønsker).';
  end if;
  insert into wish_items (owner_id, title, link, note, price, prio, image)
  values (me, v_title, wish__link(p_link), wish__clean(p_note, 500, 'Kommentaren'),
          wish__clean(p_price, 40, 'Prisen'), coalesce(p_prio, false), wish__image(p_image))
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end $$;

create or replace function wish_update_item(p_token uuid, p_id uuid, p_title text, p_link text, p_note text, p_price text, p_prio boolean, p_image text)
returns jsonb language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare me uuid := wish__me(p_token); v_title text := wish__clean(p_title, 200, 'Ønsket');
begin
  if v_title is null then raise exception 'Ønsket kan ikke være tomt.'; end if;
  update wish_items set title = v_title, link = wish__link(p_link), note = wish__clean(p_note, 500, 'Kommentaren'),
         price = wish__clean(p_price, 40, 'Prisen'), prio = coalesce(p_prio, false), image = wish__image(p_image), updated_at = now()
   where id = p_id and owner_id = me and removed_at is null;
  if not found then raise exception 'Fant ikke ønsket.'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- Removing only hides the wish: if someone already bought it, they still see it (marked as removed).
create or replace function wish_remove_item(p_token uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare me uuid := wish__me(p_token);
begin
  update wish_items set removed_at = now() where id = p_id and owner_id = me and removed_at is null;
  if not found then raise exception 'Fant ikke ønsket.'; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function wish_restore_item(p_token uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare me uuid := wish__me(p_token);
begin
  update wish_items set removed_at = null where id = p_id and owner_id = me and removed_at is not null;
  if not found then raise exception 'Fant ikke ønsket.'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- buying for others (secret for the recipient) ----------

create or replace function wish_mark_bought(p_token uuid, p_item_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare me uuid := wish__me(p_token); i wish_items;
begin
  select * into i from wish_items where id = p_item_id;
  if not found then raise exception 'Fant ikke ønsket.'; end if;
  if i.owner_id = me then raise exception 'Du kan ikke kjøpe fra din egen liste.'; end if;
  if i.removed_at is not null then raise exception 'Ønsket er fjernet fra lista.'; end if;
  if exists (select 1 from wish_purchases where item_id = i.id and buyer_id = me) then
    raise exception 'Du har allerede markert denne som kjøpt.';
  end if;
  insert into wish_purchases (recipient_id, buyer_id, item_id) values (i.owner_id, me, i.id);
  return jsonb_build_object('ok', true);
exception when unique_violation then
  raise exception 'Du har allerede markert denne som kjøpt.';
end $$;

create or replace function wish_add_gift(p_token uuid, p_recipient_id uuid, p_title text, p_note text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare me uuid := wish__me(p_token); v_title text := wish__clean(p_title, 200, 'Gaven');
begin
  if v_title is null then raise exception 'Skriv hva du har kjøpt.'; end if;
  if p_recipient_id = me then raise exception 'Du kan ikke legge inn gaver til deg selv.'; end if;
  if not exists (select 1 from wish_members where id = p_recipient_id) then raise exception 'Fant ikke personen.'; end if;
  insert into wish_purchases (recipient_id, buyer_id, title, note)
  values (p_recipient_id, me, v_title, wish__clean(p_note, 500, 'Kommentaren'));
  return jsonb_build_object('ok', true);
end $$;

create or replace function wish_delete_purchase(p_token uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare me uuid := wish__me(p_token);
begin
  delete from wish_purchases where id = p_id and buyer_id = me;
  if not found then raise exception 'Bare den som kjøpte kan angre.'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- who may call what ----------

revoke all on function wish__me(uuid), wish__clean(text, int, text), wish__link(text), wish__image(text) from public, anon, authenticated;
revoke all on function
  wish_login(text, text, text), wish_logout(uuid), wish_state(uuid),
  wish_add_item(uuid, text, text, text, text, boolean, text), wish_update_item(uuid, uuid, text, text, text, text, boolean, text),
  wish_remove_item(uuid, uuid), wish_restore_item(uuid, uuid),
  wish_mark_bought(uuid, uuid), wish_add_gift(uuid, uuid, text, text), wish_delete_purchase(uuid, uuid)
  from public;
grant execute on function
  wish_login(text, text, text), wish_logout(uuid), wish_state(uuid),
  wish_add_item(uuid, text, text, text, text, boolean, text), wish_update_item(uuid, uuid, text, text, text, text, boolean, text),
  wish_remove_item(uuid, uuid), wish_restore_item(uuid, uuid),
  wish_mark_bought(uuid, uuid), wish_add_gift(uuid, uuid, text, text), wish_delete_purchase(uuid, uuid)
  to anon, authenticated;
