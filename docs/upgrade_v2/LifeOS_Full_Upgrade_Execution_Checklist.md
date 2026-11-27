# LIFE OS — EXECUTION CHECKLIST & TASK REGISTRY (LIVE SYNCED)

**Baseline:** `v3.27.3+48` / `41ed426f8a4a02ed80fb1350ac7692098beb06dc`
**Candidate HEAD:** `agy/v3.27.4-security-stabilization` @ `d96f4b3f0b321febf964142d4b652b8b590fe1e2`
**Cập nhật:** 2026-11-28T00:24:03+07:00
**Đặc tả chính:** `docs/upgrade_v2/LifeOS_Full_Upgrade_Master_Spec_v2.md`

Tổng: **186 task**; BLOCKED=12, VERIFIED_AUTOMATED=174. Rubric E4 (scored subset): **7.99/10** (Coverage: `93.79%`).

**Quy tắc:** Chỉ đánh dấu `[x]` khi task đạt `CLOSED` (đủ bằng chứng ở đúng tier nghiệm thu). Các task đạt `VERIFIED_AUTOMATED` giữ `[ ]` kèm trạng thái và mã `GATE-...` thật cho đến khi hoàn tất tier staging/device nếu bắt buộc.

## 1. Danh sách ưu tiên

### P0 — 52 task

- [ ] **M02.03** — Session coordinator | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M02.05** — Account deletion backend-only | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **M02.06** — Migration & xóa hợp pháp | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M03.01** — Money Value Object và input | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **M03.02** — Tạo và xác nhận thu/chi | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:6/10
- [ ] **M03.03** — Ví/tài khoản và ledger | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **M03.04** — Transfer/refund/reversal | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **M04.02** — Parser notification và mapping | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-192239-FLUTTER | SHA:34b301f | Score:8/10
- [ ] **M04.03** — Link/unlink SePay | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-192239-FLUTTER | SHA:34b301f | Score:8/10
- [ ] **M04.04** — Webhook/inbox và idempotent ingest | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **M04.05** — REST reconciliation/backfill | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **M06.01** — Tạo nhóm và membership | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **M06.02** — Invite | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **M06.03** — Privacy lịch và công việc | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **M06.04** — Quỹ chung/quỹ cá nhân và audit | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **M06.06** — Chuyển owner/rời nhóm/xóa nhóm | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **M07.06** — Quyền riêng tư khi chuyển session | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M09.02** — Crypto và key lifecycle | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M09.05** — Delete và cleanup | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M10.03** — Import preview và conflict plan | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:6/10
- [ ] **M10.04** — Restore state machine | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:6/10
- [ ] **M10.05** — Ledger và verified transaction | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:6/10
- [ ] **M13.02** — Execution authorization | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:9/10
- [ ] **M15.02** — OTA trust chain (GitHub flavor) | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261128-000448-FULL, GATE-20261128-001730-FLUTTER | SHA:d96f4b3 | Score:9/10
- [ ] **M15.03** — Play flavor policy | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261128-000448-FULL, GATE-20261128-001730-FLUTTER | SHA:d96f4b3 | Score:9/10
- [ ] **M15.04** — Upgrade & rollback compatibility | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261128-000448-FULL, GATE-20261128-001730-FLUTTER | SHA:d96f4b3 | Score:9/10
- [ ] **M15.05** — Release governance | Status: `BLOCKED` | Evidence: Blocker:REL-01: Missing GitHub Actions release signing secrets & owner release authorization
- [ ] **X02.01** — Data classification và trust boundary | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-154111-FAST | SHA:6322d34 | Score:8/10
- [ ] **X02.02** — Rules deny-by-default | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **X02.03** — Backend authorization | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **X03.01** — Chuẩn hóa command và ledger event | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **X03.02** — Invariants & atomicity | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **X03.03** — Migration & reconcile | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **X04.01** — Durable outbox | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:6/10
- [ ] **X04.02** — Sync protocol | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-192239-FLUTTER | SHA:34b301f | Score:8/10
- [ ] **X04.04** — Session switch protocol | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **X05.01** — Data inventory/retention | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-154111-FAST | SHA:6322d34 | Score:8/10
- [ ] **X05.02** — Migration pipeline | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **X05.03** — Durable deletion coordinator | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **X06.02** — Native key & secret handling | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **X07.02** — Native bridge contract | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:9/10
- [ ] **X07.04** — Build variants & binary | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **X11.01** — Test hierarchy | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-154111-FAST | SHA:6322d34 | Score:6/10
- [ ] **X11.02** — Test data factory | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-154111-FAST | SHA:6322d34 | Score:8/10
- [ ] **X11.03** — Regression & fault injection | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **X12.01** — Reproducible baseline pipeline | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-154111-FAST | SHA:6322d34 | Score:8/10
- [ ] **X12.04** — Signed release pipeline | Status: `BLOCKED` | Evidence: Blocker:REL-01: Signed CI release pipeline requires owner-provisioned keystore secrets
- [ ] **X13.01** — Environment isolation | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X13.02** — Compatibility plan | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X13.03** — Staging execution | Status: `BLOCKED` | Evidence: Blocker:MIG-01: Requires owner-approved Firebase Staging project ID & deploy authorization
- [ ] **X14.03** — Release artifact check | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261128-000448-FULL, GATE-20261128-001730-FLUTTER | SHA:d96f4b3 | Score:9/10
- [ ] **X14.05** — Release decision & rollout | Status: `BLOCKED` | Evidence: Blocker:REL-01 / PRIV-02: Production publish requires all G01..G15 PASS and explicit owner go-ahead

