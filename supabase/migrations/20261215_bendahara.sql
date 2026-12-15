-- Peran Bendahara: konfirmasi iuran dan mengelola buku kas, tanpa melihat NIK/KK warga.
begin;

alter table public.profiles drop constraint profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('warga','admin_rt','rw','dukuh','bendahara','super_admin'));

create function public.is_keuangan() returns boolean
language sql stable security definer set search_path to 'public' as
$$ select coalesce(current_role_name() in ('bendahara','rw','super_admin'), false) $$;

-- Mencatat kas. Menghapus tetap hanya Super Admin.
alter policy kas_insert_rw on public.kas with check (is_keuangan());

create or replace function public.konfirmasi_iuran(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
declare i public.iuran; p public.profiles;
begin
  select * into i from public.iuran where id = p_id and status = 'Menunggu Konfirmasi' for update;
  if not found then raise exception 'Iuran tidak ditemukan'; end if;
  select * into p from public.profiles where id = i.profile_id;
  if not (is_keuangan() or coalesce(current_role_name() = 'admin_rt' and p.rt = current_rt(), false)) then
    raise exception 'Tidak berwenang';
  end if;
  update public.iuran set status = 'Lunas' where id = p_id;
  insert into public.kas (keterangan, jenis, nominal, created_by)
  values ('Iuran ' || i.bulan || ' - ' || coalesce(nullif(p.nama, ''), '-') || coalesce(' (' || p.rt || ')', ''), 'masuk', i.nominal, auth.uid());
end $$;

-- Daftar iuran dengan nama dan RT saja
create function public.rekap_iuran() returns table
  (id bigint, nama text, rt text, bulan text, nominal numeric, status text, created_at timestamptz)
language sql stable security definer set search_path to 'public' as
$$ select i.id::bigint, p.nama::text, p.rt::text, i.bulan::text, i.nominal::numeric, i.status::text, i.created_at::timestamptz
   from public.iuran i join public.profiles p on p.id = i.profile_id
   where public.is_keuangan() order by i.created_at desc $$;

-- Keluarga berakun aktif yang belum membayar atau mengklaim pada bulan tertentu
create function public.belum_iuran(p_bulan text) returns table (nama text, rt text)
language sql stable security definer set search_path to 'public' as
$$ select p.nama::text, p.rt::text from public.profiles p
   where public.is_keuangan() and p.role = 'warga' and p.status_akun = 'Aktif'
     and not exists (select 1 from public.iuran i where i.profile_id = p.id and i.bulan::text = p_bulan)
   order by p.rt, p.nama $$;

revoke execute on function public.is_keuangan(), public.rekap_iuran(), public.belum_iuran(text) from public, anon;
grant execute on function public.is_keuangan(), public.rekap_iuran(), public.belum_iuran(text) to authenticated;

commit;
