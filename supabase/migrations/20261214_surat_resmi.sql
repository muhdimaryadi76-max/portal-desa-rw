-- Surat pengantar resmi: data pemohon, penandatangan, dan tanggal pengesahan. Hanya menambah.
begin;

alter table public.surat
  add column data_pemohon jsonb not null default '{}'::jsonb,
  add column disahkan_at timestamptz;

-- Berjalan sesudah t_surat_fill (urutan abjad). NIK, KK, dan alamat diambil dari database, bukan dari klien.
create function public.lengkapi_surat() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare p public.profiles; v_nik text;
begin
  select * into p from public.profiles where id = new.pemohon_id;
  select nik into v_nik from public.anggota_keluarga where profile_id = new.pemohon_id and nama = new.nama_pemohon limit 1;
  if v_nik is null and new.nama_pemohon = p.nama then v_nik := p.nik; end if;
  if v_nik is null then raise exception 'Pemohon harus terdaftar di Kartu Keluarga Anda'; end if;
  new.disahkan_at := null;
  new.data_pemohon := coalesce((
      select jsonb_object_agg(k, left(trim(v), 60)) from jsonb_each_text(coalesce(new.data_pemohon, '{}'::jsonb)) x(k, v)
      where k in ('tempat_lahir','tgl_lahir','jk','agama','pekerjaan','status_kawin','warga_negara')), '{}'::jsonb)
    || jsonb_build_object('nik', v_nik, 'kk', coalesce(p.kk, ''),
         'alamat', case when coalesce(p.alamat, '') <> '' then p.alamat || ' No. ' || p.no_rumah else coalesce(p.blok, '') end);
  return new;
end $$;
create trigger t_surat_lengkapi before insert on public.surat for each row execute function public.lengkapi_surat();

-- Saat RW mengesahkan: catat tanggal dan nama penandatangan
create function public.sahkan_surat() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if new.status = 'Disetujui RW' and old.status is distinct from new.status then
    new.disahkan_at := now();
    new.data_pemohon := new.data_pemohon || jsonb_build_object(
      'ttd_rt', coalesce((select nama from public.pengurus where lower(trim(jabatan)) = lower('ketua ' || new.rt) order by urutan limit 1), ''),
      'ttd_rw', coalesce((select nama from public.pengurus where lower(trim(jabatan)) = 'ketua rw' order by urutan limit 1), ''));
  end if;
  return new;
end $$;
create trigger t_surat_sahkan before update on public.surat for each row execute function public.sahkan_surat();

revoke execute on function public.lengkapi_surat(), public.sahkan_surat() from public, anon, authenticated;

commit;
