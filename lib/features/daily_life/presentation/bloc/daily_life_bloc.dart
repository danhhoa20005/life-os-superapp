import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../../core/error/failure.dart';
import '../../domain/entities/daily_life_entities.dart';
import '../../domain/repositories/daily_life_repository.dart';

sealed class DailyLifeEvent extends Equatable {
  const DailyLifeEvent();

  @override
  List<Object?> get props => [];
}

final class DailyLifeWatchStarted extends DailyLifeEvent {
  final String userId;
  const DailyLifeWatchStarted(this.userId);

  @override
  List<Object?> get props => [userId];
}

final class WaterIntakeLogged extends DailyLifeEvent {
  final String userId;
  final int deltaMl;
  final int? targetWaterMl;
  final String beverageLabel;
  final String? deleteEntryId;

  const WaterIntakeLogged({
    required this.userId,
    required this.deltaMl,
    this.targetWaterMl,
    this.beverageLabel = 'Nước lọc',
    this.deleteEntryId,
  });

  @override
  List<Object?> get props => [
    userId,
    deltaMl,
    targetWaterMl,
    beverageLabel,
    deleteEntryId,
  ];
}

final class HydrationReminderSettingsSaved extends DailyLifeEvent {
  final String userId;
  final bool reminderEnabled;
  final int intervalMinutes;
  final int startHour;
  final int startMinute;
  final int endHour;
  final int endMinute;
  final int targetWaterMl;
  final HydrationActivityLevel? activityLevel;
  final int? preferredCupMl;
  final bool clearSnooze;
  final String? customToastMessage;

  const HydrationReminderSettingsSaved({
    required this.userId,
    required this.reminderEnabled,
    required this.intervalMinutes,
    required this.startHour,
    this.startMinute = 0,
    required this.endHour,
    this.endMinute = 0,
    required this.targetWaterMl,
    this.activityLevel,
    this.preferredCupMl,
    this.clearSnooze = false,
    this.customToastMessage,
  });

  @override
  List<Object?> get props => [
    userId,
    reminderEnabled,
    intervalMinutes,
    startHour,
    startMinute,
    endHour,
    endMinute,
    targetWaterMl,
    activityLevel,
    preferredCupMl,
    clearSnooze,
    customToastMessage,
  ];
}

final class WaterReminderSnoozed extends DailyLifeEvent {
  final String userId;
  final int minutes;

  const WaterReminderSnoozed({required this.userId, this.minutes = 15});

  @override
  List<Object?> get props => [userId, minutes];
}

final class BackgroundHealthActionsSynced extends DailyLifeEvent {
  final String userId;
  const BackgroundHealthActionsSynced({required this.userId});

  @override
  List<Object?> get props => [userId];
}

final class WaterTestNotificationRequested extends DailyLifeEvent {
  final int delaySeconds;
  const WaterTestNotificationRequested({this.delaySeconds = 0});

  @override
  List<Object?> get props => [delaySeconds];
}

final class GroceryItemAdded extends DailyLifeEvent {
  final String userId;
  final String name;
  final String quantityLabel;
  final double? quantity;
  final GroceryAisle aisle;
  final int estimatedMinor;
  final bool isShared;
  final String? familyId;
  final bool inFridgeStorage;
  final DateTime? expiryDate;

  const GroceryItemAdded({
    required this.userId,
    required this.name,
    required this.quantityLabel,
    this.quantity,
    required this.aisle,
    required this.estimatedMinor,
    this.isShared = false,
    this.familyId,
    this.inFridgeStorage = false,
    this.expiryDate,
  });

  @override
  List<Object?> get props => [
    userId,
    name,
    quantityLabel,
    quantity,
    aisle,
    estimatedMinor,
    isShared,
    familyId,
    inFridgeStorage,
    expiryDate,
  ];
}

final class MealComboAppliedToGroceries extends DailyLifeEvent {
  final String userId;
  final MealComboPreset combo;

  const MealComboAppliedToGroceries({
    required this.userId,
    required this.combo,
  });

  @override
  List<Object?> get props => [userId, combo];
}

final class GroceryItemBoughtToggled extends DailyLifeEvent {
  final String userId;
  final SmartGroceryItemEntity item;
  final bool? targetBought;

  const GroceryItemBoughtToggled({
    required this.userId,
    required this.item,
    this.targetBought,
  });

  @override
  List<Object?> get props => [userId, item, targetBought];
}

final class GroceryMovedToFridge extends DailyLifeEvent {
  final String userId;
  final SmartGroceryItemEntity item;
  final DateTime? expiryDate;

