-- =====================================================================
-- v7.9 – Thông báo Teams chạy trong database (pg_net → Workflow Teams), bỏ Resend
-- Chạy trong Supabase › SQL Editor. Chạy lại nhiều lần không sao.
-- Gỡ: db/v7.9_teams_pg_net_rollback.sql (giữ bảng và dữ liệu).
--
-- Luồng: records.status đổi sang done / rejected
--   → trigger stk_records_notify_teams → dựng Adaptive Card (giống thẻ notify-teams v5.6)
--   → net.http_post tới app_settings.teams_webhook_url, body {to, card}
--   → Workflow Teams "When a Teams webhook request is received" → "Post card in a chat or channel".
-- Gửi chạy ngầm sau khi lưu: Teams chậm / lỗi thì thao tác trong app vẫn lưu bình thường.
-- Mỗi lần gửi (hoặc bỏ qua) ghi 1 dòng notify_log; phản hồi Workflow ở net._http_response.
-- =====================================================================

-- ---------------- 0. pg_net ----------------
do $$
begin
  create extension if not exists pg_net;
exception when others then
  raise notice 'Chưa bật được pg_net (%). Bật ở Database › Extensions › pg_net rồi chạy lại script.', sqlerrm;
end $$;

begin;

-- ---------------- 1. app_settings (công tắc) ----------------
-- RLS bật, KHÔNG có policy: client (anon / authenticated) không đọc được link Workflow.
-- Chỉ hàm security definer trong database và Edge Function (service_role) đọc được.
create table if not exists public.app_settings (
  key         text primary key check (key ~ '^[a-z0-9_]{1,64}$'),
  value       text,
  mo_ta       text,
  created_at  timestamptz not null default now(),
  created_by  text        not null default coalesce(auth.uid()::text, current_user),
  updated_at  timestamptz,
  updated_by  text,
  deleted_at  timestamptz,
  deleted_by  text
);
alter table public.app_settings enable row level security;
revoke all on public.app_settings from anon, authenticated;

insert into public.app_settings(key, value, mo_ta) values
  ('teams_enabled',     'false', 'true / false: bật / tắt toàn bộ thông báo Teams (hồ sơ và mật khẩu)'),
  ('teams_webhook_url', '',      'Link Workflow Teams "When a Teams webhook request is received". Đổi link là đổi nơi nhận.')
on conflict (key) do nothing;

-- ---------------- 2. notify_log (nhật ký gửi) ----------------
create table if not exists public.notify_log (
  id            bigint generated always as identity primary key,
  record_id     bigint,                          -- records.id
  su_kien       text        not null,            -- ho_so_hoan_thanh | ho_so_tu_choi
  nguoi_nhan    text,                            -- email
  nguon_email   text,                            -- records.email | tai_khoan_tao | employees
  trang_thai    text        not null check (trang_thai in ('da_gui', 'bo_qua', 'loi')),
  ly_do         text,                            -- vì sao bỏ qua / lỗi
  request_id    bigint,                          -- net._http_response.id
  card          jsonb,
  created_at    timestamptz not null default now(),
  created_by    text        not null default coalesce(auth.uid()::text, current_user),
  deleted_at    timestamptz,
  deleted_by    text
);
create index if not exists ix_notify_log_record on public.notify_log(record_id) where deleted_at is null;
create index if not exists ix_notify_log_time   on public.notify_log(created_at desc) where deleted_at is null;
alter table public.notify_log enable row level security;
revoke all on public.notify_log from anon, authenticated;

-- ---------------- 3. Chặn xóa hẳn / chặn sửa ----------------
create or replace function public.stk_notify_log_guard() returns trigger
language plpgsql as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Không được xóa dữ liệu bảng notify_log. Đánh dấu deleted_at thay cho xóa.' using errcode = '42501';
  end if;
  if (new.id, new.record_id, new.su_kien, new.nguoi_nhan, new.nguon_email, new.trang_thai, new.ly_do,
      new.request_id, new.card, new.created_at, new.created_by)
     is distinct from
     (old.id, old.record_id, old.su_kien, old.nguoi_nhan, old.nguon_email, old.trang_thai, old.ly_do,
      old.request_id, old.card, old.created_at, old.created_by) then
    raise exception 'notify_log chỉ ghi thêm: chỉ được đánh dấu xóa (deleted_at, deleted_by).' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists stk_notify_log_no_delete on public.notify_log;
create trigger stk_notify_log_no_delete before delete on public.notify_log
  for each row execute function public.stk_notify_log_guard();
drop trigger if exists stk_notify_log_no_update on public.notify_log;
create trigger stk_notify_log_no_update before update on public.notify_log
  for each row execute function public.stk_notify_log_guard();