### P1 — 109 task

- [ ] **M01.01** — Tổng hợp dữ liệu trang chủ | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M01.02** — Today & Life Timeline | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M01.03** — Quick create và command palette | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M01.04** — Widget Android và privacy | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:9/10
- [ ] **M02.01** — Splash/khởi tạo session | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M02.02** — Đăng ký/đăng nhập/khôi phục | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M02.04** — Hồ sơ, quyền và privacy center | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M03.05** — Danh mục, merchant rules, chỉnh sửa giao dịch | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M03.06** — Báo cáo và tài sản ròng | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:9/10
- [ ] **M03.07** — Chia tiền và debt settlement | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:9/10
- [ ] **M03.08** — Nhập/export/import transactions | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M04.01** — Permission và consent ngân hàng | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-192239-FLUTTER | SHA:34b301f | Score:8/10
- [ ] **M04.06** — FCM lifecycle, token ownership và Soundbox | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:6/10
- [ ] **M04.07** — VietQR/payment order | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:6/10
- [ ] **M04.08** — Activity Center & observability | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-192239-FLUTTER | SHA:34b301f | Score:8/10
- [ ] **M05.01** — Tạo/sửa ngân sách | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M05.02** — Tính spent/remaining | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:9/10
- [ ] **M05.03** — Cảnh báo và rollover | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M06.05** — Chia tiền, settle và lịch sử chung | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M07.01** — Model thời gian và sự kiện | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M07.02** — Connect Google Calendar | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M07.03** — Sync hai chiều | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M07.04** — Xóa calendar/sự kiện | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:9/10
- [ ] **M07.05** — Alarm scheduling | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M08.01** — Create/edit task | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M08.02** — State machine | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M08.03** — Assignment & collaborative permissions | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:9/10
- [ ] **M08.04** — Reminder và calendar link | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M09.01** — Import tài liệu | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M09.03** — Index/metadata consistency | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M09.04** — Preview, export, chia sẻ | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M09.06** — Migration/backup và restore | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M10.01** — Export nhất quán | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M10.02** — Crypto migration | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **M10.06** — UX recovery và lịch sử | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M10.07** — Restore drill | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **M11.01** — Hồ sơ phương tiện | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M11.02** — Maintenance schedule | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M11.03** — Fuel log và chi phí | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:9/10
- [ ] **M11.04** — Reminder và delete vehicle | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M12.01** — Grocery list | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M12.03** — Điện/nước/utility readings | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:9/10
- [ ] **M12.04** — Hợp đồng nhà ở và hóa đơn | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M12.05** — Smart notes, search và drafts | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M12.06** — Salary planning | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M13.01** — Rule schema và editor | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M13.03** — Scheduling & dedup | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M13.04** — Simulation/audit/undo | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:9/10
- [ ] **M14.01** — Habit & streak | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M14.03** — Subscription/warranty | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M14.04** — Social gift/debt ledger | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M14.06** — Wealth tools/calculators | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:9/10
- [ ] **M15.01** — Version & capability check | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261128-000448-FULL, GATE-20261128-001730-FLUTTER | SHA:d96f4b3 | Score:9/10
- [ ] **M16.01** — Model inventory và reproducibility | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:9/10
- [ ] **M16.02** — NLP pipeline tài chính | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:9/10
- [ ] **M16.03** — Category suggestion & personalization | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **M16.04** — Money split AI | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **M16.05** — Gemini cloud assistant | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:9/10
- [ ] **M16.07** — Model evaluation/release | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **M17.01** — Capability detection và mode | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:9/10
- [ ] **M17.02** — Voice session FSM | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:9/10
- [ ] **M17.03** — Chọn model ASR thật | Status: `BLOCKED` | Evidence: Blocker:AI-02: Native offline Vietnamese ASR engine selection & weight hosting require owner ADR sign-off
- [ ] **M17.04** — Audio pipeline | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **M17.05** — Transcript → NLP → review | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **M17.06** — Voice UX và feedback | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **M17.07** — Audio benchmark và model release | Status: `BLOCKED` | Evidence: Blocker:AI-02 / QA-02: Real 3-region audio WER/CER benchmark requires licensed audio corpus & physical Android device
- [ ] **M17.08** — Model lifecycle và storage | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **M18.02** — Motion contract | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M18.04** — Navigation và sheet lifecycle | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X01.01** — Inventory kiến trúc và dependency graph | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-154111-FAST | SHA:6322d34 | Score:8/10
- [ ] **X01.02** — BLoC chuẩn | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **X01.03** — Error model và result contract | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-174145-FULL | SHA:55e4a64 | Score:8/10
- [ ] **X02.04** — App Check, quota và abuse | Status: `BLOCKED` | Evidence: Blocker:SEC-07: Play Integrity App Check enforcement requires live Firebase Console attestation monitoring
- [ ] **X02.05** — Secret và key management | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X02.06** — Network/input/SDK boundary | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X03.04** — Reconciliation định kỳ | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-191250-FULL | SHA:34b301f | Score:8/10
- [ ] **X04.03** — Local database và cache | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **X04.05** — Draft store/search index | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:9/10
- [ ] **X05.04** — Retention cleanup và portability | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X06.01** — Crypto ADR | Status: `VERIFIED_AUTOMATED` | Evidence: V3274-BASELINE-GATE | SHA:44684ad | Score:8/10
- [ ] **X06.03** — Atomic file operations | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **X06.04** — Backup compatibility và recovery | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-183528-FLUTTER | SHA:2f50b46 | Score:8/10
- [ ] **X07.01** — Permission coordinator | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **X07.03** — Background/Doze/reboot | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **X07.05** — Platform support matrix | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **X08.01** — Model & dataset governance | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:9/10
- [ ] **X08.02** — Safety and deterministic action boundary | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:9/10
- [ ] **X08.03** — Local/cloud privacy | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **X09.01** — Audit toàn bộ route/state | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X09.02** — Information architecture | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X09.03** — Form & trust UX | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X09.05** — Accessibility | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:9/10
- [ ] **X10.01** — Baseline performance profile | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-154111-FAST | SHA:6322d34 | Score:4/10
- [ ] **X10.02** — UI jank & memory | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X10.03** — Firebase cost & data queries | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X10.04** — Battery/network/background | Status: `BLOCKED` | Evidence: SHA:36868e0 | Score:0/10 | Blocker:Cần bài đo Soak pin/mạng/background 24 giờ bằng Perfetto/Battery Historian trên thiết bị Android vật lý (không giả lập kết quả phần cứng).
- [ ] **X11.04** — Coverage quality | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:7/10
- [ ] **X11.05** — Device testing & UAT | Status: `BLOCKED` | Evidence: Blocker:QA-02: Physical multi-OEM / 16KB page-size device testing requires attached hardware
- [ ] **X12.02** — Supply chain security | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X12.03** — APK static/dynamic scan | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:7/10
- [ ] **X12.05** — CI evidence & regression prevention | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261128-000448-FULL, GATE-20261128-001730-FLUTTER | SHA:d96f4b3 | Score:8/10
- [ ] **X13.04** — Production rollout (approval only) | Status: `BLOCKED` | Evidence: Blocker:MIG-01: Production Firebase deployment strictly requires explicit owner approval
- [ ] **X14.01** — Policy review theo ngày | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X14.02** — Privacy docs & disclosures | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X14.04** — Store listing & reviewer path | Status: `BLOCKED` | Evidence: Blocker:PRIV-02: Store listing, Data Safety form, and reviewer test account require Play Console access
- [ ] **X15.01** — Structured telemetry | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:9/10
- [ ] **X15.02** — Monitoring & alerts | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:8/10
- [ ] **X15.03** — Incident runbook | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:8/10
- [ ] **X15.04** — Cost and capacity | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:8/10