  const GroceryMovedToFridge({
    required this.userId,
    required this.item,
    this.expiryDate,
  });

  @override
  List<Object?> get props => [userId, item, expiryDate];
}

final class BoughtGroceriesCleared extends DailyLifeEvent {
  final String userId;
  final bool suppressSuccessBanner;
  const BoughtGroceriesCleared(
    this.userId, {
    this.suppressSuccessBanner = false,
  });

  @override
  List<Object?> get props => [userId, suppressSuccessBanner];
}

final class GroceryItemDeleted extends DailyLifeEvent {
  final String userId;
  final String itemId;

  const GroceryItemDeleted({required this.userId, required this.itemId});

  @override
  List<Object?> get props => [userId, itemId];
}

final class UtilityReadingSaved extends DailyLifeEvent {
  final String userId;
  final String monthKey;
  final int prevElectricKwh;
  final int currElectricKwh;
  final int prevWaterM3;
  final int currWaterM3;
  final bool useEvnTieredTariff;
  final int fixedServicesMinor;
  final int totalAmountMinor;
  final bool isPaid;
  final bool suppressSuccessBanner;
  final bool electricMeterResetConfirmed;
  final int? electricMeterCapacity;
  final bool waterMeterResetConfirmed;
  final int? waterMeterCapacity;

  const UtilityReadingSaved({
    required this.userId,
    required this.monthKey,
    required this.prevElectricKwh,
    required this.currElectricKwh,
    required this.prevWaterM3,
    required this.currWaterM3,
    required this.useEvnTieredTariff,
    required this.fixedServicesMinor,
    required this.totalAmountMinor,
    this.isPaid = false,
    this.suppressSuccessBanner = false,
    this.electricMeterResetConfirmed = false,
    this.electricMeterCapacity,
    this.waterMeterResetConfirmed = false,
    this.waterMeterCapacity,
  });

  @override
  List<Object?> get props => [
    userId,
    monthKey,
    prevElectricKwh,
    currElectricKwh,
    prevWaterM3,
    currWaterM3,
    useEvnTieredTariff,
    fixedServicesMinor,
    totalAmountMinor,
    isPaid,
    suppressSuccessBanner,
    electricMeterResetConfirmed,
    electricMeterCapacity,
    waterMeterResetConfirmed,
    waterMeterCapacity,
  ];
}

final class UtilityReadingMarkedPaid extends DailyLifeEvent {
  final String userId;
  final String readingId;

  const UtilityReadingMarkedPaid({
    required this.userId,
    required this.readingId,
  });

  @override
  List<Object?> get props => [userId, readingId];
}

final class HomeContractSaved extends DailyLifeEvent {
  final String userId;
  final String homeName;
  final int monthlyRentMinor;
  final int depositMinor;
  final int paymentDayOfMonth;
  final String currencyCode;
  final bool isCurrentPeriodPaid;
  final DateTime leaseEndDate;
  final String wifiCredentials;
  final String nextApplianceMaintenanceNote;

  const HomeContractSaved({
    required this.userId,
    required this.homeName,
    required this.monthlyRentMinor,
    required this.depositMinor,
    required this.paymentDayOfMonth,
    this.currencyCode = 'VND',
    this.isCurrentPeriodPaid = false,
    required this.leaseEndDate,
    required this.wifiCredentials,
    required this.nextApplianceMaintenanceNote,
  });

  @override
  List<Object?> get props => [
    userId,
    homeName,
    monthlyRentMinor,
    depositMinor,
    paymentDayOfMonth,
    currencyCode,
    isCurrentPeriodPaid,
    leaseEndDate,
    wifiCredentials,
    nextApplianceMaintenanceNote,
  ];
}

final class SmartNoteSaved extends DailyLifeEvent {
  final String userId;
  final String? existingId;
  final String title;
  final String content;
  final String categoryTag;
  final LifeMoodLevel? mood;
  final bool isPinned;

  const SmartNoteSaved({
    required this.userId,
    this.existingId,
    required this.title,
    required this.content,
    required this.categoryTag,
    this.mood,
    this.isPinned = false,
  });

  @override
  List<Object?> get props => [
    userId,
    existingId,
    title,
    content,
    categoryTag,
    mood,
    isPinned,
  ];
}

final class SmartNotePinToggled extends DailyLifeEvent {
  final String userId;
  final SmartLifeNoteEntity note;

  const SmartNotePinToggled({required this.userId, required this.note});

  @override
  List<Object?> get props => [userId, note];
}

final class SmartNoteDeleted extends DailyLifeEvent {
  final String userId;
  final String noteId;

