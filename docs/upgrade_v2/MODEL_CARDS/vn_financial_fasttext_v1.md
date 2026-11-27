# Model Card — `vn_financial_fasttext_v1` (Vietnamese Financial Transaction Classifier)

- **Phạm vi Master Spec v2:** `X08.01`, `X08.02`, `X08.04`, `M16.01`, `M16.02`, `M16.07`
- **Model ID:** `vn_financial_fasttext_v1`
- **Phiên bản nhị phân hiện hành:** `3.0.0` *(theo `assets/models/vn_financial_fasttext_v1_meta.json` và `tools/financial_ai/artifacts/v327_full_ai_eval_report.json`; lưu ý `tools/financial_ai/README.md` vẫn còn ghi mốc lịch sử `v2.0.0` trước khi bổ sung lớp `__ood__` tường minh ở v3.0.0)*
- **Kiến trúc:** FastText QAT Subword + Word Bigram + Explicit `__ood__` Class (`INT8 LFTQ v1`)
- **Giấy phép (License):** `MIT`
- **Ngôn ngữ mục tiêu:** Tiếng Việt (`vi`, hỗ trợ có dấu, không dấu, teencode, từ viết tắt ngân hàng/thương hiệu Việt Nam)
- **Ngày kiểm toán:** 27/11/2026 (`agy/v3.27.4-security-stabilization` @ `860deac`)

---

## 1. Mục đích & Phạm vi Sử dụng (Intended Use & Task)

- **Nhiệm vụ:** Phân loại câu mô tả giao dịch thu/chi tiếng Việt đã được chuẩn hóa (`normalized_text`) thành **30 danh mục ngữ nghĩa tài chính** (`23` Chi tiêu + `7` Thu nhập) hoặc từ chối an toàn vào lớp ngoài miền **`__ood__`** (`Out-Of-Domain`).
- **Mục đích sử dụng chính:** Gợi ý danh mục tự động hoàn toàn **100% offline trên thiết bị** cho nhập liệu nhanh, bản ghi giọng nói sau khi nhận dạng văn bản, và thông báo biến động số dư ngân hàng/ví điện tử thông qua Worker `Isolate` (`lib/features/financial_ai/data/inference/fasttext_classifier.dart`) hoặc thư viện gốc C++17 NDK `dart:ffi` (`liblifeos_fasttext.so`).
- **Ngoài phạm vi (Out-of-Scope):**
  - Không tự động trích xuất số tiền, thời gian hay quyết định hướng bút toán (do bộ phân tích tất định `FinancialEntityExtractor` & `FinancialTextNormalizer` đảm nhận).
  - Không thay thế quy tắc cá nhân hóa theo merchant của người dùng (`PersonalizationRule`) hoặc xác nhận thủ công trên giao diện.
  - Không dùng để dự báo tài chính, chấm điểm tín dụng hay đánh giá rủi ro vay vốn.

---

## 2. Kiểm kê Nhị phân, Metadata & SHA-256 Thực tế (`X08.01`)

Toàn bộ tệp trong `assets/models/` đã được đối chiếu khớp byte-for-byte với `tools/financial_ai/artifacts/`:

| Tệp tài sản | Đường dẫn | Kích thước (Bytes) | SHA-256 |
|---|---|---:|---|
| Trọng số lượng tử hóa `LFTQ v1` | `assets/models/vn_financial_fasttext_v1.ftq` | `1007991` | `10aac86ae5fcb5459ec9946ebbad2c7c8590a98c0ef15e95129a6ab8bff19128` |
| Bản sao artifact `.ftq` | `tools/financial_ai/artifacts/vn_financial_fasttext_v1.ftq` | `1007991` | `10aac86ae5fcb5459ec9946ebbad2c7c8590a98c0ef15e95129a6ab8bff19128` |
| Siêu dữ liệu mô hình | `assets/models/vn_financial_fasttext_v1_meta.json` | `2015` | `bbf705ede506d1d4fc142785040380588884644e75aeab75c2669b3100e267d5` |
| Bản sao artifact `_meta.json` | `tools/financial_ai/artifacts/vn_financial_fasttext_v1_meta.json` | `2015` | `bbf705ede506d1d4fc142785040380588884644e75aeab75c2669b3100e267d5` |

