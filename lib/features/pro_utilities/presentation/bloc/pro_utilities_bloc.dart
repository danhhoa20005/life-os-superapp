import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/error/failure.dart';
import '../../domain/entities/pro_utilities_entities.dart';
import '../../domain/repositories/pro_utilities_repository.dart';

sealed class ProUtilitiesEvent extends Equatable {
  const ProUtilitiesEvent();

  @override
  List<Object?> get props => [];
}

final class ProUtilitiesWatchStarted extends ProUtilitiesEvent {
  final String userId;
  const ProUtilitiesWatchStarted(this.userId);

  @override
  List<Object?> get props => [userId];
}

final class SubscriptionOrWarrantyAdded extends ProUtilitiesEvent {
  final String userId;
  final String title;
  final String providerOrStore;
  final SubscriptionCycle cycle;
  final int amountMinor;
  final DateTime nextBillingOrExpiryDate;
  final String serialOrNote;
  final SubscriptionStatus status;
  final bool autoRenew;
  final bool isChargeConfirmed;

  const SubscriptionOrWarrantyAdded({
    required this.userId,
    required this.title,
    required this.providerOrStore,
    required this.cycle,
    required this.amountMinor,
    required this.nextBillingOrExpiryDate,
    this.serialOrNote = '',
    this.status = SubscriptionStatus.active,
    this.autoRenew = true,
    this.isChargeConfirmed = false,
  });

  @override
  List<Object?> get props => [
    userId,
    title,
    providerOrStore,
    cycle,
    amountMinor,
    nextBillingOrExpiryDate,
    serialOrNote,
    status,
    autoRenew,
    isChargeConfirmed,
  ];
}

final class SubscriptionOrWarrantySaved extends ProUtilitiesEvent {
  final String userId;
  final String? itemId;
  final String title;
  final String providerOrStore;
  final SubscriptionCycle cycle;
  final int amountMinor;
  final DateTime nextBillingOrExpiryDate;
  final String serialOrNote;
  final SubscriptionStatus status;
  final bool autoRenew;
  final bool isChargeConfirmed;

  const SubscriptionOrWarrantySaved({
    required this.userId,
    this.itemId,
    required this.title,
    required this.providerOrStore,
    required this.cycle,
    required this.amountMinor,
    required this.nextBillingOrExpiryDate,
    this.serialOrNote = '',
    this.status = SubscriptionStatus.active,
    this.autoRenew = true,
    this.isChargeConfirmed = false,
  });

  @override
  List<Object?> get props => [
    userId,
    itemId,
    title,
    providerOrStore,
    cycle,
    amountMinor,
    nextBillingOrExpiryDate,
    serialOrNote,
    status,
    autoRenew,
    isChargeConfirmed,
  ];
}

final class SubscriptionOrWarrantyDeleted extends ProUtilitiesEvent {
  final String userId;
  final String itemId;

  const SubscriptionOrWarrantyDeleted({
    required this.userId,
    required this.itemId,
  });

  @override
  List<Object?> get props => [userId, itemId];
}

final class HabitAdded extends ProUtilitiesEvent {
  final String userId;
  final String title;
  final String categoryTag;

  const HabitAdded({
    required this.userId,
    required this.title,
    required this.categoryTag,
  });

  @override
  List<Object?> get props => [userId, title, categoryTag];
}

final class HabitUpdated extends ProUtilitiesEvent {
  final String userId;
  final String habitId;
  final String title;
  final String categoryTag;

  const HabitUpdated({
    required this.userId,
    required this.habitId,
    required this.title,
    required this.categoryTag,
  });

  @override
  List<Object?> get props => [userId, habitId, title, categoryTag];
}

final class HabitDeleted extends ProUtilitiesEvent {
  final String userId;
  final String habitId;

  const HabitDeleted({required this.userId, required this.habitId});

  @override
  List<Object?> get props => [userId, habitId];
}

final class HabitToggledToday extends ProUtilitiesEvent {
  final String userId;
  final LifeHabitEntity habit;

  const HabitToggledToday({required this.userId, required this.habit});

  @override
  List<Object?> get props => [userId, habit];
}

final class HabitCheckInRequested extends ProUtilitiesEvent {
  final String userId;
  final String habitId;
  final DateTime? date;

