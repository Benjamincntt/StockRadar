# Feature Specification: Giữ đăng nhập trên mobile 30 ngày bằng refresh token

**Feature Branch**: `022-giu-dang-nhap` — làm trên nhánh owner chỉ định khi bắt đầu bước 2.

**Created**: 2026-11-25

**Status**: Đã chốt 26/11/2026 (owner giao AI chọn theo đề xuất — xem "Quyết định đã chốt"). Bước 2 đang làm: backend trước; DỪNG trước khi áp migration và trước khi thêm gói mobile.

**Input**: Owner (25/11/2026): token hiện sống 24 giờ nên phải đăng nhập lại trên điện thoại gần như mỗi ngày. App sắp nối đặt lệnh chứng khoán thật, cách giữ đăng nhập phải thu hồi được khi mất máy.

## Bối cảnh và quan hệ với spec 021

- Spec 021 đặt API cho một người dùng, không public, liên quan tới tiền; mọi GET dữ liệu cần JWT hợp lệ.
- JWT hiện có `Jwt:ExpiryMinutes = 1440` (24 giờ). Mobile đang lưu JWT trong `SharedPreferences`, tức bộ nhớ không mã hoá.
- Hiện chưa có refresh token. Mobile xoá phiên khi JWT hết hạn hoặc API trả 401.
- Trên worktree kiểm ngày 25/11/2026, chưa có endpoint đổi mật khẩu; `AuthService` chỉ có đăng ký và đăng nhập. Nếu A5 được duyệt, bước 2 phải thêm đường đổi mật khẩu hoặc owner chốt cơ chế quản trị khác.
- **Thay thế G5:** giả định G5 “không đổi thời hạn JWT” của [`specs/021-bao-mat-api/spec.md`](../021-bao-mat-api/spec.md) bị thay bởi spec này: JWT truy cập sẽ ngắn hạn; thời hạn 30 ngày thuộc token làm mới.
- Không suy cấu hình production từ repo. File cấu hình trên server khác bản trong repo; mọi việc production do owner tự làm.

## Mục tiêu

1. Owner mở app trong vòng 30 ngày kể từ lần dùng gần nhất thì không phải đăng nhập lại.
2. Không mở app đủ 30 ngày thì bắt đăng nhập lại, kể cả điện thoại còn giữ token.
3. Token truy cập ngắn hạn giới hạn thiệt hại khi JWT bị lộ; app tự gia hạn khi JWT hết hạn.
4. Token làm mới nằm trong vùng mã hoá của điện thoại, không nằm trong `SharedPreferences`.
5. Server thu hồi được token làm mới khi mất máy, đăng xuất hoặc phát hiện dấu hiệu bị lộ.
6. Giữ nguyên API một người dùng, không public, `FallbackPolicy`, rate limit đăng nhập và `Auth:ChoPhepDangKy` của spec 021.

## Owner chốt (25/11/2026) — chép nguyên

- Dùng refresh token:
  - token truy cập ngắn hạn;
  - token làm mới dài hạn, lưu trong vùng mã hoá của điện thoại;
  - app tự gia hạn, không bắt đăng nhập lại;
  - server thu hồi được token làm mới khi mất máy.
- Thời hạn: **không mở app 30 ngày thì phải đăng nhập lại**. Tức là 30 ngày tính từ lần dùng gần nhất.
- Từ spec 021, vẫn giữ: API cho một người dùng, không public, liên quan tới tiền.

Các mục trên đã chốt. Các lựa chọn triển khai ở mục tiếp theo **chưa chốt**.

## Giả định của AI — chờ owner chốt

| Mã | Giả định | Giá trị đề xuất / hành vi | Trạng thái |
|---|---|---|---|
| A1 | Thời hạn token truy cập | 15–60 phút; AI đề xuất **30 phút** | Chờ owner chốt |
| A2 | Xoay vòng token làm mới | Mỗi lần dùng token làm mới được tính là “dùng” theo C6 thì đổi sang token mới và **gia hạn thêm 30 ngày** kể từ lần dùng đó | Chờ owner chốt |
| A3 | Dùng lại token đã xoay | Thấy token làm mới cũ được dùng lại thì **thu hồi cả chuỗi**; coi là dấu hiệu bị lộ | Chờ owner chốt |
| A4 | Lưu token làm mới trên server | Chỉ lưu **băm (hash)** của token làm mới, không lưu token gốc | Chờ owner chốt |
| A5 | Thu hồi khi đăng xuất hoặc đổi mật khẩu | Thu hồi token của máy đó, hoặc của mọi máy; AI cần owner chọn rõ hai hành vi | Chờ owner chốt |
| A6 | Endpoint làm mới | `POST /api/v1/auth/tokens/refresh`, `[AllowAnonymous]`, có rate limit riêng | Chờ owner chốt |
| A7 | Vùng mã hoá trên mobile | Dùng `flutter_secure_storage` (Keychain / Keystore); xoá token cũ khỏi `SharedPreferences` khi nâng cấp app | Chờ owner chốt |
| A8 | Cách xác định một máy | Gắn một định danh máy ổn định vào chuỗi token; không lưu token gốc trên server. App hiện **chưa có** mã máy cố định: thứ duy nhất đang lưu là mã push `stockradar_device_token` (`push_service.dart`), mã này đổi theo Firebase nên không dùng được. Đề xuất: app tự sinh một chuỗi ngẫu nhiên 128 bit (`Random.secure()` của Dart, không thêm gói) lúc đăng nhập lần đầu, lưu cùng token trong vùng mã hoá, gửi kèm khi đăng nhập và làm mới | Chờ owner chốt — AI bổ sung để thực hiện A5 |
| A9 | Độ lệch giờ cho phép khi kiểm JWT (`ClockSkew`) | `Program.cs` hiện không đặt `ClockSkew`, nên .NET mặc định cho lố **5 phút**: token "30 phút" thực tế còn dùng được khoảng 35 phút, và vẫn dùng được thêm tới 5 phút sau khi hết hạn. AI đề xuất đặt **1 phút** | Chờ owner chốt — AI bổ sung sau khi đối chiếu code 26/11/2026 |
| A10 | Rate limit riêng cho endpoint làm mới | **10 lần / 60 giây / IP** (FR-012), tách khỏi policy `"dang-nhap"` 5 lần / 60 giây | Chờ owner chốt — AI bổ sung để không bỏ sót con số trong FR-012 |

