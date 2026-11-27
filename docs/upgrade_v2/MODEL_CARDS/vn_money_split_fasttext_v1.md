# Model Card — `vn_money_split_fasttext_v1` (Vietnamese Money-Splitting & Income Allocation Intent Classifier)

- **Phạm vi Master Spec v2:** `X08.01`, `X08.02`, `X08.04`, `M16.01`, `M16.04`, `M16.07`
- **Model ID:** `vn_money_split_fasttext_v1`
- **Phiên bản nhị phân hiện hành:** `2.0.0`
- **Kiến trúc:** FastText QAT Subword + Word Bigram + Explicit `__ood__` Class (`INT8 LFTQ v1`)
- **Giấy phép (License):** `MIT`
- **Ngôn ngữ mục tiêu:** Tiếng Việt (`vi`, chia tiền nhóm, tất toán nợ, phân bổ thu nhập)
- **Ngày kiểm toán:** 27/11/2026 (`agy/v3.27.4-security-stabilization` @ `860deac`)

---

## 1. Mục đích & Phạm vi Sử dụng (Intended Use & Task)

- **Nhiệm vụ:** Định tuyến ý định câu lệnh tiếng Việt thành **12 ý định nghiệp vụ chia tiền & phân bổ thu nhập** (`7` chia hóa đơn / tách hóa đơn nhiều danh mục / tất toán + `5` chiến lược phân bổ thu nhập) hoặc từ chối vào lớp ngoài miền **`__ood__`**.
- **Cách tích hợp thực tế (`SmartMoneySplitAiEngine` — `lib/core/utils/smart_money_split_ai_engine.dart`):**
  - Mô hình INT8 chỉ đóng vai trò **bộ phân loại ý định & chiến lược ngữ nghĩa** (`classifyWithModel`).
  - Mọi phép tính số tiền VND theo người, tỷ lệ phần trăm, trọng số suất/phần, phần còn lại và tối ưu số lượt chuyển khoản tất toán đều do **thuật toán số nguyên tất định (`BigInt` Hamilton Largest Remainder + Exact Subset-Sum DP / Greedy)** thực hiện.
- **Ngoài phạm vi (Out-of-Scope):**
  - Không dùng đầu ra xác suất của FastText để tự động chọn thành viên gia đình, tự gán người trả tiền hoặc tự động ghi nợ/bút toán ví.
  - Câu giao dịch cá nhân đơn lẻ (không chia nhóm, không phân bổ lương) phải bị từ chối về `__ood__` (`stratum e_single_person_near_ood`).

---

## 2. Kiểm kê Nhị phân, Metadata & SHA-256 Thực tế (`X08.01`)

| Tệp tài sản | Đường dẫn | Kích thước (Bytes) | SHA-256 |
|---|---|---:|---|
| Trọng số lượng tử hóa `LFTQ v1` | `assets/models/vn_money_split_fasttext_v1.ftq` | `418817` | `570cd0296740cffacb164dcf60b0058fa86e17f43b94f074a0ce42052df7416b` |
| Bản sao artifact `.ftq` | `tools/financial_ai/artifacts/vn_money_split_fasttext_v1.ftq` | `418817` | `570cd0296740cffacb164dcf60b0058fa86e17f43b94f074a0ce42052df7416b` |
| Siêu dữ liệu mô hình | `assets/models/vn_money_split_fasttext_v1_meta.json` | `1700` | `6575197d303b74a4c6491a838bfd882d85fc09dd14ab3d3516b4be1bb6b4e67a` |
| Bản sao artifact `_meta.json` | `tools/financial_ai/artifacts/vn_money_split_fasttext_v1_meta.json` | `1700` | `6575197d303b74a4c6491a838bfd882d85fc09dd14ab3d3516b4be1bb6b4e67a` |
| Báo cáo đánh giá riêng | `tools/financial_ai/artifacts/vn_money_split_fasttext_v1_eval.json` | `4869` | `59618037d516b4f1e26a544eb553aa156e6b7d26b80d9fb7ad9b73413e9b76b1` |

### Cấu hình kiến trúc & ngưỡng suy luận (`vn_money_split_fasttext_v1_meta.json`)

