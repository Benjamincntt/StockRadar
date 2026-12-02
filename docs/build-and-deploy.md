# Deploy StockRadar lên server Gdata (cùng máy PhuKienTuiLoc)

StockRadar chạy **song song** với AnTea — API riêng port **5281**, frontend riêng, database **`StockRadarDb`**.

| App | Port nội bộ | URL public (mặc định) |
|-----|-------------|------------------------|
| PhuKienTuiLoc API | 5280 | `https://baobiantea.com/api/` |
| StockRadar API | 5281 | `https://juice.io.vn/api/` |
| StockRadar UI | — | `https://juice.io.vn/` |

---

## Bước 1 — SSH vào server

| Loại | IP |
|------|-----|
| Public (Floating) | `103.226.248.6` |
| LAN (cùng mạng Gdata) | `192.168.200.20` |

```bash
ssh root@103.226.248.6
# hoặc trong LAN:
ssh root@192.168.200.20
```

> Server yêu cầu **SSH key** (không password). Thêm public key vào `/root/.ssh/authorized_keys` trên server.

---

## Bước 2 — Cài lần đầu (tự động)

Server đã có .NET, Node, nginx, SQL từ PhuKienTuiLoc thì chỉ cần:

```bash
git clone https://github.com/Benjamincntt/StockRadar.git /var/www/StockRadar
cd /var/www/StockRadar

DOMAIN=stock.baobiantea.com \
SQL_USER=hieunl \
SQL_PASSWORD='MAT_KHAU_SQL_CUA_BAN' \
bash scripts/gdata-stockradar-setup.sh
```

Test bằng IP LAN trước khi có subdomain:

```bash
DOMAIN=103.226.248.6 bash scripts/gdata-stockradar-setup.sh
```

---

## Bước 3 — Sửa cấu hình Production

```bash
nano /var/www/StockRadar/backend/StockRadar.Api/appsettings.Production.json
```

Bắt buộc sửa:

- `ConnectionStrings:DefaultConnection` — user/password SQL (cùng server PhuKienTuiLoc)
- `Jwt:Secret` — chuỗi bí mật ≥ 32 ký tự
- `Jwt:ExpiryMinutes` — **30** (spec 022). Để 1440 thì token truy cập vẫn sống 24 giờ dù đã có token làm mới. Đổi xong phải `systemctl restart stockradar.service`
- `MarketData:SyncApiKey` — khóa sync job (giữ bí mật)

Sau đó:

```bash
cd /var/www/StockRadar
bash deploy.sh be
```

Migration DB tự chạy khi API khởi động (`DatabaseInitializer`).

---

## Bước 4 — DNS + HTTPS

Tên miền `juice.io.vn` đặt sau Cloudflare (DNS + proxy, SSL Full (strict); cert Let's Encrypt ở server, tự gia hạn; `stock.baobiantea.com` và IP trần chuyển 301 sang đây): làm theo bước 5 trong [`scripts/bao-mat/README.md`](../scripts/bao-mat/README.md) — script `05-ten-mien-juice.sh`.

Lưu ý: `deploy-remote.ps1 -Action setup` ghi đè nginx bằng `scripts/nginx-stockradar.conf` (không HTTPS) — chạy lại bước 5 sau mỗi lần setup.

3. Deploy lại:

```bash
cd /var/www/StockRadar && git pull && bash deploy.sh all
```

---

## Deploy cập nhật hàng ngày

```bash
cd /var/www/StockRadar
git pull
bash deploy.sh all          # frontend + backend
# hoặc:
# bash deploy.sh fe
# bash deploy.sh be
```

Từ Windows (push + deploy):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\deploy-remote.ps1 -Action all
```

**JUICE mobile (Flutter):** không build trên server (`deploy.sh apk` / `mobile` — RAM thấp, dễ fail). Build APK trên máy dev:

```powershell
cd mobile
flutter build apk --release
# APK: mobile\build\app\outputs\flutter-apk\app-release.apk
```

API production: `https://juice.io.vn/api/v1` (mặc định trong app).

---

## Deploy production (khuyên dùng)

**Không dùng GitHub Actions** — deploy từ Windows:

```powershell
cd D:\Source\StockRadar
.\scripts\ship-all.ps1 -Message "..."
```

Hoặc trên server sau `git pull`:

```bash
cd /var/www/StockRadar && bash deploy.sh all
sudo systemctl restart stockradar
```

> Workflow `.github/workflows/deploy.yml` đã gỡ — tránh email Actions / billing GitHub.

---

## Kiểm tra sau deploy

```bash
systemctl status stockradar
journalctl -u stockradar -n 50 --no-pager
curl -s http://127.0.0.1:5281/api/v1/market | head
curl -I https://juice.io.vn/
```

| URL | Kỳ vọng |
|-----|---------|
| `/` | HTML SPA |
| `/api/v1/market` | JSON VNINDEX |
| `/hubs/market` | WebSocket negotiate 101 |

---

## Xử lý lỗi

| Triệu chứng | Cách sửa |
|-------------|----------|
| API 502 | `systemctl restart stockradar` → xem `journalctl` |
| DB lỗi | Sửa connection string, đảm bảo `StockRadarDb` tồn tại |
| Log SQL phình | `bash scripts/set-db-recovery-simple.sh` — **RECOVERY SIMPLE** + shrink log (~512MB) |
| Realtime không kết nối | Kiểm tra nginx block `/hubs/` + WebSocket |
| Port trùng | PhuKienTuiLoc dùng 5280 — StockRadar **phải** dùng 5281 |

---

## Chạy Job 1 / pipeline (tùy chọn)

Từ máy có quyền gọi API (header `X-Sync-Key`):

```bash
curl -X POST -H "X-Sync-Key: YOUR_SYNC_KEY" \
  https://juice.io.vn/api/v1/market/jobs/history
```

Hoặc từ repo: `scripts/run-backfill.ps1` (sửa `pipeline-config.json` trỏ `api_base_url` tới domain production).
