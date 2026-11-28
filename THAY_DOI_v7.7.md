# Sổ trình ký – v7.7

Chép đè vào repo GitHub Pages (giữ nguyên các file khác), commit, push, rồi Ctrl + F5. Không đổi database.

- index.html
- so_trinh_ky.css (thêm khối v7.7 ở cuối file; index.html nạp `so_trinh_ky.css?v=7.7` để trình duyệt lấy bản mới)
- 01.HinhAnh/huong-dan/ – thay 8 ảnh hướng dẫn (chụp lại theo giao diện mới)
- 01.HinhAnh/icon/ – thay cả 6 file: favicon.svg, favicon.ico, apple-touch-icon.png, icon-192.png, icon-512.png, site.webmanifest

## Thay đổi
1. Tab Cấu hình & Ngày nghỉ: khung **Lãnh đạo** chuyển lên cột trái, ngay dưới Quy tắc thời gian trả hồ sơ.
2. Tab Người dùng: bộ lọc theo đúng cột Trạng thái, kèm số lượng: Tất cả (mặc định) · Hoạt động · Chờ đổi MK · Đã khóa · Chỉ trợ lý.
3. Icon mới (phương án A: hồ sơ, bút, mộc). Tab trình duyệt dùng bản tối giản cho rõ ở cỡ nhỏ. Điện thoại đã "Thêm vào màn hình chính" phải xóa rồi thêm lại mới đổi icon.
4. Theme tối: giữ logo màu gốc, bỏ tấm nền sáng; logo nằm thẳng trên nền tối (header và màn đăng nhập).
5. Tên mới "ĐĂNG KÝ HỒ SƠ TRÌNH KÝ VÀ ĐÓNG DẤU": thanh tiêu đề, màn đăng nhập, tên app trên điện thoại (manifest). Header hẹp: tiêu đề nằm giữa khoảng trống từ logo tới cụm nút, tự nhỏ lại, không đè lên nút.
6. Giao diện màu xanh lá công ty (#119303 / #0C6602): nút chính, tab đang chọn, tiêu đề, ô đang nhập, chip trợ lý… Theme tối dùng xanh lá sáng. "Đang xử lý" giữ xanh dương để không lẫn với "Hoàn thành". Nút Xuất Excel nền xanh nhạt.
7. Thanh cuộn ẩn, chỉ hiện khi rê chuột vào vùng cuộn; màu xanh lá theo theme (sáng / tối). Điện thoại giữ thanh cuộn mặc định của máy.
8. Ảnh trong Hướng dẫn và bản PDF chụp lại theo giao diện mới.
9. APP_VERSION = '7.7': lần đầu Trợ lý TGĐ vào app sẽ thấy bản nháp thông báo 6 mục → sửa nếu cần → Phát hành.
