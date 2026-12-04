-- =====================================================================
-- v8.0 – Xác nhận đã nhận hồ sơ qua Teams + nhắc thứ Sáu 14:00
-- Cần chạy trước: v7.9_teams_pg_net.sql. Chạy lại nhiều lần không sao.
-- Gỡ: db/v8.0_xac_nhan_nhan_ho_so_rollback.sql (giữ cột và dữ liệu).
--
-- Luồng:
--   • Hồ sơ đổi sang Hoàn thành → thẻ Teams cho người gửi có nút "Đã nhận hồ sơ".
--     Nếu đã có người nhận giúp (có email) → người đó nhận thẻ "Xác nhận đã nhận hồ sơ".
--   • Trợ lý ghi Người nhận HS cho hồ sơ đã Hoàn thành, chưa ai xác nhận:
--       người nhận giúp (có email) → thẻ "Xác nhận đã nhận hồ sơ";
--       người gửi → thẻ "X đã nhận giúp bạn hồ sơ", cũng có nút.
--     Người nhận là chính người gửi → không gửi gì. Đã có người xác nhận → chỉ ghi tên.
--   • Nút mở app: ?xn=<id>&e=<email>&s=<chữ ký>. App gọi fn_xac_nhan_nhan_ho_so (không cần đăng nhập).
--     Chữ ký HMAC theo số hồ sơ + email, khóa bí mật nằm trong app_settings (app không đọc được).
--     Người gửi hoặc người nhận giúp hiện tại bấm trước được ghi; bấm sau báo "đã xác nhận".
--   • Người nhận không có email: Trợ lý bấm "Đánh dấu đã nhận" (fn_danh_dau_da_nhan).
--   • Thứ Sáu 14:00 (giờ VN): pg_cron gọi stk_nhac_xac_nhan_nhan(), mỗi người 1 thẻ.
--     Chỉ hồ sơ Hoàn thành từ lúc chạy script này (cột hoan_thanh_at).
-- =====================================================================

-- ---------------- 0. Tiện ích ----------------
do $$
begin
  create schema if not exists extensions;
  create extension if not exists pgcrypto with schema extensions;
exception when others then
  raise notice 'pgcrypto: % (Supabase thường đã bật sẵn).', sqlerrm;
end $$;
do $$
begin
  create extension if not exists pg_cron;
exception when others then
  raise notice 'Chưa bật được pg_cron (%). Bật ở Database › Extensions › pg_cron rồi chạy lại script để đặt lịch nhắc.', sqlerrm;
end $$;

begin;

-- ---------------- 1. Cột mới trên records ----------------
alter table public.records
  add column if not exists nhan_email     text,         -- email người nhận HS (chọn từ danh sách nhân viên)
  add column if not exists nhan_giao_at   timestamptz,  -- lúc Trợ lý ghi người nhận
  add column if not exists nhan_giao_by   text,
  add column if not exists hoan_thanh_at  timestamptz,  -- lúc đổi sang Hoàn thành (từ v8.0)
  add column if not exists xac_nhan_at    timestamptz,  -- lúc xác nhận đã nhận
  add column if not exists xac_nhan_email text,
  add column if not exists xac_nhan_ten   text,
  add column if not exists xac_nhan_qua   text;
do $$
begin
  alter table public.records add constraint records_xac_nhan_qua_chk check (xac_nhan_qua in ('teams', 'tro_ly'));
exception when duplicate_object then null;
end $$;
create index if not exists ix_records_cho_xac_nhan on public.records(hoan_thanh_at)
  where status = 'done' and xac_nhan_at is null and deleted_at is null;

-- ---------------- 2. Cấu hình ----------------
insert into public.app_settings(key, value, mo_ta) values
  ('app_url',          'https://vpgd-my.github.io/TrinhKy/', 'Link app, dùng cho nút "Đã nhận hồ sơ" trên thẻ Teams'),
  ('xac_nhan_secret',  encode(extensions.gen_random_bytes(32), 'hex'), 'Khóa ký link xác nhận. Đổi khóa = mọi nút cũ hết tác dụng.'),
  ('xac_nhan_tu_ngay', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'Chỉ nhắc hồ sơ Hoàn thành từ lúc này')
on conflict (key) do nothing;

