-- Minimal Supabase stand-in: the two API roles.
do $$ begin
  if not exists (select from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
end $$;
-- Supabase grants table access to anon by default; mimic that so the test proves RLS/revoke closes it.
alter default privileges in schema public grant all on tables to anon, authenticated;
grant usage on schema public to anon, authenticated;