### Cấu hình kiến trúc & tham số huấn luyện (`vn_financial_fasttext_v1_meta.json` & `hyperparam_search.json`)

- **Định dạng nhị phân (`LFTQ` v1 little-endian):** Header 32 byte (`LFTQ`, `ver=1`, `K=31`, `dim=31`, `num_buckets=28672`, `word_ngrams=2`, `min_sub=4`, `max_sub=5`, `calibratedTemperature=0.88`), bảng nhãn UTF-8, vector scale `float32[28672]`, ma trận nhúng đối xứng `int8[28672 × 31]`, ma trận đầu ra `W = 26.0 * I_31` (`float32`), và vector bias `b[31]` (`learned_ood_bias = 2.4612`, `ood_bias_delta = -0.05` sau hiệu chuẩn).
- **Siêu tham số huấn luyện (`train.py`):** `lr=0.45`, `epochs=30`, `qat_epochs=7` (Straight-Through INT8 `[-127, 127]`), `l2=8e-06`, `l2_bias=0.014`, `logit_gain=26.0`, `ood_weight=0.68`, `ood_bias_target=1.72`.
- **Ngưỡng chính sách suy luận (`thresholds`):**
  - `highConfidence`: `0.87`
  - `mediumConfidence`: `0.52`
  - `lowConfidence`: `0.34`
  - `oodReject`: `0.40` (từ chối OOD nếu `topLabel == '__ood__'`, `P(__ood__) >= 0.40`, hoặc `bestInDomainProb < 0.34`).

---

## 3. Nguồn gốc Dữ liệu, Giấy phép & SHA-256 Tập Dữ liệu (`Dataset Provenance`)

- **Nguồn dữ liệu & Quyền riêng tư:** 100% tập huấn luyện/kiểm định được sinh và tuyển chọn từ kho mẫu câu tiếng Việt tổng hợp có cấu trúc trong `tools/financial_ai/` (`generate_synthetic_data.py`, `prepare_dataset.py`, `augment_train_val.py`, `generate_ood_datasets.py`, `build_hard_v2_test.py`), **0 dữ liệu sản xuất thật chưa được đồng thuận của người dùng**.
- **Tách tập & Chống rò rỉ dữ liệu:**
  - Phân tách theo **tập cụm từ gốc rời nhau (`disjoint phrase pools`)** và **khung câu vỏ rời nhau (`TRAIN_WRAPPERS`, `VAL_WRAPPERS`, `TEST_WRAPPERS`)** cho cả In-Domain (`ID`) lẫn Out-Of-Domain (`OOD`).
  - `test.jsonl`, `ood_financial_test.jsonl`, và `hard_v2_test.jsonl` giữ đóng băng không qua bước tăng cường (`aug_rows = 0`).