  const SmartNoteDeleted({required this.userId, required this.noteId});

  @override
  List<Object?> get props => [userId, noteId];
}

class DailyLifeState extends Equatable {
  final bool isLoading;
  final String activeUserId;
  final DailyLifeSnapshot snapshot;
  final Failure? failure;
  final String? successBanner;

  const DailyLifeState({
    this.isLoading = true,
    this.activeUserId = '',
    this.snapshot = DailyLifeSnapshot.empty,
    this.failure,
    this.successBanner,
  });

  DailyLifeState copyWith({
    bool? isLoading,
    String? activeUserId,
    DailyLifeSnapshot? snapshot,
    Failure? failure,
    bool clearFailure = false,
    String? successBanner,
    bool clearSuccess = false,
  }) {
    return DailyLifeState(
      isLoading: isLoading ?? this.isLoading,
      activeUserId: activeUserId ?? this.activeUserId,
      snapshot: snapshot ?? this.snapshot,
      failure: clearFailure ? null : (failure ?? this.failure),
      successBanner: clearSuccess
          ? null
          : (successBanner ?? this.successBanner),
    );
  }

  @override
  List<Object?> get props => [
    isLoading,
    activeUserId,
    snapshot,
    failure,
    successBanner,
  ];
}

class DailyLifeBloc extends Bloc<DailyLifeEvent, DailyLifeState> {
  final DailyLifeRepository _repository;
  String? _activeUserId;

  DailyLifeBloc(this._repository) : super(const DailyLifeState()) {
    on<DailyLifeWatchStarted>(_onWatchStarted, transformer: restartable());
    on<WaterIntakeLogged>(_onWaterLogged, transformer: sequential());
    on<HydrationReminderSettingsSaved>(
      _onHydrationSettingsSaved,
      transformer: sequential(),
    );
    on<WaterReminderSnoozed>(_onWaterSnoozed, transformer: sequential());
    on<BackgroundHealthActionsSynced>(
      _onBackgroundHealthActionsSynced,
      transformer: sequential(),
    );
    on<WaterTestNotificationRequested>(
      _onWaterTestNotificationRequested,
      transformer: sequential(),
    );
    on<GroceryItemAdded>(_onGroceryAdded, transformer: sequential());
    on<MealComboAppliedToGroceries>(
      _onMealComboApplied,
      transformer: sequential(),
    );
    on<GroceryItemBoughtToggled>(
      _onGroceryBoughtToggled,
      transformer: sequential(),
    );
    on<GroceryMovedToFridge>(
      _onGroceryMovedToFridge,
      transformer: sequential(),
    );
    on<BoughtGroceriesCleared>(
      _onBoughtGroceriesCleared,
      transformer: sequential(),
    );
    on<GroceryItemDeleted>(_onGroceryDeleted, transformer: sequential());
    on<UtilityReadingSaved>(_onUtilityReadingSaved, transformer: sequential());
    on<UtilityReadingMarkedPaid>(
      _onUtilityMarkedPaid,
      transformer: sequential(),
    );
    on<HomeContractSaved>(_onHomeContractSaved, transformer: sequential());
    on<SmartNoteSaved>(_onNoteSaved, transformer: sequential());
    on<SmartNotePinToggled>(_onNotePinToggled, transformer: sequential());
    on<SmartNoteDeleted>(_onNoteDeleted, transformer: sequential());
  }

  static final DateFormat _dayKeyFmt = DateFormat('yyyy-MM-dd');

  static String todayDayKey() => _dayKeyFmt.format(DateTime.now());

  Future<void> _onWatchStarted(
    DailyLifeWatchStarted event,
    Emitter<DailyLifeState> emit,
  ) async {
    final userSwitched = _activeUserId != null && _activeUserId != event.userId;
    _activeUserId = event.userId;
    if (userSwitched) {
      emit(
        DailyLifeState(
          isLoading: true,
          activeUserId: event.userId,
          snapshot: DailyLifeSnapshot.empty,
        ),
      );
    } else {
      emit(
        state.copyWith(
          isLoading: true,
          activeUserId: event.userId,
          clearFailure: true,
        ),
      );
    }
    await emit.forEach<DailyLifeSnapshot>(
      _repository.watchAll(userId: event.userId),
      onData: (data) => state.copyWith(
        isLoading: false,
        activeUserId: event.userId,
        snapshot: data,
        clearFailure: true,
        clearSuccess: true,
      ),
      onError: (_, __) => state.copyWith(
        isLoading: false,
        failure: const UnexpectedFailure(
          message:
              'Không thể tải dữ liệu sinh hoạt lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      ),
    );
  }

  Future<void> _onWaterLogged(
    WaterIntakeLogged e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.logWaterIntake(
      userId: e.userId,
      deltaMl: e.deltaMl,
      targetWaterMl: e.targetWaterMl,
      beverageLabel: e.beverageLabel,
      deleteEntryId: e.deleteEntryId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner: e.deleteEntryId != null
              ? '✓ Đã xóa mục ghi nước trong ngày.'
              : (e.deltaMl > 0
                    ? '✓ Đã ghi nhận +${e.deltaMl} ml (${e.beverageLabel}).'
                    : '✓ Đã hoàn tác lần ghi nước gần nhất.'),
        ),
      ),
    );
  }

