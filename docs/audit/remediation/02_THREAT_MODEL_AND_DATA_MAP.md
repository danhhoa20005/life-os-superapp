# 02 — Threat Model & Data Flow Map (`v3.27.4` Remediation)

- **Commit xác minh:** `dcac1f5` · **Tham chiếu chi tiết bổ sung:** `docs/upgrade_v2/THREAT_MODEL_V2.md`, `docs/upgrade_v2/DATA_INVENTORY.md`

## 1. Sơ đồ Trust Boundaries & Luồng Dữ liệu

```mermaid
flowchart LR
  User["Người dùng (UI Flutter / Mic / Widget)"] -->|B1: Local Session + UID Guard| App["LifeOS Client (BLoC + Domain Pure)"]
  App -->|B2: MethodChannel + LifeOsBridgeSecurity| Native["Android Kotlin (Keystore AES-256-GCM / SQLite v2 UID / Alarm / Speech)"]
  App -->|B3: TLS 1.3 + Firebase Auth + Rules| Firestore["Cloud Firestore (Personal + Family + Tombstones)"]
  App -->|B4: HTTPS Callable + Token Claims| Functions["Cloud Functions Gen 2 (Banking / Invites / Deletion / Reconcile)"]
  SePay["SePay Webhook / API"] -->|B5: HMAC-SHA256 + Raw Bytes + Idempotency| Functions
  Functions -->|B6: Neutral FCM Data/Push| FCM["FCM -> FcmBankingMessagingService (Fail-Closed targetUid)"]
  App -.->|B7: Explicit Opt-in v2 + PII Redact| Gemini["Google Gemini API (0 HTTP khi Strict Offline)"]
  App -.->|B8: Explicit OAuth Scope| GCal["Google Calendar API v3 (If-Match ETag + No 404 Resurrect)"]
```

## 2. Phân loại Dữ liệu, Nơi lưu, Quyền truy cập & Vòng đời (`PRIV-005`, `PRIV-006`)

| Lớp dữ liệu | Nơi lưu cục bộ | Nơi lưu đám mây | Biện pháp bảo vệ | Chính sách xóa / TTL |
|---|---|---|---|---|
| **Tài chính cá nhân** (`wallets`, `transactions`, `ledger_audits`, `budgets`, `monthly_summaries`) | Firestore persistence cache (trần `100 MB`, `LocalCacheBoundarySpec`), `OfflineOutbox` theo UID | `users/{uid}/*` | Rules `isActiveOwner(uid)`, `ledger_audits` append-only gắn ví+tx, `transactions` cấm xóa từ client | Xóa đệ quy bởi Admin SDK `deleteUserAccountData` với recent auth `<= 5 phút` |
| **Ngân hàng & Thông báo** (`bank_connections`, `payment_orders`, `financial_notifications`, hàng đợi native) | SQLite `bank_signal_queue` v2 mã hóa Keystore AES-256-GCM với AAD theo UID (`lifeos_bank_queue_v2_<uid>`) | `users/{uid}/bank_connections` (không lưu `apiToken`/`accountNumber`), `server_bank_connections` (Admin only) | Chặn SMS/OTP trước khi lưu; FCM mặc định `neutral`; `_isAudienceMatch` fail-closed; thu hồi tắt native cục bộ trước | Dọn cục bộ ngay khi logout/revoke; retention server chạy theo lô `<= 400` với `RetentionCleanupCheckpoint` |
| **Gia đình & Chia sẻ** (`families`, `family_invites`, `funds`, `split_bills`, `tasks`, `vehicles`, `bills`) | Firestore cache + `FamilyBloc` xóa cache khi rời nhóm | `families/{familyId}/*`, `family_invites/{code}` | Không lưu email/SĐT thô trong `family_invites`; `allow get` khóa người nhận đích danh; Admin SDK kiểm tra tombstone; `memberIds`/`memberRoles`/`bannedUserIds` nhất quán | Khi rời/xóa tài khoản: gỡ thành viên, xóa `pendingInvites`/`family_invites`/`availability`, bảo toàn sổ tài chính chung |
| **Tài liệu két sắt** (`documents`, nhị phân) | File mã hóa cục bộ atomic `.tmp` + SHA-256 + canonical path containment (`localDeviceOnlyBinary`) | Chỉ metadata tại `users/{uid}/documents` (nhị phân không lên cloud, loại khỏi `allowBackup`) | Keystore AES-256-GCM fail-closed (0 RAM fallback) | Xóa file + index an toàn, dọn orphan |
| **Lịch & Google OAuth** (`calendars`, `private_events`, `availability`) | Token cache theo `ownerId` + `PersonalAlarmStore` `maskOnLockscreen` | `users/{uid}/private_events` (Admin nhóm không đọc được), `families/{id}/availability` (busy/free tối thiểu) | Redact token khỏi `lastSyncError`/`toString()`; `If-Match` ETag; chặn tự hồi sinh `404/410` | Thu hồi OAuth + saga xóa phân lô `<= 400` |
| **AI & Giọng nói** (`ai_personalization_rules`, Gemini key, PCM ring buffer) | Keystore theo UID; PCM ring buffer giới hạn cứng `960 KB` (xóa khi stop/cancel/UID switch) | Chỉ rule/draft đồng bộ khi user bật; 0 audio/prompt thô lên cloud mặc định | `strictOfflineMode` (0 HTTP), Gemini consent v2 + snapshot trước/sau HTTP, redaction PII bắt buộc, chống prompt injection | Xóa theo UID khi đổi tài khoản / xóa tài khoản |

## 3. Rủi ro đã triệt tiêu vs Rủi ro còn lại

- **Đã triệt tiêu ở mã nguồn & Rules (`dcac1f5`):** Client bypass xóa tài khoản (`SEC-001`), rò rỉ `family_invites` đích danh (`FAM-001`/`FAM-002`), race rate limit (`FAM-003`), Admin SDK bỏ qua tombstone (`FAM-004`), sửa xe/hóa đơn/giả đồng thuận task nhóm (`FAM-005`/`FAM-006`), rò rỉ hàng đợi ngân hàng SQLite chéo UID (`PRIV-003`), FCM thiếu `targetUid` (`PRIV-002`), thu hồi consent chậm sau mạng (`PRIV-004`), cleartext LAN IP `192.168.1.29`, path traversal native bridge, và rò rỉ phản hồi Gemini khi đổi tài khoản (`AI-022`).
- **Còn lại (ngoại vi):** Đăng ký và enforce `firebase_app_check` Play Integrity trên Firebase Console (`SEC-005`), kiểm chứng lockscreen OS thực tế trên máy Android vật lý (`PRIV-001` physical), và chạy MobSF/Gitleaks/OSV-Scanner trên artifact `.aab` ký production (`SEC-008`).
