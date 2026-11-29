# 15 — Production Operations, Deployment & Incident Runbook (`OPS-001`..`OPS-007`)

- **Commit xác minh:** `dcac1f5`
- **Tài liệu vận hành liên kết:** `docs/upgrade_v2/DEPLOYMENT_MANIFEST.md`, `docs/upgrade_v2/INCIDENT_AND_ROLLBACK_RUNBOOK.md`, `scripts/firebase_env_preflight.py`
- **Trạng thái:** **`VERIFIED (Local Preflight, Schemas & Runbooks)` / `BLOCKED_EXTERNAL (Live Staging Deploy, Cloud Monitoring & Load Test)`**

## 1. Cô lập Môi trường & Preflight Tự động (`OPS-001`)

- **Công cụ:** `scripts/firebase_env_preflight.py` (kiểm chứng đầy đủ 3 mã thoát `0` / `1` / `2` cùng unit tests trong `functions/src/test/env_security_retention.test.ts`):
  - **Exit `0`:** Hợp lệ cho `emulator` (`demo-*`) hoặc môi trường staging/production đã có đầy đủ dự án, biến cấu hình và kiểm tra bí mật sạch.
  - **Exit `1`:** Chặn cứng fail-closed khi cố trỏ `emulator` vào project thật hoặc trộn cấu hình `staging`/`production`, hoặc phát hiện mẫu secret rò rỉ.
  - **Exit `2`:** Chặn cứng khi thiếu phê duyệt Owner (`docs/upgrade_v2/state/owner_approvals.json`) cho thao tác deploy thật.
- **Lệnh kiểm chứng cục bộ đã chạy:** `python scripts/firebase_env_preflight.py --target emulator --project demo-life-os` → **Exit `0` (PASS)**.

## 2. Trình tự Triển khai Expand–Contract 6 Bước (`OPS-003`)

1. **Preflight & Backup Snapshot:** Chạy `firebase_env_preflight.py`, xác minh commit khớp `GATE-*-FULL`, chụp bản sao Rules/Indexes/Functions hiện hành và xác nhận rollback pointer.
2. **Deploy Indexes trước:** `firebase deploy --only firestore:indexes` và chờ trạng thái `READY` (không để query mới bị `FAILED_PRECONDITION`).
3. **Deploy Cloud Functions (Expand — tương thích ngược cả schema cũ lẫn mới):** Bật chế độ đọc song song (`cloudAiConsentVersion >= 2`, `account_deletion_tombstones`, transactional `family_invite_rate_limits`), giữ nguyên tên callable/webhook.
4. **Deploy Firestore Rules (đã kiểm chứng `79/79` trên Live Emulator):** Kiểm tra ngay trên Staging bằng bộ smoke test allow + deny.
5. **Canary App Rollout (`1%` → `10%` → `50%` → `100%`):** Theo dõi crash-free rate, lỗi `PERMISSION_DENIED`, độ trễ webhook SePay và tỷ lệ đồng bộ Google Calendar `412`/`410`.
6. **Contract & Cleanup (sau chu kỳ ổn định >= 14 ngày):** Chỉ dọn trường legacy khi 99%+ thiết bị đã nâng cấp và không còn ghi dữ liệu cũ.

## 3. Giám sát SLO, Telemetry Che PII & Mô hình Chi phí (`OPS-002`, `OPS-004`, `OPS-005`)

- **Telemetry có cấu trúc & che PII:** Không ghi log số tài khoản ngân hàng, OTP, token OAuth, prompt Gemini thô hay số tiền giao dịch cá nhân vào Cloud Logging; sử dụng bộ hàm làm sạch trong `functions/src/requestGuards.ts` và `lib/core/utils/privacy_mask_formatter.dart`.
- **Ngưỡng cảnh báo SLO đề xuất (cần Owner kích hoạt trên Cloud Monitoring):**
  - Cloud Functions `5xx` rate `> 1%` trong 5 phút → **P1 Alert**
  - Webhook SePay thất bại / mất đồng bộ quá `3` phút hoặc độ trễ `P95 > 3s` → **P1 Alert**
  - `accountDeletion` lỗi hoàn tất hoặc tombstone tồn đọng `> 15` phút → **P1 Alert**
  - Chi phí Firestore Reads/Writes vượt `50%` / `80%` / `100%` ngân sách tháng → **Billing Alert**
- **Dự phóng chi phí vận hành (Firestore + Functions + Logging):** Đã lập bảng ước tính theo 3 mốc quy mô **`1.000 MAU` / `10.000 MAU` / `50.000 MAU`** trong `docs/upgrade_v2/DEPLOYMENT_MANIFEST.md` để Owner cài đặt ngưỡng cắt ngân sách trước khi mở rộng.

## 4. Quy trình Ứng phó Sự cố 8 Bước & 4 Kịch bản Diễn tập (`OPS-007`)

Chi tiết đầy đủ nằm tại `docs/upgrade_v2/INCIDENT_AND_ROLLBACK_RUNBOOK.md`, bao gồm quy trình 8 bước (Phát hiện → Phân loại SEV → Cô lập/Kill-switch → Bảo toàn chứng cứ → Khắc phục/Rollback → Xác minh sổ cái → Thông báo người dùng → Post-mortem không đổ lỗi) và 4 bài diễn tập bắt buộc:
1. **Drill 1:** Lộ bí mật webhook SePay / thu hồi khóa khẩn cấp & đối soát lại khoảng thời gian bị ảnh hưởng.
2. **Drill 2:** Lỗi Firestore Rules gây `PERMISSION_DENIED` diện rộng → rollback Rules trong `< 5` phút.
3. **Drill 3:** Bùng phát yêu cầu xóa tài khoản hoặc tắc nghẽn `accountDeletion` → chạy tiếp idempotent từ tombstone.
4. **Drill 4:** Hỏng bản phát hành APK/AAB hoặc lỗi nâng cấp SQLite v1→v2 → dừng rollout Play/GitHub và giữ nguyên dữ liệu người dùng.

## 5. Hạng mục Cloud / Hạ tầng đang bị chặn (`BLOCKED_EXTERNAL`)

1. **`OPS-001` Triển khai thực tế lên Firebase Staging:** Chờ Owner phê duyệt `owner_approvals.json` và cung cấp project ID Staging / tài khoản dịch vụ.
2. **`OPS-002` Cấu hình IAM nguyên tắc đặc quyền tối thiểu, Cloud Monitoring Dashboards & Budget Alerts:** Yêu cầu quyền quản trị Google Cloud / Firebase Console của Owner.
3. **`OPS-006` Kiểm thử tải có giới hạn (k6 / staging load test) cho webhook SePay, `familyInvites` và hàng đợi xóa tài khoản:** Chỉ được phép chạy trên Staging sau khi `OPS-001` hoàn tất; tuyệt đối không chạy lên Production.
