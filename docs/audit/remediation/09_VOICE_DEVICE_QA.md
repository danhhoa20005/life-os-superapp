# 09 — Voice & Microphone Device QA Report (`VOICE-001` – `VOICE-010`)

- **Commit xác minh:** `dcac1f5` (`GATE-20261129-193745-FULL: PASS`)
- **Trạng thái Thiết bị Vật lý:** **`BLOCKED_PHYSICAL_QA`** *(chưa có điện thoại Android thật kết nối vào môi trường; mọi kiểm thử dưới đây là JVM/Flutter VM/Widget Test với mocked MethodChannel — không được coi thay thế cho Physical QA)*

## 1. Kết quả Kiểm định Tự động trên VM / Widget / Kotlin (`107+` Voice Tests PASS)

| ID | Yêu cầu | Kiểm chứng đã đạt tại `dcac1f5` | Trạng thái |
|---|---|---|---|
| **VOICE-001** | Một coordinator sở hữu mic + session ID | `VoiceSessionCoordinator` + `VoiceSessionCoordinatorNative.kt` + monotonic `generationToken` | VERIFIED (Unit/VM) |
| **VOICE-002** | FSM chặt & loại bỏ callback cũ | `VoiceSessionPhase` + `VoiceProcessingStage`, kiểm tra `generationToken` tại `_handleEnvelopeEvent` & sau quyền mic; stale callback bị hủy 100% | VERIFIED (Unit/VM) |
| **VOICE-003** | Giải phóng mic/focus/timer/buffer khi stop/cancel/dispose | `Pcm16RingBuffer` trần cứng `960 KB` (30 giây 16 kHz mono), xóa sạch buffer & hủy timer ở mọi nhánh terminal | VERIFIED (Unit/VM) |
| **VOICE-004** | Quyền mic bị từ chối / thu hồi giữa phiên | `onMicrophonePermissionRevoked` hủy phiên ngay, không lặp nag-loop (`kLifeOsPermissionCoordinatorMatrix` cooldown 24h) | VERIFIED (Unit/VM) |
| **VOICE-005** | Gián đoạn cuộc gọi, AudioFocus, TTS/Soundbox, Bluetooth | `LifeOsAudioFocusCoordinator.kt` đã kiểm toán tĩnh; kiểm thử thực tế thiết bị Bluetooth/cuộc gọi **`NOT_RUN`** | BLOCKED_PHYSICAL_QA |
| **VOICE-006** | Background / lock / đổi UID `A→B` / widget entry | `onAppLifecycleChanged`, `onActiveUserChanged` xóa sạch transcript & audio buffer; `LifeOsWidgetVoicePolicyTest.kt` (5×2 flavors PASS) | VERIFIED (Unit/VM) · Device `NOT_RUN` |
| **VOICE-007** | Rapid double-tap, duplicate partial/final, VAD | `bloc_concurrency` `sequential()`, Unicode boundary & canonical amount dedup (`35k` == `35 nghìn` == `35.000`), DC-offset + ZCR VAD | VERIFIED (Unit/VM) |
| **VOICE-008** | ASR không khả dụng & chống giả placeholder 16 KB | Chặn tuyệt đối 4 file placeholder 16 KB (`>= 1 MB` + magic header + SHA-256), fallback trung thực sang OS speech hoặc nhập tay | VERIFIED (Unit/VM) |
| **VOICE-009** | Không lưu audio/transcript trái consent | Cờ `allowPersistTranscript`, `0` lưu file audio ra đĩa, telemetry che PII | VERIFIED (Unit/VM) |
| **VOICE-010** | UX lỗi mic, Reduce Motion & nhập tay ngay | `VoiceLiveWaveform` tuân thủ `LifeOsMotionScope` + `LifeOsMotionPreferences`, `VoiceDiagnosticsPage` hiển thị 4 chế độ trung thực & nút xóa model | VERIFIED (Widget) |

## 2. Ma trận Kiểm thử Thiết bị Vật lý Cần Chạy Khi Mở Khóa (`BLOCKED_PHYSICAL_QA`)

1. Android RAM 3–4 GB (API 28–31) + mid-range (API 33–34) + Android 15/16 trang bộ nhớ 16 KB (API 35–36).
2. Kịch bản vật lý bắt buộc: cuộc gọi GSM/Zalo đến khi đang giữ mic, chuyển tai nghe Bluetooth SCO/A2DP, khóa màn hình khi đang ghi âm, bật Soundbox khi đọc biến động số dư, thu hồi quyền Micro trong Android Settings lúc ứng dụng ở nền.