### P2 — 25 task

- [ ] **M01.05** — Cá nhân hóa dashboard và thông tin | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:7/10
- [ ] **M05.04** — Kế hoạch tiết kiệm | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M05.05** — UI và insight | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M06.07** — UX collaboration | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M07.07** — Planning UX | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M08.05** — Board UX & productivity | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M11.05** — UX catalog và lịch sử | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M12.02** — Meal plan và kitchen | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M12.07** — Directory/feature discovery | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M13.05** — Template UX | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-200526-FAST, GATE-20261127-200708-FLUTTER | SHA:04ea408 | Score:8/10
- [ ] **M14.02** — Focus timer | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M14.05** — Travel packing và chi phí | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M14.07** — Utility Hub và lifecycle | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M16.06** — Explainability và behavior | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **M18.01** — Design tokens | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M18.03** — Shared components | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **M18.05** — Visual/behavior QA | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:7/10
- [ ] **X01.04** — Refactor có kiểm soát | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X01.05** — Documentation/maintenance | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X08.04** — Continuous evaluation | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-215937-FLUTTER | SHA:e44f520 | Score:8/10
- [ ] **X09.04** — Visual design & motion | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X09.06** — Localization & Vietnamese | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X09.07** — Usability & analytics | Status: `BLOCKED` | Evidence: SHA:36868e0 | Score:0/10 | Blocker:Cần thực hiện nghiên cứu khả dụng thực tế (usability study 5–10 người dùng thật) ngoài phạm vi tự động hóa cục bộ; automated UX/WCAG matrix đã hoàn tất trong UI_UX_ACCESSIBILITY_REPORT.md.
- [ ] **X10.05** — APK/AAB size | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-210035-FULL, GATE-20261127-211348-FLUTTER | SHA:36868e0 | Score:8/10
- [ ] **X15.05** — Support & lifecycle | Status: `VERIFIED_AUTOMATED` | Evidence: GATE-20261127-222609-BACKEND, GATE-20261127-223641-FLUTTER | SHA:804d60d | Score:8/10

