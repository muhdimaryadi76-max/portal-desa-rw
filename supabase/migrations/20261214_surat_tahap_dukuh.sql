-- Alur surat: RT -> RW -> Dukuh. Nomor diberikan saat disahkan Dukuh.
begin;

alter table public.surat drop constraint surat_status_check;
update public.surat set status = 'Disetujui Dukuh' where status = 'Disetujui RW';
alter table public.surat add constraint surat_status_check
  check (status in ('Menunggu RT','Menunggu RW','Menunggu Dukuh','Disetujui Dukuh','Ditolak'));

create or replace function public.setujui_surat_rw(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  update public.surat set status = 'Menunggu Dukuh' where id = p_id and status = 'Menunggu RW' and is_rw();
  if not found then raise exception 'Tidak berwenang atau status tidak sesuai'; end if;
end $$;

create function public.setujui_surat_dukuh(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  update public.surat set status = 'Disetujui Dukuh'
  where id = p_id and status = 'Menunggu Dukuh' and coalesce(current_role_name() in ('dukuh','super_admin'), false);
  if not found then raise exception 'Tidak berwenang atau status tidak sesuai'; end if;
end $$;
revoke execute on function public.setujui_surat_dukuh(bigint) from public, anon;
grant execute on function public.setujui_surat_dukuh(bigint) to authenticated;

create or replace function public.tolak_surat(p_id bigint, p_alasan text) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  update public.surat set status = 'Ditolak', alasan_tolak = p_alasan
  where id = p_id and status in ('Menunggu RT','Menunggu RW','Menunggu Dukuh') and (
    current_role_name() = 'super_admin'
    or (current_role_name() = 'rw' and status = 'Menunggu RW')
    or (current_role_name() = 'dukuh' and status = 'Menunggu Dukuh')
    or (current_role_name() = 'admin_rt' and status = 'Menunggu RT' and rt = current_rt()));
  if not found then raise exception 'Tidak berwenang atau status tidak sesuai'; end if;
end $$;

create or replace function public.sahkan_surat() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if old.nomor_surat is not null then new.nomor_surat := old.nomor_surat; end if;
  if new.status = 'Disetujui Dukuh' and old.status is distinct from new.status then
    new.disahkan_at := now();
    if old.nomor_surat is null then
      new.nomor_surat := public.nomor_berikut(now(), new.rt);
      insert into public.surat_keluar (nomor, tanggal, perihal, tujuan, rt, surat_id)
      values (new.nomor_surat, (now() at time zone 'Asia/Jakarta')::date, new.jenis, new.nama_pemohon, new.rt, new.id);
    end if;
    new.data_pemohon := new.data_pemohon || jsonb_build_object(
      'ttd_rt', coalesce((select nama from public.pengurus
         where jabatan ~* ('ketua.*\yrt\s*0*' || ltrim(regexp_replace(new.rt, '\D', '', 'g'), '0') || '\y') order by urutan limit 1), ''),
      'ttd_rw', coalesce((select nama from public.pengurus where jabatan ~* 'ketua.*\yrw\y' order by urutan limit 1), ''),
      'ttd_dukuh', coalesce((select nama from public.pengurus where jabatan ~* 'dukuh' order by urutan limit 1), ''));
  end if;
  return new;
end $$;

commit;
