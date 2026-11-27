# Trạng thái ASR Offline Hiện tại & Kiến trúc Quyết định (`ADR` Lộ trình `v3.28.x`)

- **Phạm vi Master Spec v2:** `X08.01`, `X08.03`, `X08.04`, `M17.01`, `M17.03`, `M17.07`, `M17.08`
- **Nhánh / Baseline SHA:** `agy/v3.27.4-security-stabilization` (`860deac`)
- **Ngày kiểm toán:** 27/11/2026
- **Trạng thái cổng phê duyệt (`docs/upgrade_v2/state/owner_approvals.json`):** `"approved_asr_engine": ""` → **`M17.03` & `M17.07` GIỮ TRẠNG THÁI `BLOCKED`**

---

## 1. Tuyên bố Trạng thái Trung thực: CHƯA TÍCH HỢP ASR OFFLINE THẬT

> **[!WARNING] TRẠNG THÁI HIỆN TẠI: CHƯA TÍCH HỢP ASR OFFLINE THẬT**
>
> Bản dựng `v3.27.x` hiện hành **CHƯA** tích hợp bất kỳ thư viện suy luận nhận dạng giọng nói offline gốc nào (`sherpa-onnx`, `onnxruntime`, `libvosk`, `whisper.cpp`, hay `silero-vad` runtime).
> Bốn tệp ASR/VAD nằm trong `assets/models/` có dung lượng chỉ **~16 KB mỗi tệp** và là **placeholder giữ chỗ kỹ thuật**, **KHÔNG PHẢI** trọng số mạng nơ-ron hay mô hình âm học thật.

### 1.1. Bằng chứng kiểm tra trực tiếp 4 tệp Placeholder trong `assets/models/`

Kiểm tra trực tiếp bằng đọc byte nhị phân và tính `hashlib.sha256` trên worktree ngày 27/11/2026:

| Tên tệp (`assets/models/`) | Kích thước thật (Bytes) | SHA-256 thật | Header & Nội dung thực tế quan sát được | Trạng thái trong `LocalAsrModelCatalog` |
|---|---:|---|---|---|
| `sherpa_onnx_whisper_tiny_int8.bin` | `16596` | `000b145cde8e611b7c066a853e72ea0352a31ed3d44bdb7fcbe7acc8d158b148` | Magic `SHRPWHSP` + chuỗi `sherpa-onnx-whisper-tiny-int8\|1.0.0\|vi-VN\|int8_quantized` + luồng nén zlib ~16 KB | **Placeholder** (`runtimeIntegrated: false`, `verifiedInferenceCapable: false`) |
| `sherpa_onnx_zipformer_vi_30m_int8.bin` | `16600` | `c07d3406821b42370e4b9a9943bb02c926023e70ef68d80ce28f81fc2ff8129b` | Magic `SHRPZIPF` + chuỗi `sherpa-onnx-zipformer-vi-30m-int8\|1.0.0\|vi-VN\|int8_quantized` + luồng nén zlib ~16 KB | **Placeholder** (`runtimeIntegrated: false`, `verifiedInferenceCapable: false`) |
| `silero_vad_v5.onnx` | `16469` | `da1d6a6de7a2c8dd806ccdbfa964ce7e9566373f1e05440d8b02979bdf253c66` | Magic `ONNXVAD5` + chuỗi `silero-vad-v5\|5.0.0\|vi-VN\|int8_quantized` + luồng zlib ~16 KB (không phải đồ thị ONNX hợp lệ) | **Placeholder** (`runtimeIntegrated: false`, `verifiedInferenceCapable: false`) |
| `vosk_model_small_vn_0_4.bin` | `16590` | `174bb1767b429d113fa1145a39d6b4c7e072a5844e4cbe54ef7005ec50b94c44` | Magic `VOSKVN04` + chuỗi `vosk-model-small-vn-0.4\|0.4.0\|vi-VN\|int8_quantized` + luồng zlib ~16 KB (không phải gói Kaldi/Vosk thật) | **Placeholder** (`runtimeIntegrated: false`, `verifiedInferenceCapable: false`) |

