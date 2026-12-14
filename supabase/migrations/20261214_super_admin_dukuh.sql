-- Portal Desa RW: peran Super Admin & Dukuh, serta penolakan surat.
-- Satu transaksi: kalau ada satu baris gagal, tidak ada yang berubah.
begin;

-- 1. Peran dan status baru
alter table public.profiles drop constraint profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('warga','admin_rt','rw','dukuh','super_admin'));

alter table public.surat drop constraint surat_status_check;
alter table public.surat add constraint surat_status_check
  check (status in ('Menunggu RT','Menunggu RW','Disetujui RW','Ditolak'));
alter table public.surat add column if not exists alasan_tolak text;

-- 2. Fungsi bantu
create or replace function public.is_rw() returns boolean
language sql stable security definer set search_path to 'public' as
$$ select coalesce(current_role_name() in ('rw','super_admin'), false) $$;

create or replace function public.is_pengawas() returns boolean
language sql stable security definer set search_path to 'public' as
$$ select coalesce(current_role_name() in ('rw','super_admin','dukuh'), false) $$;

-- 3. Hak baca: RW, Super Admin, Dukuh melihat semua; RT hanya RT-nya; warga hanya miliknya
alter policy profiles_select on public.profiles using (
  id = auth.uid() or is_pengawas() or (current_role_name() = 'admin_rt' and rt = current_rt()));
alter policy surat_select on public.surat using (
  pemohon_id = auth.uid() or is_pengawas() or (current_role_name() = 'admin_rt' and rt = current_rt()));
alter policy laporan_select on public.laporan using (
  profile_id = auth.uid() or is_pengawas() or (current_role_name() = 'admin_rt' and rt = current_rt()));
alter policy anggota_select on public.anggota_keluarga using (
  profile_id = auth.uid() or is_pengawas() or (current_role_name() = 'admin_rt' and exists (
    select 1 from public.profiles p where p.id = anggota_keluarga.profile_id and p.rt = current_rt())));
alter policy iuran_select on public.iuran using (
  profile_id = auth.uid() or is_pengawas() or (current_role_name() = 'admin_rt' and exists (
    select 1 from public.profiles p where p.id = iuran.profile_id and p.rt = current_rt())));

-- 4. Hak tulis
--    Super Admin: semuanya. Admin RW: kas dan pengumuman. Dukuh: membuat pengumuman.
--    Admin RT: hanya persetujuan (lewat fungsi di bagian 5).
--    Blog, info pemda, dan identitas situs: khusus Super Admin.
alter policy kas_insert_rw on public.kas with check (is_rw());
alter policy pengumuman_rw_write on public.pengumuman using (is_rw()) with check (is_rw());
drop policy blog_rw_write on public.blog_desa;
drop policy pemda_rw_write on public.info_pemda;
drop policy settings_rw_update on public.site_settings;
create policy pengumuman_dukuh_insert on public.pengumuman for insert to authenticated
  with check (current_role_name() = 'dukuh');

