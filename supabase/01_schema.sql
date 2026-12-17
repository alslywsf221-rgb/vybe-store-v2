-- Arabic clothing store (Egypt): Supabase schema
-- Run once, on a new project, in Supabase Dashboard > SQL Editor.

begin;

-- ========== Admins ==========
create table public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins where user_id = (select auth.uid()));
$$;

-- ========== Helpers ==========
-- Arabic-friendly search: unify alef / taa marbuta / yaa, drop diacritics and tatweel
create or replace function public.normalize_ar(t text) returns text
language sql immutable set search_path = '' as $$
  select lower(translate(
    regexp_replace(coalesce(t,''), U&'[\064B-\065F\0670\0640]', '', 'g'),
    'أإآةى', 'اااهي'));
$$;

create or replace function public.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin new.updated_at = now(); return new; end $$;

-- ========== Catalog ==========
create table public.categories (
  id smallint generated always as identity primary key,
  slug text not null unique,
  name_ar text not null,
  sort_order smallint not null default 0
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  category_id smallint not null references public.categories(id),
  name text not null,
  slug text not null unique,
  description text not null default '',
  price numeric(10,2) not null check (price > 0),
  old_price numeric(10,2) check (old_price is null or old_price > price),
  is_active boolean not null default true,
  search_text text generated always as
    (public.normalize_ar(name || ' ' || description)) stored,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.products (category_id, is_active, created_at desc);
create index on public.products (price);
create trigger products_touch before update on public.products
  for each row execute function public.touch_updated_at();

create table public.product_images (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  storage_path text not null,
  sort_order smallint not null default 0
);
create index on public.product_images (product_id, sort_order);

create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  size text not null,
  color_name text not null,
  color_hex text not null default '#000000' check (color_hex ~ '^#[0-9A-Fa-f]{6}$'),
  stock integer not null default 0 check (stock >= 0),
  unique (product_id, size, color_name)
);
create index on public.product_variants (size);
create index on public.product_variants (color_name);

-- ========== Shipping ==========
create table public.governorates (
  id smallint generated always as identity primary key,
  name_ar text not null unique,
  shipping_fee numeric(10,2) not null default 0 check (shipping_fee >= 0),
  is_active boolean not null default true
);

-- ========== Orders ==========
create type public.order_status as enum
  ('new','confirmed','shipped','delivered','cancelled');

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number bigint generated always as identity (start with 1001) unique,
  request_id uuid not null unique,          -- stops double submits
  customer_name text not null check (char_length(customer_name) between 3 and 80),
  phone text not null check (phone ~ '^01[0125][0-9]{8}$'),
  governorate_id smallint not null references public.governorates(id),
  governorate_name text not null,
  city text not null check (char_length(city) between 2 and 60),
  address text not null check (char_length(address) between 5 and 300),
  notes text check (char_length(notes) <= 500),
  subtotal numeric(12,2) not null,
  shipping_fee numeric(10,2) not null,
  total numeric(12,2) not null,
  status public.order_status not null default 'new',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.orders (phone);
create index on public.orders (status, created_at desc);
create trigger orders_touch before update on public.orders
  for each row execute function public.touch_updated_at();

-- Names and prices are copied, so old orders survive product edits and deletes
create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  variant_id uuid references public.product_variants(id) on delete set null,
  product_name text not null,
  size text not null,
  color_name text not null,
  unit_price numeric(10,2) not null,
  quantity integer not null check (quantity > 0)
);
create index on public.order_items (order_id);