**Cần owner chốt thêm:**

- C1: Đăng xuất thu hồi **máy hiện tại** hay **tất cả máy**?
- C2: Đổi mật khẩu thu hồi **máy hiện tại** hay **tất cả máy**?
- C3: Thu hồi máy mất chỉ cần endpoint nhận `deviceId`, hay cần API danh sách phiên để chọn từ app/web? Mặc định AI: thêm API danh sách/thu hồi phiên; UI chỉ app trong phạm vi spec này.
- C4: Chưa có endpoint đổi mật khẩu. Nếu A5 được duyệt, thêm `POST /api/v1/auth/password` hay chỉ thu hồi qua thao tác quản trị?
- C5: Nếu server đã xoay token nhưng app không nhận được response vì timeout, lần thử lại token cũ sẽ trông như bị lộ và thu hồi cả chuỗi. Mặc định an toàn: chấp nhận phải đăng nhập lại trong ca này; owner có muốn cơ chế chống mất phản hồi không?
- C6: Chỉ thao tác khi app mở/foreground được tính là lần dùng, hay background sync/push cũng gia hạn? Mặc định an toàn: chỉ foreground được gia hạn thêm 30 ngày.
- C7: `UserEntity` có cờ `IsGuest` nhưng **không có** cờ khoá / vô hiệu tài khoản. Tài khoản khách có được cấp token làm mới không? Có cần thêm cờ khoá tài khoản để chặn làm mới không? Mặc định AI: không cấp token làm mới cho tài khoản khách; không thêm cờ khoá trong spec này.

## Quyết định đã chốt (26/11/2026)

Owner giao AI chọn theo đề xuất: *"tự làm theo gợi ý của bạn đi"* (26/11/2026). Các giá trị dưới đây là **lựa chọn của AI được owner uỷ quyền**, không phải owner tự nêu từng con số. Bảng này thay cột "Trạng thái" của các mục A1–A10, C1–C7 phía trên.

| Mã | Chốt | Lý do ngắn |
|---|---|---|
| A1 | Token truy cập **30 phút** | Giữa khoảng 15–60 phút |
| A2 | Có: mỗi lần làm mới đổi token mới, gia hạn **30 ngày** từ lần đó | Đúng ý owner "30 ngày từ lần dùng gần nhất" |
| A3 | Có: dùng lại token đã đổi thì thu hồi cả chuỗi | Dấu hiệu token bị lộ |
| A4 | Có: server chỉ lưu SHA-256 | Lộ DB không lộ token |
| A5 | Có: đăng xuất thu hồi token làm mới (phạm vi theo C1) | |
| A6 | Có: `POST /api/v1/auth/tokens/refresh`, `[AllowAnonymous]` | Token truy cập có thể đã hết hạn |
| A7 | Có: `flutter_secure_storage`, xoá token cũ khỏi `SharedPreferences` | Vẫn DỪNG trước khi thêm gói (tên, phiên bản, nguồn) |
| A8 | Có: app tự sinh mã máy 128 bit bằng `Random.secure()` | Không cần gói thêm |
| A9 | `ClockSkew` **1 phút** | Token hết hạn đúng gần với thời hạn cấu hình |
| A10 | Rate limit làm mới **10 lần / 60 giây / IP** | App chỉ làm mới khi token truy cập hết hạn |
| C1 | Nút Đăng xuất: thu hồi **máy hiện tại**. Thêm `POST /api/v1/auth/tokens/revoke-all` và nút "Đăng xuất mọi máy" | Mất máy thì dùng máy khác bấm "Đăng xuất mọi máy" |
| C2 | Không áp dụng trong spec này (xem C4) | Chưa có đổi mật khẩu |
| C3 | **Không** làm API danh sách phiên. Chỉ thu hồi máy hiện tại + thu hồi mọi máy | App một người dùng; thu hồi mọi máy đủ cho ca mất máy, ít code hơn |
| C4 | **Không** thêm đổi mật khẩu trong spec này | Ngoài phạm vi giữ đăng nhập; làm spec riêng khi cần |
| C5 | Chấp nhận: mất phản hồi làm mới thì phải đăng nhập lại | Hiếm gặp; cơ chế chống mất phản hồi làm phức tạp phần thu hồi |
| C6 | Mọi lần làm mới đều gia hạn | Kiểm code 26/11/2026: app không gọi API khi chạy nền (`tinDayNen` trong `push_service.dart` rỗng), nên làm mới chỉ xảy ra khi app đang mở. Bỏ FR-029 |
| C7 | Tài khoản khách (`IsGuest`) **không** được cấp token làm mới; không thêm cờ khoá tài khoản | Đăng ký đã tắt (spec 021); khoá tài khoản làm spec riêng khi cần |

Hệ quả:
- Bỏ endpoint `GET /api/v1/auth/sessions`, `DELETE /api/v1/auth/sessions/{familyId}` (C3) và `POST /api/v1/auth/password` (C4) khỏi bước 2.
- FR-009 và FR-029 không áp dụng.
- Cột `RowVersion` thay bằng `ConcurrencyStamp` (`uniqueidentifier`, đánh dấu concurrency token, đổi mỗi lần cập nhật): chạy được cả SQL Server lẫn EF InMemory mà test dùng.

## User Scenarios & Testing *(mandatory)*

### User Story 1 — Mở lại app trong thời hạn 30 ngày (Priority: P1)

Owner không phải nhập lại mật khẩu khi mở app hằng ngày.

**Why this priority**: đây là mục tiêu chính; phiên 24 giờ hiện tại cản trở việc dùng app.

**Independent Test**: đăng nhập trên điện thoại, tắt app, mở lại khi JWT còn hạn và khi JWT đã hết hạn nhưng token làm mới còn hạn.

