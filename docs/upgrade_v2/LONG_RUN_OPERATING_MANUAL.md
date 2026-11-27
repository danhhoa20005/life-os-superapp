# LIFE OS SUPERAPP — SỔ TAY VẬN HÀNH QUY TRÌNH AGENT CHẠY DÀI HẠN (MASTER SPEC V2)

- **Ngày thiết lập:** 27/11/2026
- **Đặc tả gốc lưu tại repo:** [LifeOS_Full_Upgrade_Master_Spec_v2.md](file:///g:/superapp/docs/upgrade_v2/LifeOS_Full_Upgrade_Master_Spec_v2.md)
- **Phạm vi quản trị:** **186 task** (`52 P0`, `109 P1`, `25 P2`) trải trên **18 module (`M01`–`M18`)**, **15 trục xuyên hệ thống (`X01`–`X15`)**, **42 luồng `E2E-01`–`E2E-42`**, và **15 cổng phát hành `G01`–`G15`**.
- **Nguyên lý cốt lõi:** *Mọi trạng thái nằm trên đĩa (JSON/Git), không nằm trong trí nhớ phiên chat.* Dù phiên chạy kéo dài nhiều giờ, bị `/compact`, hết hạn quota, hay sang ngày hôm sau, Agent mới chỉ cần chạy đúng 1 lệnh `status` + `next-batch` là tiếp tục chính xác từ task đang dở — **không quên, không lặp việc, không xung đột file, không báo PASS giả**.

---

## 1. Kiến trúc hệ thống chạy dài hạn (Closed-Loop Autonomous Harness)

```mermaid
flowchart TD
    BOOT["1. Boot / Resume Session\n(status + next-batch)"] --> DAG["2. DAG Batch Scheduler\n(lifeos_upgrade_harness.py)\nChọn tối đa 3 nhóm độc lập\n0 chồng lấn owned_paths"]
    DAG -->|"Hết task OPEN"| DONE["Xuất Scorecard E4 &\nDanh sách Owner Blockers"]
    DAG -->|"Còn batch READY"| ARCH["3. Architect Contract Lock\n(workspace=inherit, chỉ đọc)\nChốt invariants & test target"]
    ARCH --> PAR["4. Fan-out Song Song\n(1–3 Developer / QA)\nworkspace=branch cô lập\n10 bước: Reproduce -> Fix -> Test"]
    PAR --> MERGE["5. Lead Merge Tuần Tự\n+ Real Gate Verification\n(Flutter 487+ | Emulator 61+ | Gradle)"]
    MERGE -->|"Gate FAIL (<= 3 lần)"| FIX["Tái giao đúng owner sửa lỗi\n(Circuit Breaker 3 lần -> BLOCKED)"]
    FIX --> MERGE
    MERGE -->|"Gate PASS"| QA["6. QA Độc Lập Kiểm Diff\nCấm bỏ assertion / cấm skip"]
    QA --> STATE["7. Cập Nhật Atomic State\nmaster_task_registry.json\nevidence_log.jsonl\nTASK_REGISTRY / SCORECARD / G01-G15"]
    STATE --> COMMIT["8. Commit Cục Bộ Sạch\n(Chặn cứng push/prod qua\nowner_approvals.json)"]
    COMMIT --> BOOT
```

---

## 2. Bản đồ cấu phần thực thi đã cài sẵn trong Repository

| Cấu phần | Đường dẫn | Vai trò thực tế |
|---|---|---|
| **Antigravity Skill tự nhận diện** | [.agents/skills/lifeos-long-run-upgrade/SKILL.md](file:///g:/superapp/.agents/skills/lifeos-long-run-upgrade/SKILL.md) | Tự động được Antigravity nạp ở **mọi cuộc hội thoại tương lai** mà không cần bạn giải thích lại quy trình. |
| **Bộ điều phối & Cổng kiểm chứng CLI** | [scripts/lifeos_upgrade_harness.py](file:///g:/superapp/scripts/lifeos_upgrade_harness.py) | Quản lý 186 task, tính DAG zero-overlap batch, chạy cổng kiểm thử thật (chặn tụt số test/skip), tính Rubric E4 Scorecard, và khóa an toàn fail-closed. |
| **Workflow đa Agent (`run_workflow`)** | [scripts/lifeos_wave_workflow.py](file:///g:/superapp/scripts/lifeos_wave_workflow.py) | Script Python 5 pha cho công cụ `run_workflow` của Antigravity (Architect -> Parallel Branch Developers -> Merge + Real Gate -> Independent QA -> State Update). |
| **Sổ trạng thái gốc (Single Source of Truth)** | [docs/upgrade_v2/state/master_task_registry.json](file:///g:/superapp/docs/upgrade_v2/state/master_task_registry.json) | Chứa toàn bộ 186 task, 42 E2E, 15 Gate; đã đồng bộ sẵn kết quả đã xác minh của `v3.27.4` (`44684ad`). |
| **Khóa an toàn Chủ sở hữu (Fail-Closed)** | [docs/upgrade_v2/state/owner_approvals.json](file:///g:/superapp/docs/upgrade_v2/state/owner_approvals.json) | Mặc định khóa `false` toàn bộ thao tác nguy hiểm (`git_push`, `git_tag`, `release_publish`, `firebase_staging_deploy`, `firebase_prod_deploy`, `key_rotation`, `paid_billing_change`). |
| **Nhật ký bằng chứng bất biến** | [docs/upgrade_v2/state/evidence_log.jsonl](file:///g:/superapp/docs/upgrade_v2/state/evidence_log.jsonl) | Ghi nối tiếp mọi lần chạy gate kèm Git SHA, thời gian, exit code, số test pass/fail/skip. |
| **Báo cáo tự sinh (0 lệch số liệu)** | [TASK_REGISTRY.md](file:///g:/superapp/docs/upgrade_v2/TASK_REGISTRY.md) · [SCORECARD.md](file:///g:/superapp/docs/upgrade_v2/SCORECARD.md) · [RELEASE_READINESS.md](file:///g:/superapp/docs/upgrade_v2/RELEASE_READINESS.md) · [BLOCKED_TASKS.md](file:///g:/superapp/docs/upgrade_v2/BLOCKED_TASKS.md) | Tự động kết xuất lại từ JSON mỗi khi cập nhật bất kỳ task nào. |

---

## 3. Lộ trình 8 Wave (W0 → W7) khép kín toàn bộ 186 Task

| Wave | Trọng tâm dứt điểm | Cổng bắt buộc chuyển Wave |
|---|---|---|
| **W0 — Discovery & Baseline** | Inventory tuyến đường/schema (`X01.01`, `X02.01`, `X05.01`, `X10.01`, `X11.01–02`, `X12.01`) | `verify-gate --tier fast` + hoàn thiện `MODULE_INVENTORY.md`, `DATA_INVENTORY.md`. |
| **W1 — Security & Ledger P0** | Đóng sạch P0 sổ cái, giao dịch, nhóm gia đình, Rules & BLoC contract (`M03.01–04`, `M06.01–04`, `X01.02–03`, `X02.02–03`, `X03.01–03`, `X11.03`) | `verify-gate --tier full` (Flutter `>= 487`, Emulator `>= 61`, 0 lỗi). |
| **W2 — Lifecycle, Vault, Outbox & Backup** | Session Coordinator `M02.03/05/06`, `M06.06`, `M07.06`, Vault `M09.01–06`, Backup `M10.01–07`, `X04.01/03/04`, `X05.02–03`, `X06.01–04` | `verify-gate --tier full` + kiểm thử fault injection & khôi phục. |
| **W3 — Banking, SePay, FCM & Sync** | Toàn bộ `M04.01–08`, đối soát định kỳ `X03.04`, giao thức sync `X04.02` | `verify-gate --tier full` + xác minh contract & multi-device/session isolation. |
| **W4 — Full Product QA, UX & Native** | Toàn bộ các module còn lại (`M01`, `M02` phần còn lại, `M03.05–08`, `M05`, `M06.05/07`, `M07` lịch/báo thức, `M08`, `M11`, `M12`, `M13`, `M14`, `M18`, `X07`, `X09`, `X10`, `X11.04`) | `verify-gate --tier full` + kiểm thử bố cục `320/360/412dp`, font 200%, TalkBack, Reduce Motion. |
| **W5 — Local AI & Voice ASR (`v3.28.x`)** | `M16.01–07`, `M17.01–08`, `X08.01–04` (phần FastText/NLP/consent chạy tự chủ ngay; phần native ASR `M17.03/07` chờ Owner duyệt ADR động cơ + thiết bị thật) | `verify-gate --tier full` + Model Cards & audio benchmark không giả lập. |
| **W6 — Staging, Security Supply Chain & Ops** | `X02.04–06`, `X05.04`, `X12.02–03`, `X13.01–04`, `X14.01–02`, `X15.01–05` (phần code/docs chạy trước; deploy Staging mở khi `allow_firebase_staging_deploy=true`) | Staging Manifest + Smoke/E2E trên dự án Staging cô lập. |
| **W7 — Release Governance & Google Play (`v4.0`)** | `M15.01–05`, `X11.05`, `X12.04–05`, `X14.03–05` & chốt đủ 15 cổng `G01`–`G15` | Chỉ chuyển `RELEASE_READY` khi Chủ sở hữu mở khóa ký số & hoàn tất thiết bị thật + Play Console. |

---

## 4. Hướng dẫn kích hoạt chạy dài hạn trên Antigravity (Copy-Paste)

### Cách A — Chạy tự động dài hạn qua đêm / liên tục (Khuyên dùng: dùng lệnh `/goal`)
Trong khung chat Antigravity, gõ **`/goal`** kèm đoạn lệnh ngắn gọn sau:

```text
Kích hoạt skill `lifeos-long-run-upgrade`.
Chạy vòng lặp tự chủ từ Wave hiện tại đến khi dứt điểm TOÀN BỘ các task khả thi (OPEN) từ W0 đến W7 trong `docs/upgrade_v2/state/master_task_registry.json`.
- Khởi đầu mỗi vòng bằng `python scripts/lifeos_upgrade_harness.py status` và `next-batch`.
- Dùng `run_workflow` với `scripts/lifeos_wave_workflow.py` (hoặc song song 3 subagent `workspace="branch"` không chồng lấn `owned_paths`) để triển khai, gộp sạch, chạy `verify-gate --tier fast` sau mỗi batch và `verify-gate --tier full` ở cuối mỗi Wave.
- Tuyệt đối không giả pass, không hạ floor test, không tự sửa `owner_approvals.json`, không push/tag/deploy production. Task nào gặp blocker ngoài quyền hạn thì ghi nhận `BLOCKED` kèm hành động chủ sở hữu rồi chạy tiếp ngay các task độc lập khác.
- Dừng lại chỉ khi 0 còn task `OPEN` nào có thể làm cục bộ và xuất tổng kết Scorecard E4 + trạng thái G01–G15.
```

### Cách B — Chạy theo từng Wave lớn bằng đội nhóm đa mốc (dùng lệnh `/teamwork`)
Gõ **`/teamwork`** kèm:
```text
Áp dụng skill `lifeos-long-run-upgrade` và `scripts/lifeos_wave_workflow.py` để hoàn tất trọn vẹn Wave W1 và Wave W2 (tất cả task P0 về sổ cái, gia đình, session, vault, backup, outbox), kết thúc bằng `python scripts/lifeos_upgrade_harness.py verify-gate --tier full` và commit sạch trên nhánh hiện tại.
```

### Cách C — Khi hội thoại dài hoặc nối lại vào ngày hôm sau
1. Gõ **`/compact`** để giải phóng ngữ cảnh khi cần.
2. Ở phiên mới, chỉ cần nhắn:
```text
Tiếp tục quy trình `lifeos-long-run-upgrade` từ checkpoint hiện tại trong `docs/upgrade_v2/state/`.
```

### Cách D — Đặt lịch tự động kiểm tra định kỳ (tùy chọn với `/schedule`)
Nếu muốn hệ thống định kỳ chạy kiểm tra không bị trôi chất lượng mã nguồn:
- Gõ **`/schedule`** để chạy `python scripts/lifeos_upgrade_harness.py verify-gate --tier fast; python scripts/lifeos_upgrade_harness.py status` theo lịch bạn chọn.

---

## 5. Cách Chủ sở hữu mở khóa các cổng ngoài khi sẵn sàng
Khi bạn đã chuẩn bị xong hạ tầng tương ứng, chỉ cần tự tay sửa đúng khóa cần mở trong [docs/upgrade_v2/state/owner_approvals.json](file:///g:/superapp/docs/upgrade_v2/state/owner_approvals.json):
- Muốn cho Agent triển khai **Firebase Staging**: điền `"staging_project_id": "<your-staging-id>"` và đổi `"allow_firebase_staging_deploy": true`.
- Muốn cho Agent **push nhánh lên GitHub** để chạy CI: đổi `"allow_git_push": true`.
- Muốn chọn engine **ASR Offline thật (`v3.28.x`)**: điền `"approved_asr_engine": "sherpa-onnx"` (hoặc `"vosk"`).
- Mọi cờ không bật `true` sẽ luôn bị `scripts/lifeos_upgrade_harness.py check-safety <action>` **chặn cứng (fail-closed)**.