### 1.2. Hàng rào Ngăn Khai báo Sai & Cam kết Không Quảng bá Giả

1. **Khóa trong mã nguồn (`lib/features/voice_assistant/`):**
   - `LocalAsrModelCatalog.defaults` (`voice_model_package.dart`) đặt tường minh `runtimeIntegrated: false` và `verifiedInferenceCapable: false` cho cả 4 gói trên.
   - `LocalAsrModelManager` (`local_asr_model_manager.dart`) trả trạng thái **`LocalAsrModelStatus.runtimeUnavailable`**, ném `LocalAsrRuntimeUnavailableException` nếu gọi tải/cài đặt và luôn trả `hasVerifiedInstalledAsrModel() == false`.
   - `LocalAsrModelCatalog.sherpaZipformerViNc` (`CC-BY-NC-ND-4.0`, `commercialAllowed: false`) bị chặn cứng qua `LocalAsrLicenseBlockedException` để bảo vệ tuân thủ giấy phép thương mại.
   - `VoiceDiagnosticsPage` (`voice_diagnostics_page.dart`) hiển thị trung thực: *"Các bộ chạy Vosk / Sherpa-ONNX / Silero VAD chưa được tích hợp bộ suy luận gốc trong bản dựng này."*
2. **Hành vi Strict Offline hiện tại (`EngineSelectionPolicy` & `LifeOsSpeechRecognizerHelper.kt`):**
   - Ở chế độ `VoiceRecognitionPreference.offlineStrict`, ứng dụng **chỉ** cho phép `Android On-Device SpeechRecognizer` khi thiết bị chạy Android API 31+ (`isOnDeviceRecognitionAvailable`) và gói tiếng Việt được xác minh thật trên API 33+ (`checkRecognitionSupport`); **tuyệt đối không** fallback im lặng sang `androidSpeech` / `systemDialog` có mạng. Nếu thiết bị thiếu gói offline OS, hệ thống báo `VoiceErrorKind.offlineModelMissing` và mở ô nhập văn bản thủ công.
3. **Cam kết Truyền thông & Google Play Store:**
   - **KHÔNG** quảng bá tính năng "Tích hợp sẵn mô hình Whisper / Zipformer / Vosk Offline" trên Google Play Store listing, changelog phát hành hay UI người dùng cho đến khi `M17.03` và `M17.07` được mở khóa, nghiệm thu benchmark 3 miền trên thiết bị vật lý và có chữ ký phê duyệt của Owner.

---

## 2. Architecture Decision Record (`ADR-AI-ASR-001`): Đánh giá Sherpa-ONNX vs Vosk cho Lộ trình `v3.28.x`

### 2.1. Bảng So sánh Kỹ thuật (Sherpa-ONNX vs Vosk Vietnamese)

