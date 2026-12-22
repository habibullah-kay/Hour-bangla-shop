-- Haur Bangla Shop: product image upload setup
-- Run once in Supabase Dashboard -> SQL Editor
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images','product-images',true,10485760,array['image/jpeg','image/png','image/webp','image/gif'])
on conflict (id) do update set public=true, file_size_limit=10485760;

-- Anyone can view product images (public bucket)
drop policy if exists "product-images public read" on storage.objects;
create policy "product-images public read" on storage.objects
  for select to anon, authenticated using (bucket_id='product-images');

-- Upload/update/delete: শুধু লগইন করা অ্যাডমিন (admin_users তালিকা)।
-- আগে supabase-auth-rls-setup.sql চালান; ওটাই এই পলিসিগুলোও বসায়।
drop policy if exists "product-images admin insert" on storage.objects;
create policy "product-images admin insert" on storage.objects
  for insert to authenticated with check (bucket_id='product-images' and public.is_admin());
drop policy if exists "product-images admin update" on storage.objects;
create policy "product-images admin update" on storage.objects
  for update to authenticated using (bucket_id='product-images' and public.is_admin()) with check (bucket_id='product-images' and public.is_admin());
drop policy if exists "product-images admin delete" on storage.objects;
create policy "product-images admin delete" on storage.objects
  for delete to authenticated using (bucket_id='product-images' and public.is_admin());

alter table public.products add column if not exists image_url text;
