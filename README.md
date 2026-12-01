# Quota Pilot

Dashboard Codex gồm Accounts, Quota Tracker, Scheduler. Một Node service duy nhất quản lý SQLite, chạy scheduler và gọi trực tiếp `auth.openai.com` và `chatgpt.com`. Production chạy bằng Docker Compose, môi trường phát triển chạy bằng Node.

## Ubuntu / Docker

`https://quota.chillix.me` dùng Cloudflare DNS ở chế độ **DNS only**. Router chuyển TCP 80/443 đến Nginx Proxy Manager (NPM). NPM kết thúc TLS và chuyển HTTP đến `quota-pilot:8788` qua Docker network `chillix-proxy`. Cổng 8788 chỉ dùng trong Docker.

Các bước trong Docker build dùng DNS của Ubuntu qua `build.network: host`.

### Cài mới

Trên Ubuntu cần Docker Engine, Compose v2, Git, Make và NPM đã tham gia `chillix-proxy`. Sau khi clone repo, chạy từ thư mục dự án:

```sh
docker network inspect chillix-proxy --format '{{.Name}}'
make setup
docker inspect --format '{{(index .NetworkSettings.Networks "chillix-proxy").IPAddress}}' nginx-proxy-manager
```

Điền IP container NPM vừa in vào `TRUSTED_PROXY_IP` trong `.env`. NPM phải ghi đè `X-Real-IP` bằng `$remote_addr` của kết nối đến. App chỉ dùng header này để giới hạn đăng nhập khi IP socket khớp IP NPM. Nếu để trống, mọi lượt đăng nhập qua NPM dùng chung giới hạn theo IP proxy. Nếu NPM đổi IP, cập nhật `.env` rồi chạy `make up`.

`make setup` giữ nguyên `.env` đã có. Khi cài mới, lệnh tạo file quyền `0600` với `APP_ORIGIN=https://quota.chillix.me`, mật khẩu admin đã băm và các khóa riêng. Giữ `CODEX_REDIRECT_URI=http://localhost:1455/auth/callback` cho OAuth Relay trên máy người dùng.

```sh
docker compose config --quiet
make up
docker exec nginx-proxy-manager curl -fsS http://quota-pilot:8788/healthz
```

Lệnh cuối phải trả `{"ok":true}`. Trong NPM, thêm **Proxy Host** cho `quota.chillix.me` với scheme `http`, hostname `quota-pilot`, port `8788`. Trên Cloudflare DNS, cấu hình CNAME `quota` trỏ đến `ssh.chillix.me`, **DNS only**, TTL Auto. Trong NPM, cấp chứng chỉ Let's Encrypt cho `quota.chillix.me`, sau đó bật **Force SSL**.

### Chuyển từ Cloudflare Tunnel

1. **Trước khi cập nhật repo**, ghi lại phiên bản bằng `git rev-parse HEAD`, lưu bản ghi DNS hiện tại (target, proxy và TTL), mapping tunnel và cấu hình connector. Sao lưu SQLite và `.env` theo mục bên dưới. Trong cùng phiên shell, tìm connector đang chạy bằng nhãn Docker. Kết quả trống nghĩa là có thể bỏ qua bước dừng connector. Nếu có kết quả, xác nhận đúng một container của Quota Pilot trước khi dừng. Nếu hostname đang được bảo vệ bằng Cloudflare Access hoặc chính sách tại edge, thiết lập kiểm soát tương đương trước khi mở đường trực tiếp.

   ```sh
   OLD_CONNECTOR=$(docker ps -q --filter label=com.docker.compose.project=quota-pilot --filter label=com.docker.compose.service=cloudflared)
   printf 'Connector cũ: %s\n' "${OLD_CONNECTOR:-không có container đang chạy}"
   ```
2. Cập nhật repo trong **cùng thư mục, cùng Compose project** để dùng lại volume hiện tại. Trong `.env`, bỏ dòng cũ `COMPOSE_PROFILES=tunnel`, điền `TRUSTED_PROXY_IP` và giữ nguyên các khóa. Chạy `docker compose config --quiet` và `make up`. Connector cũ vẫn dùng mạng mặc định của project. Trong giai đoạn này, giữ connector chạy và tránh `--remove-orphans`, `COMPOSE_REMOVE_ORPHANS=1` hoặc `down -v`.
3. Tạo Proxy Host như trên. Kiểm tra upstream từ NPM bằng lệnh `docker exec` phía trên. Để xác minh HTTPS **trước** khi chuyển DNS, dùng chứng chỉ sẵn có cho hostname hoặc cấp bằng DNS challenge, rồi chạy trên LAN:

   ```sh
   curl -fsS --resolve quota.chillix.me:443:192.168.88.3 https://quota.chillix.me/healthz
   ```

   Nếu dùng HTTP challenge, chuyển DNS sau khi upstream hoạt động rồi cấp chứng chỉ và bật Force SSL. Có thể gián đoạn trong lúc đổi DNS và cấp chứng chỉ.

