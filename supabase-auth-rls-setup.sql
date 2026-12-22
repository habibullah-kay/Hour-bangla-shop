-- Haur Bangla Shop: Supabase Auth admin lock + RLS
-- Run ONCE in Supabase Dashboard -> SQL Editor, AFTER creating the admin
-- user in Authentication -> Users (see ADMIN-SETUP.md).
-- Then add that user to admin_users (last section, replace the email).

-- 1) Admin allowlist. No anon/authenticated policies on purpose:
--    only the dashboard / service role can change it.
create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text,
  created_at timestamptz not null default now()
);
alter table public.admin_users enable row level security;

create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.admin_users where user_id = auth.uid()
  );
$$;
revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to anon, authenticated;

-- 2) Drop every existing policy on products/orders so old permissive
--    policies cannot keep the tables open (policies are OR-ed).
do $$
declare r record;
begin
  for r in select policyname, tablename from pg_policies
           where schemaname = 'public' and tablename in ('products','orders')
  loop
    execute format('drop policy if exists %I on public.%I', r.policyname, r.tablename);
  end loop;
end $$;

alter table public.products enable row level security;
alter table public.orders enable row level security;

-- 3) Products: anyone can read; only allowlisted admins can change.
create policy "products public read" on public.products
  for select to anon, authenticated using (true);
create policy "products admin insert" on public.products
  for insert to authenticated with check (public.is_admin());
create policy "products admin update" on public.products
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "products admin delete" on public.products
  for delete to authenticated using (public.is_admin());

-- 4) Orders: guests can place an order; only admins can read/change.
--    Customers track via track_order() below (status only, no personal data).
create policy "orders guest insert" on public.orders
  for insert to anon, authenticated with check (true);
create policy "orders admin read" on public.orders
  for select to authenticated using (public.is_admin());
create policy "orders admin update" on public.orders
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "orders admin delete" on public.orders
  for delete to authenticated using (public.is_admin());

create or replace function public.track_order(q text)
returns table(order_id text, status text)
language sql stable security definer set search_path = public
as $$
  select o.order_id::text, o.status::text
  from public.orders o
  where o.order_id::text = q
  order by o.created_at desc
  limit 5;
$$;
revoke all on function public.track_order(text) from public;
grant execute on function public.track_order(text) to anon, authenticated;

-- 5) Product images: public read; only admins upload/update/delete.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images','product-images',true,10485760,
        array['image/jpeg','image/png','image/webp','image/gif'])
on conflict (id) do update
  set public = true, file_size_limit = 10485760;

do $$
declare r record;
begin
  for r in select policyname from pg_policies
           where schemaname = 'storage' and tablename = 'objects'
             and (coalesce(qual,'') like '%product-images%'
                  or coalesce(with_check,'') like '%product-images%')
  loop
    execute format('drop policy if exists %I on storage.objects', r.policyname);
  end loop;
end $$;

create policy "product-images public read" on storage.objects
  for select to anon, authenticated using (bucket_id = 'product-images');
create policy "product-images admin insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'product-images' and public.is_admin());
create policy "product-images admin update" on storage.objects
  for update to authenticated
  using (bucket_id = 'product-images' and public.is_admin())
  with check (bucket_id = 'product-images' and public.is_admin());
create policy "product-images admin delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'product-images' and public.is_admin());

-- 6) Add YOUR admin user. Replace the email with the one you created in
--    Authentication -> Users, then run just this statement.
-- insert into public.admin_users (user_id, email)
-- select id, email from auth.users where email = 'YOUR-ADMIN-EMAIL@example.com'
-- on conflict (user_id) do nothing;

-- 7) Customer accounts: profile + orders linked to the account.
--    Customers sign up on the website (Authentication sign-ups stay ON);
--    they are NOT admins unless added to admin_users above.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text, mobile text, address text,
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;
do $$
declare r record;
begin
  for r in select policyname from pg_policies
           where schemaname='public' and tablename='profiles'
  loop execute format('drop policy if exists %I on public.profiles', r.policyname); end loop;
end $$;
create policy "profiles own read" on public.profiles
  for select to authenticated using (id = auth.uid() or public.is_admin());
create policy "profiles own insert" on public.profiles
  for insert to authenticated with check (id = auth.uid());
create policy "profiles own update" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

alter table public.orders add column if not exists user_id uuid
  references auth.users(id) on delete set null;

-- Replace order read/insert policies: guests order with user_id null,
-- logged-in customers order as themselves and read only their own orders.
drop policy if exists "orders guest insert" on public.orders;
drop policy if exists "orders admin read" on public.orders;
create policy "orders insert" on public.orders
  for insert to anon, authenticated
  with check (user_id is null or user_id = auth.uid());