**Acceptance Scenarios**:

1. **Given** JWT và token làm mới còn hạn, **When** mở app, **Then** vào màn chính, không hỏi đăng nhập.
2. **Given** JWT hết hạn nhưng token làm mới còn hạn, **When** mở app, **Then** app làm mới phiên một lần rồi vào màn chính.
3. **Given** đã dùng app lần gần nhất dưới 30 ngày, **When** app dùng token làm mới thành công, **Then** thời hạn mới là 30 ngày kể từ thời điểm đó.
4. **Given** đã không mở app đủ 30 ngày, **When** mở app, **Then** không gia hạn được và phải đăng nhập lại.

---

### User Story 2 — Thu hồi khi mất máy hoặc đăng xuất (Priority: P1)

Owner có thể chặn một phiên bị đánh cắp mà không phải đổi mật khẩu.

**Why this priority**: app sắp liên quan tới đặt lệnh thật; token làm mới có quyền đọc và hành động dưới danh nghĩa owner.

**Independent Test**: đăng nhập hai máy test, đăng xuất hoặc thu hồi đúng máy theo A5/C1, sau đó dùng token của máy đó trên API.

**Acceptance Scenarios**:

1. **Given** token của máy A còn hạn, **When** thu hồi máy A, **Then** JWT cũ hết hiệu lực theo thời hạn còn lại của nó nhưng không có token làm mới mới nào được cấp cho A.
2. **Given** token của máy A đã bị thu hồi, **When** máy A gọi làm mới, **Then** API trả 401 và không cấp JWT mới.
3. **Given** owner chọn thu hồi tất cả máy, **When** thực hiện thao tác đó, **Then** mọi token làm mới thuộc tài khoản đều không dùng được.
4. **Given** token của máy B không bị thu hồi, **When** chọn thu hồi chỉ máy A, **Then** máy B vẫn gia hạn được.

---

### User Story 3 — Phát hiện token bị lộ qua việc dùng lại token đã xoay (Priority: P2)

Hai bên cùng dùng một token làm mới thì hệ thống không tiếp tục cấp quyền cho cả hai.

**Why this priority**: chống việc kẻ lấy token giữ bản sao và tạo phiên mới sau khi máy thật đã xoay token.

**Independent Test**: lấy token R1, làm mới thành công sang R2 rồi dùng lại R1.

**Acceptance Scenarios**:

1. **Given** R1 đã xoay thành công sang R2, **When** dùng R1 lần nữa, **Then** API trả 401 và thu hồi cả chuỗi chứa R1.
2. **Given** cả chuỗi đã bị thu hồi vì dùng lại token, **When** dùng R2, **Then** API trả 401.
3. **Given** hai request cùng dùng R1 gần như đồng thời, **When** xử lý, **Then** chỉ tối đa một request thành công; request còn lại bị coi là dùng lại và không cấp token.

---

### User Story 4 — Mất mạng không mất phiên (Priority: P2)

Lỗi mạng tạm thời không bị hiểu nhầm là hết phiên.

**Why this priority**: tránh app xoá token tốt chỉ vì mất kết nối.

**Independent Test**: tắt mạng khi JWT hết hạn, mở lại mạng rồi thử lại.

**Acceptance Scenarios**:

1. **Given** đang có phiên hợp lệ, **When** request gặp lỗi mạng, **Then** không xoá token làm mới, không đăng xuất.
2. **Given** request nhận 401, **When** app thử làm mới mà không kết nối được server, **Then** giữ phiên và cho thử lại, không chuyển về màn đăng nhập.
3. **Given** API trả 401 khi làm mới, **When** xác nhận token không dùng được, **Then** app mới xoá phiên và về màn đăng nhập.

### Edge Cases

- Hai request API cùng gặp 401: app chỉ thực hiện **một** lần làm mới cho cả hai, rồi gửi lại đúng request đã chờ; không làm mới song song.
- Gửi lại request giao dịch/ghi dữ liệu sau 401 phải bảo toàn phương thức và body, không đổi POST thành GET và không gửi trùng hai lần.
- Request làm mới hết thời gian chờ: giữ token hiện tại và không tự đăng xuất; lần thử sau phải xử lý được khả năng server đã xoay nhưng app chưa nhận được phản hồi. Xử lý cụ thể chờ plan.
- Token làm mới rỗng, sai định dạng hoặc không tồn tại: trả 401, không trả thông tin token nào.
- Token làm mới hết hạn đúng mốc 30 ngày: từ chối gia hạn; không có thêm thời gian ân hạn ngoài owner chốt.
- Đồng hồ điện thoại lệch: server là bên quyết định thời hạn; app chỉ dùng JWT `exp` để chủ động làm mới sớm.
- Token làm mới cũ còn trong `SharedPreferences`: chuyển sang vùng mã hoá rồi xoá bản cũ; nếu chưa có refresh token thì không tự tạo phiên mới từ JWT cũ.
- Thiết bị mất quyền truy cập Keychain/Keystore: không được ghi token xuống bộ nhớ thường; coi như không đọc được phiên và báo owner.
- Nâng cấp app khi JWT cũ còn hạn: không đăng xuất người dùng. JWT cũ tiếp tục dùng được tới hạn; lần gia hạn tiếp theo cần token làm mới.
- Dữ liệu thử phải có tiền tố `test-giu-dang-nhap-`, không in token, dọn sạch và đếm lại bằng 0.

## Requirements *(mandatory)*

### Functional Requirements — API

