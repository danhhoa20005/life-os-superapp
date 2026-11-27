# LIFE OS — COMPLETE DATA INVENTORY, RETENTION & DELETION MAP (`X05.01` — W0)

- **Ngày kiểm kê:** 27/11/2026
- **Nguồn đối chiếu:** `firestore.rules` (80 `match` scopes), `functions/src/accountDeletion.ts`, `lib/features/backup/data/datasources/firestore_backup_remote_datasource.dart`, `lib/core/services/`, `android/app/src/main/kotlin/`.

---

## 1. Dữ liệu Cloud Firestore — Không gian Cá nhân (`users/{uid}/**`)

| Nhóm Collection | Phạm vi / Chủ sở hữu | Bao gồm Backup v4 | Xóa khi Delete Account (`DEL-05/06`) | Retention / Ghi chú |
|---|---|---|---|---|
| `wallets`, `transactions`, `ledger_audits`, `net_worth_snapshots`, `monthly_summaries`, `budgets`, `categories`, `personal_funds/{id}/{contributions,expenses,fund_audits}` | Owner (`uid`) | Có (hạ quyền provenance khi restore; giữ nguyên live `verified`) | Xóa toàn bộ qua Admin SDK recursiveDelete (`accountDeletion.ts`) | Bất biến với client; chỉ Admin xóa theo job có tombstone. |
| `consents`, `source_events`, `source_claims`, `bank_accounts`, `payment_orders`, `bank_connections`, `financial_notifications`, `devices`, `notification_preferences` | Owner (`uid`) / Server mirror | Chỉ xuất dữ liệu phi bí mật (`bank_accounts` không xuất token) | Thu hồi kết nối SePay + giải phóng claims + xóa toàn bộ | Token SePay không bao giờ lưu trong `users/{uid}`. |
| `calendars`, `private_events`, `personal_tasks`, `vehicles/{id}/{maintenances,fuel_logs}`, `bills`, `documents` | Owner (`uid`) | Có (tài liệu chỉ metadata; tệp `.enc` cục bộ ghi rõ trạng thái) | Xóa toàn bộ + client marker xóa tệp vault `.enc` | Lịch riêng cách ly tuyệt đối khỏi nhóm gia đình. |
| `automation_rules`, `automation_audits`, `merchant_rules`, `ai_personalization_rules`, `ai_category_corrections`, `ai_pending_drafts`, `ai_preferences` | Owner (`uid`) | Có (trừ draft tạm) | Xóa toàn bộ | Dữ liệu cá nhân hóa AI lưu theo UID. |
| `subscriptions_warranties`, `habits`, `wellness_daily`, `gift_ledger`, `packing_items`, `daily_preferences`, `grocery_items`, `meal_plans`, `utility_readings`, `home_contracts`, `life_notes` | Owner (`uid`) | Có (`presentCollectionKeys` scoped) | Xóa toàn bộ | `daily_preferences/backup_restore_checkpoint` theo dõi trạng thái restore. |
| **Legacy đã ngừng sản phẩm:** `medications`, `health_logs`, `medical_profiles` | Owner (`uid`) | Không khuyến nghị tạo mới | Vẫn nằm trong danh sách xóa sạch của `accountDeletion.ts` | **Hành động W2 (`M12.07`/`X05.02`):** Giữ quyền đọc/xóa cho người dùng cũ muốn dọn dữ liệu, chặn tạo mới để tuân thủ chặt Google Play Health policy. |

---

## 2. Dữ liệu Cloud Firestore — Không gian Nhóm (`families/{fid}/**`) & Server-Only

| Collection | Chủ sở hữu | Xử lý khi thành viên xóa tài khoản (`DEL-06`) | Retention / TTL |
|---|---|---|---|
| `families/{fid}` + `funds`, `split_bills`, `settlements`, `tasks`, `shared_events`, `availability`, `vehicles`, `bills`, `shopping_items`, `documents` | Multi-member (`memberIds`) | Lưu bền vững `discoveredFamilies` **trước** khi sửa `memberIds`. Nếu là chủ nhóm nhiều thành viên -> chặn `BLOCKED_PRECONDITION` (`FAMILY_OWNER_TRANSFER_REQUIRED`). Nếu solo -> xóa toàn bộ + invites trong transaction. Nếu thành viên thường -> rời nhóm + xóa `availability` cá nhân, bảo toàn lịch sử sổ quỹ chung. | Theo vòng đời nhóm. |
| `family_invites/{code}` | Family Manager | Xóa toàn bộ invites của solo family khi giải tán; chỉ lưu `intendedRecipientHash` SHA-256 (0 PII plaintext). | Hết hạn theo `expiresAt`. |
| `server_bank_connections`, `server_bank_account_claims`, `server_source_events`, `bank_reconciliation_jobs` | Server-only (Admin SDK) | Thu hồi kết nối, tăng `grantVersion`, nhả claim và xóa bản ghi thuộc `uid`. | Deduplication giữ theo phạm vi chống ghi trùng. |
| `sepay_webhook_inbox`, `notification_outbox` | Server-only | Xóa bản ghi thuộc `uid`; payload terminal bị rút gọn (`stripText: true`) và tự động dọn qua `purgeExpiredInboxRecords` theo `expiresAtMs`. | Terminal TTL tự dọn định kỳ. |
| `account_deletion_jobs`, `account_deletion_tombstones`, `api_rate_limits`, `family_invite_rate_limits` | Server-only | `recoverStaleAccountDeletions` chạy mỗi 15 phút, dọn job/tombstone đã hoàn tất quá hạn `expiresAtMs`. | Bounded TTL. |

---

## 3. Dữ liệu Cục bộ trên Thiết bị (Local Storage — Cô lập theo UID)

| Thành phần cục bộ | Đường dẫn / Khóa lưu trữ | Mã hóa / Cô lập | Dọn khi Logout vs Delete Account |
|---|---|---|---|
| **Encrypted Document Vault** | `<vaultRoot>/<safeUid>/<attachmentId>.enc` + `attachment_index.json` + `pending_cleanups.json` | Android Keystore AES-256-GCM + phân tách thư mục theo `safeUid` | Logout giữ theo UID; Delete Account xóa toàn bộ thư mục `<safeUid>` qua marker bền vững `lifeos_pending_local_deletion_v1__u_<uid>`. |
| **Durable Offline Outbox (`DATA-06`)** | Tệp nguyên tử `<vaultDir>/offline_outbox_<safeUid>.json` (`.tmp` + `.bak`) | Cô lập UID + `_sessionGeneration` hủy flush đang bay | Logout dừng & hủy flush; Delete Account xóa sạch queue của UID bị xóa, giữ nguyên UID khác. |
| **Personal Alarms (`ALARM-01`)** | Key `lifeos_personal_alarms_v2__u_<uid>`, OS ID `palarm_<safeUid>_<id>` + quarantine `lifeos_personal_alarms_legacy_quarantine_v1` | Cô lập UID; không xóa nhầm báo thức của UID khác | Hủy đúng OS alarm mang tiền tố `palarm_<safeUid>_`. |
| **Firestore Local Cache (`DATA-04`)** | SDK persistence cache | Giới hạn cứng `100 MB` (`firebase_config.dart`) | Cần xem xét `clearPersistence` an toàn khi chuyển tài khoản trên máy dùng chung (`M02.03`/`X04.03`). |
| **Home Widgets & Behavior Prefs** | SharedPreferences / `LifeOsHomeWidgets.kt` | Đang rà soát cô lập hoàn toàn ở `M01.04` (W4) | Xóa snapshot & pending intent khi logout/delete. |
