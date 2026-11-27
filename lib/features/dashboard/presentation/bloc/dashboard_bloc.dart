import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../../domain/entities/dashboard_entities.dart';
import '../../domain/repositories/dashboard_repository.dart';

sealed class DashboardEvent extends Equatable {
  const DashboardEvent();

  @override
  List<Object?> get props => [];
}

final class DashboardWatchStarted extends DashboardEvent {
  final String userId;
  final String? familyId;
  final bool includeArchivedWallets;

  const DashboardWatchStarted({
    required this.userId,
    this.familyId,
    this.includeArchivedWallets = false,
  });

  @override
  List<Object?> get props => [userId, familyId, includeArchivedWallets];
}

final class DashboardSessionCleared extends DashboardEvent {
  const DashboardSessionCleared();
}

final class DashboardState extends Equatable {
  final bool isLoading;
  final String? activeUserId;
  final bool includeArchivedWallets;
  final TodayDashboardEntity data;
  final Failure? failure;

  const DashboardState({
    this.isLoading = false,
    this.activeUserId,
    this.includeArchivedWallets = false,
    this.data = TodayDashboardEntity.empty,
    this.failure,
  });

  DashboardState copyWith({
    bool? isLoading,
    String? activeUserId,
    bool clearActiveUserId = false,
    bool? includeArchivedWallets,
    TodayDashboardEntity? data,
    Failure? failure,
    bool clearFailure = false,
  }) {
    return DashboardState(
      isLoading: isLoading ?? this.isLoading,
      activeUserId: clearActiveUserId
          ? null
          : (activeUserId ?? this.activeUserId),
      includeArchivedWallets:
          includeArchivedWallets ?? this.includeArchivedWallets,
      data: data ?? this.data,
      failure: clearFailure ? null : (failure ?? this.failure),
    );
  }

  @override
  List<Object?> get props => [
    isLoading,
    activeUserId,
    includeArchivedWallets,
    data,
    failure,
  ];
}

class DashboardBloc extends Bloc<DashboardEvent, DashboardState> {
  final DashboardRepository _repository;

  DashboardBloc({required DashboardRepository repository})
    : _repository = repository,
      super(const DashboardState()) {
    on<DashboardWatchStarted>(_onWatchStarted, transformer: restartable());
    on<DashboardSessionCleared>(_onSessionCleared);
  }

  void _onSessionCleared(
    DashboardSessionCleared event,
    Emitter<DashboardState> emit,
  ) {
    emit(const DashboardState());
  }

  Future<void> _onWatchStarted(
    DashboardWatchStarted event,
    Emitter<DashboardState> emit,
  ) async {
    final userChanged =
        state.activeUserId != null && state.activeUserId != event.userId;
    emit(
      state.copyWith(
        isLoading: true,
        activeUserId: event.userId,
        includeArchivedWallets: event.includeArchivedWallets,
        data: userChanged ? TodayDashboardEntity.empty : state.data,
        clearFailure: true,
      ),
    );
    await emit.forEach<Result<TodayDashboardEntity>>(
      _repository.watchTodayDashboard(
        userId: event.userId,
        familyId: event.familyId,
        includeArchivedWallets: event.includeArchivedWallets,
      ),
      onData: (res) => res.fold(
        (f) => state.copyWith(isLoading: false, failure: f),
        (d) => state.copyWith(isLoading: false, data: d, clearFailure: true),
      ),
    );
  }
}