-- nhật ký đổi cấu hình: che cả link lẫn khóa bí mật
create or replace function public.stk_app_settings_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_old text; v_new text; v_an boolean;
begin
  if tg_op = 'DELETE' then
    raise exception 'Không được xóa app_settings. Đổi value hoặc đánh dấu deleted_at.' using errcode = '42501';
  end if;
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid()::text, current_user);
  if new.value is distinct from old.value then
    v_an  := new.key like '%url%' or new.key like '%secret%';
    v_old := case when v_an then '(giá trị cũ)' else old.value end;
    v_new := case when v_an then case when coalesce(new.value, '') = '' then '(trống)' else '(giá trị mới)' end else new.value end;
    begin
      insert into public.audit_log(user_name, authenticated, action, entity, entity_id, entity_label, changes, source, note)
      values (new.updated_by, auth.uid() is not null, 'doi_cau_hinh', 'app_settings', new.key, new.key,
              jsonb_build_array(jsonb_build_object('field', 'value', 'label', new.key, 'old', v_old, 'new', v_new)),
              'Cấu hình Teams', null);
    exception when others then
      raise warning 'Không ghi được audit_log: %', sqlerrm;
    end;
  end if;
  return new;
end $$;

-- ---------------- 3. Hàm phụ ----------------
create or replace function public.stk_fmt_ngay(p text) returns text
language sql immutable as $$
  select case when p ~ '^\d{4}-\d{2}-\d{2}' then to_char(left(p, 10)::date, 'DD/MM/YYYY') else nullif(trim(p), '') end
$$;
create or replace function public.stk_fmt_gio(p timestamptz) returns text
language sql stable as $$ select to_char(p at time zone 'Asia/Ho_Chi_Minh', 'DD/MM/YYYY HH24:MI') $$;

-- Email người gửi: email trên hồ sơ → email tài khoản tạo hồ sơ → employees theo đúng tên (khớp 1 người)
create or replace function public.stk_email_nguoi_gui(p_email text, p_uid text, p_nguoigui text, out email text, out nguon text)
language plpgsql stable security definer set search_path = public as $$
begin
  email := nullif(lower(trim(p_email)), ''); nguon := 'records.email';
  if email is null and p_uid is not null then
    select nullif(lower(trim(u.email)), '') into email from public.nguoi_dung u where u.id::text = p_uid;
    nguon := 'tai_khoan_tao';
  end if;
  if email is null and coalesce(trim(p_nguoigui), '') <> '' then
    select case when count(*) = 1 then max(nullif(lower(trim(e.email)), '')) end into email
      from public.employees e where lower(trim(e.fullname)) = lower(trim(p_nguoigui));
    nguon := 'employees';
  end if;
  if email is null then nguon := null; end if;
end $$;

create or replace function public.stk_ten_theo_email(p_email text) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select nullif(trim(e.fullname), '') from public.employees e where lower(trim(e.email)) = lower(trim(p_email)) limit 1),
    (select nullif(trim(u.ho_ten), '') from public.nguoi_dung u where lower(trim(u.email)) = lower(trim(p_email)) and u.deleted_at is null limit 1),
    split_part(p_email, '@', 1))
$$;

create or replace function public.stk_xn_sig(p_id bigint, p_email text) returns text
language plpgsql stable security definer set search_path = public as $$
declare v_key text := public.stk_setting('xac_nhan_secret');
begin
  if coalesce(v_key, '') = '' then raise exception 'Thiếu app_settings.xac_nhan_secret'; end if;
  return left(encode(extensions.hmac(p_id::text || ':' || lower(trim(p_email)), v_key, 'sha256'), 'hex'), 32);
end $$;

create or replace function public.stk_xn_link(p_id bigint, p_email text) returns text
language plpgsql stable security definer set search_path = public as $$
declare v_base text := coalesce(nullif(trim(public.stk_setting('app_url')), ''), 'https://vpgd-my.github.io/TrinhKy/');
begin
  v_base := split_part(split_part(v_base, '#', 1), '?', 1);
  return v_base || '?xn=' || p_id
      || '&e=' || replace(replace(replace(lower(trim(p_email)), '%', '%25'), '+', '%2B'), '&', '%26')
      || '&s=' || public.stk_xn_sig(p_id, p_email);
end $$;

-- Hồ sơ đã trình tiếp lên TGĐ (có lượt mới trỏ về): không cần xác nhận ở lượt này
create or replace function public.stk_da_trinh_tiep(p_id bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.records c where c.ho_so_goc_id = p_id and c.deleted_at is null)
$$;

