-- Gỡ v7.8 Thống kê truy cập: gỡ các hàm. Bảng access_log và trigger chặn xóa được GIỮ LẠI (không mất dữ liệu đã ghi).
-- App v7.8 vẫn chạy sau khi gỡ: ghi lượt bỏ qua lỗi, tab Truy cập báo lỗi không tải được.
begin;
drop function if exists public.fn_access_stats(int);
drop function if exists public.fn_log_access();
drop function if exists public.acc_require_admin();
drop function if exists public.acc_me_group();
drop function if exists public.acc_me();
commit;
