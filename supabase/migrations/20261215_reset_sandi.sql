-- Super Admin membuat kata sandi sementara untuk akun yang lupa sandi. Sandi lama tidak pernah bisa dilihat.
create or replace function public.reset_sandi(p_id uuid) returns text
language plpgsql security definer set search_path to 'public' as $$
declare acak bytea := extensions.gen_random_bytes(10); huruf text := 'abcdefghjkmnpqrstuvwxyz23456789'; baru text := '';
begin
  if current_role_name() is distinct from 'super_admin' then raise exception 'Tidak berwenang'; end if;
  if p_id = auth.uid() then raise exception 'Untuk akun sendiri pakai Ganti Sandi'; end if;
  if exists (select 1 from public.profiles where id = p_id and role = 'super_admin') then
    raise exception 'Sandi Super Admin lain tidak bisa direset';
  end if;
  for i in 0..9 loop
    baru := baru || substr(huruf, get_byte(acak, i) % length(huruf) + 1, 1);
  end loop;
  update auth.users set encrypted_password = extensions.crypt(baru, extensions.gen_salt('bf')), updated_at = now() where id = p_id;
  if not found then raise exception 'Akun tidak ditemukan'; end if;
  return baru;
end $$;

revoke execute on function public.reset_sandi(uuid) from public, anon;
grant execute on function public.reset_sandi(uuid) to authenticated;
