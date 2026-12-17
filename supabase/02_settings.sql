-- Store settings (one row). Run after 01_schema.sql
begin;
create table public.store_settings (
  id smallint primary key default 1 check (id = 1),
  store_name text not null check (char_length(store_name) between 1 and 60),
  logo_path text,
  whatsapp_number text check (whatsapp_number ~ '^[0-9]{10,15}$'),
  facebook_url text check (facebook_url ~ '^https://'),
  instagram_url text check (instagram_url ~ '^https://')
);
alter table public.store_settings enable row level security;
create policy "public read" on public.store_settings for select using (true);
create policy "admin update" on public.store_settings for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.store_settings from anon, authenticated;
grant select on public.store_settings to anon, authenticated;
grant update on public.store_settings to authenticated;
insert into public.store_settings (id, store_name) values (1, 'LinkX Store');
commit;