-- app_settings: không xóa hẳn; tự ghi updated_at / updated_by; ghi audit_log (không ghi link Workflow ra nhật ký)
create or replace function public.stk_app_settings_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_old text; v_new text;
begin
  if tg_op = 'DELETE' then
    raise exception 'Không được xóa app_settings. Đổi value hoặc đánh dấu deleted_at.' using errcode = '42501';
  end if;
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid()::text, current_user);
  if new.value is distinct from old.value then
    v_old := case when new.key like '%url%' then '(link cũ)' else old.value end;
    v_new := case when new.key like '%url%' then case when coalesce(new.value, '') = '' then '(trống)' else '(link mới)' end else new.value end;
    begin
      insert into public.audit_log(user_name, authenticated, action, entity, entity_id, entity_label, changes, source, note)
      values (new.updated_by, auth.uid() is not null, 'doi_cau_hinh', 'app_settings', new.key, new.key,
              jsonb_build_array(jsonb_build_object('field', 'value', 'label', new.key, 'old', v_old, 'new', v_new)),
              'Cấu hình Teams', null);
    exception when others then
      raise warning 'Không ghi được audit_log: %', sqlerrm;   -- không chặn việc đổi cấu hình
    end;
  end if;
  return new;
end $$;
drop trigger if exists stk_app_settings_guard_upd on public.app_settings;
create trigger stk_app_settings_guard_upd before update on public.app_settings
  for each row execute function public.stk_app_settings_guard();
drop trigger if exists stk_app_settings_no_delete on public.app_settings;
create trigger stk_app_settings_no_delete before delete on public.app_settings
  for each row execute function public.stk_app_settings_guard();

-- ---------------- 4. Đọc cấu hình ----------------
create or replace function public.stk_setting(p_key text) returns text
language sql stable security definer set search_path = public as $$
  select s.value from public.app_settings s where s.key = p_key and s.deleted_at is null
$$;

-- ---------------- 5. Dựng thẻ (giống notify-teams v5.6) ----------------
create or replace function public.stk_teams_card_ho_so(
  p_ten text, p_nguoi_gui text, p_phong text, p_ngay_gui text, p_ghi_chu text,
  p_tu_choi boolean, p_ly_do text, p_trinh_den_ngan text) returns jsonb
language plpgsql immutable as $$
declare v_facts jsonb;
begin
  v_facts := jsonb_build_array(
    jsonb_build_object('title', '📑 Tên hồ sơ', 'value', coalesce(nullif(p_ten, ''), '—')),
    jsonb_build_object('title', '👤 Người gửi', 'value', coalesce(nullif(p_nguoi_gui, ''), '—')),
    jsonb_build_object('title', '🏬 Phòng ban', 'value', coalesce(nullif(p_phong, ''), '—')),
    jsonb_build_object('title', '🗓️ Ngày gửi',  'value', coalesce(nullif(p_ngay_gui, ''), '—')));
  if p_tu_choi and coalesce(p_ly_do, '') <> '' then
    v_facts := v_facts || jsonb_build_array(jsonb_build_object('title', '❌ Lý do từ chối', 'value', p_ly_do));
  end if;
  v_facts := v_facts || jsonb_build_array(jsonb_build_object('title', '📝 Ghi chú', 'value', coalesce(nullif(p_ghi_chu, ''), '—')));

  return jsonb_build_object(
    'type', 'AdaptiveCard',
    '$schema', 'http://adaptivecards.io/schemas/adaptive-card.json',
    'version', '1.5',
    'body', jsonb_build_array(jsonb_build_object(
      'type', 'Container',
      'style', case when p_tu_choi then 'attention' else 'good' end,
      'bleed', true,
      'items', jsonb_build_array(
        jsonb_build_object('type', 'ColumnSet', 'columns', jsonb_build_array(
          jsonb_build_object('type', 'Column', 'width', 'stretch', 'verticalContentAlignment', 'Center',
            'items', jsonb_build_array(jsonb_build_object('type', 'TextBlock',
              'text', case when p_tu_choi then '❌ Hồ sơ bị từ chối' else '✅ Hồ sơ hoàn thành' end,
              'weight', 'Bolder', 'size', 'Medium', 'wrap', true))),
          jsonb_build_object('type', 'Column', 'width', 'auto', 'verticalContentAlignment', 'Center',
            'items', jsonb_build_array(jsonb_build_object('type', 'TextBlock',
              'text', case when coalesce(p_trinh_den_ngan, '') = '' then ''
                           else p_trinh_den_ngan || case when p_tu_choi then ' từ chối' else ' đã ký' end end,
              'weight', 'Bolder', 'color', case when p_tu_choi then 'Attention' else 'Good' end,
              'horizontalAlignment', 'Right', 'wrap', true))))),
        jsonb_build_object('type', 'FactSet', 'facts', v_facts)))));