4. Chuyển riêng CNAME `quota` sang `ssh.chillix.me` ở chế độ **DNS only**. Từ ngoài mạng nhà, kiểm tra `dig +short quota.chillix.me CNAME` và `curl -4fsS https://quota.chillix.me/healthz`. Mở dashboard, đăng nhập, kiểm tra danh sách tài khoản và lịch đã lưu. Sau khi xác nhận lưu lượng đi qua NPM và ứng dụng hoạt động, nếu đã tìm thấy connector đang chạy ở bước 1, dừng riêng container đó bằng `docker stop "$OLD_CONNECTOR"`. Giữ container và credential trong thời gian theo dõi.

**Rollback:** Khởi động lại connector đã lưu bằng `docker start "$OLD_CONNECTOR"` nếu đã dừng. Khi connector sẵn sàng, khôi phục đúng bản ghi DNS trước đó và kiểm tra HTTPS từ ngoài mạng nhà. Nếu cần quay lại cấu hình app, triển khai phiên bản Git đã ghi với cùng Compose project, `.env` và volume SQLite.

### Cập nhật và vận hành

`make pull` cập nhật Git bằng `--ff-only` rồi gọi `make upgrade`. `make up`, `make run` và `make upgrade` build app và chờ healthcheck. Dùng `make ps` để xem trạng thái, `make logs` để xem log, `make restart` để khởi động lại và `make down` để dừng stack. Dữ liệu nằm trong volume `quota-pilot-data`.

Log Docker xoay vòng ở 10 MB mỗi file và giữ tối đa 3 file. Compose áp dụng giới hạn khi tạo lại container.

### Sao lưu SQLite

Tạo bản sao SQLite và `.env` trong thư mục riêng ngoài repo. `ENCRYPTION_KEY` trong `.env` cần thiết để đọc credential khi khôi phục.

```sh
backup_dir=$(mktemp -d "$HOME/quota-pilot-backup.XXXXXXXX")
cp .env "$backup_dir/.env"
docker compose exec quota-pilot node --input-type=module -e 'import { DatabaseSync, backup } from "node:sqlite"; const db = new DatabaseSync("/data/quota-pilot.sqlite"); try { await backup(db, "/data/quota-pilot.backup.sqlite"); } finally { db.close(); }'
docker compose cp quota-pilot:/data/quota-pilot.backup.sqlite "$backup_dir/quota-pilot.sqlite"
```

## Local development

Máy local dùng Node 24.16 trở lên:

```sh
npm install
npm run setup
npm run dev
```

Local cũng chạy đúng Node service, lưu DB ở `./data/quota-pilot.sqlite`, gọi upstream trực tiếp và tự chạy scheduler mỗi phút.

## OAuth

1. Clone hoặc tải repo [OpenAI OAuth Relay](https://github.com/luongduy2798/openai-oauth-relay). Mở `chrome://extensions`, bật **Developer mode**, chọn **Load unpacked** rồi chọn thư mục repo.
2. Trong OpenAI OAuth Relay, thêm địa chỉ dashboard đang dùng, kèm cổng nếu có. Cấp quyền Chrome, bật relay rồi tải lại dashboard.
3. Vào **Accounts** và bấm **Connect** để đăng nhập Codex.

Giữ `CODEX_REDIRECT_URI` là `http://localhost:1455/auth/callback`. OpenAI OAuth Relay chuyển callback từ localhost về dashboard.

## Account và quota

Credential mã hóa AES-256-GCM. Codex OAuth tự refresh khi token sắp hết hạn; refresh có lock để tránh nhiều request cùng đổi token. Quota lưu snapshot, giữ snapshot cũ khi upstream lỗi, cooldown request thủ công tối đa một lần/phút. Custom provider chỉ kiểm tra `GET /models`.

Accounts hỗ trợ import backup JSON hoặc DB SQLite 9Router trực tiếp trên server; file giới hạn 25 MB. Không cần cài `sqlite3` CLI.

## Scheduler

Process tick mỗi phút, claim occurrence bằng transaction SQLite và unique `(schedule_id, occurrence_at)`. Chạy trễ hơn năm phút thành `missed`; không catch-up. `Run test now` cần xác nhận quota, ghi execution history và không tự retry inference.

## Đổi mật khẩu

Tạo hash mới bằng `npm run setup` trên thư mục khác, sau đó thay `ADMIN_PASSWORD_HASH` trong `.env` và chạy:

```sh
docker compose up -d
```

Muốn đăng xuất tất cả phiên cũ, thay `SESSION_SECRET` bằng giá trị ngẫu nhiên mới rồi cập nhật container. Giữ nguyên `ENCRYPTION_KEY` và database.