| Tệp dữ liệu | Số dòng | Kích thước (Bytes) | SHA-256 | Vai trò |
|---|---:|---:|---|---|
| `tools/financial_ai/datasets/train.jsonl` | `5.704` (`1.794` aug) | `1229503` | `621b67ca5401854955fdffaff1f14e4467977b94e731fafc7ff8713c0a38348a` | Huấn luyện In-Domain (30 nhãn) |
| `tools/financial_ai/datasets/val.jsonl` | `1.017` (`360` aug) | `220678` | `9ff0248d80bfda111f40302dbf535c4f62cc76eba8e3f24ae1c69589c7b9eb76` | Hiệu chuẩn nhiệt độ `T*` & ngưỡng |
| `tools/financial_ai/datasets/test.jsonl` | `1.297` (`0` aug) | `278832` | `fc5b8a9a3d275bd28d73862cf09220b6f24153a101ec578068f402fe9f25bae0` | Tập kiểm tra Held-out In-Domain |
| `tools/financial_ai/datasets/hard_v2_test.jsonl` | `309` (`206` ID + `103` OOD) | `85740` | `b2048fa895fe654578f40cae7393c0f1fbb19e1a84fe53fd77e86d712d78f9f6` | Tập kiểm tra ca khó (không dấu, teencode, brand, lỗi ASR, OOD Stratum C) |
| `tools/financial_ai/datasets/ood_financial_train.jsonl` | `1.870` (`620` aug) | `574922` | `dc958345f7d0cfcaae96e2faf7367945763a813eeef474d3d41321a3bb9b566f` | Huấn luyện lớp `__ood__` (4 strata) |
| `tools/financial_ai/datasets/ood_financial_val.jsonl` | `265` (`64` aug) | `81393` | `c5afd0c2126a6d9237a3ba96dc7f5ea7c7b63f7763d1615b27202be42c501cbc` | Hiệu chuẩn OOD Rejection |
| `tools/financial_ai/datasets/ood_financial_test.jsonl` | `339` (`0` aug) | `107874` | `96001bc703a75072e8c28fe889282db3d0f9521bca44889be87901d1b681a40e` | Tập kiểm tra Held-out OOD (4 strata) |
| `tools/financial_ai/datasets/raw/raw_corpus.jsonl` | Corpus gốc | `1695622` | `384bfd2c760a09d3519c21eaefdd5359d51c4aed09df5afa6a8257acf8db0fdc` | Nguồn trung gian từ `generate_synthetic_data.py` |
| `tools/financial_ai/datasets/dataset_stats.json` | Thống kê ID | `436` | `66286c269db81cf9a4adc44c682d6b0b20383fa56b747ffbd65e80cc3d4bc906` | Thống kê `train` 5.704 / `val` 1.017 / `test` 1.297 |

### Kết quả kiểm toán chống rò rỉ dữ liệu (`tools/financial_ai/audit_leakage.py`)

- **Kiểm tra khớp chính xác & template (`exactChecks` — 24/24 bằng `0`):**
  - `0` giao nhau `normalized_text` giữa `train` / `val` / `test` / `hard_v2_test` (cả ID lẫn OOD).
  - `0` giao nhau `template_id` giữa `train` / `val` / `test` (cả ID lẫn OOD).
  - `0` nhiễm chéo ID ↔ OOD (`ood_vs_id_all = 0`).
  - `0` cặp gần trùng với dữ liệu tăng cường (`augNearDupCount = 0`).
- **Lưu ý minh bạch khi chạy `audit_leakage.py` chế độ mặc định (`strict_near_dups=True`):**
  - Lệnh `python tools/financial_ai/audit_leakage.py` trả về `AssertionError: Near-duplicate leakage detected: aug=0, ms_aug=0, hard_v2=55` do phát hiện **55 cặp** có `token_jaccard >= 0.80` (bỏ dấu ASCII) giữa câu gốc `train`/`val` và câu ca khó trong `hard_v2_test.jsonl` (ví dụ: `"cà phê highlands coffee"` vs `"uong ca phe highlands coffee"` đạt `0.80`; `"trà sữa gong cha trân châu"` vs `"mua tra sua gong cha tran chau"` đạt `0.8571`). Chế độ `--non-strict-near-dups` thoát mã `0` và xác nhận `exactChecks = 0` trên toàn bộ 24 mục. Các cặp gần trùng này cần được tách cụm từ sạch hơn ở chu kỳ `v3.28.x`.

---

## 4. Tiền xử lý Đặc trưng & Đồng nhất Train–Serve (`Feature Preprocessing`)

Chuẩn hóa và trích xuất đặc trưng đồng nhất 100% giữa `tools/financial_ai/feature_spec.py` (Python), `lib/features/financial_ai/data/normalization/financial_text_normalizer.dart` + `fasttext_binary_model.dart` (Dart), và `android/app/src/main/cpp/lifeos_fasttext_ffi.cpp` (C++17 NDK):