-- ========== Create order (the ONLY way a customer can order) ==========
-- p_items: [{"variant_id":"uuid","quantity":2}, ...]
-- Prices and shipping come from the database, never from the browser.
create or replace function public.create_order(
  p_request_id uuid, p_name text, p_phone text, p_governorate_id smallint,
  p_city text, p_address text, p_notes text, p_items jsonb,
  p_expected_total numeric
) returns table (order_number bigint, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_phone text := translate(trim(p_phone), '٠١٢٣٤٥٦٧٨٩', '0123456789');
  v_gov public.governorates%rowtype;
  v_order public.orders%rowtype;
  v_item record;
  v_row record;
  v_subtotal numeric(12,2) := 0;
  v_lines jsonb := '[]';
begin
  select * into v_order from public.orders o where o.request_id = p_request_id;
  if found then
    return query select v_order.order_number, v_order.total; return;
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) not between 1 and 30 then
    raise exception 'invalid_cart';
  end if;

  -- basic spam protection
  if (select count(*) from public.orders o
      where o.phone = v_phone and o.created_at > now() - interval '1 hour') >= 3 then
    raise exception 'too_many_orders';
  end if;

  select * into v_gov from public.governorates g
   where g.id = p_governorate_id and g.is_active;
  if not found then raise exception 'invalid_governorate'; end if;

  -- sorted by id so two simultaneous orders cannot deadlock
  for v_item in
    select (e->>'variant_id')::uuid as variant_id, sum((e->>'quantity')::int) as qty,
           bool_and(coalesce((e->>'quantity')::int > 0, false)) as ok
    from jsonb_array_elements(p_items) e group by 1 order by 1
  loop
    if not v_item.ok or v_item.qty > 10 then raise exception 'invalid_quantity'; end if;

    select v.id, v.product_id, v.size, v.color_name, v.stock, p.name, p.price
      into v_row
      from public.product_variants v
      join public.products p on p.id = v.product_id
     where v.id = v_item.variant_id and p.is_active
       for update of v;
    if not found then raise exception 'unavailable:%', v_item.variant_id; end if;
    if v_row.stock < v_item.qty then raise exception 'out_of_stock:%', v_row.id; end if;

    update public.product_variants set stock = stock - v_item.qty where id = v_row.id;
    v_subtotal := v_subtotal + v_row.price * v_item.qty;
    v_lines := v_lines || jsonb_build_object(
      'product_id', v_row.product_id, 'variant_id', v_row.id,
      'product_name', v_row.name, 'size', v_row.size, 'color_name', v_row.color_name,
      'unit_price', v_row.price, 'quantity', v_item.qty);
  end loop;

  if p_expected_total is distinct from v_subtotal + v_gov.shipping_fee then
    raise exception 'price_changed';
  end if;

  insert into public.orders (request_id, customer_name, phone, governorate_id,
    governorate_name, city, address, notes, subtotal, shipping_fee, total)
  values (p_request_id, trim(p_name), v_phone, v_gov.id, v_gov.name_ar,
    trim(p_city), trim(p_address), nullif(trim(p_notes), ''),
    v_subtotal, v_gov.shipping_fee, v_subtotal + v_gov.shipping_fee)
  returning * into v_order;

  insert into public.order_items (order_id, product_id, variant_id, product_name,
    size, color_name, unit_price, quantity)
  select v_order.id, l.product_id, l.variant_id, l.product_name,
         l.size, l.color_name, l.unit_price, l.quantity
  from jsonb_to_recordset(v_lines) as l(product_id uuid, variant_id uuid,
    product_name text, size text, color_name text, unit_price numeric, quantity int);

  return query select v_order.order_number, v_order.total;
end $$;

-- Cancelling returns stock; un-cancelling takes it again (fails if not enough)
create or replace function public.sync_stock_on_status() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_sign int;
begin
  if old.status <> 'cancelled' and new.status = 'cancelled' then v_sign := 1;
  elsif old.status = 'cancelled' and new.status <> 'cancelled' then v_sign := -1;
  else return new;
  end if;
  update public.product_variants v set stock = v.stock + v_sign * i.quantity
    from public.order_items i where i.order_id = new.id and i.variant_id = v.id;
  return new;
end $$;
create trigger orders_stock after update of status on public.orders
  for each row execute function public.sync_stock_on_status();

-- ========== Dashboard ==========
create or replace function public.admin_stats()
returns table (total_orders bigint, new_orders bigint, cancelled_orders bigint,
               delivered_sales numeric, open_sales numeric)
