# 11 — Performance, Resource & Scalability Report (`PERF-001`..`PERF-015`)

- **Commit xác minh:** `dcac1f5` (cải tiến chính từ `c4e5b10`, `a5f6cfb`)
- **Trạng thái:** **`PARTIAL / BLOCKED_PHYSICAL_QA`** (Các tối ưu nóng trên VM và kiểm kê tài nguyên đã `VERIFIED`; số đo `--profile`/`--release`, RAM 3–4 GB và soak 24 giờ trên điện thoại thật là `BLOCKED_PHYSICAL_QA`)

## 1. Tối ưu & Benchmark đã thực đo trên Dart VM

| Hạng mục | Trước tối ưu | Sau tối ưu (`dcac1f5`) | Cải thiện | Bằng chứng |
|---|---:|---:|---:|---|
| Hoist `>60` biểu thức `RegExp` Unicode sang `static final` trong `financial_text_normalizer.dart` & `vietnamese_temporal_and_entity_resolver.dart` (`PERF-001`) | Omni NLP `P95 = 5,956 ms` | **Omni NLP `P95 = 2,558 ms`** | **`2,33×` nhanh hơn** | `test/unit/voice_vietnamese_corpus_nlp_test.dart` |
| Chuẩn đánh giá `HARD_V2_CORPUS` (`210` mẫu phức tạp, `PERF-002`) | `P95 = 11,015 ms` | **`P95 = 7,955 ms`** (`210/210 PASS`) | **`1,38×` nhanh hơn** | `test/unit/voice_vietnamese_corpus_nlp_test.dart` |
| Đối soát sổ cái 10.000 sự kiện (`reconciliationAudit.ts` / `LedgerReconciler`, `PERF-003`) | Chưa chuẩn hóa | **`85,47 ms` / 10.000 sự kiện** (`0` sai số) | Đạt KPI `< 500 ms` | `functions/src/test/reconciliation_audit.test.ts` |
| Ảo hóa danh sách động & ổn định vị trí (`LifeOsStableListRegistry`, `PERF-004`) | Tuyến tính không tối ưu | **Nhanh hơn `6,29×`** theo micro-benchmark | Đạt ngân sách khung hình `8,33 ms` (120 Hz) | `test/unit/motion_performance_benchmark_test.dart` |
| Tính toán RMS sóng âm giọng nói (`PERF-005`) | Cấp phát lặp | **Nhanh hơn `26,14×`** (zero-alloc loop) | Giảm áp lực GC trên luồng audio | `test/unit/motion_performance_benchmark_test.dart` |
| Phân mảnh `WriteBatch` Firestore (`CAL-001`, `PRIV-004`, `DATA`, `PERF-006`) | Nguy cơ chạm trần `500` ops/batch | Khóa trần an toàn **`<= 400` writes/batch** toàn hệ thống | Loại bỏ lỗi `INVALID_ARGUMENT` ở tập dữ liệu lớn (kiểm chứng với `520` bản ghi) | `test/unit/v3273_rem_privacy_fcm_queue_consent_test.dart`, `test/unit/v3273_rem_calendar_gemini_appcheck_test.dart` |

## 2. Kiểm kê Tài nguyên Tĩnh (`dcac1f5`)

| Chỉ số tài nguyên | Giá trị thực đo | Đánh giá |
|---|---:|---|
| Tổng số tài sản (`assets/`) | **83 tệp · `9,62 MiB`** | Gồm 2 mô hình FastText INT8 thật + tài nguyên UI; 4 tệp ASR/VAD ~16 KB đã bị vô hiệu hóa ở runtime |
| Số Firestore snapshot listeners đăng ký trong mã nguồn | **54 điểm đăng ký** | Cần tiếp tục theo dõi active-listener concurrency khi chuyển đổi tab ở thiết bị thật; đã dùng `TickerMode` tắt ticker nhánh offstage |
| Chỉ mục kết hợp Firestore (`firestore.indexes.json`) | **24 composite indexes** | Bao phủ truy vấn `transactions`, `notifications`, `payment_orders`, `family` |
| Giới hạn bộ đệm âm thanh PCM (`VoiceSessionCoordinator`) | **Cứng `960 KB` ring buffer** | Chống OOM khi phiên thu âm kéo dài hoặc bị treo callback |
| Giới hạn bộ nhớ đệm cục bộ (`LocalCacheBoundarySpec`) | **Cứng `100 MB` Firestore persistence** | Giới hạn dung lượng đĩa trên máy cấu hình thấp |

## 3. Hạng mục bị chặn bởi Phần cứng Vật lý (`BLOCKED_PHYSICAL_QA`)

1. **Cold start / Warm start / First frame (`--profile` & `--release`) trên điện thoại Android RAM 3–4 GB (`PERF-007..009`):** **`BLOCKED_PHYSICAL_QA`** — không thể suy diễn từ Dart VM Windows.
2. **Jank / Frame build & raster time (`60 Hz` / `120 Hz`) khi cuộn danh sách 1.000+ giao dịch kèm `BackdropFilter` (`PERF-010..011`):** **`BLOCKED_PHYSICAL_QA`**.
3. **Soak test 24 giờ (pin, RAM RSS, `NotificationListenerService` & `AlarmManager` sau Doze/reboot trên OEM Samsung/Xiaomi/Oppo, `PERF-012..014`):** **`BLOCKED_PHYSICAL_QA`**.
4. **Kích thước tải xuống thực tế của `.aab` ký production trên Play Console (`PERF-015`):** **`BLOCKED_EXTERNAL`** (phụ thuộc `RELEASE-001`).