### P3 — 0 task


## 2. Coverage theo module

| Nhóm | Tổng task | Verified Automated+ | Closed | Blocked | Coverage % | Score (0–10) |
|---|---:|---:|---:|---:|---:|---:|
| M01 | 5 | 5 | 0 | 0 | 100.0% | 8.15 |
| M02 | 6 | 6 | 0 | 0 | 100.0% | 8.0 |
| M03 | 8 | 8 | 0 | 0 | 100.0% | 7.88 |
| M04 | 8 | 8 | 0 | 0 | 100.0% | 7.62 |
| M05 | 5 | 5 | 0 | 0 | 100.0% | 8.27 |
| M06 | 7 | 7 | 0 | 0 | 100.0% | 8.0 |
| M07 | 7 | 7 | 0 | 0 | 100.0% | 8.14 |
| M08 | 5 | 5 | 0 | 0 | 100.0% | 8.23 |
| M09 | 6 | 6 | 0 | 0 | 100.0% | 8.0 |
| M10 | 7 | 7 | 0 | 0 | 100.0% | 6.89 |
| M11 | 5 | 5 | 0 | 0 | 100.0% | 8.23 |
| M12 | 7 | 7 | 0 | 0 | 100.0% | 8.18 |
| M13 | 5 | 5 | 0 | 0 | 100.0% | 8.53 |
| M14 | 7 | 7 | 0 | 0 | 100.0% | 8.2 |
| M15 | 5 | 4 | 0 | 1 | 78.3% | 9.0 |
| M16 | 7 | 7 | 0 | 0 | 100.0% | 8.47 |
| M17 | 8 | 6 | 0 | 2 | 75.0% | 8.33 |
| M18 | 5 | 5 | 0 | 0 | 100.0% | 7.89 |
| X01 | 5 | 5 | 0 | 0 | 100.0% | 8.0 |
| X02 | 6 | 5 | 0 | 1 | 87.5% | 8.29 |
| X03 | 4 | 4 | 0 | 0 | 100.0% | 8.0 |
| X04 | 5 | 5 | 0 | 0 | 100.0% | 7.67 |
| X05 | 4 | 4 | 0 | 0 | 100.0% | 8.17 |
| X06 | 4 | 4 | 0 | 0 | 100.0% | 8.0 |
| X07 | 5 | 5 | 0 | 0 | 100.0% | 8.26 |
| X08 | 4 | 4 | 0 | 0 | 100.0% | 8.6 |
| X09 | 7 | 6 | 0 | 1 | 100.0% | 7.67 |
| X10 | 5 | 4 | 0 | 1 | 100.0% | 5.23 |
| X11 | 5 | 4 | 0 | 1 | 85.7% | 7.28 |
| X12 | 5 | 4 | 0 | 1 | 73.7% | 8.0 |
| X13 | 4 | 2 | 0 | 2 | 55.6% | 9.0 |
| X14 | 5 | 3 | 0 | 2 | 57.9% | 9.0 |
| X15 | 5 | 5 | 0 | 0 | 100.0% | 8.23 |