do $$
declare t text;
begin
  foreach t in array array['anggota_keluarga','surat','iuran','kas','pengumuman','laporan','umkm','blog_desa','info_pemda','site_settings']
  loop
    execute format('create policy super_admin_semua on public.%I for all to authenticated
      using (public.current_role_name() = ''super_admin'')
      with check (public.current_role_name() = ''super_admin'')', t);
    -- Aman untuk peran lain: tanpa policy yang mengizinkan, RLS tetap menolak
    execute format('grant update, delete on public.%I to authenticated', t);
  end loop;
end $$;

-- 5. Alur persetujuan
create or replace function public.aktivasi_akun(p_id uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  update public.profiles set status_akun = 'Aktif'
  where id = p_id and nama <> '' and rt is not null
    and (is_rw() or (current_role_name() = 'admin_rt' and rt = current_rt()));
  if not found then raise exception 'Tidak berwenang atau data warga belum lengkap'; end if;
end $$;

create or replace function public.verifikasi_surat_rt(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  update public.surat set status = 'Menunggu RW'
  where id = p_id and status = 'Menunggu RT'
    and (current_role_name() = 'super_admin' or (current_role_name() = 'admin_rt' and rt = current_rt()));
  if not found then raise exception 'Tidak berwenang atau status tidak sesuai'; end if;
end $$;

create or replace function public.setujui_surat_rw(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  update public.surat
  set status = 'Disetujui RW',
      nomor_surat = lpad(nextval('public.surat_seq')::text, 3, '0') || '/RW/' ||
        (array['I','II','III','IV','V','VI','VII','VIII','IX','X','XI','XII'])[extract(month from now())::int] ||
        '/' || extract(year from now())::int
  where id = p_id and status = 'Menunggu RW' and is_rw();
  if not found then raise exception 'Tidak berwenang atau status tidak sesuai'; end if;
end $$;

create or replace function public.konfirmasi_iuran(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
declare i public.iuran; p public.profiles;
begin
  select * into i from public.iuran where id = p_id and status = 'Menunggu Konfirmasi';
  if not found then raise exception 'Iuran tidak ditemukan'; end if;
  select * into p from public.profiles where id = i.profile_id;
  if not (is_rw() or coalesce(current_role_name() = 'admin_rt' and p.rt = current_rt(), false)) then
    raise exception 'Tidak berwenang';
  end if;
  update public.iuran set status = 'Lunas' where id = p_id;
  insert into public.kas (keterangan, jenis, nominal, created_by)
  values ('Iuran ' || i.bulan || ' - ' || p.nama || ' (' || p.rt || ')', 'masuk', i.nominal, auth.uid());
end $$;

create or replace function public.tolak_surat(p_id bigint, p_alasan text) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  update public.surat set status = 'Ditolak', alasan_tolak = p_alasan
  where id = p_id and status in ('Menunggu RT','Menunggu RW') and (
    current_role_name() = 'super_admin'
    or (current_role_name() = 'rw' and status = 'Menunggu RW')
    or (current_role_name() = 'admin_rt' and status = 'Menunggu RT' and rt = current_rt()));
  if not found then raise exception 'Tidak berwenang atau status tidak sesuai'; end if;
end $$;

-- 6. Hanya Super Admin yang boleh mengangkat pengurus
create or replace function public.atur_peran(p_id uuid, p_role text, p_rt text default null) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if current_role_name() is distinct from 'super_admin' then raise exception 'Tidak berwenang'; end if;
  if p_id = auth.uid() then raise exception 'Tidak bisa mengubah peran sendiri'; end if;
  if p_role = 'admin_rt' and coalesce(p_rt, (select rt from public.profiles where id = p_id)) is null then
    raise exception 'Pilih RT untuk Admin RT';
  end if;
  update public.profiles
  set role = p_role, rt = coalesce(p_rt, rt),
      status_akun = case when p_role <> 'warga' then 'Aktif' else status_akun end
  where id = p_id;
  if not found then raise exception 'Akun tidak ditemukan'; end if;
end $$;

revoke execute on function public.is_rw(), public.is_pengawas(),
  public.tolak_surat(bigint, text), public.atur_peran(uuid, text, text) from public, anon;
grant execute on function public.is_rw(), public.is_pengawas(),
  public.tolak_surat(bigint, text), public.atur_peran(uuid, text, text) to authenticated;

-- Super Admin mengubah data atau menghapus akun warga
create or replace function public.ubah_warga(p_id uuid, p_nama text, p_rt text, p_blok text, p_wa text, p_status text) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if current_role_name() is distinct from 'super_admin' then raise exception 'Tidak berwenang'; end if;
  update public.profiles set nama = p_nama, rt = p_rt, blok = p_blok, wa = p_wa, status_akun = p_status
  where id = p_id;
  if not found then raise exception 'Akun tidak ditemukan'; end if;
end $$;

create or replace function public.hapus_akun(p_id uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if current_role_name() is distinct from 'super_admin' then raise exception 'Tidak berwenang'; end if;
  if p_id = auth.uid() then raise exception 'Tidak bisa menghapus akun sendiri'; end if;
  update public.kas set created_by = null where created_by = p_id;
  delete from auth.users where id = p_id;
  if not found then raise exception 'Akun tidak ditemukan'; end if;
end $$;

revoke execute on function public.ubah_warga(uuid, text, text, text, text, text), public.hapus_akun(uuid) from public, anon;
grant execute on function public.ubah_warga(uuid, text, text, text, text, text), public.hapus_akun(uuid) to authenticated;

-- 7. Akun yang belum diaktifkan RT belum boleh melihat data warga atau mengajukan apa pun
create or replace function public.is_aktif() returns boolean
language sql stable security definer set search_path to 'public' as
$$ select exists (select 1 from public.profiles
     where id = auth.uid() and (status_akun = 'Aktif' or role <> 'warga')) $$;
revoke execute on function public.is_aktif() from public, anon;
grant execute on function public.is_aktif() to authenticated;

alter policy kas_select on public.kas using (is_aktif());
alter policy pengumuman_select on public.pengumuman using (is_aktif());
alter policy umkm_select on public.umkm using (is_aktif());
alter policy surat_insert on public.surat with check (pemohon_id = auth.uid() and is_aktif());
alter policy laporan_insert on public.laporan with check (profile_id = auth.uid() and is_aktif());
alter policy umkm_insert on public.umkm with check (owner_id = auth.uid() and is_aktif());
alter policy iuran_insert on public.iuran with check (
  profile_id = auth.uid() and status = 'Menunggu Konfirmasi' and is_aktif());


-- 8. Daftar cukup NIK + kata sandi; data diri dilengkapi setelah masuk
alter table public.profiles alter column rt drop not null;
alter table public.profiles alter column nik drop not null;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare v_nik text;
begin
  if new.email like '%@warga.rw-portal.id' then
    v_nik := split_part(new.email, '@', 1);
    if v_nik !~ '^[0-9]{16}$' then raise exception 'NIK harus 16 digit'; end if;
  end if;
  insert into public.profiles (id, nik, nama, kk, blok, wa) values (new.id, v_nik, '', '', '', '');
  return new;
end $$;

create or replace function public.lengkapi_data(p_nama text, p_kk text, p_rt text, p_blok text, p_wa text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v_nik text;
begin
  if trim(p_nama) = '' or p_kk !~ '^[0-9]{16}$' or p_rt is null then
    raise exception 'Nama, No. KK 16 digit, dan RT wajib diisi';
  end if;
  update public.profiles set nama = trim(p_nama), kk = p_kk, rt = p_rt, blok = trim(p_blok), wa = trim(p_wa)
  where id = auth.uid() and status_akun = 'Menunggu Verifikasi'
  returning nik into v_nik;
  if not found then raise exception 'Data sudah diverifikasi, hubungi pengurus'; end if;
  delete from public.anggota_keluarga where profile_id = auth.uid() and hubungan = 'Kepala Keluarga';
  if v_nik is not null then
    insert into public.anggota_keluarga (profile_id, nama, nik, hubungan, status)
    values (auth.uid(), trim(p_nama), v_nik, 'Kepala Keluarga', 'Warga Baru');
  end if;
end $$;
revoke execute on function public.lengkapi_data(text, text, text, text, text) from public, anon;
grant execute on function public.lengkapi_data(text, text, text, text, text) to authenticated;

commit;