  Future<void> _onHydrationSettingsSaved(
    HydrationReminderSettingsSaved e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.saveHydrationReminderSettings(
      userId: e.userId,
      reminderEnabled: e.reminderEnabled,
      intervalMinutes: e.intervalMinutes,
      startHour: e.startHour,
      startMinute: e.startMinute,
      endHour: e.endHour,
      endMinute: e.endMinute,
      targetWaterMl: e.targetWaterMl,
      activityLevel: e.activityLevel,
      preferredCupMl: e.preferredCupMl,
      clearSnooze: e.clearSnooze,
    );
    final startFmt =
        '${e.startHour.toString().padLeft(2, "0")}:${e.startMinute.toString().padLeft(2, "0")}';
    final endFmt =
        '${e.endHour.toString().padLeft(2, "0")}:${e.endMinute.toString().padLeft(2, "0")}';
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner:
              e.customToastMessage ??
              (e.reminderEnabled
                  ? '✓ Đã lưu nhắc nước mỗi ${e.intervalMinutes}p ($startFmt – $endFmt) · Mục tiêu ${e.targetWaterMl} ml.'
                  : '✓ Đã cập nhật mục tiêu ${e.targetWaterMl} ml/ngày.'),
        ),
      ),
    );
  }

  Future<void> _onWaterSnoozed(
    WaterReminderSnoozed e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.snoozeHydrationReminder(
      userId: e.userId,
      status: state.snapshot.hydration,
      minutes: e.minutes,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner:
              '✓ Đã hoãn chuông nhắc uống nước sang ${e.minutes} phút nữa.',
        ),
      ),
    );
  }

  Future<void> _onBackgroundHealthActionsSynced(
    BackgroundHealthActionsSynced e,
    Emitter<DailyLifeState> emit,
  ) async {
    if (e.userId.trim().isEmpty) return;
    final res = await _repository.syncQueuedBackgroundHealthActions(
      userId: e.userId,
    );
    res.fold((f) => emit(state.copyWith(failure: f)), (count) {
      if (count > 0) {
        emit(
          state.copyWith(
            clearFailure: true,
            successBanner:
                '✓ Đã đồng bộ $count thao tác ghi nhận từ thông báo ngoài màn hình.',
          ),
        );
      }
    });
  }

  Future<void> _onWaterTestNotificationRequested(
    WaterTestNotificationRequested e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.sendTestHydrationNotification(
      status: state.snapshot.hydration,
      delaySeconds: e.delaySeconds,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (ok) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner: !ok
              ? '⚠ Chưa bật quyền Thông báo — hãy cấp quyền để hiện ngoài màn hình.'
              : (e.delaySeconds > 0
                    ? '✓ Đã hẹn sau ${e.delaySeconds} giây — hãy khóa màn hình hoặc ra màn hình chính!'
                    : '✓ Đã gửi thông báo nhắc nước ra thanh trạng thái hệ thống!'),
        ),
      ),
    );
  }

  Future<void> _onGroceryAdded(
    GroceryItemAdded e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.addGroceryItem(
      userId: e.userId,
      name: e.name,
      quantityLabel: e.quantityLabel,
      quantity: e.quantity,
      aisle: e.aisle,
      estimatedMinor: e.estimatedMinor,
      isShared: e.isShared,
      familyId: e.familyId,
      inFridgeStorage: e.inFridgeStorage,
      expiryDate: e.expiryDate,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner: e.inFridgeStorage
              ? '✓ Đã cất "${e.name}" vào Tủ lạnh theo dõi hạn dùng.'
              : '✓ Đã thêm "${e.name}" vào Giỏ đi chợ.',
        ),
      ),
    );
  }

  Future<void> _onMealComboApplied(
    MealComboAppliedToGroceries e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.seedMealComboIngredients(
      userId: e.userId,
      combo: e.combo,
      dayKey: todayDayKey(),
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner:
              '✓ Đã áp dụng "${e.combo.title}" & đẩy ${e.combo.ingredients.length} nguyên liệu sang Giỏ đi chợ!',
        ),
      ),
    );
  }

  Future<void> _onGroceryBoughtToggled(
    GroceryItemBoughtToggled e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.toggleGroceryBought(
      userId: e.userId,
      item: e.item,
      targetBought: e.targetBought,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(clearFailure: true)),
    );
  }

  Future<void> _onGroceryMovedToFridge(
    GroceryMovedToFridge e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.moveGroceryToFridge(
      userId: e.userId,
      item: e.item,
      expiryDate: e.expiryDate,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner:
              '✓ Đã cất "${e.item.name}" vào Tủ lạnh theo dõi hạn dùng.',
        ),
      ),
    );
  }

  Future<void> _onBoughtGroceriesCleared(
    BoughtGroceriesCleared e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.clearBoughtGroceries(userId: e.userId);
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner: e.suppressSuccessBanner
              ? null
              : '✓ Đã chốt Giỏ chợ & dọn danh sách các món đã mua.',
        ),
      ),
    );
  }

  Future<void> _onGroceryDeleted(
    GroceryItemDeleted e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.deleteGroceryItem(
      userId: e.userId,
      itemId: e.itemId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(clearFailure: true)),
    );
  }

  Future<void> _onUtilityReadingSaved(
    UtilityReadingSaved e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.saveUtilityReading(
      userId: e.userId,
      monthKey: e.monthKey,
      prevElectricKwh: e.prevElectricKwh,
      currElectricKwh: e.currElectricKwh,
      prevWaterM3: e.prevWaterM3,
      currWaterM3: e.currWaterM3,
      useEvnTieredTariff: e.useEvnTieredTariff,
      fixedServicesMinor: e.fixedServicesMinor,
      totalAmountMinor: e.totalAmountMinor,
      isPaid: e.isPaid,
      electricMeterResetConfirmed: e.electricMeterResetConfirmed,
      electricMeterCapacity: e.electricMeterCapacity,
      waterMeterResetConfirmed: e.waterMeterResetConfirmed,
      waterMeterCapacity: e.waterMeterCapacity,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner: e.suppressSuccessBanner
              ? null
              : (e.isPaid
                    ? '✓ Đã lưu & đánh dấu đã thanh toán kỳ ${e.monthKey}.'
                    : '✓ Đã lưu sổ chỉ số Điện & Nước kỳ ${e.monthKey}.'),
        ),
      ),
    );
  }

  Future<void> _onUtilityMarkedPaid(
    UtilityReadingMarkedPaid e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.markUtilityReadingPaid(
      userId: e.userId,
      readingId: e.readingId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(clearFailure: true)),
    );
  }

  Future<void> _onHomeContractSaved(
    HomeContractSaved e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.saveHomeContract(
      userId: e.userId,
      homeName: e.homeName,
      monthlyRentMinor: e.monthlyRentMinor,
      depositMinor: e.depositMinor,
      paymentDayOfMonth: e.paymentDayOfMonth,
      currencyCode: e.currencyCode,
      isCurrentPeriodPaid: e.isCurrentPeriodPaid,
      leaseEndDate: e.leaseEndDate,
      wifiCredentials: e.wifiCredentials,
      nextApplianceMaintenanceNote: e.nextApplianceMaintenanceNote,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner: '✓ Đã lưu sổ Hợp đồng Nhà & Lịch bảo trì thiết bị.',
        ),
      ),
    );
  }

  Future<void> _onNoteSaved(
    SmartNoteSaved e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.addOrUpdateNote(
      userId: e.userId,
      existingId: e.existingId,
      title: e.title,
      content: e.content,
      categoryTag: e.categoryTag,
      mood: e.mood,
      isPinned: e.isPinned,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          clearFailure: true,
          successBanner: '✓ Đã lưu "${e.title}" vào Sổ tay LifeOS.',
        ),
      ),
    );
  }

  Future<void> _onNotePinToggled(
    SmartNotePinToggled e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.toggleNotePinned(
      userId: e.userId,
      note: e.note,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(clearFailure: true)),
    );
  }

  Future<void> _onNoteDeleted(
    SmartNoteDeleted e,
    Emitter<DailyLifeState> emit,
  ) async {
    final res = await _repository.deleteNote(
      userId: e.userId,
      noteId: e.noteId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(clearFailure: true)),
    );
  }
}
