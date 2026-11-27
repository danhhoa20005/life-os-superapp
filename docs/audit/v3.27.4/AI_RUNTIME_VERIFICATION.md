# LIFE OS — AI & VOICE RUNTIME VERIFICATION REPORT (v3.27.4)

- **Ngày kiểm chứng:** 27/11/2026
- **Baseline:** `v3.27.3+48` -> nhánh `agy/v3.27.4-security-stabilization`
- **Nguyên tắc trung thực:** Phân định rạch ròi giữa (A) mô hình NLP FastText INT8 đã huấn luyện thật, (B) 4 tệp placeholder 16 KB chưa tích hợp runtime ASR offline, và (C) nhận dạng giọng nói trên máy của Android 13+ / Gemini đám mây tùy chọn. **Không bao giờ tuyên bố tệp placeholder 16 KB là mô hình nhận dạng giọng nói offline thật.**

---

## 1. Kiểm kê tệp mô hình thực tế trong `assets/models/` (Đo trực tiếp trên đĩa)

| Tệp tài nguyên | Dung lượng thực (bytes) | Phân loại trung thực | Runtime hiện có | Trạng thái trong ứng dụng |
|---|---:|---|---|---|
| `assets/models/vn_financial_fasttext_v1.ftq` | `1,007,991` (~984 KB) | **Mô hình FastText INT8 thật** (phân loại chi tiêu tiếng Việt) | C++17 NDK FFI + fallback Pure Dart | **Đang hoạt động & đã kiểm thử** |
| `assets/models/vn_financial_fasttext_v1_meta.json` | `2,015` | Siêu dữ liệu ngưỡng & nhãn | Đọc trực tiếp | **Đang hoạt động** |
| `assets/models/vn_money_split_fasttext_v1.ftq` | `418,817` (~409 KB) | **Mô hình FastText INT8 thật** (phân tách ý định chia tiền) | Pure Dart / FFI | **Đang hoạt động & đã kiểm thử** |
| `assets/models/vn_money_split_fasttext_v1_meta.json` | `1,700` | Siêu dữ liệu ngưỡng & nhãn | Đọc trực tiếp | **Đang hoạt động** |
| `assets/models/vosk_model_small_vn_0_4.bin` | `16,590` (~16.2 KB) | **PLACEHOLDER (Không phải trọng số âm học thật)** | **CHƯA TÍCH HỢP JNI/C++** | **Vô hiệu hóa trung thực (`runtimeUnavailable`)** |
| `assets/models/sherpa_onnx_zipformer_vi_30m_int8.bin` | `16,600` (~16.2 KB) | **PLACEHOLDER (Không phải trọng số âm học thật)** | **CHƯA TÍCH HỢP JNI/C++** | **Vô hiệu hóa trung thực (`runtimeUnavailable`)** |
| `assets/models/sherpa_onnx_whisper_tiny_int8.bin` | `16,596` (~16.2 KB) | **PLACEHOLDER (Không phải trọng số âm học thật)** | **CHƯA TÍCH HỢP JNI/C++** | **Vô hiệu hóa trung thực (`runtimeUnavailable`)** |
| `assets/models/silero_vad_v5.onnx` | `16,469` (~16.1 KB) | **PLACEHOLDER (Không phải mô hình VAD thật)** | **CHƯA TÍCH HỢP JNI/C++** | **Vô hiệu hóa trung thực (`runtimeUnavailable`)** |

---

## 2. Xác minh cơ chế an toàn & trung thực AI

1. **Ngăn tự động ghi sổ cái từ AI:** Mọi trích xuất giọng nói / NLP đều tạo bản nháp (`aiDraft` / preview xác nhận) bắt buộc người dùng kiểm tra và xác nhận thủ công trước khi ghi vào `transactions` / `wallets`.
2. **Bảo vệ quyền riêng tư Cloud AI (`PRIV-01`):** `GeminiRemoteDataSource` yêu cầu `cloudAiConsentGranted == true` tường minh, tách nhãn thói quen cá nhân nhạy cảm và che thông tin cá nhân khi `maskSensitiveInfo == true`.
3. **Trung thực về Offline ASR (`AI-01` -> `AI-02`):**
   - `LocalAsrModelSpec` gắn `runtimeIntegrated: false, verifiedInferenceCapable: false` cho cả 4 gói placeholder.
   - `LocalAsrModelManager.hasVerifiedInstalledAsrModel()` trả về `false` và không giải nén/báo "Đã cài đặt" đối với tệp placeholder.
   - Chế độ `offline_strict` chỉ gọi `SpeechRecognizer.createOnDeviceSpeechRecognizer` khi Android 13+ xác nhận gói ngôn ngữ `vi-VN` trên máy sẵn sàng; nếu không, ứng dụng thông báo trung thực và chuyển sang nhập tay (không âm thầm gửi âm thanh lên đám mây).

---

## 3. Hạng mục mở cho mốc tiếp theo (`AI-02` — Mục tiêu `v3.28.x`)
Để kích hoạt ASR offline nhúng thật sự (thay cho placeholder 16 KB), cần hoàn tất toàn bộ các điều kiện sau (hiện đang ở trạng thái **`BLOCKED / FUTURE MILESTONE`**):
1. Tích hợp thư viện native thật (`sherpa-onnx` hoặc `vosk-android`) biên dịch đạt chuẩn căn chỉnh **16 KB page size** cho `arm64-v8a` & `armeabi-v7a`.
2. Cơ chế tải theo yêu cầu (Play Asset Delivery hoặc CDN có xác thực SHA-256 + kiểm tra giấy phép thượng nguồn từng model) thay vì nhồi tệp nhị phân lớn vào APK cơ bản.
3. Đo kiểm thực tế trên thiết bị Android thật trong chế độ Máy bay (Airplane Mode): WER/CER giọng 3 miền Bắc–Trung–Nam, tỷ lệ khớp chính xác số tiền VND, độ trễ cold-start, RAM đỉnh và tiêu hao pin.
