-- =====================================================================
-- v7.8 – Thống kê truy cập (tab "Truy cập", chỉ Trợ lý TGĐ)
-- Chạy trong Supabase › SQL Editor. Chạy lại nhiều lần không sao.
-- Gỡ: db/v7.8_thong_ke_truy_cap_rollback.sql (giữ dữ liệu đã ghi).
--
-- Dựa trên gói access-stats, nối với app:
--   người dùng = nguoi_dung.id (= auth.uid()), chưa khóa
--   phòng ban  = employees.department theo email (giống tab Người dùng)
--   quản trị   = trợ lý của lãnh đạo la_tgd (Trợ lý TGĐ)
-- Bảng access_log: chỉ ghi thêm. Không xóa hẳn (trigger chặn), không sửa
-- trừ đánh dấu xóa (deleted_at, deleted_by).
-- Client không đọc / ghi bảng trực tiếp; mọi thứ đi qua 2 hàm
-- fn_log_access() và fn_access_stats().
-- =====================================================================
begin;

-- ---------------- 1. Bảng ----------------
create table if not exists public.access_log (
  id             bigint generated always as identity primary key,
  nguoi_dung_id  uuid         not null references public.nguoi_dung(id),
  phong_ban      text,                                    -- phòng ban lúc vào (để thống kê theo phòng)
  visited_at     timestamptz  not null default now(),
  created_at     timestamptz  not null default now(),
  created_by     uuid         default auth.uid(),
  deleted_at     timestamptz,
  deleted_by     uuid
);
create index if not exists ix_access_log_nguoi_dung_time on public.access_log(nguoi_dung_id, visited_at desc) where deleted_at is null;
create index if not exists ix_access_log_time on public.access_log(visited_at desc) where deleted_at is null;

alter table public.access_log enable row level security;   -- không có policy: chỉ đi qua hàm
revoke all on public.access_log from anon, authenticated;

-- ---------------- 2. Chặn xóa hẳn / chặn sửa ----------------
create or replace function public.stk_access_log_guard() returns trigger
language plpgsql as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Không được xóa dữ liệu bảng access_log. Đánh dấu deleted_at thay cho xóa.' using errcode = '42501';
  end if;
  -- UPDATE: chỉ cho đánh dấu xóa
  if (new.id, new.nguoi_dung_id, new.phong_ban, new.visited_at, new.created_at, new.created_by)
     is distinct from (old.id, old.nguoi_dung_id, old.phong_ban, old.visited_at, old.created_at, old.created_by) then
    raise exception 'access_log chỉ ghi thêm: chỉ được đánh dấu xóa (deleted_at, deleted_by).' using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists stk_access_log_no_delete on public.access_log;
create trigger stk_access_log_no_delete before delete on public.access_log
  for each row execute function public.stk_access_log_guard();
drop trigger if exists stk_access_log_no_update on public.access_log;
create trigger stk_access_log_no_update before update on public.access_log
  for each row execute function public.stk_access_log_guard();

-- ---------------- 3. Kết nối với app ----------------
-- Id người đang đăng nhập (tài khoản chưa khóa), null nếu không có quyền vào app
create or replace function public.acc_me() returns uuid
language sql stable security definer set search_path = public as $$
  select u.id from public.nguoi_dung u
   where u.id = auth.uid() and u.deleted_at is null
$$;

-- Phòng ban của người đó: employees.department, so theo email
create or replace function public.acc_me_group() returns text
language sql stable security definer set search_path = public as $$
  select nullif(trim(e.department), '')
    from public.nguoi_dung u
    join public.employees e on lower(trim(e.email)) = lower(trim(u.email))
   where u.id = auth.uid()
   limit 1
$$;

-- Chỉ Trợ lý TGĐ
create or replace function public.acc_require_admin() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (
    select 1 from public.nguoi_dung u
      join public.lanh_dao l on l.id = u.lanh_dao_id
     where u.id = auth.uid() and u.deleted_at is null
       and u.vai_tro = 'tro_ly' and l.la_tgd and l.deleted_at is null) then
    raise exception 'Chỉ Trợ lý TGĐ được xem thống kê truy cập' using errcode = '42501';
  end if;
end $$;

-- ---------------- 4. Ghi lượt (mọi người đăng nhập) ----------------
-- Mở lại trong 30 phút không tính thêm. Khóa theo người để 2 tab mở cùng lúc không ghi 2 lượt.
create or replace function public.fn_log_access() returns void
language plpgsql security definer set search_path = public as $$
declare v_me uuid := public.acc_me();
begin
  if v_me is null then return; end if;
  perform pg_advisory_xact_lock(hashtext('stk_access_log'), hashtext(v_me::text));
  if exists (select 1 from public.access_log a
              where a.nguoi_dung_id = v_me and a.deleted_at is null
                and a.visited_at > now() - interval '30 minutes') then
    return;
  end if;
  insert into public.access_log(nguoi_dung_id, phong_ban, created_by)
  values (v_me, public.acc_me_group(), v_me);
end $$;

-- ---------------- 5. Thống kê (chỉ Trợ lý TGĐ) ----------------
-- Trả đúng định dạng access-stats.js cần: since, first, visits [[id, epoch, phòng ban]], last {id: epoch}
create or replace function public.fn_access_stats(p_days int default 400) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_days int := least(greatest(coalesce(p_days, 400), 1), 730);
begin
  perform public.acc_require_admin();
  return jsonb_build_object(
    'since', now() - make_interval(days => v_days),
    'first', (select min(a.visited_at) from public.access_log a where a.deleted_at is null),
    'visits', coalesce((
      select jsonb_agg(jsonb_build_array(a.nguoi_dung_id::text, floor(extract(epoch from a.visited_at))::bigint, a.phong_ban)
                       order by a.visited_at)
        from public.access_log a
       where a.deleted_at is null and a.visited_at > now() - make_interval(days => v_days)), '[]'::jsonb),
    'last', coalesce((
      select jsonb_object_agg(x.nguoi_dung_id::text, floor(extract(epoch from x.last_at))::bigint)
        from (select a.nguoi_dung_id, max(a.visited_at) as last_at
                from public.access_log a where a.deleted_at is null
               group by a.nguoi_dung_id) x), '{}'::jsonb));
end $$;

-- ---------------- 6. Quyền ----------------
revoke execute on function public.acc_me(), public.acc_me_group(), public.acc_require_admin() from public, anon, authenticated;
revoke execute on function public.stk_access_log_guard() from public, anon, authenticated;
revoke execute on function public.fn_log_access(), public.fn_access_stats(int) from public, anon;
grant  execute on function public.fn_log_access(), public.fn_access_stats(int) to authenticated;

commit;