  const HabitCheckInRequested({
    required this.userId,
    required this.habitId,
    this.date,
  });

  @override
  List<Object?> get props => [userId, habitId, date];
}

final class HabitUndoCheckInRequested extends ProUtilitiesEvent {
  final String userId;
  final String habitId;
  final DateTime? date;

  const HabitUndoCheckInRequested({
    required this.userId,
    required this.habitId,
    this.date,
  });

  @override
  List<Object?> get props => [userId, habitId, date];
}

final class WellnessMetricsIncremented extends ProUtilitiesEvent {
  final String userId;
  final int addWaterMl;
  final int addFocusMinutes;
  final int addPomodoros;

  const WellnessMetricsIncremented({
    required this.userId,
    this.addWaterMl = 0,
    this.addFocusMinutes = 0,
    this.addPomodoros = 0,
  });

  @override
  List<Object?> get props => [
    userId,
    addWaterMl,
    addFocusMinutes,
    addPomodoros,
  ];
}

final class GiftLedgerEntrySubmitted extends ProUtilitiesEvent {
  final String userId;
  final String personId;
  final String contactName;
  final String relationshipGroup;
  final GiftDirection direction;
  final GiftOccasion occasion;
  final int amountMinor;
  final DateTime? eventDate;
  final String note;
  final bool isPrivate;

  const GiftLedgerEntrySubmitted({
    required this.userId,
    this.personId = '',
    required this.contactName,
    required this.relationshipGroup,
    required this.direction,
    required this.occasion,
    required this.amountMinor,
    this.eventDate,
    this.note = '',
    this.isPrivate = true,
  });

  @override
  List<Object?> get props => [
    userId,
    personId,
    contactName,
    relationshipGroup,
    direction,
    occasion,
    amountMinor,
    eventDate,
    note,
    isPrivate,
  ];
}

final class GiftLedgerEntryUpdated extends ProUtilitiesEvent {
  final String userId;
  final String entryId;
  final String personId;
  final String contactName;
  final String relationshipGroup;
  final GiftDirection direction;
  final GiftOccasion occasion;
  final int amountMinor;
  final DateTime eventDate;
  final String note;
  final bool isPrivate;

  const GiftLedgerEntryUpdated({
    required this.userId,
    required this.entryId,
    this.personId = '',
    required this.contactName,
    required this.relationshipGroup,
    required this.direction,
    required this.occasion,
    required this.amountMinor,
    required this.eventDate,
    this.note = '',
    this.isPrivate = true,
  });

  @override
  List<Object?> get props => [
    userId,
    entryId,
    personId,
    contactName,
    relationshipGroup,
    direction,
    occasion,
    amountMinor,
    eventDate,
    note,
    isPrivate,
  ];
}

final class GiftLedgerEntryDeleted extends ProUtilitiesEvent {
  final String userId;
  final String entryId;

  const GiftLedgerEntryDeleted({required this.userId, required this.entryId});

  @override
  List<Object?> get props => [userId, entryId];
}

final class PackingTemplateSeeded extends ProUtilitiesEvent {
  final String userId;
  final String tripName;
  final List<String> itemTitles;
  final bool isShared;
  final String? familyId;

  const PackingTemplateSeeded({
    required this.userId,
    required this.tripName,
    required this.itemTitles,
    this.isShared = false,
    this.familyId,
  });

  @override
  List<Object?> get props => [userId, tripName, itemTitles, isShared, familyId];
}

final class PackingItemAdded extends ProUtilitiesEvent {
  final String userId;
  final String tripName;
  final String title;
  final int quantity;
  final int estimatedCostMinor;
  final bool isShared;
  final String? familyId;

  const PackingItemAdded({
    required this.userId,
    required this.tripName,
    required this.title,
    this.quantity = 1,
    this.estimatedCostMinor = 0,
    this.isShared = false,
    this.familyId,
  });

  @override
  List<Object?> get props => [
    userId,
    tripName,
    title,
    quantity,
    estimatedCostMinor,
    isShared,
    familyId,
  ];
}

final class PackingItemDeleted extends ProUtilitiesEvent {
  final String userId;
  final String itemId;

  const PackingItemDeleted({required this.userId, required this.itemId});

  @override
  List<Object?> get props => [userId, itemId];
}

final class PackingItemToggled extends ProUtilitiesEvent {
  final String userId;
  final PackingChecklistItemEntity item;

