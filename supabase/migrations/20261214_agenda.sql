-- Tanggal dan lokasi untuk Agenda. Hanya menambah.
alter table public.halaman add column if not exists tanggal date, add column if not exists lokasi text;
