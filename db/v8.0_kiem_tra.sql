-- =====================================================================
-- KIỂM TRA v8.0 (xác nhận đã nhận hồ sơ). Chạy CẢ FILE trong SQL Editor.
-- Supabase hỏi "Run without RLS" thì chọn được: kq là bảng tạm của riêng phiên này.
-- An toàn: phần thử chạy trong khối tự hoàn tác, không đổi hồ sơ nào, KHÔNG gửi tin Teams thật.
-- =====================================================================
drop table if exists pg_temp.kq;
create temp table kq (stt serial, hang_muc text, ket_qua text, chi_tiet text);

do $$
declare
  ok constant text := '✅ Đạt'; bad constant text := '❌ Lỗi'; wrn constant text := '⚠️ Lưu ý'; inf constant text := 'ℹ️ Thông tin';
  v_n int; v_txt text; v_rec bigint; k1 jsonb; k2 jsonb; k3 jsonb; v_st text; v_gui text; v_link text; v_j jsonb; v_err text; v_max bigint; r record;
begin
  -- cấu trúc
  select count(*) into v_n from information_schema.columns where table_schema = 'public' and table_name = 'records'
     and column_name in ('nhan_email','nhan_giao_at','nhan_giao_by','hoan_thanh_at','xac_nhan_at','xac_nhan_email','xac_nhan_ten','xac_nhan_qua');
  insert into kq(hang_muc, ket_qua, chi_tiet) values ('Cột mới trên records', case when v_n = 8 then ok else bad end, v_n || '/8 cột');
  if v_n < 8 then
    insert into kq(hang_muc, ket_qua, chi_tiet) values ('→', bad, 'Chạy db/v8.0_xac_nhan_nhan_ho_so.sql');
    return;
  end if;

  select count(*) into v_n from pg_trigger where tgrelid = 'public.records'::regclass and not tgisinternal and tgenabled <> 'D'
     and tgname in ('stk_records_xac_nhan_before', 'stk_records_notify_teams', 'stk_records_giao_teams');
  insert into kq(hang_muc, ket_qua, chi_tiet) values ('Trigger trên records', case when v_n = 3 then ok else bad end, v_n || '/3 trigger');

  insert into kq(hang_muc, ket_qua, chi_tiet) values ('Khóa ký link (xac_nhan_secret)',
    case when length(coalesce(public.stk_setting('xac_nhan_secret'), '')) >= 32 then ok else bad end, null);
  insert into kq(hang_muc, ket_qua, chi_tiet) values ('app_url', case when public.stk_setting('app_url') ~* '^https://' then ok else bad end,
    public.stk_setting('app_url'));
  insert into kq(hang_muc, ket_qua, chi_tiet) values ('Tính từ (xac_nhan_tu_ngay)', inf,
    to_char(public.stk_setting('xac_nhan_tu_ngay')::timestamptz at time zone 'Asia/Ho_Chi_Minh', 'DD/MM/YYYY HH24:MI'));

  insert into kq(hang_muc, ket_qua, chi_tiet) values ('Quyền: ai cũng gọi được hàm xác nhận, chỉ đăng nhập gọi được đánh dấu',
    case when has_function_privilege('anon', 'public.fn_xac_nhan_nhan_ho_so(bigint,text,text)', 'execute')
          and has_function_privilege('authenticated', 'public.fn_danh_dau_da_nhan(bigint)', 'execute')
          and not has_function_privilege('anon', 'public.fn_danh_dau_da_nhan(bigint)', 'execute')
          and not has_function_privilege('anon', 'public.stk_nhac_xac_nhan_nhan()', 'execute')
          and not has_function_privilege('authenticated', 'public.stk_xn_sig(bigint,text)', 'execute') then ok else bad end, null);

  -- lịch nhắc
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    begin
      execute $q$select string_agg(schedule || ' · ' || case when active then 'đang bật' else 'TẮT' end, '; ')
                  from cron.job where jobname = 'stk_nhac_xac_nhan'$q$ into v_txt;
    exception when others then v_txt := 'Không đọc được cron.job: ' || sqlerrm;
    end;
    insert into kq(hang_muc, ket_qua, chi_tiet) values ('Lịch nhắc thứ Sáu 14:00 (pg_cron)',
      case when v_txt like '0 7 * * 5 · đang bật%' then ok else bad end, coalesce(v_txt, 'Chưa có lịch: chạy lại script v8.0'));
  else
    insert into kq(hang_muc, ket_qua, chi_tiet) values ('Lịch nhắc thứ Sáu 14:00 (pg_cron)', bad, 'Chưa bật pg_cron (Database › Extensions)');
  end if;

  -- thử trên 1 hồ sơ thật rồi hoàn tác
  select id, status into v_rec, v_st from public.records where deleted_at is null and status = 'processing' order by id desc limit 1;
  if v_rec is null then
    insert into kq(hang_muc, ket_qua, chi_tiet) values ('Thử (đã hoàn tác)', wrn, 'Không có hồ sơ Đang xử lý để thử');
  else
    -- kết quả gom vào biến: mọi thứ trong khối này bị hoàn tác, kể cả dòng ghi vào kq
    begin
      select coalesce(max(id), 0) into v_max from public.notify_log;
      update public.records set status = 'done' where id = v_rec;
      select n.card into v_j from public.notify_log n where n.id > v_max and n.su_kien = 'ho_so_hoan_thanh' order by n.id limit 1;
      v_link := (select u #>> '{}' from jsonb_path_query(v_j, 'strict $.**.url') u limit 1);
      if v_link is not null then
        v_gui := replace(replace(replace((regexp_match(v_link, 'e=([^&]+)'))[1], '%2B', '+'), '%26', '&'), '%25', '%');
        k1 := public.fn_xac_nhan_nhan_ho_so(v_rec, v_gui, (regexp_match(v_link, 's=([0-9a-f]+)'))[1]);
        k2 := public.fn_xac_nhan_nhan_ho_so(v_rec, v_gui, (regexp_match(v_link, 's=([0-9a-f]+)'))[1]);
        k3 := public.fn_xac_nhan_nhan_ho_so(v_rec, v_gui, 'sai');
      end if;
      raise exception '__hoan_tac__';
    exception when others then
      if sqlerrm <> '__hoan_tac__' then v_err := sqlerrm; end if;
    end;
    if v_err is not null then
      insert into kq(hang_muc, ket_qua, chi_tiet) values ('Thử (đã hoàn tác)', bad, v_err);
    else
      insert into kq(hang_muc, ket_qua, chi_tiet) values ('Thẻ Hoàn thành có nút “Đã nhận hồ sơ” (#' || v_rec || ')',
        case when v_link like '%?xn=' || v_rec || '&%' then ok else wrn end, coalesce(left(v_link, 70) || '…', 'Không có nút: người gửi không có email, hoặc chưa bật teams_enabled'));
      if v_link is not null then
        insert into kq(hang_muc, ket_qua, chi_tiet) values ('Bấm nút → ghi xác nhận', case when k1 ->> 'kq' = 'ok' then ok else bad end,
          (k1 ->> 'kq') || coalesce(' · ' || (k1 ->> 'xac_nhan_ten'), ''));
        insert into kq(hang_muc, ket_qua, chi_tiet) values ('Bấm lần 2 → báo đã xác nhận', case when k2 ->> 'kq' = 'da_xac_nhan' then ok else bad end, k2 ->> 'kq');
        insert into kq(hang_muc, ket_qua, chi_tiet) values ('Link bị sửa → từ chối', case when k3 ->> 'kq' = 'loi_link' then ok else bad end, k3 ->> 'kq');
      end if;
    end if;
    select status into v_txt from public.records where id = v_rec;
    insert into kq(hang_muc, ket_qua, chi_tiet) values ('Hồ sơ #' || v_rec || ' giữ nguyên sau khi thử', case when v_txt = v_st then ok else bad end, v_txt);
  end if;

  -- số liệu
  select count(*) into v_n from public.records where status = 'done' and deleted_at is null and hoan_thanh_at is not null and xac_nhan_at is null;
  insert into kq(hang_muc, ket_qua, chi_tiet) values ('Hồ sơ đã ký chưa xác nhận (từ v8.0)', inf, v_n::text);
  for r in select su_kien, count(*) filter (where trang_thai = 'da_gui') g, count(*) filter (where trang_thai <> 'da_gui') k
             from public.notify_log where deleted_at is null and created_at > now() - interval '7 days'
              and su_kien in ('giao_nguoi_nhan', 'nhan_giup', 'nhac_xac_nhan') group by su_kien loop
    insert into kq(hang_muc, ket_qua, chi_tiet) values ('notify_log 7 ngày: ' || r.su_kien, inf, 'Đã gửi ' || r.g || ' · bỏ qua / lỗi ' || r.k);
  end loop;
end $$;

select hang_muc as "Hạng mục", ket_qua as "Kết quả", chi_tiet as "Chi tiết" from kq order by stt;
