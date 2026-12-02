-- Gỡ v7.9: tắt gửi Teams từ database. GIỮ bảng app_settings, notify_log và dữ liệu.
-- Sau khi gỡ, muốn gửi lại theo cách cũ thì đưa lại index.html 7.8 (gọi notify-teams) và bật lại flow email [TRINHKY-NOTIFY].
begin;
drop trigger if exists stk_records_notify_teams on public.records;
drop function if exists public.stk_records_notify_teams();
drop function if exists public.stk_teams_card_ho_so(text, text, text, text, text, boolean, text, text);
commit;
