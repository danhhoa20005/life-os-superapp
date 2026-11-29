# 08 — AI Runtime, Model Governance, Gemini Consent & Corpus Report (`AI-001` – `AI-023`)

- **Commit xác minh:** `dcac1f5` (`GATE-20261129-193745-FULL: PASS`)
- **Model Cards & Báo cáo đầy đủ:**
  - `docs/upgrade_v2/MODEL_CARDS/vn_financial_fasttext_v1.md`
  - `docs/upgrade_v2/MODEL_CARDS/vn_money_split_fasttext_v1.md`
  - `docs/upgrade_v2/MODEL_CARDS/offline_asr_status_and_adr.md`
  - `docs/upgrade_v2/AI_EVALUATION_REPORT.md`

## 1. Kiểm kê Mô hình Thật vs Placeholder (SHA-256 Thực đo)

| Tệp trong `assets/models/` | Kích thước (Bytes) | SHA-256 (rút gọn) | Trạng thái thật tại `dcac1f5` |
|---|---:|---|---|
| `vn_financial_fasttext_v1.ftq` | `1.007.991` | `10aac86ae5fc...` | **Production INT8 LFTQ v3.0.0** (31 lớp; khớp 100% `artifacts/`) |
| `vn_money_split_fasttext_v1.ftq` | `418.817` | `570cd0296740...` | **Production INT8 LFTQ v2.0.0** (13 lớp; khớp 100% `artifacts/`) |
| `sherpa_onnx_whisper_tiny_int8.bin` | `16.596` | `000b145cde8e...` | **Placeholder (`SHRPWHSP`)** — Bị khóa đa tầng, KHÔNG khả dụng |
| `sherpa_onnx_zipformer_vi_30m_int8.bin` | `16.600` | `c07d3406821b...` | **Placeholder (`SHRPZIPF`)** — Bị khóa đa tầng, KHÔNG khả dụng |
| `silero_vad_v5.onnx` | `16.469` | `da1d6a6de7a2...` | **Placeholder (`ONNXVAD5`)** — Bị khóa đa tầng, KHÔNG khả dụng |
| `vosk_model_small_vn_0_4.bin` | `16.590` | `174bb1767b42...` | **Placeholder (`VOSKVN04`)** — Bị khóa đa tầng, KHÔNG khả dụng |

## 2. Đánh giá Chất lượng NLP, Độ trễ & Kiểm toán Rò rỉ Dữ liệu (`AI-004`, `AI-006..020`)

- **Corpus NLP tiếng Việt khó (`voice_vietnamese_corpus_nlp_test.dart`):**
  - 36 câu Section 15 + biến thể ASR: `Exact Amount 100%` (`29/29`, biến thể `87/87`), `Intent 100%` (`36/36`, biến thể `108/108`), `Omni Parse P95 = 2,558 ms` (giảm **2,3×** sau khi hoist `static final RegExp`).
  - 210 câu Hard v2: **`210 / 210 (100,00%)`** chính xác tuyệt đối số tiền & ý định, **`P50 = 0,881 ms` / `P95 = 7,955 ms`** (`< 15 ms` trên host VM).
- **FastText Held-out & OOD (`tools/financial_ai/artifacts/`):**
  - `vn_financial_fasttext_v1`: `accuracy = 99,61%`, `macro_f1 = 99,49%`, `ood_auroc = 0,9993`, `false_auto_assignment_rate = 0,06%`.
  - `vn_money_split_fasttext_v1`: `accuracy = 99,57%`, `macro_f1 = 99,38%`, `ood_auroc = 0,9992`, `false_auto_assignment_rate = 0,15%`.
- **Phát hiện trung thực từ `audit_leakage.py`:** `24/24` kiểm tra trùng khớp chính xác (`exactChecks`) bằng **`0`**; tuy nhiên chế độ strict phát hiện **`55` cặp near-duplicate** (`token_jaccard >= 0,80` bỏ dấu) giữa `train`/`val` gốc và `hard_v2_test`. Đã ghi nhận công khai để làm sạch trong đợt huấn luyện lại `v3.28.x` — không che giấu.

## 3. Gemini Versioned Consent, Session Race & Prompt Injection (`AI-014..018`, `AI-021..023`)

- **AI-021 (Versioned Consent v2):** Loại bỏ hoàn toàn suy diễn consent từ `enabled: true` cũ trong `gemini_remote_datasource.dart`; cấu hình legacy thiếu `cloudAiConsentGranted == true && cloudAiConsentVersion >= 2` bị fail-closed (`enabled = false`, `requiresConsentReaffirmation = true`, `0 HTTP`).
- **AI-022 (Immutable Snapshot Before/After HTTP):** Mọi request Gemini chụp `GeminiRequestSnapshot(uid, consentVersion, sessionGeneration, modelId, strictOfflineMode, redactionEnabled)` kiểm tra allowlist `GeminiModelPreset` **TRƯỚC khi gửi** và **SAU khi nhận response**. Nếu người dùng đổi UID, thu hồi consent hoặc bật `strictOfflineMode` giữa chừng → response cũ bị hủy bỏ (`GEMINI_SESSION_STALE_OR_REVOKED`).
- **AI-016 / AI-018 / AI-023:** Che PII bắt buộc, cô lập dữ liệu người dùng trong `<user_utterance_data>`, chặn prompt injection, khóa 0 direct Firestore mutation từ AI (`v2_w5_financial_ai_governance_test.dart`, `v3273_rem_calendar_gemini_appcheck_test.dart`).

## 4. Hạng mục `BLOCKED_EXTERNAL` (Không gian lận điểm)

- **AI-001 / AI-003 / AI-005 (ASR Offline thật & Corpus âm thanh 3 miền):** Chưa tích hợp runtime native (`sherpa-onnx` vs `vosk` đang chờ Owner duyệt `approved_asr_engine` trong `owner_approvals.json`) và chưa có tập âm thanh Bắc/Trung/Nam có đồng thuận trên thiết bị thật. Toàn bộ UI & `web/privacy-policy.html` đã sửa trung thực **không quảng bá ASR offline trong `v3.27.x`**.
