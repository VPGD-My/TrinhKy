# Sổ trình ký v8.0 – Xác nhận đã nhận hồ sơ qua Teams

Ngày: 03/12/2026. Cần đã chạy v7.9 (Teams qua pg_net). Gói này gồm cả 7.8 và 7.9.

## 1. Có gì mới

| | |
|---|---|
| Thẻ **Hồ sơ hoàn thành** | Thêm dòng hướng dẫn và nút **Đã nhận hồ sơ**. Thẻ Từ chối không đổi. |
| Trợ lý ghi **Người nhận HS** (hồ sơ đã ký, chưa ai xác nhận) | Người nhận giúp có email: thẻ **📦 Xác nhận đã nhận hồ sơ**. Người gửi: thẻ **🤝 X đã nhận giúp bạn hồ sơ**, cũng có nút. Một trong hai người bấm là xong. |
| Người nhận gõ tên tự do, không có email | Không nhắn người nhận. Người gửi vẫn có thẻ "đã nhận giúp" kèm nút. Trên app có nút **Đánh dấu đã nhận** cho Trợ lý. |
| Người nhận là chính người gửi | Không gửi thêm, dùng nút trên thẻ Hoàn thành. |
| Đã có người xác nhận | Ghi tên người nhận vào sổ, không gửi tin. |
| Ghi người nhận **trước** khi ký | Lúc ký: người gửi có thẻ Hoàn thành (thêm dòng "Người nhận giúp") kèm nút, người nhận giúp có thẻ xác nhận. |
| Đổi người nhận khi chưa ai xác nhận | Người mới nhận thẻ, nút của người nhận cũ hết tác dụng. |
| **Nhắc thứ Sáu 14:00** | Mỗi người 1 thẻ liệt kê hồ sơ chưa xác nhận (tối đa 10 dòng), mỗi dòng 1 nút. Hồ sơ có người nhận giúp: nhắc người nhận giúp. Tên tự do không email: không nhắc. Không còn hồ sơ: không gửi. |
| Phạm vi | Chỉ hồ sơ đổi sang Hoàn thành **từ lúc chạy script v8.0**. Hồ sơ cũ, hồ sơ Import Excel, hồ sơ đã trình tiếp TGĐ không cần xác nhận. |
| Ký lại (Hoàn thành → chưa ký → Hoàn thành) | Gửi thẻ Hoàn thành mới. Nếu lần trước đã xác nhận thì giữ xác nhận đó, thẻ mới không có nút. |
| App | Cột Người nhận HS có dấu **✓ Đã nhận · giờ** / **Chưa xác nhận** / **Không có email**. Thẻ số và bộ lọc **Chưa xác nhận nhận**. Popup chi tiết có dòng Xác nhận đã nhận. Lịch sử ghi "Xác nhận đã nhận" / "Đánh dấu đã nhận". Excel thêm 2 cột. Ô Người nhận HS hiện gợi ý có nhắn Teams được không. |
| Font tên trang | **Be Vietnam Pro** (font nhận diện công ty). Muốn đổi: sửa dòng `font-family` trong khối "v8.0" cuối `so_trinh_ky.css` và link Google Fonts đầu `index.html`. |

Nút trên Teams mở trang app `…/TrinhKy/?xn=<số hồ sơ>&e=<email>&s=<chữ ký>`. Trang ghi xác nhận ngay, **không cần đăng nhập**. Chữ ký tạo từ số hồ sơ + email bằng khóa bí mật trong database, nên sửa số hay email trong link là bị từ chối.

## 2. Triển khai

1. Supabase › Database › **Extensions** › bật **pg_cron** (pgcrypto, pg_net đã bật từ trước).
2. SQL Editor › chạy `db/v8.0_xac_nhan_nhan_ho_so.sql`. Chạy lại nhiều lần không sao (khóa bí mật không bị đổi).
   - Báo "Đã đặt lịch nhắc thứ Sáu 14:00" là xong. Báo "Chưa có pg_cron" thì làm lại bước 1 rồi chạy lại.
3. Đưa lên GitHub: `index.html`, `so_trinh_ky.css` (và `access-stats.js` nếu chưa có).
4. Chạy `db/v8.0_kiem_tra.sql`: các dòng phải ✅. File này thử trên 1 hồ sơ Đang xử lý rồi tự hoàn tác, không gửi tin thật.
5. Thử thật: ký 1 hồ sơ thử có email của bạn → bấm **Đã nhận hồ sơ** trên Teams → trang báo "Đã ghi nhận" → trên app hồ sơ có dấu ✓.
6. App lên 8.0 tự tạo bản nháp "Có gì mới" (Trợ lý TGĐ xem lại rồi Phát hành).