  const PackingItemToggled({required this.userId, required this.item});

  @override
  List<Object?> get props => [userId, item];
}

final class ProUtilitiesState extends Equatable {
  final bool isLoading;
  final List<SubscriptionWarrantyEntity> subscriptionsAndWarranties;
  final List<LifeHabitEntity> habits;
  final DailyWellnessEntity todayWellness;
  final List<GiftLedgerEntryEntity> giftEntries;
  final List<PackingChecklistItemEntity> packingItems;
  final Failure? failure;
  final String? message;

  const ProUtilitiesState({
    this.isLoading = false,
    this.subscriptionsAndWarranties = const [],
    this.habits = const [],
    this.todayWellness = const DailyWellnessEntity(dateKey: ''),
    this.giftEntries = const [],
    this.packingItems = const [],
    this.failure,
    this.message,
  });

  List<SubscriptionWarrantyEntity> get subscriptionsOnly =>
      subscriptionsAndWarranties.where((e) => !e.isWarranty).toList();

  List<SubscriptionWarrantyEntity> get warrantiesOnly =>
      subscriptionsAndWarranties.where((e) => e.isWarranty).toList();

  int get totalMonthlySubBurnMinor =>
      subscriptionsOnly.fold<int>(0, (s, e) => s + e.monthlyEquivalentMinor);

  int get totalAnnualSubBurnMinor =>
      subscriptionsOnly.fold<int>(0, (s, e) => s + e.annualBurnMinor);

  int get totalGiftGaveMinor => giftEntries
      .where((g) => g.direction == GiftDirection.gave)
      .fold<int>(0, (s, g) => s + g.amountMinor);

  int get totalGiftReceivedMinor => giftEntries
      .where((g) => g.direction == GiftDirection.received)
      .fold<int>(0, (s, g) => s + g.amountMinor);

  ProUtilitiesState copyWith({
    bool? isLoading,
    List<SubscriptionWarrantyEntity>? subscriptionsAndWarranties,
    List<LifeHabitEntity>? habits,
    DailyWellnessEntity? todayWellness,
    List<GiftLedgerEntryEntity>? giftEntries,
    List<PackingChecklistItemEntity>? packingItems,
    Failure? failure,
    bool clearFailure = false,
    String? message,
    bool clearMessage = false,
  }) {
    return ProUtilitiesState(
      isLoading: isLoading ?? this.isLoading,
      subscriptionsAndWarranties:
          subscriptionsAndWarranties ?? this.subscriptionsAndWarranties,
      habits: habits ?? this.habits,
      todayWellness: todayWellness ?? this.todayWellness,
      giftEntries: giftEntries ?? this.giftEntries,
      packingItems: packingItems ?? this.packingItems,
      failure: clearFailure ? null : (failure ?? this.failure),
      message: clearMessage ? null : (message ?? this.message),
    );
  }

  @override
  List<Object?> get props => [
    isLoading,
    subscriptionsAndWarranties,
    habits,
    todayWellness,
    giftEntries,
    packingItems,
    failure,
    message,
  ];
}

class ProUtilitiesBloc extends Bloc<ProUtilitiesEvent, ProUtilitiesState> {
  final ProUtilitiesRepository _repository;
  String? _activeUserId;

  ProUtilitiesBloc({required ProUtilitiesRepository repository})
    : _repository = repository,
      super(const ProUtilitiesState()) {
    on<ProUtilitiesWatchStarted>(_onWatchStarted, transformer: restartable());
    on<SubscriptionOrWarrantyAdded>(_onSubAdded, transformer: droppable());
    on<SubscriptionOrWarrantySaved>(_onSubSaved, transformer: sequential());
    on<SubscriptionOrWarrantyDeleted>(_onSubDeleted, transformer: sequential());
    on<HabitAdded>(_onHabitAdded, transformer: droppable());
    on<HabitUpdated>(_onHabitUpdated, transformer: sequential());
    on<HabitDeleted>(_onHabitDeleted, transformer: sequential());
    on<HabitToggledToday>(_onHabitToggled, transformer: sequential());
    on<HabitCheckInRequested>(_onHabitCheckedIn, transformer: sequential());
    on<HabitUndoCheckInRequested>(_onHabitUndone, transformer: sequential());
    on<WellnessMetricsIncremented>(
      _onWellnessIncremented,
      transformer: sequential(),
    );
    on<GiftLedgerEntrySubmitted>(_onGiftSubmitted, transformer: droppable());
    on<GiftLedgerEntryUpdated>(_onGiftUpdated, transformer: sequential());
    on<GiftLedgerEntryDeleted>(_onGiftDeleted, transformer: sequential());
    on<PackingTemplateSeeded>(_onPackingSeeded, transformer: restartable());
    on<PackingItemAdded>(_onPackingItemAdded, transformer: sequential());
    on<PackingItemDeleted>(_onPackingItemDeleted, transformer: sequential());
    on<PackingItemToggled>(_onPackingToggled, transformer: sequential());
  }

