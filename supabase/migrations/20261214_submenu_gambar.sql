-- Sub-menu dan gambar. Hanya menambah, tidak menghapus apa pun.
begin;

alter table public.halaman add column if not exists induk text;
alter table public.halaman add column if not exists gambar text[] not null default '{}';
alter table public.blog_desa add column if not exists gambar text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('gambar', 'gambar', true, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy gambar_super_baca on storage.objects for select to authenticated
  using (bucket_id = 'gambar' and public.current_role_name() = 'super_admin');
create policy gambar_super_unggah on storage.objects for insert to authenticated
  with check (bucket_id = 'gambar' and public.current_role_name() = 'super_admin');
create policy gambar_super_hapus on storage.objects for delete to authenticated
  using (bucket_id = 'gambar' and public.current_role_name() = 'super_admin');

commit;