- **Cấu trúc `LFTQ v1`:** `K=13` lớp (`dim=13`), `num_buckets=24576`, `word_ngrams=2`, `min_sub=4`, `max_sub=5`, `logit_gain=28.0`, `epochs=30`, `qat_epochs=8`, `oodBiasDelta=-0.34`, `calibratedTemperature=0.86`.
- **Ngưỡng (`thresholds`):** `highConfidence=0.87`, `mediumConfidence=0.52`, `lowConfidence=0.36`, `oodReject=0.44`.
- **Tiền xử lý đầu vào:** Dùng chung bộ chuẩn hóa `FinancialTextNormalizer.toClassifierInput` (`feature_spec.py` `normalize_for_classifier`) và `FNV-1a 32-bit` UTF-8 mod `24.576`.

---

## 3. Nguồn gốc Dữ liệu & SHA-256 Tập `money_split_*.jsonl`

- **Nguồn dữ liệu:** 100% tập câu tổng hợp rời khung từ `tools/financial_ai/train_money_split_ai.py` và `tools/financial_ai/generate_ood_datasets.py`; **0 dữ liệu cá nhân thật của người dùng**.
- **Tập test đóng băng (`FROZEN_MS_TEST_SHA256` & `FROZEN_MS_OOD_TEST_SHA256` trong `train_money_split_ai.py`):** Hash SHA-256 trên đĩa khớp tuyệt đối với hằng số khóa cứng trong mã nguồn huấn luyện.

| Tệp dữ liệu | Số dòng | Kích thước (Bytes) | SHA-256 | Vai trò |
|---|---:|---:|---|---|
| `tools/financial_ai/datasets/money_split_train.jsonl` | `3.734` | `888580` | `80a1fdc75d7bf058232f6f91969c2763fadb74a8587c19d91a3e838506ce5618` | Huấn luyện 12 lớp ID |
| `tools/financial_ai/datasets/money_split_val.jsonl` | `450` | `107123` | `2fd221a12559bd2681b9f3fd5ada0e26936b05c8f146641efcecc50d99d065d8` | Hiệu chuẩn & kiểm định nội bộ |
| `tools/financial_ai/datasets/money_split_test.jsonl` | `232` | `55056` | `d01941975c3db896b82b1939dd4a157899eaf01bb306eea78a104c5a98c13d2d` | Held-out ID Test (đóng băng) |
| `tools/financial_ai/datasets/ood_money_split_train.jsonl` | `2.328` (`554` aug) | `706396` | `2942addcc5f80e8d276e6ba1cf45608b29c74745a2d4bd5f907e22d9b20ee5d9` | Huấn luyện `__ood__` (5 strata) |
| `tools/financial_ai/datasets/ood_money_split_val.jsonl` | `317` (`49` aug) | `95413` | `6a57daf2b6ae9375e300d9041bfec6fea7dbf138701b4c821d7d38c03087aaca` | Hiệu chuẩn OOD Rejection |
| `tools/financial_ai/datasets/ood_money_split_test.jsonl` | `441` (`0` aug) | `135819` | `97e60371b653624c12fa000f0f45c2d93f7981b722264e96f6abb0775c99576f` | Held-out OOD Test (đóng băng, 5 strata) |

### Kết quả kiểm toán chống rò rỉ (`audit_leakage.py`)

- `exactChecks`: `ms_id_train_vs_val = 0`, `ms_id_train_vs_test = 0`, `ms_id_val_vs_test = 0`, `ms_ood_train_vs_val = 0`, `ms_ood_train_vs_test = 0`, `ms_ood_val_vs_test = 0`, `ms_ood_vs_id_all = 0`.
- `msAugNearDupCount = 0` (0 cặp gần trùng từ tập tăng cường sang tập test đóng băng).
- **Minh bạch bổ sung:** Chỉ số tham khảo `msAllTrainValNearDupCount = 2` (2 cặp `token_jaccard` `0.80`–`0.90` giữa dữ liệu gốc train/val và OOD test: `"minh mua banh kem va hoa tang sinh nhat"` vs `"mình mua bó hoa và bánh kem tặng sinh nhật"` `0.90`; `"chốt lời lợi nhuận đầu tư chứng chỉ quỹ mở"` vs `"chot loi loi nhuan chung chi quy dau tu duoc"` `0.80`).

