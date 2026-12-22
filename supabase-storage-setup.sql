-- Haur Bangla Shop: product image upload setup
-- Run once in Supabase Dashboard -> SQL Editor
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images','product-images',true,10485760,array['image/jpeg','image/png','image/webp','image/gif'])
on conflict (id) do update set public=true, file_size_limit=10485760;

-- Anyone can view product images (public bucket)
drop policy if exists "product images public read" on storage.objects;
create policy "product images public read" on storage.objects
  for select using (bucket_id='product-images');

-- Upload/update/delete: anon key দিয়ে অ্যাডমিন পেজ থেকে আপলোডের জন্য।
-- NOTE: admin page is hidden but not authenticated; tighten later with Supabase Auth.
drop policy if exists "product images anon upload" on storage.objects;
create policy "product images anon upload" on storage.objects
  for insert with check (bucket_id='product-images');
drop policy if exists "product images anon update" on storage.objects;
create policy "product images anon update" on storage.objects
  for update using (bucket_id='product-images');
drop policy if exists "product images anon delete" on storage.objects;
create policy "product images anon delete" on storage.objects
  for delete using (bucket_id='product-images');

alter table public.products add column if not exists image_url text;