-- Gửi 1 thẻ, ghi notify_log. Không bao giờ ném lỗi ra ngoài.
create or replace function public.stk_gui_teams(p_record_id bigint, p_su_kien text, p_to text, p_nguon text, p_card jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_url text; v_req bigint;
begin
  v_url := nullif(trim(public.stk_setting('teams_webhook_url')), '');
  if coalesce(public.stk_setting('teams_enabled'), 'false') <> 'true' then
    insert into public.notify_log(record_id, su_kien, nguoi_nhan, nguon_email, trang_thai, ly_do, card)
    values (p_record_id, p_su_kien, p_to, p_nguon, 'bo_qua', 'Đang tắt thông báo (teams_enabled)', p_card);
  elsif v_url is null then
    insert into public.notify_log(record_id, su_kien, nguoi_nhan, nguon_email, trang_thai, ly_do, card)
    values (p_record_id, p_su_kien, p_to, p_nguon, 'bo_qua', 'Chưa có link Workflow (teams_webhook_url)', p_card);
  elsif p_to is null then
    insert into public.notify_log(record_id, su_kien, nguoi_nhan, nguon_email, trang_thai, ly_do, card)
    values (p_record_id, p_su_kien, null, null, 'bo_qua', 'Không tìm được email người nhận', p_card);
  else
    select net.http_post(url := v_url, body := jsonb_build_object('to', p_to, 'card', p_card),
                         headers := '{"Content-Type": "application/json"}'::jsonb, timeout_milliseconds := 15000)
      into v_req;
    insert into public.notify_log(record_id, su_kien, nguoi_nhan, nguon_email, trang_thai, request_id, card)
    values (p_record_id, p_su_kien, p_to, p_nguon, 'da_gui', v_req, p_card);
  end if;
exception when others then
  begin
    insert into public.notify_log(record_id, su_kien, nguoi_nhan, trang_thai, ly_do)
    values (p_record_id, p_su_kien, p_to, 'loi', left(sqlerrm, 500));
  exception when others then
    raise warning 'Thông báo Teams lỗi: %', sqlerrm;
  end;
end $$;

-- ---------------- 4. Thẻ ----------------
-- Thẻ đơn giản: dải màu + tiêu đề + các dòng
create or replace function public.stk_card(p_style text, p_title text, p_facts jsonb) returns jsonb
language sql immutable as $$
  select jsonb_build_object(
    'type', 'AdaptiveCard', '$schema', 'http://adaptivecards.io/schemas/adaptive-card.json', 'version', '1.5',
    'body', jsonb_build_array(jsonb_build_object(
      'type', 'Container', 'style', p_style, 'bleed', true,
      'items', jsonb_build_array(
        jsonb_build_object('type', 'TextBlock', 'text', p_title, 'weight', 'Bolder', 'size', 'Medium', 'wrap', true),
        jsonb_build_object('type', 'FactSet', 'facts', p_facts)))))
$$;
create or replace function public.stk_fact(p_title text, p_value text) returns jsonb
language sql immutable as $$ select jsonb_build_object('title', p_title, 'value', coalesce(nullif(p_value, ''), '—')) $$;

-- Thêm dòng hướng dẫn + nút "Đã nhận hồ sơ" vào cuối thẻ
create or replace function public.stk_card_nut(p_card jsonb, p_text text, p_link text) returns jsonb
language sql immutable as $$
  select jsonb_set(p_card, '{body}', (p_card -> 'body') || jsonb_build_array(
    jsonb_build_object('type', 'TextBlock', 'text', p_text, 'wrap', true, 'isSubtle', true, 'size', 'Small', 'spacing', 'Medium'),
    jsonb_build_object('type', 'ActionSet', 'actions', jsonb_build_array(
      jsonb_build_object('type', 'Action.OpenUrl', 'title', 'Đã nhận hồ sơ', 'url', p_link, 'style', 'positive')))))
$$;

-- Thẻ cho người nhận giúp
create or replace function public.stk_card_nhan_giup(r public.records, p_to text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_ld text;
begin
  select l.ten_ngan into v_ld from public.lanh_dao l where l.id = r.lanh_dao_id;
  return public.stk_card_nut(
    public.stk_card('accent', '📦 Xác nhận đã nhận hồ sơ', jsonb_build_array(
      public.stk_fact('📑 Tên hồ sơ', r.tenhs),
      public.stk_fact('👤 Người gửi', concat_ws(' · ', nullif(trim(r.nguoigui), ''), nullif(trim(r.phongban), ''))),
      public.stk_fact('✍️ Đã ký', concat_ws(' · ', v_ld, coalesce(public.stk_fmt_ngay(r.ngaytra::text), public.stk_fmt_gio(r.hoan_thanh_at)))),
      public.stk_fact('🤝 Giao bởi', concat_ws(' · ', nullif(trim(r.nhan_giao_by), ''), public.stk_fmt_gio(coalesce(r.nhan_giao_at, now())))))),
    'Bạn đã nhận hồ sơ này thay ' || coalesce(nullif(trim(r.nguoigui), ''), 'người gửi') || '.',
    public.stk_xn_link(r.id, p_to));
end $$;

-- Thẻ báo người gửi: "X đã nhận giúp bạn hồ sơ"
create or replace function public.stk_card_da_nhan_giup(r public.records, p_to text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_ld text;
begin
  select l.ten_ngan into v_ld from public.lanh_dao l where l.id = r.lanh_dao_id;
  return public.stk_card_nut(
    public.stk_card('good', '🤝 ' || trim(r.nguoinhan) || ' đã nhận giúp bạn hồ sơ', jsonb_build_array(
      public.stk_fact('📑 Tên hồ sơ', r.tenhs),
      public.stk_fact('✍️ Đã ký', concat_ws(' · ', v_ld, coalesce(public.stk_fmt_ngay(r.ngaytra::text), public.stk_fmt_gio(r.hoan_thanh_at)))),
      public.stk_fact('🙋 Người nhận', trim(r.nguoinhan)),
      public.stk_fact('🕒 Lúc', concat_ws(' · ', public.stk_fmt_gio(coalesce(r.nhan_giao_at, now())), nullif(trim(r.nhan_giao_by), '') || ' ghi nhận')))),
    'Bạn vui lòng xác nhận khi đã nhận hồ sơ.',
    public.stk_xn_link(r.id, p_to));
end $$;

-- ---------------- 5. Trigger trên records ----------------
-- 5a. Trước khi ghi: giữ các cột xác nhận (chỉ hàm xác nhận được đổi), ghi mốc Hoàn thành, tìm email người nhận
create or replace function public.stk_records_xac_nhan_before() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_rpc boolean := coalesce(current_setting('stk.xac_nhan', true), '') = 'on';
begin
  if tg_op = 'INSERT' then
    -- thêm mới (kể cả Import Excel): không tính là hồ sơ cần xác nhận
    new.hoan_thanh_at := null; new.nhan_giao_at := null; new.nhan_giao_by := null;
    new.xac_nhan_at := null; new.xac_nhan_email := null; new.xac_nhan_ten := null; new.xac_nhan_qua := null;
    new.nhan_email := null;
    return new;
  end if;

  if not v_rpc then
    new.xac_nhan_at := old.xac_nhan_at; new.xac_nhan_email := old.xac_nhan_email;
    new.xac_nhan_ten := old.xac_nhan_ten; new.xac_nhan_qua := old.xac_nhan_qua;
    new.hoan_thanh_at := old.hoan_thanh_at;
    new.nhan_giao_at := old.nhan_giao_at; new.nhan_giao_by := old.nhan_giao_by;
  end if;

  if new.status = 'done' and old.status is distinct from 'done' and new.deleted_at is null then
    new.hoan_thanh_at := now();
  end if;

  if coalesce(trim(new.nguoinhan), '') is distinct from coalesce(trim(old.nguoinhan), '') then
    if coalesce(trim(new.nguoinhan), '') = '' then
      new.nhan_email := null;
    else
      if new.nhan_email is null or lower(trim(new.nhan_email)) is not distinct from lower(trim(old.nhan_email)) then
        -- app không gửi email: tìm theo đúng tên, chỉ khi khớp đúng 1 nhân viên
        select case when count(*) = 1 then max(nullif(lower(trim(e.email)), '')) end into new.nhan_email
          from public.employees e where lower(trim(e.fullname)) = lower(trim(new.nguoinhan));
      else
        new.nhan_email := lower(trim(new.nhan_email));
      end if;
      if not v_rpc then
        new.nhan_giao_at := now();
        -- app ghi updated_by = "Tên (Trợ lý …)" mỗi lần lưu; không có thì lấy họ tên tài khoản đang đăng nhập
        new.nhan_giao_by := coalesce(case when new.updated_by is distinct from old.updated_by then nullif(trim(new.updated_by), '') end,
                                     (select u.ho_ten from public.nguoi_dung u where u.id = auth.uid()), current_user);
      end if;
    end if;
  else
    new.nhan_email := old.nhan_email;   -- tên không đổi: giữ email cũ
  end if;
  return new;
end $$;

drop trigger if exists stk_records_xac_nhan_before on public.records;
create trigger stk_records_xac_nhan_before before insert or update on public.records
  for each row execute function public.stk_records_xac_nhan_before();

-- 5b. Đổi trạng thái → gửi thẻ (thay bản v7.9)
create or replace function public.stk_records_notify_teams() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_tu_choi boolean := new.status = 'rejected';
  v_su_kien text    := case when new.status = 'rejected' then 'ho_so_tu_choi' else 'ho_so_hoan_thanh' end;
  v_gui record; v_ld text; v_card jsonb; v_giup boolean;
begin
  begin
    select * into v_gui from public.stk_email_nguoi_gui(new.email, new.created_by_uid::text, new.nguoigui);
    select l.ten_ngan into v_ld from public.lanh_dao l where l.id = new.lanh_dao_id;
    v_card := public.stk_teams_card_ho_so(new.tenhs, new.nguoigui, new.phongban, public.stk_fmt_ngay(new.ngaygui::text),
                                          new.ghichu, v_tu_choi, new.lydotuchoi, v_ld);
    -- đã có người nhận giúp khác người gửi
    v_giup := not v_tu_choi and coalesce(trim(new.nguoinhan), '') <> ''
              and (new.nhan_email is null or new.nhan_email is distinct from v_gui.email);

    if not v_tu_choi then
      if v_giup then
        v_card := jsonb_set(v_card, '{body,0,items,1,facts}',
                    (v_card #> '{body,0,items,1,facts}') || jsonb_build_array(public.stk_fact('🤝 Người nhận giúp', trim(new.nguoinhan))));
      end if;
      if new.xac_nhan_at is null and v_gui.email is not null then
        v_card := public.stk_card_nut(v_card,
          case when v_giup then trim(new.nguoinhan) || ' đã nhận giúp bạn hồ sơ. Bạn vui lòng xác nhận khi đã nhận hồ sơ.'
               else 'Nhận bản cứng rồi bấm xác nhận để Trợ lý biết hồ sơ đã tới tay bạn.' end,
          public.stk_xn_link(new.id, v_gui.email));
      end if;
    end if;
    perform public.stk_gui_teams(new.id, v_su_kien, v_gui.email, v_gui.nguon, v_card);

    -- người nhận giúp (có email) ghi trước lúc ký: gửi thẻ xác nhận cho họ
    if v_giup and new.nhan_email is not null and new.xac_nhan_at is null then
      perform public.stk_gui_teams(new.id, 'giao_nguoi_nhan', new.nhan_email, 'records.nhan_email',
                                   public.stk_card_nhan_giup(new, new.nhan_email));
    end if;
  exception when others then
    begin
      insert into public.notify_log(record_id, su_kien, trang_thai, ly_do) values (new.id, v_su_kien, 'loi', left(sqlerrm, 500));
    exception when others then raise warning 'Thông báo Teams lỗi: %', sqlerrm;
    end;
  end;
  return null;
end $$;
-- trigger stk_records_notify_teams (v7.9) giữ nguyên, chỉ thay hàm

-- 5c. Trợ lý ghi người nhận cho hồ sơ đã Hoàn thành
create or replace function public.stk_records_giao_teams() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_gui record;
begin
  begin
    select * into v_gui from public.stk_email_nguoi_gui(new.email, new.created_by_uid::text, new.nguoigui);
    if new.nhan_email is not null and new.nhan_email = v_gui.email then
      return null;   -- người nhận là chính người gửi: dùng nút trên thẻ Hoàn thành
    end if;
    if new.nhan_email is not null then
      perform public.stk_gui_teams(new.id, 'giao_nguoi_nhan', new.nhan_email, 'records.nhan_email',
                                   public.stk_card_nhan_giup(new, new.nhan_email));
    end if;
    if v_gui.email is not null then
      perform public.stk_gui_teams(new.id, 'nhan_giup', v_gui.email, v_gui.nguon,
                                   public.stk_card_da_nhan_giup(new, v_gui.email));
    end if;
  exception when others then
    begin
      insert into public.notify_log(record_id, su_kien, trang_thai, ly_do) values (new.id, 'giao_nguoi_nhan', 'loi', left(sqlerrm, 500));
    exception when others then raise warning 'Thông báo Teams lỗi: %', sqlerrm;
    end;
  end;
  return null;
end $$;

drop trigger if exists stk_records_giao_teams on public.records;
create trigger stk_records_giao_teams
  after update of nguoinhan on public.records
  for each row
  when (coalesce(trim(new.nguoinhan), '') <> '' and coalesce(trim(new.nguoinhan), '') is distinct from coalesce(trim(old.nguoinhan), '')
        and old.status = 'done' and new.status = 'done' and new.deleted_at is null
        and new.hoan_thanh_at is not null and new.xac_nhan_at is null)
  execute function public.stk_records_giao_teams();

-- ---------------- 6. Xác nhận (nút trên Teams, không cần đăng nhập) ----------------
create or replace function public.fn_xac_nhan_nhan_ho_so(p_id bigint, p_email text, p_sig text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  r public.records; v_gui record; v_ld text; v_ten text; v_info jsonb;
begin
  if p_id is null or v_email = '' or coalesce(p_sig, '') = '' or p_sig <> public.stk_xn_sig(p_id, v_email) then
    return jsonb_build_object('kq', 'loi_link');
  end if;
  select * into r from public.records where id = p_id for update;
  if not found or r.deleted_at is not null then return jsonb_build_object('kq', 'khong_tim_thay'); end if;

  select l.ten_ngan into v_ld from public.lanh_dao l where l.id = r.lanh_dao_id;
  v_info := jsonb_build_object('id', r.id, 'ten_ho_so', r.tenhs, 'nguoi_gui', r.nguoigui, 'trinh_den', v_ld,
                               'ngay_ky', coalesce(public.stk_fmt_ngay(r.ngaytra::text), public.stk_fmt_gio(r.hoan_thanh_at)),
                               'nguoi_nhan', nullif(trim(r.nguoinhan), ''));

  if r.xac_nhan_at is not null then
    return v_info || jsonb_build_object('kq', 'da_xac_nhan', 'xac_nhan_ten', r.xac_nhan_ten, 'xac_nhan_luc', public.stk_fmt_gio(r.xac_nhan_at),
                                        'xac_nhan_qua', r.xac_nhan_qua);
  end if;
  if r.status <> 'done' then return v_info || jsonb_build_object('kq', 'chua_ky'); end if;
  if public.stk_da_trinh_tiep(r.id) then return v_info || jsonb_build_object('kq', 'trinh_tiep'); end if;

  select * into v_gui from public.stk_email_nguoi_gui(r.email, r.created_by_uid::text, r.nguoigui);
  if v_email is distinct from v_gui.email and v_email is distinct from lower(trim(r.nhan_email)) then
    return v_info || jsonb_build_object('kq', 'het_hieu_luc');   -- link của người nhận cũ, hoặc email hồ sơ đã đổi
  end if;

  v_ten := public.stk_ten_theo_email(v_email);
  perform set_config('stk.xac_nhan', 'on', true);
  update public.records set
    xac_nhan_at = now(), xac_nhan_email = v_email, xac_nhan_ten = v_ten, xac_nhan_qua = 'teams',
    nguoinhan  = case when coalesce(trim(nguoinhan), '') = '' then v_ten else nguoinhan end,
    nhan_email = case when coalesce(trim(nguoinhan), '') = '' then v_email else nhan_email end,
    updated_at = now(), updated_by = v_ten || ' (Teams)'
  where id = r.id;
  perform set_config('stk.xac_nhan', '', true);

  begin
    insert into public.audit_log(user_name, authenticated, action, entity, entity_id, entity_label, changes, source, note)
    values (v_ten, false, 'xac_nhan_nhan', 'records', r.id::text, '#' || r.id || ' ' || coalesce(r.tenhs, ''),
            jsonb_build_array(
              jsonb_build_object('field', 'xac_nhan_at', 'label', 'Xác nhận đã nhận', 'old', null, 'new', public.stk_fmt_gio(now())),
              jsonb_build_object('field', 'xac_nhan_email', 'label', 'Email xác nhận', 'old', null, 'new', v_email))
            || case when coalesce(trim(r.nguoinhan), '') = '' then
                 jsonb_build_array(jsonb_build_object('field', 'nguoinhan', 'label', 'Người nhận', 'old', null, 'new', v_ten)) else '[]'::jsonb end,
            'Teams', 'Xác nhận đã nhận hồ sơ qua Teams');
  exception when others then
    raise warning 'Không ghi được audit_log: %', sqlerrm;
  end;

  return v_info || jsonb_build_object('kq', 'ok', 'xac_nhan_ten', v_ten, 'xac_nhan_luc', public.stk_fmt_gio(now()),
                                      'nguoi_nhan', coalesce(nullif(trim(r.nguoinhan), ''), v_ten));
end $$;

-- ---------------- 7. Trợ lý đánh dấu đã nhận (người nhận không có email) ----------------
create or replace function public.fn_danh_dau_da_nhan(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me public.nguoi_dung; r public.records; v_ld text; v_ten text;
begin
  select * into me from public.nguoi_dung where id = auth.uid() and deleted_at is null;
  if not found or me.vai_tro <> 'tro_ly' then
    raise exception 'Chỉ Trợ lý được đánh dấu đã nhận' using errcode = '42501';
  end if;
  select * into r from public.records where id = p_id and deleted_at is null for update;
  if not found then raise exception 'Không tìm thấy hồ sơ #%', p_id; end if;
  if r.status <> 'done' then raise exception 'Hồ sơ chưa Hoàn thành'; end if;
  if r.xac_nhan_at is not null then
    return jsonb_build_object('kq', 'da_xac_nhan', 'xac_nhan_ten', r.xac_nhan_ten, 'xac_nhan_luc', public.stk_fmt_gio(r.xac_nhan_at));
  end if;
  select l.ten_ngan into v_ld from public.lanh_dao l where l.id = me.lanh_dao_id;
  v_ten := me.ho_ten;
  perform set_config('stk.xac_nhan', 'on', true);
  update public.records set xac_nhan_at = now(), xac_nhan_email = lower(me.email), xac_nhan_ten = v_ten, xac_nhan_qua = 'tro_ly',
         updated_at = now(), updated_by = v_ten || coalesce(' (Trợ lý ' || v_ld || ')', '')
   where id = r.id;
  perform set_config('stk.xac_nhan', '', true);
  begin
    insert into public.audit_log(user_id, user_name, authenticated, action, entity, entity_id, entity_label, changes, source, note)
    values (me.id, v_ten || coalesce(' (Trợ lý ' || v_ld || ')', ''), true, 'danh_dau_da_nhan', 'records', r.id::text,
            '#' || r.id || ' ' || coalesce(r.tenhs, ''),
            jsonb_build_array(jsonb_build_object('field', 'xac_nhan_at', 'label', 'Xác nhận đã nhận', 'old', null, 'new', public.stk_fmt_gio(now()))),
            'Giao diện', 'Trợ lý đánh dấu ' || coalesce(nullif(trim(r.nguoinhan), ''), 'người nhận') || ' đã nhận hồ sơ');
  exception when others then
    raise warning 'Không ghi được audit_log: %', sqlerrm;
  end;
  return jsonb_build_object('kq', 'ok', 'xac_nhan_ten', v_ten, 'xac_nhan_luc', public.stk_fmt_gio(now()));
end $$;

-- ---------------- 8. Nhắc thứ Sáu ----------------
create or replace function public.stk_nhac_xac_nhan_nhan() returns int
language plpgsql security definer set search_path = public as $$
declare
  v_tu timestamptz; g record; v_rows jsonb; v_card jsonb; v_n int := 0; v_hien int;
begin
  if coalesce(public.stk_setting('teams_enabled'), 'false') <> 'true' then return 0; end if;
  v_tu := coalesce(nullif(public.stk_setting('xac_nhan_tu_ngay'), '')::timestamptz, now());

  for g in
    with ds as (
      select r.*, (public.stk_email_nguoi_gui(r.email, r.created_by_uid::text, r.nguoigui)).email as gui_email
        from public.records r
       where r.status = 'done' and r.deleted_at is null and r.xac_nhan_at is null
         and r.hoan_thanh_at is not null and r.hoan_thanh_at >= v_tu
         and not public.stk_da_trinh_tiep(r.id)
    ), ai as (
      select ds.*,
             case when coalesce(trim(ds.nguoinhan), '') = '' then ds.gui_email
                  when ds.nhan_email is not null then ds.nhan_email
                  else null end as to_email               -- tên tự do không email: không nhắc ai
        from ds
    )
    select ai.to_email, count(*) as n,
           jsonb_agg(jsonb_build_object('id', ai.id, 'ten', ai.tenhs, 'gui', ai.nguoigui,
                       'giup', coalesce(trim(ai.nguoinhan), '') <> '' and ai.to_email is distinct from ai.gui_email,
                       'ld', (select l.ten_ngan from public.lanh_dao l where l.id = ai.lanh_dao_id),
                       'ky', coalesce(public.stk_fmt_ngay(ai.ngaytra::text), public.stk_fmt_gio(ai.hoan_thanh_at)))
                     order by ai.hoan_thanh_at, ai.id) as ds
      from ai where ai.to_email is not null
     group by ai.to_email
  loop
    v_hien := least(g.n, 10);
    select coalesce(jsonb_agg(jsonb_build_object(
             'type', 'ColumnSet', 'separator', true, 'spacing', 'Small',
             'columns', jsonb_build_array(
               jsonb_build_object('type', 'Column', 'width', 'stretch', 'verticalContentAlignment', 'Center', 'items', jsonb_build_array(
                 jsonb_build_object('type', 'TextBlock', 'text', x ->> 'ten', 'weight', 'Bolder', 'wrap', true),
                 jsonb_build_object('type', 'TextBlock', 'spacing', 'None', 'isSubtle', true, 'size', 'Small', 'wrap', true,
                   'text', case when (x ->> 'giup')::boolean then 'Nhận giúp ' || coalesce(x ->> 'gui', '') || ' · ' else '' end
                           || concat_ws(' ', x ->> 'ld', 'đã ký', x ->> 'ky')))),
               jsonb_build_object('type', 'Column', 'width', 'auto', 'verticalContentAlignment', 'Center', 'items', jsonb_build_array(
                 jsonb_build_object('type', 'ActionSet', 'actions', jsonb_build_array(
                   jsonb_build_object('type', 'Action.OpenUrl', 'title', 'Đã nhận',
                                      'url', public.stk_xn_link((x ->> 'id')::bigint, g.to_email))))))))
             order by o), '[]'::jsonb)
      into v_rows
      from jsonb_array_elements(g.ds) with ordinality as t(x, o) where o <= 10;

    v_card := jsonb_build_object(
      'type', 'AdaptiveCard', '$schema', 'http://adaptivecards.io/schemas/adaptive-card.json', 'version', '1.5',
      'body', jsonb_build_array(
        jsonb_build_object('type', 'Container', 'style', 'warning', 'bleed', true, 'items', jsonb_build_array(
          jsonb_build_object('type', 'TextBlock', 'weight', 'Bolder', 'size', 'Medium', 'wrap', true,
                             'text', '📦 Bạn còn ' || g.n || ' hồ sơ đã ký chưa xác nhận nhận'),
          jsonb_build_object('type', 'TextBlock', 'spacing', 'None', 'isSubtle', true, 'size', 'Small', 'text', 'Nhắc hằng tuần · Sổ trình ký')))
      ) || v_rows || jsonb_build_array(
        jsonb_build_object('type', 'TextBlock', 'wrap', true, 'isSubtle', true, 'size', 'Small', 'spacing', 'Medium', 'separator', true,
          'text', case when g.n > 10 then 'Và ' || (g.n - 10) || ' hồ sơ khác. ' else '' end
                  || 'Hồ sơ không phải bạn nhận thì báo Trợ lý để sửa người nhận.')));

    perform public.stk_gui_teams(null, 'nhac_xac_nhan', g.to_email, 'nhac_tuan', v_card);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ---------------- 9. Quyền ----------------
revoke execute on function
  public.stk_fmt_ngay(text), public.stk_fmt_gio(timestamptz),
  public.stk_email_nguoi_gui(text, text, text), public.stk_ten_theo_email(text),
  public.stk_xn_sig(bigint, text), public.stk_xn_link(bigint, text), public.stk_da_trinh_tiep(bigint),
  public.stk_gui_teams(bigint, text, text, text, jsonb),
  public.stk_card(text, text, jsonb), public.stk_fact(text, text), public.stk_card_nut(jsonb, text, text),
  public.stk_card_nhan_giup(public.records, text), public.stk_card_da_nhan_giup(public.records, text),
  public.stk_records_xac_nhan_before(), public.stk_records_notify_teams(), public.stk_records_giao_teams(),
  public.stk_nhac_xac_nhan_nhan(), public.stk_app_settings_guard()
  from public, anon, authenticated;
revoke execute on function public.fn_xac_nhan_nhan_ho_so(bigint, text, text), public.fn_danh_dau_da_nhan(bigint) from public;
grant  execute on function public.fn_xac_nhan_nhan_ho_so(bigint, text, text) to anon, authenticated;
grant  execute on function public.fn_danh_dau_da_nhan(bigint) to authenticated;

commit;

-- ---------------- 10. Lịch nhắc: thứ Sáu 14:00 giờ VN = 07:00 UTC ----------------
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.schedule('stk_nhac_xac_nhan', '0 7 * * 5', 'select public.stk_nhac_xac_nhan_nhan()');
    raise notice 'Đã đặt lịch nhắc thứ Sáu 14:00 (giờ VN).';
  else
    raise notice 'Chưa có pg_cron: chưa đặt lịch nhắc. Bật pg_cron rồi chạy lại script.';
  end if;
exception when others then
  raise notice 'Không đặt được lịch nhắc: %', sqlerrm;
end $$;