  Future<void> _onWatchStarted(
    ProUtilitiesWatchStarted event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    final userSwitched = _activeUserId != null && _activeUserId != event.userId;
    _activeUserId = event.userId;
    if (userSwitched) {
      emit(const ProUtilitiesState(isLoading: true));
    } else {
      emit(
        state.copyWith(isLoading: true, clearFailure: true, clearMessage: true),
      );
    }
    await emit.forEach<ProUtilitiesSnapshot>(
      _repository.watchAll(userId: event.userId),
      onData: (snap) => state.copyWith(
        isLoading: false,
        subscriptionsAndWarranties: snap.subscriptionsAndWarranties,
        habits: snap.habits,
        todayWellness: snap.todayWellness,
        giftEntries: snap.giftEntries,
        packingItems: snap.packingItems,
        clearFailure: true,
      ),
      onError: (_, __) => state.copyWith(
        isLoading: false,
        failure: const UnexpectedFailure(
          message:
              'Không thể đồng bộ Tiện ích Pro lúc này. Vui lòng kiểm tra kết nối và thử lại.',
        ),
      ),
    );
  }

  Future<void> _onSubAdded(
    SubscriptionOrWarrantyAdded event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.addSubscriptionOrWarranty(
      userId: event.userId,
      title: event.title,
      providerOrStore: event.providerOrStore,
      cycle: event.cycle,
      amountMinor: event.amountMinor,
      nextBillingOrExpiryDate: event.nextBillingOrExpiryDate,
      serialOrNote: event.serialOrNote,
      status: event.status,
      autoRenew: event.autoRenew,
      isChargeConfirmed: event.isChargeConfirmed,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(message: 'Đã lưu "${event.title}" vào Radar theo dõi.'),
      ),
    );
  }

  Future<void> _onSubSaved(
    SubscriptionOrWarrantySaved event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.saveSubscriptionOrWarranty(
      userId: event.userId,
      itemId: event.itemId,
      title: event.title,
      providerOrStore: event.providerOrStore,
      cycle: event.cycle,
      amountMinor: event.amountMinor,
      nextBillingOrExpiryDate: event.nextBillingOrExpiryDate,
      serialOrNote: event.serialOrNote,
      status: event.status,
      autoRenew: event.autoRenew,
      isChargeConfirmed: event.isChargeConfirmed,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          message: event.itemId != null
              ? 'Đã cập nhật "${event.title}".'
              : 'Đã lưu "${event.title}" vào Radar theo dõi.',
        ),
      ),
    );
  }

  Future<void> _onSubDeleted(
    SubscriptionOrWarrantyDeleted event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    final res = await _repository.deleteSubscriptionOrWarranty(
      userId: event.userId,
      itemId: event.itemId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(message: 'Đã xóa mục khỏi danh sách.')),
    );
  }

  Future<void> _onHabitAdded(
    HabitAdded event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.addHabit(
      userId: event.userId,
      title: event.title,
      categoryTag: event.categoryTag,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) =>
          emit(state.copyWith(message: 'Đã thêm thói quen "${event.title}".')),
    );
  }

  Future<void> _onHabitUpdated(
    HabitUpdated event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.updateHabit(
      userId: event.userId,
      habitId: event.habitId,
      title: event.title,
      categoryTag: event.categoryTag,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(message: 'Đã cập nhật thói quen "${event.title}".'),
      ),
    );
  }

  Future<void> _onHabitDeleted(
    HabitDeleted event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.deleteHabit(
      userId: event.userId,
      habitId: event.habitId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(message: 'Đã xóa thói quen.')),
    );
  }

  Future<void> _onHabitToggled(
    HabitToggledToday event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    final res = await _repository.toggleHabitToday(
      userId: event.userId,
      habit: event.habit,
      date: DateTime.now(),
    );
    res.fold((f) => emit(state.copyWith(failure: f)), (_) {});
  }

  Future<void> _onHabitCheckedIn(
    HabitCheckInRequested event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    final res = await _repository.checkInHabit(
      userId: event.userId,
      habitId: event.habitId,
      date: event.date ?? DateTime.now(),
    );
    res.fold((f) => emit(state.copyWith(failure: f)), (_) {});
  }

  Future<void> _onHabitUndone(
    HabitUndoCheckInRequested event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    final res = await _repository.undoHabitCheckIn(
      userId: event.userId,
      habitId: event.habitId,
      date: event.date ?? DateTime.now(),
    );
    res.fold((f) => emit(state.copyWith(failure: f)), (_) {});
  }

  Future<void> _onWellnessIncremented(
    WellnessMetricsIncremented event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    final todayKey = LifeHabitEntity.formatDayKey(DateTime.now());
    final res = await _repository.updateDailyWellness(
      userId: event.userId,
      dateKey: todayKey,
      addWaterMl: event.addWaterMl,
      addFocusMinutes: event.addFocusMinutes,
      addPomodoros: event.addPomodoros,
    );
    res.fold((f) => emit(state.copyWith(failure: f)), (_) {});
  }

  Future<void> _onGiftSubmitted(
    GiftLedgerEntrySubmitted event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.addGiftEntry(
      userId: event.userId,
      personId: event.personId,
      contactName: event.contactName,
      relationshipGroup: event.relationshipGroup,
      direction: event.direction,
      occasion: event.occasion,
      amountMinor: event.amountMinor,
      eventDate: event.eventDate,
      note: event.note,
      isPrivate: event.isPrivate,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(message: 'Đã ghi sổ Hiếu Hỷ với ${event.contactName}.'),
      ),
    );
  }

  Future<void> _onGiftUpdated(
    GiftLedgerEntryUpdated event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.updateGiftEntry(
      userId: event.userId,
      entryId: event.entryId,
      personId: event.personId,
      contactName: event.contactName,
      relationshipGroup: event.relationshipGroup,
      direction: event.direction,
      occasion: event.occasion,
      amountMinor: event.amountMinor,
      eventDate: event.eventDate,
      note: event.note,
      isPrivate: event.isPrivate,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(
          message: 'Đã cập nhật sổ Hiếu Hỷ với ${event.contactName}.',
        ),
      ),
    );
  }

  Future<void> _onGiftDeleted(
    GiftLedgerEntryDeleted event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.deleteGiftEntry(
      userId: event.userId,
      entryId: event.entryId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(message: 'Đã xóa mục khỏi sổ Hiếu Hỷ.')),
    );
  }

  Future<void> _onPackingSeeded(
    PackingTemplateSeeded event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.seedPackingTemplate(
      userId: event.userId,
      tripName: event.tripName,
      itemTitles: event.itemTitles,
      isShared: event.isShared,
      familyId: event.familyId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(message: 'Đã nạp mẫu hành lý "${event.tripName}".'),
      ),
    );
  }

  Future<void> _onPackingItemAdded(
    PackingItemAdded event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.addPackingItem(
      userId: event.userId,
      tripName: event.tripName,
      title: event.title,
      quantity: event.quantity,
      estimatedCostMinor: event.estimatedCostMinor,
      isShared: event.isShared,
      familyId: event.familyId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(
        state.copyWith(message: 'Đã thêm "${event.title}" vào hành lý.'),
      ),
    );
  }

  Future<void> _onPackingItemDeleted(
    PackingItemDeleted event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.deletePackingItem(
      userId: event.userId,
      itemId: event.itemId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f)),
      (_) => emit(state.copyWith(message: 'Đã xóa vật dụng khỏi hành lý.')),
    );
  }

  Future<void> _onPackingToggled(
    PackingItemToggled event,
    Emitter<ProUtilitiesState> emit,
  ) async {
    final res = await _repository.togglePackingItem(
      userId: event.userId,
      item: event.item,
    );
    res.fold((f) => emit(state.copyWith(failure: f)), (_) {});
  }
}
