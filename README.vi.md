<img src="docs/icon.png" width="96" alt="">

# Brightop

Chỉnh độ sáng màn hình, xem tải máy và hoạt động của Claude Code trong một bảng trên thanh menu macOS.

[English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-vi-dark.png">
  <img src="docs/panel-vi-light.png" width="350" alt="Bảng Brightop với thanh độ sáng, CPU, RAM, ổ đĩa, mạng và các phiên Claude Code (dữ liệu mẫu)">
</picture>

- **Màn hình:** độ sáng cho màn hình máy và màn hình rời, thêm âm lượng nếu màn hình rời hỗ trợ.
- **Hệ thống:** CPU kèm biểu đồ 3 phút, RAM và swap, dung lượng ổ đĩa, tốc độ mạng.
- **Claude Code:** phiên nào đang chạy, đang rảnh hay đang chờ bạn; token hôm nay và 7 ngày theo từng model; hạn mức khi Claude Code đã lưu số mới.

Có tiếng Việt và tiếng Anh, theo ngôn ngữ của máy.

## Yêu cầu

- Máy Mac dùng Apple Silicon (M1 trở lên). Không hỗ trợ máy Intel.
- macOS 13 trở lên.
- Với màn hình rời: bật DDC/CI trong menu của màn hình. Một số hub, dock và TV không truyền được DDC.

Đến nay app mới được thử trên một bộ máy: MacBook Pro M1, macOS 15.1, màn Dell U2419HC. Mã có hỗ trợ nhiều màn hình rời cùng lúc nhưng chưa được thử. Rất mong nhận phản hồi từ các máy khác.

## Cài đặt

1. Tải `Brightop-<phiên bản>.zip` ở mục [Releases](../../releases), giải nén rồi kéo `Brightop.app` vào Applications.
2. Mở app. macOS sẽ chặn lần đầu vì app chưa được Apple xác nhận.
3. Vào **Cài đặt hệ thống → Quyền riêng tư & Bảo mật**, kéo xuống và chọn **Vẫn mở**. Chỉ cần làm một lần.

Nếu không muốn tin file tải sẵn, bạn có thể tự build.

## Tự build

Cần Xcode Command Line Tools (`xcode-select --install`), không cần bản Xcode đầy đủ.

```bash
./build.sh install
```

`./build.sh` chỉ build app, còn `./build.sh zip` đóng gói để phát hành.

## Quyền riêng tư

Brightop không gửi gì qua mạng và không thu thập gì. Phần Claude đọc các file mà Claude Code lưu trên máy bạn:

| File | Dùng để |
|---|---|
| `~/.claude/sessions/*.json` | tên và trạng thái phiên |
| `~/.claude/projects/**/*.jsonl` | đếm token (đọc khi bạn mở bảng) |
| `~/.claude.json` | hạn mức được lưu gần nhất |

File `~/.claude.json` còn chứa thông tin tài khoản. Brightop chỉ dùng số hạn mức trong đó và không đụng tới Keychain. Tên phiên hiện trong bảng, nên hãy xem lại trước khi chia sẻ ảnh chụp.

## Cần biết

- Token chỉ tính Claude Code trên máy này, không gồm chat trên claude.ai hay máy khác.
- Định dạng các file của Claude Code không được công bố, nên bản cập nhật của Claude Code có thể làm hỏng phần này.
- Phần độ sáng dùng API riêng của macOS vì Apple không có API công khai. Bản cập nhật macOS có thể làm hỏng nó, và app không thể lên App Store.
- Khi đóng bảng, Brightop dùng khoảng 0,2% một nhân CPU trên máy M1 đã thử.

## Đóng góp

Chữ trên giao diện viết bằng tiếng Anh trong mã, bản dịch nằm ở `Resources/<ngôn ngữ>.lproj/Localizable.strings`. Để thêm ngôn ngữ, chép thư mục `vi.lproj` và dịch vế bên phải.

`Brightop.app/Contents/MacOS/Brightop --check` in ra mọi số liệu app đọc được, tiện khi báo lỗi. Nhớ xoá tên phiên trước khi đăng.

## Ghi nhận

[MonitorControl](https://github.com/MonitorControl/MonitorControl) và [m1ddc](https://github.com/waydabber/m1ddc) đã cho thấy DDC chạy được trên Apple Silicon.

Brightop là dự án độc lập, không liên kết với Anthropic hay Apple. Phát hành theo [giấy phép MIT](LICENSE).