- **FR-001**: `POST /api/v1/auth/tokens` khi đăng nhập thành công MUST trả cả token truy cập và token làm mới. Body hiện có `email`, `password` không đổi.
- **FR-002**: Token truy cập MUST có thời hạn A1 owner chốt; mặc định triển khai sau duyệt là 30 phút, thay 1440 phút hiện tại. JWT MUST chứa `sid` (`FamilyId`) và `did` (`DeviceId`) để thu hồi đúng phiên; hai giá trị này không phải bí mật.
- **FR-003**: `POST /api/v1/auth/tokens/refresh` MUST nhận token làm mới, kiểm tra token, tài khoản, thời hạn và trạng thái thu hồi trước khi cấp token mới.
- **FR-004**: Làm mới thành công MUST xoay token theo A2 và trả cặp token mới; token cũ không được dùng lại. Thời hạn mới là 30 ngày kể từ lần dùng được tính theo C6.
- **FR-005**: Dùng lại token đã xoay MUST thu hồi cả chuỗi theo A3, không chỉ từ chối request đó.
- **FR-006**: Xử lý làm mới đồng thời MUST nguyên tử (khoá/transaction/unique constraint) để không cấp hai token mới từ cùng một token cũ.
- **FR-007**: Server MUST chỉ lưu băm token làm mới theo A4; không lưu token gốc, không in token vào log hoặc lỗi API.
- **FR-008**: Đăng xuất MUST thu hồi đúng phạm vi C1 owner chốt. `POST /api/v1/auth/tokens/revoke` dùng JWT còn hạn và claim `sid` để thu hồi đúng máy hiện tại; không nhận `userId` từ client.
- **FR-009**: Nếu C2 yêu cầu thu hồi khi đổi mật khẩu, đường đổi mật khẩu MUST xác thực mật khẩu hiện tại, đổi hash và thu hồi đúng phạm vi trong cùng transaction. Chưa có route này trên code hiện tại; phụ thuộc C4.
- **FR-010**: Tài khoản không còn tồn tại MUST không dùng refresh token để tạo JWT mới.
- **FR-011**: Endpoint làm mới MUST có `[AllowAnonymous]` vì JWT truy cập có thể đã hết hạn, nhưng chỉ cấp quyền khi token làm mới hợp lệ.
- **FR-012**: Endpoint làm mới MUST có rate limit riêng theo IP; chưa vượt giới hạn đăng nhập 5 lần/60 giây/IP của spec 021 và không thay đổi policy `"dang-nhap"` hiện có. Số giới hạn cụ thể chờ owner chốt nếu khác đề xuất 10 lần/60 giây/IP.
- **FR-013**: Mọi GET dữ liệu khác MUST tiếp tục cần JWT hợp lệ qua `FallbackPolicy = RequireAuthenticatedUser()`.
- **FR-014**: Hub `/hubs/market` MUST tiếp tục `AllowAnonymous` (G2 spec 021); refresh token không được đưa vào query string hub.
- **FR-015**: Thu hồi MUST hiệu lực ngay với token làm mới. JWT truy cập đã phát có thể còn hợp lệ tới `exp` cộng thêm `ClockSkew` (A9); giới hạn này phải được ghi rõ cho owner.

### Functional Requirements — Mobile

- **FR-016**: Mobile MUST lưu token truy cập và token làm mới trong vùng mã hoá A7; không lưu refresh token trong `SharedPreferences`.
- **FR-017**: Khi mở app, Mobile MUST khôi phục phiên từ vùng mã hoá. Không có token làm mới và JWT hết hạn thì mới yêu cầu đăng nhập.
- **FR-018**: Khi JWT gần hết hạn hoặc API trả 401, Mobile MUST thử làm mới tối đa **một lần**, rồi gửi lại request ban đầu với token mới.
- **FR-019**: Nếu làm mới trả 401, Mobile MUST xoá phiên và điều hướng về `/login`; không xoá máy nhận push trong đường hết phiên.
- **FR-020**: Lỗi mạng hoặc timeout khi làm mới MUST NOT bị coi là hết phiên và MUST NOT xoá token làm mới.
- **FR-021**: Đăng xuất bằng nút Đăng xuất MUST giữ `goMay = true`, gỡ máy nhận push như hiện tại, đồng thời thu hồi refresh token đúng C1.
- **FR-022**: Nâng cấp từ bản cũ MUST di chuyển thông tin phiên và xoá `stockradar_token` khỏi `SharedPreferences`; nếu JWT cũ còn hạn thì không đăng xuất.
- **FR-023**: Mobile MUST không lưu mật khẩu, không in token và không ghi token vào log lỗi.
- **FR-024**: Mọi request đồng thời đang chờ 401 MUST dùng chung một lần làm mới, tránh xoay vòng cạnh tranh và thu hồi nhầm chuỗi.

### Tài liệu và cấu hình

- **FR-025**: Cùng change set bước 2, cập nhật spec 021 để đánh dấu G5 đã được thay, bản đồ ngắn `CLAUDE.md`, tài liệu auth/mobile liên quan và hướng dẫn chạy API.
- **FR-026**: Cấu hình thời hạn refresh (30 ngày) và thời hạn access (A1) MUST tách biệt, có kiểu rõ ràng và giá trị mặc định khớp owner chốt.
- **FR-027**: Không đưa cấu hình production vào spec/plan; owner tự cập nhật server sau khi có bản deploy được duyệt.
- **FR-028**: Endpoint đăng nhập, làm mới và thu hồi MUST NOT đi vào vòng tự làm mới của mobile; refresh trả 401 phải được xử lý trực tiếp, không gọi refresh lần nữa.
- **FR-030**: Kiểm JWT MUST đặt `TokenValidationParameters.ClockSkew` theo A9 owner chốt, thay mặc định 5 phút của .NET.
- **FR-031**: Mobile MUST tạo mã máy theo A8 một lần và giữ nguyên qua các lần làm mới; MUST NOT dùng mã push `stockradar_device_token` làm mã máy.
- **FR-029**: Nếu C6 chọn chỉ foreground được gia hạn, refresh chạy ở background MUST NOT tăng `LastUsedAtUtc` hoặc `ExpiresAtUtc`; client phải khai báo ngữ cảnh foreground và server không tin client để cấp quyền ngoài token hợp lệ.

### Key Entities

