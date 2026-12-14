-- Nomor pribadi pengurus: hanya warga terverifikasi yang membaca (sudah ada di database produksi)
begin;

create table public.kontak_pengurus (
  id int primary key default 1 check (id = 1),
  data jsonb not null default '{}'::jsonb
);
alter table public.kontak_pengurus enable row level security;
create policy kontak_warga_baca on public.kontak_pengurus for select to authenticated using (public.is_aktif());
create policy super_admin_semua on public.kontak_pengurus for all to authenticated
  using (public.current_role_name() = 'super_admin') with check (public.current_role_name() = 'super_admin');
revoke all on public.kontak_pengurus from anon;
insert into public.kontak_pengurus (id) values (1);

commit;