---

## 4. Phân loại Nhãn (`Label Taxonomy` — 13 Lớp Đầu ra)

1. **Chia hóa đơn & Tất toán (`7` nhãn):**
   - `split.equal`: Chia đều / cưa đôi / campuchia.
   - `split.percentage`: Chia theo `%` (hỗ trợ `"còn lại <Tên>"`).
   - `split.shares_ratio`: Chia theo suất / phần / trọng số (`2 suất`, `1 phần`).
   - `split.itemized_remainder`: Món gọi riêng từng người + chia đều phần chung còn lại.
   - `split.exact_custom`: Chỉ định số tiền cụ thể theo từng người + phần còn lại.
   - `split.multi_category_receipt`: Tách hóa đơn một lần mua thành nhiều danh mục (`SplitLine`).
   - `split.settle_repayment`: Trả nợ / hoàn ứng giữa các thành viên nhóm.
2. **Phân bổ thu nhập (`5` nhãn):**
   - `alloc.rule_50_30_20` (50/30/20), `alloc.six_jars` (6 chiếc lọ JARS), `alloc.family_household` (gia đình & con nhỏ), `alloc.debt_payoff` (tăng tốc trả nợ), `alloc.fire_high_savings` (tích lũy FIRE).
3. **Ngoài miền (`1` nhãn):** `__ood__`.

---

## 5. Số liệu Đánh giá Thực tế & Độ trễ

Nguồn: `tools/financial_ai/artifacts/vn_money_split_fasttext_v1_eval.json` & `tools/financial_ai/artifacts/v327_full_ai_eval_report.json`:

| Chỉ số đánh giá | Giá trị đo được | Ghi chú |
|---|---:|---|
| Số mẫu In-Domain (`money_split_test.jsonl`) | `232` | `12` lớp nghiệp vụ |
| Số mẫu OOD (`ood_money_split_test.jsonl`) | `441` | `5` strata đối kháng |
| **Test Accuracy (ID)** | **`0.9957`** (`99,57%`) | `231 / 232` đúng (1 mẫu `split.multi_category_receipt` bị từ chối nhầm sang `__ood__`) |
| **Test Macro F1 (12 lớp ID)** | **`0.9938`** (`99,38%`) | `9/12` lớp đạt `F1 = 1,0000` |
| **Expected Calibration Error (ECE tổng)** | **`0.0419`** | `ece_in_domain_only = 0.0471` |
| **OOD Unknown Rejection Rate** | **`0.9955`** (`99,55%`) | Từ chối `439 / 441` mẫu OOD (`2` mẫu lọt sang `alloc.family_household` và `alloc.debt_payoff`) |
| **OOD AUROC** | **`0.9992`** | — |
| **False Auto-Assignment Rate (`>= 0.87`)** | **`0.0015`** (`0,15%`) | `0` trên ID; `1` trên OOD |
| **In-Domain False OOD Rejection Rate** | **`0.0043`** (`0,43%`) | `1 / 232` |

- **Từ chối OOD theo Stratum (`perStratumOodRejection`):**
  - `a_chatter_homonyms`: `100 / 101` (**`0.9901`**)
  - `b_non_financial_lifeos`: `89 / 89` (**`1.0000`**)
  - `c_english_gibberish_code_fragments`: `53 / 53` (**`1.0000`**)
  - `d_negated_hypothetical_balance_otp`: `88 / 88` (**`1.0000`**)
  - `e_single_person_near_ood` (giao dịch 1 người dễ nhầm với chia nhóm): `109 / 110` (**`0.9909`**)
