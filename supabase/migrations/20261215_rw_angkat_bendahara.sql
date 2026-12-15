-- Admin RW boleh mengangkat warga aktif menjadi Bendahara dan mengembalikannya. Peran lain tetap khusus Super Admin.
create or replace function public.atur_peran(p_id uuid, p_role text, p_rt text default null) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v_peran text := current_role_name(); t public.profiles;
begin
  if v_peran is distinct from 'super_admin' and v_peran is distinct from 'rw' then raise exception 'Tidak berwenang'; end if;
  if p_id = auth.uid() then raise exception 'Tidak bisa mengubah peran sendiri'; end if;
  if v_peran = 'rw' then
    select * into t from public.profiles where id = p_id for update;
    if not found or coalesce(p_role, '') not in ('bendahara', 'warga')
       or not coalesce((t.role = 'warga' and t.status_akun = 'Aktif') or t.role = 'bendahara', false) then
      raise exception 'Admin RW hanya boleh mengatur Bendahara dari akun warga yang aktif';
    end if;
    p_rt := null;
  end if;
  if p_role = 'admin_rt' and coalesce(p_rt, (select rt from public.profiles where id = p_id)) is null then
    raise exception 'Pilih RT untuk Admin RT';
  end if;
  update public.profiles
  set role = p_role, rt = coalesce(p_rt, rt),
      status_akun = case when p_role <> 'warga' then 'Aktif' else status_akun end
  where id = p_id;
  if not found then raise exception 'Akun tidak ditemukan'; end if;
end $$;