end $$;

-- ---------------- 6. Trigger trên records ----------------
-- Chỉ UPDATE (Import Excel thêm mới hồ sơ cũ đã Hoàn thành → không gửi).
-- Chỉ khi trạng thái thật sự đổi sang done / rejected, hồ sơ chưa bị đánh dấu xóa.
create or replace function public.stk_records_notify_teams() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_tu_choi  boolean := new.status = 'rejected';
  v_su_kien  text    := case when new.status = 'rejected' then 'ho_so_tu_choi' else 'ho_so_hoan_thanh' end;
  v_url      text;
  v_to       text;
  v_nguon    text;
  v_ngay     text;
  v_ld       text;
  v_card     jsonb;
  v_req      bigint;
begin
  begin
    -- người nhận: email trên hồ sơ → email tài khoản đã tạo hồ sơ → employees theo tên người gửi (chỉ khi khớp đúng 1 người)
    v_to := nullif(lower(trim(new.email)), '');
    v_nguon := 'records.email';
    if v_to is null and new.created_by_uid is not null then
      select nullif(lower(trim(u.email)), '') into v_to
        from public.nguoi_dung u where u.id::text = new.created_by_uid::text;
      v_nguon := 'tai_khoan_tao';
    end if;
    if v_to is null and coalesce(trim(new.nguoigui), '') <> '' then
      select case when count(*) = 1 then max(nullif(lower(trim(e.email)), '')) end into v_to
        from public.employees e where lower(trim(e.fullname)) = lower(trim(new.nguoigui));
      v_nguon := 'employees';
    end if;

    v_ngay := nullif(trim(new.ngaygui::text), '');
    if v_ngay ~ '^\d{4}-\d{2}-\d{2}' then v_ngay := to_char(left(v_ngay, 10)::date, 'DD/MM/YYYY'); end if;
    select l.ten_ngan into v_ld from public.lanh_dao l where l.id = new.lanh_dao_id;

    v_card := public.stk_teams_card_ho_so(new.tenhs, new.nguoigui, new.phongban, v_ngay, new.ghichu,
                                          v_tu_choi, new.lydotuchoi, v_ld);
    v_url := nullif(trim(public.stk_setting('teams_webhook_url')), '');

    if coalesce(public.stk_setting('teams_enabled'), 'false') <> 'true' then
      insert into public.notify_log(record_id, su_kien, nguoi_nhan, nguon_email, trang_thai, ly_do, card)
      values (new.id, v_su_kien, v_to, v_nguon, 'bo_qua', 'Đang tắt thông báo (teams_enabled)', v_card);
    elsif v_url is null then
      insert into public.notify_log(record_id, su_kien, nguoi_nhan, nguon_email, trang_thai, ly_do, card)
      values (new.id, v_su_kien, v_to, v_nguon, 'bo_qua', 'Chưa có link Workflow (teams_webhook_url)', v_card);
    elsif v_to is null then
      insert into public.notify_log(record_id, su_kien, nguoi_nhan, nguon_email, trang_thai, ly_do, card)
      values (new.id, v_su_kien, null, null, 'bo_qua', 'Không tìm được email người gửi', v_card);
    else
      select net.http_post(
               url := v_url,
               body := jsonb_build_object('to', v_to, 'card', v_card),
               headers := '{"Content-Type": "application/json"}'::jsonb,
               timeout_milliseconds := 15000)
        into v_req;
      insert into public.notify_log(record_id, su_kien, nguoi_nhan, nguon_email, trang_thai, request_id, card)
      values (new.id, v_su_kien, v_to, v_nguon, 'da_gui', v_req, v_card);
    end if;
  exception when others then
    -- lỗi gửi không bao giờ chặn việc lưu hồ sơ
    begin
      insert into public.notify_log(record_id, su_kien, nguoi_nhan, trang_thai, ly_do)
      values (new.id, v_su_kien, v_to, 'loi', left(sqlerrm, 500));
    exception when others then
      raise warning 'Thông báo Teams lỗi: %', sqlerrm;
    end;
  end;
  return null;
end $$;

drop trigger if exists stk_records_notify_teams on public.records;
create trigger stk_records_notify_teams
  after update of status on public.records
  for each row
  when (new.status in ('done', 'rejected') and old.status is distinct from new.status and new.deleted_at is null)
  execute function public.stk_records_notify_teams();

-- ---------------- 7. Quyền ----------------
revoke execute on function public.stk_setting(text), public.stk_teams_card_ho_so(text, text, text, text, text, boolean, text, text),
  public.stk_records_notify_teams(), public.stk_notify_log_guard(), public.stk_app_settings_guard()
  from public, anon, authenticated;

commit;