- **Các lớp chưa đạt F1 = 1,0000:** `split.multi_category_receipt` (`F1 = 0.9744`, Recall `0.9500`, support `20`), `alloc.family_household` (`F1 = 0.9756`, Precision `0.9524`), `alloc.debt_payoff` (`F1 = 0.9756`, Precision `0.9524`).
- **Độ trễ thực đo (`v327_full_ai_eval_report.json` — Python x64 Host, 800 vòng):**
  - Cold start: `5.822 ms` | Warm mean: `0.3626 ms` | Warm P50: `0.3518 ms` | Warm P95: `0.6158 ms`.
  - Độ trễ trên thiết bị Android ARM64 vật lý: **`NOT RUN`**.

---

## 6. Bảo toàn Tổng VND Tất định & Bắt buộc Xác nhận Khi Mơ hồ (`M16.04` / `X08.02`)

1. **Bảo toàn tổng số tiền nguyên đồng (`0 ₫` sai số làm tròn):**
   - `SmartMoneySplitAiEngine.apportionExactVndBigInt` sử dụng số học hữu tỷ **`BigInt`** (`exactNumerator = BigInt.from(totalMinor) * weight`) theo phương pháp **Hamilton (Largest Remainder)**, phân bổ phần dư `leftover` từng `1 ₫` theo số dư lớn nhất giảm dần (tie-break theo chỉ số nhỏ hơn), đảm bảo bất biến cứng `sum(shares) == totalMinor` ngay cả với hóa đơn hàng tỷ đồng hoặc tỷ lệ chia nguyên tố (`100.000 ₫ / 3` → `33.334 + 33.333 + 33.333`).
   - Không chấp nhận số tiền tổng `<= 0`, số tiền âm, phần trăm không hợp lệ hoặc tổng phần gọi riêng `>= totalMinor` (trả `SplitValidationStatus.invalidAmount` / `invalidPercentage` / `inconsistentTotal`; tuyệt đối không rơi âm thầm về `SplitMethod.equal`).
   - `optimizeSettlementTransfers` kiểm tra `sum(netBalanceByMemberId) == 0` trước khi giải bài toán tối giản chuyển khoản (Exact Zero-Sum Subset Decomposition DP `O(3^M)` khi `M <= 12`, Greedy có chặn trên `<= M - 1` giao dịch khi `M > 12`).
2. **Bắt buộc xác nhận khi trùng tên / mơ hồ thành viên (`Ambiguity Guard`):**
   - `ParticipantResolutionEngine.resolve` thực hiện phân giải 4 tầng (Exact ID / đại từ ngôi thứ nhất an toàn `tôi`/`mình`/`tớ`/`tui` — **chặn** tự gán `anh`/`em`; biệt danh đã học theo `nicknamesByUserId`; tên chính tiếng Việt; Jaro-Winkler / Levenshtein bỏ dấu).
   - Khi có hai thành viên trở lên có điểm gần nhau (`top.score - candidate.score <= 0.05` với `score >= 0.55`, ví dụ `"Lê Hà"` và `"Phạm Hà"` khi người dùng nói `"Hà"`) hoặc độ tin cậy `< 0.70` nhưng có ứng viên khả dĩ: `_finalizeValidatedResult` gán **`SplitValidationStatus.ambiguousParticipant`**, điền danh sách `ambiguousParticipants`, chặn trạng thái `isValid`, và **bắt buộc người dùng chọn đúng thành viên** (`explicitParticipantOverrides`) trước khi lưu vào sổ nhóm.
   - Phát hiện trùng người trong cùng một danh sách chia (`SplitValidationStatus.duplicateParticipant`) cũng chặn ghi sổ ngay lập tức.

---

## 7. Giới hạn & Rủi ro

- Quy mô tập held-out ID nhỏ (`232` mẫu; một số lớp chỉ có `12`–`20` mẫu như `split.exact_custom` `12`, `alloc.rule_50_30_20` `12`, `split.shares_ratio` `16`), nên cần tiếp tục mở rộng mẫu thực địa ẩn danh ở các phiên bản sau.
- Tương tự `vn_financial_fasttext_v1`, toàn bộ chỉ số test hiện tại đến từ tập dữ liệu tổng hợp; có `2` cặp gần trùng token-Jaccard trong `msAllTrainValNearDupCount`.
- Chưa đo hiệu năng trên thiết bị Android ARM64 thật (`NOT RUN`).
