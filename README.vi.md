<img src="docs/icon.png" width="96" alt="">

# Brightop

**App trên thanh menu macOS dành cho dev: dọn ổ đĩa, chỉnh quạt và độ sáng màn hình, theo dõi Claude Code.**

Kho pnpm, bản build cũ và cache của app âm thầm làm đầy máy, còn macOS gộp nhiều thứ trong đó vào "Dữ liệu hệ thống". Brightop chỉ ra từng thứ, cho biết xoá đi thật sự lấy lại được bao nhiêu, rồi xoá những mục bạn chọn. Không cần dán từng lệnh `rm -rf` vào Terminal nữa.

[English](README.md) · [Tải về](../../releases) · [Tự build](#tự-build)

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/panel-vi-dark.png">
    <img src="docs/panel-vi-light.png" width="270" align="top" alt="Bảng Brightop với thanh độ sáng, CPU, RAM, ổ đĩa, mạng, quạt và các phiên Claude Code (dữ liệu mẫu)">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/disk-vi-dark.png">
    <img src="docs/disk-vi-light.png" width="500" align="top" alt="Cửa sổ ổ đĩa của Brightop liệt kê phần thừa của trình quản lý gói, app và dự án kèm dung lượng (dữ liệu mẫu)">
  </picture>
</p>

- **[Dọn ổ đĩa](#dọn-ổ-đĩa):** tìm cache, bản build cũ, `node_modules` và file thừa. Mỗi mục ghi rõ xoá có an toàn không, và file đang dùng được giữ lại.
- **[Quạt](#chỉnh-quạt):** nhiệt độ chip và tốc độ quạt, có thanh kéo để tự chỉnh. Phần này còn mới, hãy đọc phần giới hạn trước.
- **Màn hình:** độ sáng cho màn hình máy và màn hình rời, thêm âm lượng nếu màn hình rời hỗ trợ.
- **Hệ thống:** CPU kèm biểu đồ 3 phút, RAM và swap, dung lượng ổ đĩa, tốc độ mạng.
- **Claude Code:** phiên nào đang chạy, đang rảnh hay đang chờ bạn; token hôm nay và 7 ngày; hạn mức khi Claude Code đã lưu.

Không gửi gì qua mạng, không theo dõi. Có tiếng Việt và tiếng Anh, theo ngôn ngữ của máy.

## Dọn ổ đĩa

Bấm **Dọn dẹp ổ đĩa…** trong bảng. Lúc quét app chỉ đọc. Không có gì bị xoá cho tới khi bạn chọn và xác nhận.

| Nhãn | Ý nghĩa |
|---|---|
| An toàn | Cache và nhật ký mà app tự tạo lại. Được chọn sẵn. |
| Phải tải/build lại | Lấy lại được, nhưng phải chờ tải, cài hoặc build. |
| Xem kỹ trước | Có thể chứa thứ bạn cần, ví dụ bản Node cũ hay file lớn. **Chọn hết** bỏ qua các mục này. |

App tìm trong:

- **Công cụ dev:** pnpm, npm, npx, Yarn, Bun, nvm, pip, Poetry, uv, Homebrew, Go, Cargo, Gradle, CocoaPods, Hugging Face, Playwright và các trình duyệt test khác, Xcode và Simulator.
- **Dự án:** `node_modules`, `.next`, `.turbo`, `.venv`, `Pods`, `target` và tương tự, chỉ khi có file dự án tương ứng nằm cạnh.
- **App:** cache của trình duyệt và các app Electron như VS Code, Slack; model AI của Chrome, ổ ảo của Claude Cowork, nhật ký cũ và file tạm.

Mục **Chỗ nào chiếm nhiều** cho bạn đi qua từng thư mục theo dung lượng, gồm cả những phần macOS gộp vào "Dữ liệu hệ thống".

Cách app tránh xoá nhầm:

- File đang được app khác dùng thì giữ lại. Việc này được kiểm tra khi quét và một lần nữa ngay trước khi xoá.
- Không đi theo liên kết, không xoá ngoài thư mục nhà và thư mục tạm của bạn, không đụng tới `.git` hay file Git đang theo dõi.
- Dung lượng hiện ra là phần bạn thật sự lấy lại được. Gói dùng chung giữa các dự án, hoặc bản sao mà macOS tạo không tốn chỗ, chỉ được tính khi bản cuối cùng bị xoá. Vì vậy Finder có thể hiện số lớn hơn.
- Mọi lần xoá được ghi vào `~/Library/Logs/Brightop/cleanup.log`.

Thư mục `dist`, `build` và `out` không được liệt kê vì có dự án để file thật ở đó. Chưa hỗ trợ Docker.

## Chỉnh quạt

Xem nhiệt độ và tốc độ thì không cần cài gì. Muốn đổi tốc độ, macOS đòi quyền quản trị, nên Brightop cài một chương trình phụ nhỏ (một lần) và hỏi mật khẩu qua hộp thoại quen thuộc của macOS.

- Thanh kéo đi từ mức tối thiểu tới tối đa của chính quạt, nên không bao giờ làm quạt dừng. Khi chip nóng từ 75 lên 95 °C, tốc độ thấp nhất được phép tăng dần tới tối đa, dù thanh kéo ở đâu.
- Quạt trở về tự động khi Brightop thoát hoặc bị lỗi, khi máy ngủ, hoặc khi không đọc được nhiệt độ.
- Chương trình phụ chỉ nghe đúng bản Brightop đã cài nó. Sau khi cập nhật app, bạn cần bật lại chỉnh quạt.
- Muốn gỡ, mở menu bánh răng và chọn **Gỡ chương trình phụ chỉnh quạt…**.

**Phần chỉnh quạt còn mới.** Việc đọc số liệu đã chạy trên MacBook Pro M1. Việc đổi tốc độ chưa được xác nhận trên máy thật. Máy M3 trở lên khoá quạt theo cách Brightop chưa mở được, còn MacBook Air không có quạt.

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

Brightop không gửi gì qua mạng và không thu thập gì. Các công cụ app chạy giúp bạn, như `pnpm store prune`, là công cụ có sẵn trên máy.

Khi quét ổ đĩa, app đọc tên, dung lượng, ngày sửa của thư mục và những file đang mở. macOS sẽ hỏi trước khi cho xem Desktop, Documents và Downloads, và việc quét đợi bạn trả lời. Quyền Truy cập toàn bộ ổ đĩa là tuỳ chọn, thêm được vài thư mục mà macOS giấu.

Phần Claude đọc các file mà Claude Code lưu trên máy bạn:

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
- App không ký bằng chứng chỉ nhà phát triển của Apple, nên sau mỗi lần cập nhật macOS sẽ hỏi lại quyền xem thư mục.
- Khi đóng bảng, Brightop dùng khoảng 0,2% một nhân CPU trên máy M1 đã thử.

## Đóng góp

Chữ trên giao diện viết bằng tiếng Anh trong mã, bản dịch nằm ở `Resources/<ngôn ngữ>.lproj/Localizable.strings`. Để thêm ngôn ngữ, chép thư mục `vi.lproj` và dịch vế bên phải.

`swift run BrightopChecks` thử phần quét và xoá trên các thư mục tạm do nó tự tạo. `swift run BrightopChecks scan` liệt kê những gì app sẽ đề nghị trên máy bạn mà không xoá gì.

`Brightop.app/Contents/MacOS/Brightop --check` in ra mọi số liệu app đọc được, tiện khi báo lỗi. Nhớ xoá tên phiên và tên thư mục trước khi đăng.

## Ghi nhận

[MonitorControl](https://github.com/MonitorControl/MonitorControl) và [m1ddc](https://github.com/waydabber/m1ddc) đã cho thấy DDC chạy được trên Apple Silicon.

Brightop là dự án độc lập, không liên kết với Anthropic hay Apple. Phát hành theo [giấy phép MIT](LICENSE).