1. **Chuẩn hóa văn bản (`normalize_for_classifier`):**
   - Chuẩn hóa **Unicode `NFC`** và chuyển chữ thường (`lowercase`).
   - Chuẩn hóa cụm tiền tệ nói miệng (`nửa triệu/củ` → `500k`, `nửa xị` → `50k`, `trăm rưỡi` → `150k`, `củ rưỡi` → `1tr5`), gỡ cụm dẫn số tiền (`hết/mất/tốn/khoảng/tầm`), gỡ token số tiền USD/VND và ký tự phân tách phi từ (`_NON_WORD_RE`).
   - Gỡ cụm từ đệm thời gian/ngân hàng đa âm tiết (`hôm nay`, `sáng nay`, `vừa thanh toán`, `cho khoản`, `nội dung`, `báo có/nợ`, `tinh tinh`, `sd tk`, `gd thẻ/qr`) mà **không xóa âm tiết có thể mang nghĩa theo dấu thanh**.
   - Loại bỏ số thuần túy, mở rộng **56 từ viết tắt** (`cf` → `cà phê`, `ts` → `trà sữa`, `evn` → `tiền điện evn`, `sawaco` → `tiền nước sawaco`, `longchau` → `nhà thuốc long châu`, `vnvc` → `tiêm vắc xin vnvc`, `fecredit`/`homecredit`/`hdsaison`, v.v.), và lọc **21 carrier stopwords** (`vcb`, `tcb`, `mbbank`, `bidv`, `acb`, `momo`, `zalopay`, `qr`, `nd`, `gd`, v.v.).
2. **Băm đặc trưng (`extract_feature_buckets` với `FNV-1a 32-bit` UTF-8 mod `28.672`):**
   - Word unigram có dấu trọng số **2×** (`w:<tok>`) + bỏ dấu ASCII trọng số **1×** (`a:<ascii>`).
   - Word bigram (`word_ngrams=2`) có dấu trọng số **2×** (`ng:<t1_t2>`) + bỏ dấu ASCII trọng số **1×** (`na:<a1_a2>`).
   - Character subword `4..5` ký tự (`s:<subword>`) trên token ASCII có độ dài `>= 4` (chống nhiễu âm tiết 2–3 ký tự tiếng Việt).

---

## 5. Phân loại Nhãn (`Label Taxonomy` — 31 Lớp Đầu ra)

- **Chi tiêu (`23` nhãn, hướng `debit`):** `food.meals`, `food.drinks`, `food.groceries`, `transport.fuel`, `transport.ride_hailing`, `transport.public`, `transport.maintenance`, `housing.rent`, `housing.utilities`, `housing.housework`, `shopping.clothes`, `shopping.electronics`, `shopping.general`, `health.medicine`, `health.hospital`, `education`, `entertainment`, `subscriptions`, `family`, `gifts`, `debt.interest`, `bank.fee`, `other`.
- **Thu nhập (`7` nhãn, hướng `credit`):** `income.salary`, `income.bonus`, `income.freelance`, `income.business`, `income.interest`, `income.gift`, `income.other`.
- **Từ chối ngoài miền (`1` nhãn tường minh):** `__ood__` *(bị cấm ánh xạ nhầm sang `other` tại `FinancialTaxonomyCatalog.resolveAgainstUserCategories`)*.

---

## 6. Số liệu Đánh giá Thực tế (`Evaluation Metrics`)

### 6.1. Tập Held-out In-Domain (`test.jsonl`) & OOD (`ood_financial_test.jsonl`)

Nguồn: `tools/financial_ai/artifacts/eval_report.json` và `tools/financial_ai/artifacts/v327_full_ai_eval_report.json`:

| Chỉ số đánh giá | Giá trị đo được | Ghi chú |
|---|---:|---|
| Số mẫu In-Domain (`test.jsonl`) | `1.297` | `0%` trùng lặp/rò rỉ với `train`/`val` |
| Số mẫu OOD (`ood_financial_test.jsonl`) | `339` | Phủ 4 strata đối kháng |
| **Test Accuracy (ID)** | **`0.9961`** (`99,61%`) | — |
| **Test Macro F1 (30 lớp ID)** | **`0.9949`** (`99,49%`) | `25/30` lớp đạt `F1 = 1,0000` |
| **Expected Calibration Error (ECE tổng)** | **`0.0364`** | `ece_in_domain_only = 0.0357` |
| **OOD Unknown Rejection Rate** | **`0.9853`** (`98,53%`) | Từ chối `334 / 339` câu OOD |
| **OOD AUROC** | **`0.9993`** | — |
| **False Auto-Assignment Rate (`>= 0.87`)** | **`0.0006`** (`0,06%`) | `0` ca trên ID (`id_false_auto_assignments = 0`); `1` ca trên OOD (`ood_false_auto_assignments = 1`) |
| **In-Domain False OOD Rejection Rate** | **`0.0039`** (`0,39%`) | `5 / 1.297` câu ID bị từ chối nhầm sang `__ood__` (`education`: 2, `health.hospital`: 1, `other`: 1, `income.other`: 1) |