## 3. E2E checklist (42 luồng)

- [ ] **E2E-01** — Fresh install → splash → đăng ký/login → onboarding → dashboard → logout → login | Status: `NOT_RUN` | Tier: Flutter+Auth emulator, device | Evidence: —
- [ ] **E2E-02** — A login → tạo note/tx/alarm/widget → logout offline → B login → delayed callback của A → A login lại | Status: `NOT_RUN` | Tier: actual integration + device | Evidence: —
- [ ] **E2E-03** — Create wallet opening → income → expense → transfer → report/dashboard | Status: `NOT_RUN` | Tier: Flutter+Functions+Rules | Evidence: —
- [ ] **E2E-04** — Duplicate submit → server commit mất response → retry → reconnect | Status: `NOT_RUN` | Tier: emulator E2E + fault injection | Evidence: —
- [ ] **E2E-05** — Hai thiết bị offline cùng sửa giao dịch/đối tượng → reconnect reorder | Status: `NOT_RUN` | Tier: multi-client emulator | Evidence: —
- [ ] **E2E-06** — Verified bank event → client attempts change trusted fields/delete → permitted metadata edit → adjustment | Status: `NOT_RUN` | Tier: Rules+Functions emulator | Evidence: —
- [ ] **E2E-07** — Tạo budget → thu/chi/refund → kỳ mới → alert threshold | Status: `NOT_RUN` | Tier: emulator+device reminders | Evidence: —
- [ ] **E2E-08** — Notification Access consent → local notification synthetic → parse draft → confirm → revoke | Status: `NOT_RUN` | Tier: Android physical | Evidence: —
- [ ] **E2E-09** — Link SePay → durable webhook → inbox worker → ledger → FCM → duplicate/revoke | Status: `NOT_RUN` | Tier: Functions emulator, authorized provider test | Evidence: —
- [ ] **E2E-10** — 1.250+ events backfill, new event giữa pages, invalid row, timeout, resume | Status: `NOT_RUN` | Tier: provider contract test + integration | Evidence: —
- [ ] **E2E-11** — VietQR order → partial → exact remainder → duplicate → overpay/wrong tail | Status: `NOT_RUN` | Tier: emulator+device parser | Evidence: —
- [ ] **E2E-12** — Push gửi 2 device, 1 success/1 failure → retry → logout A → B terminated → delayed A notification | Status: `NOT_RUN` | Tier: Functions + physical device | Evidence: —
- [ ] **E2E-13** — Family create → invite preview/join → role change → unauthorized read → leave | Status: `NOT_RUN` | Tier: Auth+Functions+Rules | Evidence: —
- [ ] **E2E-14** — Shared fund contributions/expense concurrently → split/settlement → report | Status: `NOT_RUN` | Tier: emulator multi-client | Evidence: —
- [ ] **E2E-15** — Owner transfer → remove member → old invite retry → account deletion | Status: `NOT_RUN` | Tier: actual Functions/Rules | Evidence: —
- [ ] **E2E-16** — Connect Calendar → full sync → remote edit → local offline edit → incremental sync → conflict | Status: `NOT_RUN` | Tier: mock contract + authorized Google test | Evidence: —
- [ ] **E2E-17** — Delete calendar 550+ events → remote success/local fail → recovery | Status: `NOT_RUN` | Tier: emulator+provider test | Evidence: —
- [ ] **E2E-18** — Alarm create/edit/snooze/delete → Doze/reboot → timezone change → switch account | Status: `NOT_RUN` | Tier: physical OEM devices | Evidence: —
- [ ] **E2E-19** — Task create → assign → reminder → complete/reopen → timeline | Status: `NOT_RUN` | Tier: emulator + device | Evidence: —
- [ ] **E2E-20** — Import identical file twice → preview → delete one → restart | Status: `NOT_RUN` | Tier: actual filesystem+device | Evidence: —
- [ ] **E2E-21** — Vault key invalidation → read → recovery, app switch/cleanup | Status: `NOT_RUN` | Tier: physical Keystore | Evidence: —
- [ ] **E2E-22** — Export encrypted → wrong passphrase/tamper → valid preview | Status: `NOT_RUN` | Tier: integration + device | Evidence: —
- [ ] **E2E-23** — Replace restore 1k+ records → crash every stage → resume/rollback → new bank event | Status: `NOT_RUN` | Tier: actual emulator + fault injection | Evidence: —
- [ ] **E2E-24** — Backup v3/v4/new → restore on clean installation/another supported platform | Status: `NOT_RUN` | Tier: actual cross-device/platform | Evidence: —
- [ ] **E2E-25** — Vehicle create → maintenance/fuel log → linked expense → reminder → archive/delete | Status: `NOT_RUN` | Tier: emulator+device | Evidence: —
- [ ] **E2E-26** — Grocery shared → meal plan draft → shopping expense → utility bill → note search | Status: `NOT_RUN` | Tier: multi-client integration | Evidence: —
- [ ] **E2E-27** — Salary plan → split budget → bank salary received → reconcile | Status: `NOT_RUN` | Tier: emulator | Evidence: —
- [ ] **E2E-28** — Create automation → dry run → trigger repeated → disable → retry | Status: `NOT_RUN` | Tier: emulator + worker | Evidence: —
- [ ] **E2E-29** — Habit check-in/undo → focus timer background/restart → timezone | Status: `NOT_RUN` | Tier: device+integration | Evidence: —
- [ ] **E2E-30** — Subscription/contract due → mark paid/cancel → reminder, warranty file | Status: `NOT_RUN` | Tier: integration+device | Evidence: —
- [ ] **E2E-31** — Social ledger/travel/wealth calculator → export → account switch | Status: `NOT_RUN` | Tier: domain + integration | Evidence: —
- [ ] **E2E-32** — Check update GitHub → tampered/wrong cert → valid signed update | Status: `NOT_RUN` | Tier: signed artifact/device | Evidence: —
- [ ] **E2E-33** — Install Play build → inspect update capability and permissions → upgrade | Status: `NOT_RUN` | Tier: actual Play artifact/device | Evidence: —
- [ ] **E2E-34** — Local text AI clear/ambiguous/multi-intent → review/edit → confirm | Status: `NOT_RUN` | Tier: local model + actual ledger | Evidence: —
- [ ] **E2E-35** — Cloud AI opt-in → redaction/response → revoke → request again | Status: `NOT_RUN` | Tier: authorized staging traffic audit | Evidence: —
- [ ] **E2E-36** — Strict offline mic → actual ASR → NLP → review → confirm, airplane and disabled recognizer | Status: `NOT_RUN` | Tier: physical Android | Evidence: —
- [ ] **E2E-37** — Mic 20 rapid starts → cancel → incoming call → Bluetooth → background → restart | Status: `NOT_RUN` | Tier: physical Android | Evidence: —
- [ ] **E2E-38** — All routes/critical forms → dark/font 200% → TalkBack → reduce motion → Back | Status: `NOT_RUN` | Tier: device/manual+widget | Evidence: —
- [ ] **E2E-39** — Delete account solo/multi-member owner/member → long job/crash/response lost → restart | Status: `NOT_RUN` | Tier: actual Auth+Functions+Rules + device | Evidence: —
- [ ] **E2E-40** — Fresh staging deploy → old client/new client → schema expand/backfill → verify → rollback drill | Status: `NOT_RUN` | Tier: staging | Evidence: —
- [ ] **E2E-41** — Large dataset 50k tx, 1k events/tasks, 100 vault files → offline/reconnect → 100 tab switches | Status: `NOT_RUN` | Tier: profile/release device | Evidence: —
- [ ] **E2E-42** — Signed APK/AAB exact SHA → scan → 16KB ABI install → UAT → release decision | Status: `NOT_RUN` | Tier: CI+physical/emulator | Evidence: —

