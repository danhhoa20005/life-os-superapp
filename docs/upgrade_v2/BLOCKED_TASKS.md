# LIFE OS — BLOCKED TASKS & OWNER ACTION QUEUE

- **Generated:** 2026-11-27T21:20:24+07:00

| Task ID | Wave | Prio | Blocker Reason | Required Owner Action |
|---|---|---|---|---|
| **M15.05** | W7 | P0 | REL-01: Missing GitHub Actions release signing secrets & owner release authorization | Configure 5 GitHub signing secrets and approve signed release tag in owner_approvals.json |
| **M17.03** | W5 | P1 | AI-02: Native offline Vietnamese ASR engine selection & weight hosting require owner ADR sign-off | Approve engine choice (sherpa-onnx vs vosk), model license, and distribution channel for v3.28.x |
| **M17.07** | W5 | P1 | AI-02 / QA-02: Real 3-region audio WER/CER benchmark requires licensed audio corpus & physical Android device | Provide licensed test corpus + physical Android device for Airplane Mode benchmark |
| **X02.04** | W6 | P1 | SEC-07: Play Integrity App Check enforcement requires live Firebase Console attestation monitoring | Register release cert SHA-256 in App Check, observe monitor mode 48h, then enable enforcement |
| **X09.07** | W4 | P2 | Cần thực hiện nghiên cứu khả dụng thực tế (usability study 5–10 người dùng thật) ngoài phạm vi tự động hóa cục bộ; automated UX/WCAG matrix đã hoàn tất trong UI_UX_ACCESSIBILITY_REPORT.md. | Tổ chức phiên thử nghiệm người dùng thật (5–10 người) với bộ kịch bản trong UI_UX_ACCESSIBILITY_REPORT.md và tổng hợp kết quả SUS. |
| **X10.04** | W4 | P1 | Cần bài đo Soak pin/mạng/background 24 giờ bằng Perfetto/Battery Historian trên thiết bị Android vật lý (không giả lập kết quả phần cứng). | Cắm thiết bị Android thật và chạy bài đo soak 24h theo quy trình trong PERFORMANCE_REPORT.md. |
| **X11.05** | W7 | P1 | QA-02: Physical multi-OEM / 16KB page-size device testing requires attached hardware | Connect Android physical devices or run Play Internal Testing track on 16KB device |
| **X12.04** | W7 | P0 | REL-01: Signed CI release pipeline requires owner-provisioned keystore secrets | Provision LIFEOS_RELEASE_KEYSTORE_BASE64 & related secrets in GitHub Settings |
| **X13.03** | W6 | P0 | MIG-01: Requires owner-approved Firebase Staging project ID & deploy authorization | Set staging_project_id and allow_firebase_staging_deploy=true in owner_approvals.json |
| **X13.04** | W6 | P1 | MIG-01: Production Firebase deployment strictly requires explicit owner approval | Review staging evidence and authorize production rollout window |
| **X14.04** | W7 | P1 | PRIV-02: Store listing, Data Safety form, and reviewer test account require Play Console access | Complete Play Console declarations and verify public HTTPS policy URLs |
| **X14.05** | W7 | P0 | REL-01 / PRIV-02: Production publish requires all G01..G15 PASS and explicit owner go-ahead | Sign off RELEASE_READINESS.md after staging/device/Play gates pass |