| Tiêu chí đánh giá | Phương án A: **Sherpa-ONNX** (`Zipformer Vi INT8` + `Silero VAD v5` / `Whisper Tiny INT8`) | Phương án B: **Vosk Vietnamese** (`vosk-model-small-vn-0.4` / `vosk-model-vn`) | Ghi chú kiểm chứng |
|---|---|---|---|
| **Giấy phép Runtime (Runtime License)** | **Apache-2.0** (`k2-fsa/sherpa-onnx` + ONNX Runtime MIT) | **Apache-2.0** (`alphacep/vosk-api`, Kaldi Apache-2.0) | Cả hai runtime đều cho phép phân phối thương mại. |
| **Giấy phép Trọng số (Weights License)** | Phải kiểm tra **từng checkpoint riêng**: `Whisper` gốc là MIT; các checkpoint cộng đồng tiếng Việt (ví dụ một số gói Zipformer `vi-30M`) **có nguy cơ mang `CC-BY-NC-ND-4.0`** nếu không tự huấn luyện hoặc chọn bản phát hành Apache-2.0/MIT hợp lệ | `vosk-model-small-vn-0.4` được catalog ghi nhận **`Apache-2.0`**; vẫn phải đối chiếu tệp `LICENSE`/`README` bên trong gói phân phối chính thức trước khi host | Chặn cứng mọi trọng số `NC`/`ND` qua `commercialAllowed: false`. |
| **Kích thước Binary Native (`.so` cho ABI `arm64-v8a` + `armeabi-v7a`)** | `libsherpa-onnx-c-api.so` + `libonnxruntime.so` (ước tính khoảng **8–15 MB** tùy toán tử biên dịch tĩnh/rút gọn theo ABI) | `libvosk.so` + OpenBLAS + JNA `libjnidispatch.so` (ước tính khoảng **12–20 MB** nếu dùng AAR chuẩn) | Cần đo `strip` thực tế theo từng ABI khi build `M17.03`. |
| **Kích thước Trọng số (On-Demand Weights)** | Zipformer INT8 ~30–45 MB (streaming) hoặc Whisper Tiny INT8 ~40–75 MB (chunked) + Silero VAD v5 ~2 MB | `vosk-model-small-vn-0.4` ~32–45 MB nén (giải nén ~60+ MB trên đĩa) | Kích thước chính thức đo lại từ artifact tải thật khi ký ADR. |
| **Căn chỉnh 16 KB ELF Page-Size (Android API 35 / 36 — `targetSdk 36`)** | **Thuận lợi cao:** Có thể biên dịch trực tiếp từ CMake C API (`-Wl,-z,max-page-size=16384`) qua NDK `28.2.13676358` như `liblifeos_fasttext.so`, nối qua `dart:ffi` | **Rủi ro phụ thuộc bên thứ ba:** AAR `vosk-android` đóng gói sẵn JNA (`libjnidispatch.so`) và Kaldi `.so` có thể chưa căn chỉnh `2^14 = 16384`, đòi hỏi tự rebuild từ nguồn bằng NDK r28+ | Mọi `.so` mới bắt buộc vượt qua `zipalign -c -P 16` & `readelf -l` (`p_align >= 16384`). |
| **Khả năng Streaming & VAD** | **Zipformer:** Streaming từng chunk mượt + partial transcript; ghép tự nhiên với **Silero VAD v5** (ONNX). **Whisper:** Không streaming tự nhiên (cần VAD chunking) | **Vosk:** Streaming native qua Kaldi recognizer; VAD tích hợp sẵn mức cơ bản (dễ cắt sớm khi người Việt ngắt hơi giữa số tiền) | Zipformer + Silero VAD linh hoạt hơn cho ngữ cảnh đọc số tiền dài. |
| **Mục tiêu RAM & Độ trễ (`M17.07` Targets — CHƯA ĐO THẬT)** | Mục tiêu thiết kế: RSS đỉnh tiến trình ASR **≤ 180 MB** trên máy RAM 4 GB; P95 thời gian từ endpoint đến final transcript **≤ 2,5 giây**; RTF `< 0.5` | Mục tiêu thiết kế: RSS đỉnh **≤ 150 MB** (small model); P95 final **≤ 2,0 giây** | **Lưu ý:** Đây là *ngưỡng mục tiêu thiết kế*, **KHÔNG phải** số đo thực tế (`M17.07` = `BLOCKED`). |
| **Chiến lược phân phối không phình AAB gốc (`M17.08`)** | Tải **On-Demand** qua `LocalAsrModelManager` (chỉ tải khi user chọn chế độ Offline mở rộng + ưu tiên Wi-Fi); **xóa 4 tệp placeholder** khỏi `assets/models/` khi kích hoạt `M17.03` | Tải **On-Demand** qua `LocalAsrModelManager`; không nhúng trọng số ~40 MB vào AAB/APK gốc | Bảo toàn giới hạn AAB Play Store và kích thước tải cài đặt ban đầu. |

---

## 3. Đề xuất Kiến trúc ADR & Điều kiện Mở khóa (`BLOCKED` Chờ Owner Ký duyệt)

### 3.1. Phương án Kiến trúc Đề xuất cho `v3.28.x`