create policy "orders own or admin read" on public.orders
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- 8) Table privileges (RLS above still decides which rows).
grant select on public.products to anon, authenticated;
grant insert, update, delete on public.products to authenticated;
grant insert on public.orders to anon, authenticated;
grant select, update, delete on public.orders to authenticated;
grant select, insert, update on public.profiles to authenticated;

-- 9) Place order RPC: guests and logged-in customers save reliably;
--    user_id is taken from auth.uid() server-side, never from the page.
create or replace function public.place_order(p_order_id text,p_customer_name text,p_mobile text,p_address text,p_product_name text)
returns text language plpgsql security definer set search_path=public as $$
begin
  if p_order_id !~ '^[0-9]{8}$' then raise exception 'invalid order id'; end if;
  if length(trim(coalesce(p_customer_name,'')))<1 or length(trim(coalesce(p_mobile,'')))<1
     or length(trim(coalesce(p_product_name,'')))<1 then raise exception 'missing order fields'; end if;
  insert into public.orders(order_id,customer_name,mobile,address,product_name,status,user_id)
  values(p_order_id,trim(p_customer_name),trim(p_mobile),coalesce(p_address,''),p_product_name,'নতুন',auth.uid());
  return p_order_id;
end $$;
revoke all on function public.place_order(text,text,text,text,text) from public;
grant execute on function public.place_order(text,text,text,text,text) to anon, authenticated;

-- 10) Admin-only account list: every Auth account (email/Google) joined
--     with its profile. Non-admins get an error; anon cannot execute it.
create or replace function public.admin_list_accounts()
returns table(id uuid,email text,name text,mobile text,address text,
              created_at timestamptz,last_sign_in_at timestamptz,provider text)
language plpgsql stable security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'not admin'; end if;
  return query
    select u.id, u.email::text,
           coalesce(nullif(p.name,''), u.raw_user_meta_data->>'full_name',
                    u.raw_user_meta_data->>'name','')::text,
           coalesce(nullif(p.mobile,''), u.raw_user_meta_data->>'mobile','')::text,
           coalesce(p.address,'')::text,
           u.created_at, u.last_sign_in_at,
           coalesce(u.raw_app_meta_data->>'provider','email')::text
    from auth.users u
    left join public.profiles p on p.id = u.id
    order by u.created_at desc;
end $$;
revoke all on function public.admin_list_accounts() from public, anon;
grant execute on function public.admin_list_accounts() to authenticated;

-- 11) Full admin panel: product stock/category/active + shop settings.
alter table public.products add column if not exists stock integer;
alter table public.products add column if not exists old_price numeric;
alter table public.products add column if not exists category text;
alter table public.products add column if not exists is_active boolean not null default true;
create table if not exists public.shop_settings (
  id integer primary key check (id = 1),
  shop_name text, phone text, notice text,
  delivery_charge numeric,
  updated_at timestamptz not null default now()
);
alter table public.shop_settings enable row level security;
do $$
declare r record;
begin
  for r in select policyname from pg_policies
           where schemaname='public' and tablename='shop_settings'
  loop execute format('drop policy if exists %I on public.shop_settings', r.policyname); end loop;
end $$;
create policy "settings public read" on public.shop_settings
  for select to anon, authenticated using (true);
create policy "settings admin insert" on public.shop_settings
  for insert to authenticated with check (public.is_admin());
create policy "settings admin update" on public.shop_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
grant select on public.shop_settings to anon, authenticated;
grant insert, update on public.shop_settings to authenticated;
insert into public.shop_settings (id, shop_name, phone)
values (1, 'Haur Bangla Shop', '01929-837040')
on conflict (id) do nothing;

-- 12) Admin order status: re-assert update/delete policy + grants, and an
--     admin-only RPC the panel uses first (returns rows changed, 0 = not saved).
drop policy if exists "orders admin update" on public.orders;
create policy "orders admin update" on public.orders
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "orders admin delete" on public.orders;
create policy "orders admin delete" on public.orders
  for delete to authenticated using (public.is_admin());
grant select, update, delete on public.orders to authenticated;
create or replace function public.admin_set_order_status(p_order_id text,p_status text)
returns integer language plpgsql security definer set search_path=public as $$
declare n integer;
begin
  if not public.is_admin() then raise exception 'not admin'; end if;
  if p_status not in ('নতুন','নিশ্চিত','প্যাকিং','পাঠানো','ডেলিভারি সম্পন্ন','বাতিল')
    then raise exception 'invalid status'; end if;
  update public.orders set status=p_status where order_id::text=p_order_id;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.admin_set_order_status(text,text) from public, anon;
grant execute on function public.admin_set_order_status(text,text) to authenticated;