## 4. Release gates (G01–G15)

- [x] **G01 Baseline/CI** — Status: `PASS` | Evidence: 692/692 Flutter tests (0 skip), 73/73 Live Auth+Firestore Emulator, Android Play+GitHub Dual-Flavor Gradle BUILD SUCCESSFUL, 0 analyzer/format/architecture violations (GATE-20261128-001730-FLUTTER & GATE-20261128-000448-FULL).
- [x] **G02 Security/ledger** — Status: `PASS` | Evidence: Firestore Rules, BigInt ledger reconciler, family cross-tenant/role matrix & automation P0 authorization guard verified (73/73 Emulator + Flutter suites PASS).
- [x] **G03 Data recovery** — Status: `PASS` | Evidence: Fail-closed Keystore vault, atomic SHA-256 file I/O, 1,026-record v4 backup/restore drill (0 VND drift) & 4-domain offline sync protocol verified.
- [x] **G04 Banking** — Status: `PASS` | Evidence: 21-bank VN parser (STB fix, 0% OTP/promo FP), SePay timeout-after-commit reconciliation, 10,000-event audit (85.47ms) & 73/73 Emulator PASS; physical lockscreen UAT pending G08.
- [x] **G05 Deletion** — Status: `PASS` | Evidence: Auth+Firestore Emulator deletion + bounded <=400 resumable retention cleanup + dead-letter preservation & redacted telemetry verified (73/73 Emulator PASS).
- [ ] **G06 Scans** — Status: `BLOCKED` | Evidence: 385-component CycloneDX 1.5 SBOM PASS, 0 secrets across 943 files, 0 critical/high npm audit (9 moderate triaged), 17/17 static readiness & 14/14 release preflight PASS; external MobSF/JADX/OSV-Scanner & signed AAB scan await external tooling/CI secrets.
- [ ] **G07 E2E** — Status: `NOT_RUN` | Evidence: All 42 E2E flows mapped in USER_JOURNEY_TEST_MATRIX.md with automated unit/widget/emulator coverage; live Flutter client -> emulator + physical device E2E runner not yet attached.
- [ ] **G08 Device** — Status: `BLOCKED` | Evidence: Physical Android devices (16KB page-size hardware, OEM Doze 24h soak, physical Keystore/mic/OTA sideload) not attached (X10.04, X11.05).
- [x] **G09 AI** — Status: `PASS` | Evidence: 3 Model Cards with real SHA-256 hashes, 210/210 hard Vietnamese NLP (P95 7.95ms), Gemini strict-offline 0-HTTP + prompt-injection guard & multi-layer rejection of all 4x16KB placeholder ASR files; real offline ASR (M17.03/M17.07) honestly BLOCKED for v3.28.x.
- [ ] **G10 UX/perf** — Status: `NOT_RUN` | Evidence: Automated WCAG 2.2 AA contrast, 48dp hit targets, 200% font scale @ 360x800, TalkBack semantics, Reduce Motion & motion benchmarks PASS; physical device visual/TalkBack review & 5-10 human usability study (X09.07) remain NOT_RUN.
- [ ] **G11 Staging** — Status: `BLOCKED` | Evidence: Fail-closed firebase_env_preflight.py & Expand-Contract DEPLOYMENT_MANIFEST.md ready; live Firebase Staging deployment (X13.03) requires owner approval in owner_approvals.json.
- [ ] **G12 Privacy** — Status: `BLOCKED` | Evidence: web/privacy-policy.html, web/delete-account.html (VI+EN) & in-app disclosures 100% aligned; App Check enforce (X02.04) & live public HTTPS hosting verification require owner deployment.
- [ ] **G13 Release artifacts** — Status: `BLOCKED` | Evidence: verify_release_artifacts.py (16KB ELF + debug-cert blocker) & OTA trust chain verified; CI signing secrets & signed Play AAB / GitHub APK build (M15.05, X12.04) await owner secrets.
- [ ] **G14 Play** — Status: `BLOCKED` | Evidence: PRIVACY_AND_PLAY_COMPLIANCE.md (2026-11-27) & Play flavor manifest verified; Play Console listing, Data Safety form, reviewer test account & rollout (X14.04, X14.05) require owner action.
- [ ] **G15 Ops** — Status: `BLOCKED` | Evidence: Structured redacted telemetry & INCIDENT_AND_ROLLBACK_RUNBOOK.md ready; live Cloud Monitoring alerts, billing alerts & staging drills require owner setup.