- **Đề xuất ưu tiên (Provisional Recommendation):** Chọn **Sherpa-ONNX (`sherpa-onnx` C API qua `dart:ffi` + `Silero VAD v5` ONNX + mô hình Streaming Zipformer Tiếng Việt INT8 có giấy phép thương mại xác minh Apache-2.0/MIT)** làm ứng viên số 1; giữ **Vosk (`vosk-model-small-vn-0.4`)** làm phương án dự phòng nếu trọng số Zipformer tiếng Việt không có checkpoint thương mại sạch (`Apache-2.0`/`MIT`) từ nguồn chính chủ.
- **Lý do kỹ thuật:**
  1. Tái sử dụng trực tiếp chuỗi công cụ CMake + NDK `28.2.13676358` + cờ `-Wl,-z,max-page-size=16384` đang vận hành ổn định cho `liblifeos_fasttext.so` (`android/app/src/main/cpp/CMakeLists.txt`), kiểm soát chủ động 100% yêu cầu **16 KB ELF page-size alignment** trên Android 15/16 (API 35/36).
  2. Tách biệt rạch ròi runtime engine (trong APK/AAB theo ABI) và trọng số mô hình (tải on-demand vào bộ nhớ ứng dụng qua `LocalAsrModelManager` với kiểm tra dung lượng trống, HTTP Range resume, xác thực `SHA-256`, chuyển đổi nguyên tử và rollback bản tốt gần nhất).
  3. Hỗ trợ Silero VAD chống gửi khoảng lặng dài và giữ streaming partial transcript chỉ để hiển thị (không ghi sổ cái từ partial).

### 3.2. Tiêu chí Mở khóa Bắt buộc (`Gate Checklist` cho `M17.03` & `M17.07`)

Hiện tại **`M17.03`** và **`M17.07`** đều giữ trạng thái **`BLOCKED`**. Chỉ được phép mở khóa sang triển khai `v3.28.x` khi thỏa mãn đồng thời **5 điều kiện** sau:

1. **Chữ ký phê duyệt của Owner trong `docs/upgrade_v2/state/owner_approvals.json`:**
   - Điền rõ `"approved_asr_engine"` (ví dụ `"sherpa-onnx-zipformer-vi-int8"` hoặc `"vosk-model-small-vn-0.4"`), kèm phê duyệt kênh lưu trữ/CDN HTTPS chính chủ để phân phối gói model on-demand.
2. **Xác minh Giấy phép Trọng số Thương mại (Zero `NC`/`ND`):**
   - Lưu bằng chứng tệp `LICENSE` của cả runtime lẫn trọng số cụ thể (xác nhận `Apache-2.0` / `MIT`, không dính `CC-BY-NC-ND-4.0` hoặc dữ liệu thu âm không có quyền thương mại).
3. **Dọn sạch Placeholder & Kiểm tra Kích thước / 16 KB ELF:**
   - Gỡ bỏ 4 tệp placeholder (~`66.255 bytes`) khỏi `assets/models/` và `pubspec.yaml`, chỉ dùng manifest tải on-demand có `SHA-256` thật.
   - Mọi thư viện `.so` mới thêm vào APK/AAB phải đạt `100%` kiểm tra `16 KB` page alignment (`readelf -l` / `zipalign -c -P 16`).
4. **Cung cấp Bộ kiểm thử Âm thanh 3 Miền Hợp lệ (`M17.07`):**
   - Corpus âm thanh tiếng Việt có consent & license hợp lệ, tách theo người nói (`speaker-disjoint`), phủ 3 vùng giọng **Bắc / Trung / Nam**, nhiều lứa tuổi, môi trường yên tĩnh & ồn nền (`50–65 dB`), chứa số tiền thực tế (`65k`, `1tr2`, `18 triệu rưỡi`, `2 củ`) và các ca nhiễu/phủ định.
5. **Nghiệm thu trên Thiết bị Android Vật lý ở Chế độ Máy bay (Airplane Mode):**
   - Đo thật WER/CER, tỷ lệ khớp chính xác số tiền (`amount exact match`), thời gian `first partial` / `final P50/P95`, đỉnh RAM, nhiệt độ, hao pin và bắt gói mạng chứng minh **0 byte audio/transcript thoát ra mạng** ở chế độ Strict Offline.