- **Phân rã từ chối OOD theo Stratum (`per_stratum_ood_rejection`):**
  - `a_chatter_homonyms` (tán gẫu, thời tiết, đồng âm *lương/nước/tiền*): `104 / 106` (**`0.9811`**)
  - `b_non_financial_lifeos` (lịch, báo thức, uống nước, ODO): `90 / 90` (**`1.0000`**)
  - `c_english_gibberish_code_fragments` (tiếng Anh, mã code, chuỗi ngắn): `51 / 53` (**`0.9623`**)
  - `d_negated_hypothetical_balance_otp` (phủ định, giả định, hỏi số dư, OTP): `89 / 90` (**`0.9889`**)
- **Các nhóm có F1 thấp nhất trong 30 lớp ID:** `income.other` (`0.9302`, support `21`), `other` (`0.9600`, support `37`), `education` (`0.9778`, support `46`), `health.hospital` (`0.9885`, support `44`), `housing.housework` (`0.9903`, support `51`).

### 6.2. Tập Ca khó Bổ sung (`hard_v2_test.jsonl`)

Đo trực tiếp trên `assets/models/vn_financial_fasttext_v1.ftq` bằng `evaluate.py` (27/11/2026):

| Chỉ số (`hard_v2_test.jsonl`) | Giá trị đo được |
|---|---:|
| Số mẫu | `309` (`206` ID + `103` OOD) |
| **Accuracy (ID)** | **`0.9903`** (`99,03%`) |
| **Macro F1 (ID)** | **`0.9881`** (`98,81%`) |
| **ECE / ECE ID-only** | **`0.0300`** / **`0.0243`** |
| **OOD Rejection Rate** | **`1.0000`** (`103 / 103`, cả 4 strata `100%`) |
| **OOD AUROC** | **`1.0000`** |
| **False Auto-Assignment Rate** | **`0.0000`** (`0` ID, `0` OOD) |
| **In-Domain False OOD Rejection Rate** | **`0.0097`** (`0,97%`) |

*(Lưu ý trung thực: có 55 cặp gần trùng `token_jaccard >= 0.80` giữa `train`/`val` gốc và `hard_v2_test`, do đó kết quả trên `hard_v2_test` không được phép dùng để quảng bá cho dữ liệu người dùng thật ngoài thực địa).*

---

## 7. Benchmark Độ trễ & Tài nguyên (`Latency & Footprint`)

| Môi trường đo | Nguồn artifact | Cold Start | Warm P50 | Warm P95 | Ghi chú khác |
|---|---|---:|---:|---:|---|
| Python 3.x (Windows x64 Host, 800 vòng) | `v327_full_ai_eval_report.json` | `13.346 ms` | `0.4172 ms` | `0.8107 ms` | Mean `0.4909 ms` |
| Python 3.x (Windows x64 Host, 1.000 vòng) | `python_benchmark.json` | `424.868 ms` | `0.416 ms` | `0.8155 ms` | P99 `1.1654 ms`, Peak Python heap `17.631,97 KB` |
| Dart VM Worker Isolate (Windows x64 Host, 100 vòng) | `dart_runtime_benchmark.json` | `30.456 ms` | `0.019 ms` | `0.978 ms` | Bộ 20 câu nói đời thường: Rule-only `0.75` vs Rule+FastText `0.95` |
| Dart VM Worker Isolate (snapshot nhúng) | `v327_full_ai_eval_report.json` | `28.857 ms` | `0.453 ms` | `0.959 ms` | Bộ 20 câu nói đời thường: `0.75` vs `0.95` |
| Thiết bị Android ARM64 vật lý (`liblifeos_fasttext.so`) | — | **`NOT RUN`** | **`NOT RUN`** | **`NOT RUN`** | Chưa đo trực tiếp trên phần cứng Android ARM64 (`--profile`/`--release`) |