Không cần sửa flow Power Automate: các thẻ mới vẫn là `{to, card}`, nút là link thường (Action.OpenUrl).

## 3. Cấu hình (`app_settings`)

| key | Ý nghĩa |
|---|---|
| `app_url` | Link app cho nút. Đổi domain app thì sửa ở đây. |
| `xac_nhan_secret` | Khóa ký link. Đổi khóa thì mọi nút đã gửi hết tác dụng. App không đọc được. |
| `xac_nhan_tu_ngay` | Mốc bắt đầu tính nhắc. |
| `teams_enabled` | Tắt thì không gửi thẻ, không nhắc; nút đã gửi vẫn bấm được. |

Đổi lịch nhắc (giờ UTC = giờ VN − 7): `select cron.schedule('stk_nhac_xac_nhan', '0 7 * * 5', 'select public.stk_nhac_xac_nhan_nhan()');`
Gửi nhắc ngay để thử: `select public.stk_nhac_xac_nhan_nhan();` (trả về số thẻ đã gửi).

## 4. Dò lỗi

```sql
-- tin đã gửi: su_kien = ho_so_hoan_thanh | giao_nguoi_nhan | nhan_giup | nhac_xac_nhan
select id, record_id, su_kien, nguoi_nhan, trang_thai, ly_do, created_at
  from public.notify_log where deleted_at is null order by id desc limit 20;

-- ai đã xác nhận
select id, tenhs, nguoinhan, nhan_email, hoan_thanh_at, xac_nhan_at, xac_nhan_ten, xac_nhan_qua
  from public.records where hoan_thanh_at is not null order by hoan_thanh_at desc limit 20;

-- lịch nhắc đã chạy chưa
select start_time, status, return_message from cron.job_run_details
 where jobid = (select jobid from cron.job where jobname = 'stk_nhac_xac_nhan') order by start_time desc limit 5;
```

Trang báo "Nút này không còn dùng được": người nhận đã đổi, hoặc email trên hồ sơ đã sửa sau khi gửi thẻ.

## 5. Database (`db/v8.0_xac_nhan_nhan_ho_so.sql`)

- `records` thêm: `nhan_email`, `nhan_giao_at`, `nhan_giao_by`, `hoan_thanh_at`, `xac_nhan_at`, `xac_nhan_email`, `xac_nhan_ten`, `xac_nhan_qua` (teams / tro_ly). App không sửa được các cột xác nhận và mốc thời gian (trigger giữ lại), chỉ 2 hàm dưới được ghi.
- `nhan_email`: app gửi khi chọn từ danh sách; không có thì database tìm theo đúng tên (khớp đúng 1 nhân viên).
- `fn_xac_nhan_nhan_ho_so(id, email, chữ ký)`: ai cũng gọi được (kiểm chữ ký). Ghi 1 lần, ghi `audit_log`. Người nhận HS đang trống thì điền tên người bấm.
- `fn_danh_dau_da_nhan(id)`: chỉ Trợ lý.
- `stk_nhac_xac_nhan_nhan()`: chạy theo lịch pg_cron `stk_nhac_xac_nhan`.
- Mọi lỗi gửi Teams chỉ ghi `notify_log`, không chặn việc lưu hồ sơ.

Kiểm thử trên PostgreSQL 16 (pg_net, pg_cron giả lập): ký thường; giao người nhận sau khi ký; tên tự do; giao trước khi ký; trình tiếp TGĐ; đổi người nhận làm nút cũ hết tác dụng; bấm lại; link bị sửa; app cố ghi cột xác nhận (bị giữ lại); Import Excel (không tính); Trợ lý / người trình ký đánh dấu; nhắc trước và sau khi xác nhận; chạy 2 lần; gỡ rồi chạy lại. Giao diện kiểm bằng Supabase giả lập (trang xác nhận 4 trường hợp, thẻ số, bộ lọc, nút Đánh dấu, gợi ý ô Người nhận).

## 6. Gỡ

`db/v8.0_xac_nhan_nhan_ho_so_rollback.sql` (bỏ lịch, trigger, hàm; giữ cột và dữ liệu), rồi chạy lại `db/v7.9_teams_pg_net.sql` để thẻ Hoàn thành về như cũ. Đưa lại `index.html` 7.9.