- **Token làm mới (refresh token)**: chuỗi ngẫu nhiên chỉ trả về client một lần; server lưu băm, thời hạn, chủ sở hữu, định danh chuỗi, định danh máy, trạng thái thu hồi và thời điểm lần dùng gần nhất.
- **Chuỗi làm mới**: các thế hệ token cùng thuộc một phiên/máy; giúp thu hồi cả chuỗi khi phát hiện token cũ được dùng lại.
- **Phiên mobile**: cặp access token + refresh token đang lưu trong Keychain/Keystore; JWT hết hạn không tự động đồng nghĩa mất phiên.

## Cơ sở dữ liệu mới — thiết kế dự kiến, chờ duyệt

Bảng `RefreshToken` (tên SQL dự kiến; entity C# không dấu, ví dụ `RefreshTokenEntity`).

| Cột | Kiểu SQL dự kiến | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `Id` | `uniqueidentifier` | PK, không null | Định danh bản ghi token |
| `UserId` | `uniqueidentifier` | FK `Users(Id)`, không null, index | Chủ sở hữu token |
| `TokenHash` | `nvarchar(64)` | Không null, unique index | SHA-256 hex của token gốc; không lưu token gốc |
| `FamilyId` | `uniqueidentifier` | Không null, index | Chuỗi xoay vòng để thu hồi cả chuỗi |
| `DeviceId` | `nvarchar(128)` | Không null | Định danh máy; không dùng push token làm định danh |
| `CreatedAtUtc` | `datetime2(3)` | Không null | Thời điểm phát hành thế hệ đầu |
| `LastUsedAtUtc` | `datetime2(3)` | Không null | Căn cứ tính 30 ngày từ lần dùng gần nhất được tính theo C6 |
| `ExpiresAtUtc` | `datetime2(3)` | Không null, index | Hết hạn sau 30 ngày kể từ lần dùng gần nhất |
| `RevokedAtUtc` | `datetime2(3)` | Nullable | Thời điểm bị thu hồi |
| `RevokedReason` | `nvarchar(64)` | Nullable | Lý do: đăng xuất, đổi mật khẩu, dùng lại, mất máy, admin |
| `ReplacedByTokenId` | `uniqueidentifier` | Nullable, index | Thế hệ kế tiếp; hỗ trợ truy vết xoay vòng, không tạo FK vòng để migration đơn giản |
| `RowVersion` | `rowversion` | Không null | Chống cập nhật đồng thời, kiểm tra khi xoay |

Index dự kiến:

1. `IX_RefreshToken_TokenHash` — unique.
2. `IX_RefreshToken_UserId_ExpiresAtUtc` — tìm token theo tài khoản và hạn.
3. `IX_RefreshToken_FamilyId` — thu hồi cả chuỗi.
4. `IX_RefreshToken_ExpiresAtUtc` — dọn token hết hạn nếu có job dọn.

Quy tắc dữ liệu:

- Chỉ lưu hash SHA-256; không thêm muối cố định vì token đã ngẫu nhiên đủ mạnh. Độ dài/entropy cụ thể chờ plan.
- Khi xoay: cập nhật bản ghi cũ thành đã thu hồi/lý do `rotated`, tạo bản ghi mới cùng `FamilyId`, `DeviceId`, `ExpiresAtUtc = LastUsedAtUtc + 30 ngày`.
- Khi token cũ được dùng lần nữa: đánh dấu cả `FamilyId` là thu hồi/lý do `reuse-detected`.
- Khi đăng xuất hoặc đổi mật khẩu: thu hồi theo đúng phạm vi C1/C2.
- Xoá token hết hạn khỏi DB là dọn dẹp, không phải cơ chế từ chối; request vẫn phải kiểm `ExpiresAtUtc`.

## Endpoint mới và thay đổi hợp đồng — thiết kế dự kiến

### 1. `POST /api/v1/auth/tokens` — mở rộng response

Request không đổi:

```json
{
  "email": "owner@example.test",
  "password": "<không ghi giá trị thật>"
}
```

Response 200 thêm `refreshToken` và `refreshTokenExpiresAtUtc`; các trường cũ giữ nguyên:

```json
{
  "userId": "00000000-0000-0000-0000-000000000000",
  "email": "owner@example.test",
  "displayName": "Owner",
  "token": "<access-token-gia>",
  "refreshToken": "<refresh-token-gia>",
  "refreshTokenExpiresAtUtc": "2026-12-25T00:00:00.000Z"
}
```

| Mã | Khi nào | Response |
|---|---|---|
| 200 | Email/mật khẩu đúng | `AuthResponseDto` mở rộng |
| 400 | Body thiếu/không hợp lệ | `ProblemDetails` |
| 401 | Sai email/mật khẩu | Không cấp token |
| 429 | Vượt rate limit đăng nhập hiện có | `ProblemDetails`, giữ `Retry-After` nếu framework cung cấp |

### 2. `POST /api/v1/auth/tokens/refresh` — mới

`[AllowAnonymous]`; rate limit riêng. Request:

```json
{
  "refreshToken": "<refresh-token-gia>",
  "deviceId": "<device-id-gia>"
}
```

Response 200:

```json
{
  "userId": "00000000-0000-0000-0000-000000000000",
  "email": "owner@example.test",
  "displayName": "Owner",
  "token": "<access-token-moi-gia>",
  "refreshToken": "<refresh-token-moi-gia>",
  "refreshTokenExpiresAtUtc": "2027-01-24T00:00:00.000Z"
}
```

| Mã | Khi nào | Response / hành động |
|---|---|---|
| 200 | Token hợp lệ, còn hạn, chưa thu hồi | Cấp cặp mới và xoay vòng nguyên tử |
| 400 | Thiếu token/deviceId hoặc sai định dạng | `ProblemDetails`, không cấp token |
| 401 | Token không tồn tại, sai hash, hết hạn, đã thu hồi | Không cấp token; không tiết lộ trạng thái chi tiết |
| 401 + thu hồi chuỗi | Token cũ đã xoay | Thu hồi cả `FamilyId`, trả 401 |
| 429 | Vượt rate limit làm mới | `ProblemDetails`, không xoay token |

Không nhận access token ở request refresh. Không nhận mật khẩu. Không trả token ở header hoặc log.

### 3. `POST /api/v1/auth/tokens/revoke` — thu hồi máy hiện tại

Không có body. Header bắt buộc: `Authorization: Bearer <access-token>`.

Server đọc `sid` trong JWT, thu hồi cả `FamilyId` của phiên hiện tại. Không nhận `userId` hoặc `deviceId` từ client để tránh thu hồi nhầm máy khác.

| Mã | Khi nào | Response / hành động |
|---|---|---|
| 204 | Đã thu hồi phiên hiện tại | Không có body |
| 401 | JWT thiếu, hết hạn hoặc không hợp lệ | Không thu hồi |
| 409 | JWT cũ từ trước refresh token không có claim `sid` | Không có refresh token để thu hồi; app chỉ xoá phiên local |

Nếu access token hết hạn nhưng refresh token còn hạn, app thử refresh một lần rồi dùng access token mới để thu hồi. Nếu refresh trả 401 thì không còn phiên server để thu hồi.

### 4. `GET /api/v1/auth/sessions` và `DELETE /api/v1/auth/sessions/{familyId}` — đề xuất cho thu hồi máy mất

Chỉ thêm nếu C3 được duyệt. Cả hai endpoint đều cần JWT hợp lệ.

`GET /api/v1/auth/sessions` trả danh sách phiên còn hạn/chưa thu hồi:

```json
{
  "items": [
    {
      "familyId": "00000000-0000-0000-0000-000000000000",
      "deviceId": "<device-id-gia>",
      "createdAtUtc": "2026-11-25T00:00:00.000Z",
      "lastUsedAtUtc": "2026-11-25T00:00:00.000Z",
      "expiresAtUtc": "2026-12-25T00:00:00.000Z",
      "current": true
    }
  ]
}
```

`DELETE /api/v1/auth/sessions/{familyId}` trả 204 nếu đã thu hồi đúng phiên thuộc chính user; 401 nếu JWT không hợp lệ; 404 nếu không tìm thấy phiên của user. Không trả token hay băm token trong danh sách.

### 5. `POST /api/v1/auth/tokens/revoke-all` — thu hồi tất cả máy

Không có body. Header: `Authorization: Bearer <access-token>`. Server lấy `UserId` từ JWT, thu hồi mọi `FamilyId` của user đó. Trả 204 khi xong, 401 khi JWT không hợp lệ. Dùng cho C1/C2 nếu owner chọn thu hồi tất cả máy.

### 6. `POST /api/v1/auth/password` — đổi mật khẩu, đề xuất khi C4 được duyệt

Request:

```json
{
  "currentPassword": "<mat-khau-hien-tai-gia>",
  "newPassword": "<mat-khau-moi-gia>"
}
```

Header: `Authorization: Bearer <access-token>`. Response 204 khi đổi mật khẩu và thu hồi token theo C2 thành công; 400 khi mật khẩu mới không đạt quy tắc; 401 khi JWT hoặc mật khẩu hiện tại không đúng. Không trả mật khẩu, hash hay token. Nếu thu hồi tất cả máy, access token vừa dùng vẫn hết hạn theo `exp` nhưng không thể gia hạn thêm.

## Luồng mobile — hành vi dự kiến

### Mở app

1. Đọc access token và refresh token từ Keychain/Keystore.
2. Nếu chưa từng có phiên hoặc không đọc được dữ liệu an toàn: hiển thị trạng thái chưa đăng nhập; không fallback sang lưu token thường.
3. Nếu access token còn hạn: dùng ngay, giữ nguyên router.
4. Nếu access token hết hạn nhưng refresh token còn: thử làm mới một lần; thành công thì lưu cặp mới và tiếp tục.
5. Nếu refresh trả 401: xoá phiên, về `/login`, không gỡ máy nhận push.
6. Nếu refresh lỗi mạng/timeout: giữ phiên, cho người dùng thử lại; không báo hết phiên.

### Gặp 401 khi gọi API

1. Chỉ request đã gửi access token mới đi vào luồng làm mới.
2. Các request khác cùng lúc chờ một future làm mới chung.
3. Làm mới thành công: cập nhật token trong API client, gửi lại request ban đầu **một lần**.
4. Gửi lại vẫn 401: xoá phiên và gọi `onSessionExpired`; không thử làm mới lần hai.
5. Làm mới 401: xoá phiên và gọi `onSessionExpired`.
6. Lỗi mạng/timeout: trả lỗi tạm thời cho request, giữ token, không logout.

### Mất mạng

- Không xoá token vì `SocketException`, `HttpException`, timeout hoặc API 5xx.
- Có thể hiển thị “Không kết nối được server” và cho thử lại.
- Khi có mạng trở lại, request mới được phép thử refresh nếu cần.

### Đăng xuất

1. Gọi `onLoggingOut` để gỡ máy nhận push trong khi access token còn hiệu lực (`goMay = true`).
2. Gọi `POST /api/v1/auth/tokens/revoke` để thu hồi refresh token của máy hiện tại.
3. Nếu access token đã hết hạn: thử refresh một lần; refresh thành công thì thu hồi, refresh 401 thì không còn phiên server, lỗi mạng thì chuyển sang hàng đợi thu hồi.
4. Luôn xoá access token + refresh token khỏi vùng mã hoá và dữ liệu người dùng; về `/login`.
5. Nếu chưa gọi được API, lưu refresh token cần thu hồi trong hàng đợi mã hoá riêng, không dùng token đó để gia hạn; khi có mạng thì gửi lại yêu cầu thu hồi, xác nhận thành công mới xoá hàng đợi.

### Nâng cấp từ bản dùng `SharedPreferences`

1. Đọc JWT cũ ở `stockradar_token` cùng thông tin user.
2. Nếu JWT còn hạn: chuyển nó sang vùng mã hoá, giữ phiên, xoá bản cũ khỏi `SharedPreferences`.
3. Nếu JWT đã hết hạn: không thể tự tạo refresh token; xoá phiên cũ và yêu cầu đăng nhập.
4. Từ đăng nhập tiếp theo, không ghi access token hay refresh token vào `SharedPreferences`.
5. Refresh token chỉ tồn tại sau khi đăng nhập bằng bản mới hoặc sau khi server cấp token qua endpoint refresh.

## Cách kiểm

### Backend — bước 2

- `dotnet build backend/StockRadar.slnx`: 0 lỗi.
- `dotnet test backend/StockRadar.Tests/StockRadar.Tests.csproj`: 0 fail; ghi số pass trước và sau.
- Test mới trong `backend/StockRadar.Tests/Security/`, mỗi ca một test:
  1. Làm mới thành công, token cũ bị xoay, token mới dùng được.
  2. Token làm mới hết hạn bị từ chối.
  3. Dùng lại token đã xoay thì cả chuỗi bị thu hồi.
  4. Token đã thu hồi bị từ chối.
  5. Rate limit endpoint làm mới.
  6. Hai request refresh đồng thời chỉ một thành công.
  7. Đăng xuất đúng phạm vi C1; máy khác không bị ảnh hưởng nếu chỉ thu hồi máy hiện tại.
  8. Thu hồi máy mất qua `familyId` không ảnh hưởng máy đang thực hiện (nếu C3 được duyệt).
  9. Đổi mật khẩu đúng phạm vi C2 (nếu C4 được duyệt).
  10. Server không lưu token gốc và không trả token trong lỗi/log.
- Migration: tạo trong `backend/StockRadar.Infrastructure/Migrations/`; đọc lại toàn bộ `Up`/`Down`; **không áp migration lên bất kỳ DB nào** khi chưa có owner duyệt riêng.
- Chạy API local bằng `backend/restart-api.ps1`; gọi tay theo bảng endpoint. Owner tự đăng nhập/cấp token.

### Mobile — bước 2

- `flutter analyze` các file Dart đã sửa: 0 lỗi.
- Test hành vi 401: refresh đúng một lần, request đồng thời dùng chung một lần, refresh 401 mới logout, lỗi mạng không logout.
- Test lưu trữ: access + refresh token nằm trong secure storage; `SharedPreferences` không còn token.
- Test nâng cấp: JWT cũ còn hạn thì giữ phiên; hết hạn thì về đăng nhập.
- Kịch bản điện thoại owner làm, AI ghi kết quả:
  - đăng nhập, tắt app, mở lại: không hỏi đăng nhập;
  - token truy cập hết hạn: app tự làm mới, không về màn đăng nhập;
  - bấm Đăng xuất rồi mở lại: phải đăng nhập;
  - không mở app đủ 30 ngày: phải đăng nhập lại.

### Dọn dữ liệu test

- Mọi user/token test có tiền tố `test-giu-dang-nhap-`.
- Sau kiểm local: xoá user test và token liên quan theo thứ tự FK; đếm lại user `LIKE 'test-giu-dang-nhap-%'` và token thuộc user test, cả hai phải bằng 0.
- Không đăng nhập thật trong bước 1. Không in mật khẩu, token hay chuỗi kết nối.

## Giới hạn và ngoài phạm vi

- Chỉ một người dùng, không public. Không thêm đăng ký công khai.
- Không đổi `FallbackPolicy`, rate limit đăng nhập hay `Auth:ChoPhepDangKy` của spec 021.
- Không bắt token cho hub `/hubs/market`; không đưa refresh token vào query string.
- Không lưu mật khẩu trên điện thoại.
- Thu hồi refresh token là tức thời sau khi server xác nhận; JWT đã phát có thể còn dùng được tới `exp`. Nếu owner yêu cầu thu hồi JWT tức thời, cần thêm blacklist/session version và phải chốt riêng.
- Đăng xuất khi mất mạng không thể thu hồi server ngay; app phải có hàng đợi thu hồi mã hoá và thử lại. Nếu owner không muốn hàng đợi này, phải chấp nhận token có thể còn hiệu lực trên server tới hạn.
- Nếu response refresh bị mất sau khi server đã xoay, app không thể phân biệt với kẻ lộ token. Theo A3, lần thử lại sẽ thu hồi cả chuỗi; hành vi cụ thể chờ C5.
- Keychain/Keystore bảo vệ token ở nghỉ, nhưng không bảo vệ khi điện thoại đang mở khoá hoặc thiết bị bị root/jailbreak.
- Không tự suy cấu hình production từ repo. Owner tự cập nhật cấu hình server, tự deploy và tự đăng nhập.
- Không thay web/frontend trong spec này trừ khi C3 được owner chốt mở rộng.
- Không commit/push trong bước 1.
- Trước khi thêm `flutter_secure_storage` vào `mobile/pubspec.yaml` ở bước 2, phải DỪNG và báo owner tên gói, phiên bản, nguồn; chưa chọn phiên bản trong spec này.
- `mobile/pubspec.yaml` đang có thay đổi chưa commit của owner (đổi `version` sang `3.0.9+31`, kiểm 26/11/2026). Owner commit thay đổi đó trước khi bước 2 thêm gói, để hai thay đổi không lẫn vào nhau trong một commit.
- Không có cờ khoá tài khoản (`UserEntity` chỉ có `IsGuest`), nên endpoint làm mới không có mã 403 "tài khoản bị vô hiệu". Tài khoản bị xoá thì trả 401 (FR-010). Cần khoá tài khoản thì phải chốt riêng (C7).

## Danh sách quyết định chờ owner

1. A1: access token 30 phút hay giá trị khác trong 15–60 phút?
2. A2: mỗi lần refresh xoay token và gia hạn thêm 30 ngày?
3. A3: dùng lại token cũ thì thu hồi cả chuỗi?
4. A4: server chỉ lưu băm SHA-256, không lưu token gốc?
5. C1: đăng xuất thu hồi máy hiện tại hay tất cả máy?
6. C2: đổi mật khẩu thu hồi máy hiện tại hay tất cả máy?
7. A6: endpoint `POST /api/v1/auth/tokens/refresh`, `[AllowAnonymous]`, rate limit riêng?
8. A7: dùng `flutter_secure_storage`, xoá token cũ khỏi `SharedPreferences`?
9. A8: dùng `deviceId` ổn định để nhận diện máy khi thu hồi?
10. C3: có cần API danh sách/thu hồi phiên để chọn máy mất, hay chỉ thu hồi máy hiện tại?
11. C4: thêm endpoint đổi mật khẩu hay dùng cơ chế quản trị khác để thu hồi token khi đổi mật khẩu?
12. C5: chấp nhận phải đăng nhập lại nếu response refresh bị mất, hay yêu cầu cơ chế chống mất phản hồi?
13. C6: chỉ app foreground được gia hạn 30 ngày, hay background sync/push cũng được tính?
14. A5: đăng xuất / đổi mật khẩu có thu hồi token làm mới không (phạm vi theo C1, C2)?
15. A9: `ClockSkew` 1 phút, hay giữ mặc định 5 phút của .NET?
16. A10: rate limit endpoint làm mới 10 lần / 60 giây / IP?
17. C7: tài khoản khách có được cấp token làm mới không; có cần cờ khoá tài khoản không?

## Trạng thái bước 1

- Đã viết spec: 2026-11-25.
- Chưa duyệt: toàn bộ giả định A1–A10 và câu hỏi C1–C7.
- 26/11/2026: đối chiếu lại với code trên nhánh `feat/sr-verify-skill` @ `bb33e40` (đã có spec 021). Thêm A9 (`ClockSkew`), A10 (rate limit làm mới), C7 (tài khoản khách / khoá tài khoản), cách tạo mã máy trong A8, FR-030, FR-031; bỏ mã 403 ở endpoint làm mới.
- Chưa thêm package, chưa viết code, chưa tạo migration, chưa áp migration, chưa chạy API/test.
- Sau khi owner duyệt, mới chuyển sang `/speckit-plan` → `/speckit-tasks` và bước 2.

## Trạng thái bước 2 (26/11/2026)

- Backend đã viết: bảng `RefreshToken` + migration `20261126081833_AddRefreshToken` (**chưa áp vào DB nào**); `EfRefreshTokenStore`; `POST auth/tokens` nhận thêm `deviceId` và trả `refreshToken`; `POST auth/tokens/refresh`, `auth/tokens/revoke`, `auth/tokens/revoke-all`; `ClockSkew` 60 giây; rate limit `"lam-moi-phien"` 10/60 giây; `Jwt:ExpiryMinutes` 30 trong `appsettings.json` của repo.
- Kiểm: `dotnet build` 0 lỗi; `dotnet test` 620/620 đạt, trong đó 19 test mới ở `Security/RefreshTokenTests.cs`.
- 30/11/2026, owner bảo "áp DB server luôn":
  - DB local: áp bằng `dotnet ef database update`. Gọi thật qua HTTP trên API local 21/21 ca đạt (đăng nhập, làm mới, dùng lại token, sai máy, đăng xuất, đăng xuất mọi máy, 400/401/409, rate limit 429). User thử `test-giu-dang-nhap-*` đã dọn, đếm lại 0.
  - DB production: áp bằng script SQL idempotent chỉ gồm `AddRefreshToken` (một transaction: tạo bảng, 5 index, ghi `__EFMigrationsHistory`). Kiểm lại: migration mới nhất là `20261126081833_AddRefreshToken`, bảng có 6 index, 0 dòng; `stockradar.service` vẫn chạy; `GET /api/v1` 200, `GET /api/v1/market` không token 401. **Code mới chưa deploy**: server vẫn chạy code cũ, bảng mới chưa được dùng.
  - API tự chạy migration khi khởi động (`DatabaseInitializer.cs` gọi `MigrateAsync`). Từ giờ deploy sẽ thấy migration này đã áp và bỏ qua.
  - `appsettings.Production.json` trên server đang đặt `Jwt:ExpiryMinutes = 1440`, file này đè giá trị 30 trong repo. Sau khi deploy code mới, owner đổi thành 30 rồi restart service; không đổi thì token truy cập vẫn sống 24 giờ.
- 30/11/2026, mobile (owner duyệt thêm gói):
  - `flutter_secure_storage: ^11.2.0` (khoá 11.2.0, BSD-3-Clause, nhà phát hành `steenbakker.dev`); `android:allowBackup="false"` để bản sao lưu Google Drive không làm hỏng khoá giải mã.
  - `AuthService`: lưu token truy cập, token làm mới, thông tin user, mã máy trong vùng mã hoá; chuyển phiên cũ từ `SharedPreferences` rồi xoá; mở app thấy token hết hạn thì làm mới một lần; lỗi mạng giữ phiên; nhiều 401 cùng lúc dùng chung một lần làm mới.
  - `ApiClient`: gửi `deviceId` khi đăng nhập; 401 thì làm mới rồi gửi lại request một lần; endpoint đăng nhập / làm mới / thu hồi không vào vòng làm mới.
  - Nút Đăng xuất hỏi "máy này" hay "mọi máy (khi mất máy)".
  - Kiểm: `flutter analyze lib test` 0 lỗi; `flutter test` 39/39, trong đó 10 test mới ở `test/auth_refresh_test.dart`.
  - Không làm hàng đợi thu hồi khi đăng xuất lúc mất mạng: phiên trên server khi đó tự hết sau 30 ngày không dùng, hoặc dùng "Đăng xuất mọi máy" từ máy khác.
- 30/11/2026, FR-025: đã cập nhật spec 021 (G5 bị thay, thêm endpoint làm mới), `CLAUDE.md`, `docs/architecture.md`, `docs/ai-context.md`, `backend/README.md`, `mobile/README.md`, `docs/build-and-deploy.md` (đổi `Jwt:ExpiryMinutes` trên server).
- Chưa làm: build APK và chạy trên điện thoại thật; deploy.
- Khác spec: JWT chỉ thêm claim `sid`, không thêm `did` (thu hồi chỉ cần `sid`, mã máy nằm trong DB); dùng `ConcurrencyStamp` thay `RowVersion`.

Kết quả kiểm thử kỹ thuật không phải lời khuyên đầu tư.