---

## 8. Ranh giới An toàn, Quyền riêng tư & Quyền ưu tiên Quy tắc Người dùng (`X08.02`)

1. **Không tự động sửa sổ cái (`No Direct Ledger Mutation`):**
   - `FastTextClassifier` chỉ trả về `ClassificationResult` (gợi ý nhãn + xác suất).
   - `FinancialEntityExtractor.screenWholeInput` + `ClauseSafetyScreener` chặn câu chứa OTP/thẻ/PIN, câu hỏi tham khảo, câu phủ định, câu giả định tương lai và câu báo số dư trước khi phân loại.
   - `ConfidencePolicyEngine.evaluate` áp dụng bottleneck tối thiểu `min(amountConfidence, typeConfidence, effectiveCategoryConfidence)` — tuyệt đối không dùng trung bình cộng và không tự động chọn khi thiếu ví, trùng lặp hoặc mơ hồ đơn vị tiền tệ.
   - `FinancialAiBloc` đưa ứng viên về trạng thái `FinancialAiStatus.reviewRequired`; chỉ `ConfirmTransactionDraftUseCase` (sau khi người dùng chủ động xác nhận và kiểm tra `userId`, `amountMinor > 0`, `sourceWalletId`, `toLedgerKind != null`) mới gọi `TransactionRepository.createTransaction` với `operationId` lũy đẳng.
2. **Ưu tiên Quy tắc Người dùng & Merchant (`PersonalizationRule Override`):**
   - Tại `FinancialAiRepositoryImpl.analyzeText` (Stage 3) và `resolveUserCategory`, quy tắc cá nhân hóa do người dùng tự đặt hoặc sửa danh mục (`users/{uid}/ai_personalization_rules`, `merchant_rules`) luôn được kiểm tra **trước** và **ghi đè** kết quả của `vn_financial_fasttext_v1`, với điều kiện danh mục đích vẫn còn tồn tại trong danh mục hiện hành của người dùng (`uid`-isolated).
3. **Dự phòng An toàn Khi Tệp Hỏng (`Fail-Safe Degradation`):**
   - `FastTextBinaryModel.parseAndVerify` xác thực magic bytes `LFTQ`, version `1`, biên tensor và `SHA-256` trước khi suy luận; nếu tệp thiếu hoặc sai hash, `FastTextClassifier` hạ cấp tự động về `RuleBasedClassifier` mà không làm sập ứng dụng.

---

## 9. Giới hạn & Rủi ro Đã nhận diện (`Limitations & Risks`)

1. **Khoảng cách miền tổng hợp vs thực tế:** Độ chính xác `99,61%` và Macro F1 `99,49%` được đo trên tập dữ liệu tổng hợp nội bộ; không dùng con số này để quảng cáo hiệu năng trên văn bản thực địa của người dùng thật khi chưa có tập test ẩn danh có đồng thuận.
2. **Điểm yếu còn lại trên lớp đuôi dài & OOD:** `income.other` (`F1 = 0.9302`) và `other` (`F1 = 0.9600`) có tỷ lệ nhầm cao hơn nhóm phổ biến; có `1 / 339` mẫu OOD vượt ngưỡng `highConfidence >= 0.87` (`false_auto_assignment_rate = 0.0006`).
3. **55 cặp gần trùng `hard_v2_test`:** Dù `exactChecks = 0`, 55 cặp `token_jaccard >= 0.80` giữa `train`/`val` gốc và `hard_v2_test` khiến `audit_leakage.py` strict fails; cần tinh lọc lại ở phiên bản dữ liệu tiếp theo.
4. **Chưa đo trên thiết bị ARM64 thật:** Các chỉ số độ trễ C++17 NDK FFI, RAM đỉnh và tiêu thụ pin trên thiết bị Android tầm trung/thấp giữ trạng thái **`NOT RUN`**.
