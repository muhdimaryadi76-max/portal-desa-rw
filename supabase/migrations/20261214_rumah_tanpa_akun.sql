-- Pendataan rumah yang penghuninya belum punya akun. Hanya menambah.
begin;

create table public.rumah_warga (
  id uuid primary key default gen_random_uuid(),
  rt text not null check (rt in ('RT 03','RT 04')),
  nama text not null check (length(trim(nama)) > 0),
  nik text not null default '' check (nik = '' or nik ~ '^[0-9]{16}$'),
  kk text not null default '' check (kk = '' or kk ~ '^[0-9]{16}$'),
  alamat text not null check (length(trim(alamat)) > 0),
  no_rumah text not null check (length(trim(no_rumah)) > 0),
  blok text not null default '',
  wa text not null default '',
  jumlah_jiwa int not null default 1 check (jumlah_jiwa between 1 and 30),
  keterangan text not null default '',
  foto text check (foto is null or foto ~ ('^' || id::text || '/[A-Za-z0-9_.-]+$')),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
alter table public.rumah_warga enable row level security;
create policy rumah_warga_baca on public.rumah_warga for select to authenticated
  using (public.is_pengawas() or (public.current_role_name() = 'admin_rt' and rt = public.current_rt()));
create policy rumah_warga_kelola on public.rumah_warga for all to authenticated
  using (public.current_role_name() = 'super_admin' or (public.current_role_name() = 'admin_rt' and rt = public.current_rt()))
  with check (public.current_role_name() = 'super_admin' or (public.current_role_name() = 'admin_rt' and rt = public.current_rt()));
revoke all on public.rumah_warga from anon, authenticated;
-- id tidak boleh dipilih klien: id dipakai sebagai nama folder foto
grant select, delete on public.rumah_warga to authenticated;
grant insert (rt,nama,nik,kk,alamat,no_rumah,blok,wa,jumlah_jiwa,keterangan,foto) on public.rumah_warga to authenticated;
grant update (rt,nama,nik,kk,alamat,no_rumah,blok,wa,jumlah_jiwa,keterangan,foto) on public.rumah_warga to authenticated;

-- Foto: folder bernama id rumah; RT hanya untuk rumah di wilayahnya
create or replace function public.boleh_rumah(p_folder text) returns boolean
language sql stable security definer set search_path to 'public' as
$$ select coalesce(
     p_folder = auth.uid()::text
     or current_role_name() = 'super_admin'
     or (current_role_name() = 'admin_rt' and (
          exists (select 1 from public.profiles where id::text = p_folder and rt = current_rt())
          or exists (select 1 from public.rumah_warga where id::text = p_folder and rt = current_rt()))),
   false) $$;

commit;