language sql stable security invoker set search_path = '' as $$
  select count(*),
    count(*) filter (where status = 'new'),
    count(*) filter (where status = 'cancelled'),
    coalesce(sum(subtotal) filter (where status = 'delivered'), 0),
    coalesce(sum(subtotal) filter (where status in ('new','confirmed','shipped')), 0)
  from public.orders
  having public.is_admin();
$$;

-- ========== Row Level Security ==========
alter table public.admins           enable row level security;
alter table public.categories       enable row level security;
alter table public.products         enable row level security;
alter table public.product_images   enable row level security;
alter table public.product_variants enable row level security;
alter table public.governorates     enable row level security;
alter table public.orders           enable row level security;
alter table public.order_items      enable row level security;

create policy "read own admin row" on public.admins for select to authenticated
  using (user_id = (select auth.uid()));

create policy "public read" on public.categories for select using (true);
create policy "public read" on public.governorates for select
  using (is_active or public.is_admin());
create policy "public read" on public.products for select
  using (is_active or public.is_admin());
create policy "public read" on public.product_images for select using (
  exists (select 1 from public.products p where p.id = product_id));
create policy "public read" on public.product_variants for select using (
  exists (select 1 from public.products p where p.id = product_id));

create policy "admin write" on public.categories for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "admin write" on public.governorates for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "admin write" on public.products for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "admin write" on public.product_images for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "admin write" on public.product_variants for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "admin read" on public.orders for select to authenticated
  using (public.is_admin());
create policy "admin update" on public.orders for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "admin read" on public.order_items for select to authenticated
  using (public.is_admin());

-- ========== Table and function permissions ==========
revoke all on public.admins, public.categories, public.products, public.product_images,
  public.product_variants, public.governorates, public.orders, public.order_items
  from anon, authenticated;

grant select on public.categories, public.products, public.product_images,
  public.product_variants, public.governorates to anon, authenticated;
grant insert, update, delete on public.categories, public.products,
  public.product_images, public.product_variants, public.governorates to authenticated;
grant select on public.admins, public.orders, public.order_items to authenticated;
grant update (status) on public.orders to authenticated;

revoke execute on function public.create_order(uuid,text,text,smallint,text,text,text,jsonb,numeric),
  public.admin_stats(), public.sync_stock_on_status() from public, anon, authenticated;
grant execute on function public.create_order(uuid,text,text,smallint,text,text,text,jsonb,numeric)
  to anon, authenticated;
grant execute on function public.admin_stats() to authenticated;
grant execute on function public.is_admin(), public.normalize_ar(text) to anon, authenticated;

-- ========== Image storage ==========
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images', 'product-images', true, 3145728,
        array['image/jpeg','image/png','image/webp']);

create policy "admin manages product images" on storage.objects for all to authenticated
  using (bucket_id = 'product-images' and public.is_admin())
  with check (bucket_id = 'product-images' and public.is_admin());

-- ========== Seed data ==========
insert into public.categories (slug, name_ar, sort_order) values
  ('men','رجالي',1), ('women','حريمي',2), ('kids','أطفال',3);

-- PLACEHOLDER fees (EGP): change them to your courier's real prices
insert into public.governorates (name_ar, shipping_fee) values
  ('القاهرة',60),('الجيزة',60),('القليوبية',65),('الإسكندرية',70),('البحيرة',75),
  ('مطروح',100),('الدقهلية',75),('الشرقية',75),('الغربية',75),('المنوفية',75),
  ('كفر الشيخ',75),('دمياط',75),('بورسعيد',75),('الإسماعيلية',75),('السويس',75),
  ('الفيوم',85),('بني سويف',85),('المنيا',85),('أسيوط',90),('سوهاج',90),
  ('قنا',95),('الأقصر',95),('أسوان',100),('البحر الأحمر',100),
  ('الوادي الجديد',110),('شمال سيناء',110),('جنوب سيناء',110);

commit;

-- ========== AFTER running: make yourself admin ==========
-- 1) Authentication > Users > Add user (your email + a strong password)
-- 2) Turn OFF "Allow new users to sign up" in the Authentication settings
-- 3) Run:
--    insert into public.admins (user_id)
--    select id from auth.users where email = 'YOUR_EMAIL';
