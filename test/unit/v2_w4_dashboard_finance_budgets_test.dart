import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/app/theme/app_theme.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/error/failure.dart';
import 'package:life_os/core/utils/user_behavior_prefs.dart';
import 'package:life_os/features/authentication/data/datasources/firebase_auth_remote_datasource.dart';
import 'package:life_os/features/authentication/data/repositories/auth_repository_impl.dart';
import 'package:life_os/features/authentication/domain/entities/auth_session_fsm.dart';
import 'package:life_os/features/authentication/domain/entities/user_entity.dart';
import 'package:life_os/features/authentication/domain/repositories/auth_repository.dart';
import 'package:life_os/features/authentication/domain/usecases/auth_usecases.dart';
import 'package:life_os/features/authentication/presentation/bloc/auth_bloc.dart';
import 'package:life_os/features/authentication/presentation/bloc/auth_event.dart';
import 'package:life_os/features/authentication/presentation/bloc/auth_state.dart';
import 'package:life_os/features/budgets/data/repositories/budget_repository_impl.dart';
import 'package:life_os/features/budgets/domain/entities/budget_entities.dart';
import 'package:life_os/features/budgets/domain/entities/budget_lifecycle_engine.dart';
import 'package:life_os/features/calendar/domain/entities/calendar_entities.dart';
import 'package:life_os/features/calendar/domain/repositories/calendar_repository.dart';
import 'package:life_os/features/dashboard/data/repositories/dashboard_repository_impl.dart';
import 'package:life_os/features/dashboard/domain/entities/dashboard_entities.dart';
import 'package:life_os/features/dashboard/domain/entities/home_widget_read_model.dart';
import 'package:life_os/features/dashboard/domain/repositories/dashboard_repository.dart';
import 'package:life_os/features/dashboard/domain/services/life_timeline_engine.dart';
import 'package:life_os/features/dashboard/presentation/bloc/dashboard_bloc.dart';
import 'package:life_os/features/family/data/repositories/family_repository_impl.dart';
import 'package:life_os/features/family/domain/entities/family_entities.dart';
import 'package:life_os/features/family/domain/usecases/family_usecases.dart';
import 'package:life_os/features/family/presentation/bloc/family_bloc.dart';
import 'package:life_os/features/family/presentation/pages/family_page.dart';
import 'package:life_os/features/tasks/domain/repositories/task_repository.dart';
import 'package:life_os/features/transactions/data/datasources/transaction_remote_datasource.dart';
import 'package:life_os/features/transactions/domain/entities/category_and_rule_engine.dart';
import 'package:life_os/features/transactions/domain/entities/financial_aggregation_engine.dart';
import 'package:life_os/features/transactions/domain/entities/transaction_csv_import_engine.dart';
import 'package:life_os/features/transactions/domain/entities/transaction_entities.dart';
import 'package:life_os/features/transactions/domain/entities/transaction_report_and_csv_engine.dart';
import 'package:life_os/features/transactions/domain/repositories/transaction_repository.dart';
import 'package:life_os/features/vehicles/domain/entities/vehicle_entities.dart';
import 'package:life_os/features/vehicles/domain/repositories/vehicle_repository.dart';
import 'package:mocktail/mocktail.dart';

class _FakeAuthRepo extends Fake implements AuthRepository {
  final Stream<UserEntity?> Function() _streamBuilder;
  final Future<Result<void>> Function(String email)? _onReset;

  _FakeAuthRepo(
    this._streamBuilder, {
    Future<Result<void>> Function(String email)? onReset,
  }) : _onReset = onReset;

  @override
  Stream<UserEntity?> watchCurrentUser() => _streamBuilder();

  @override
  Future<Result<void>> sendPasswordReset({required String email}) {
    if (_onReset != null) return _onReset(email);
    return Future.value(const Success(null));
  }

  @override
  Future<Result<void>> signOut() async => const Success(null);
}

class _StubRemoteAuthDS extends Fake implements FirebaseAuthRemoteDataSource {
  final Future<void> Function(String email)? onReset;
  _StubRemoteAuthDS({this.onReset});

  @override
  Future<void> sendPasswordReset({required String email}) async {
    if (onReset != null) return onReset!(email);
  }
}

class _MockTxRepo extends Mock implements TransactionRepository {}

class _MockTaskRepo extends Mock implements TaskRepository {}

class _MockCalendarRepo extends Mock implements CalendarRepository {}

class _MockVehicleRepo extends Mock implements VehicleRepository {}

class _FakeDashSummary extends Fake implements FinanceOverviewSummary {}

class _FakeDashAgg extends Fake implements FinancialAggregationResult {}

class _MockDashboardRepo extends Mock implements DashboardRepository {}

TransactionEntity _tx({
  required String id,
  String ownerId = 'u_1',
  String walletId = 'w_main',
  String? categoryId = 'cat_food',
  String categoryName = 'Ăn uống',
  TransactionKind kind = TransactionKind.expense,
  String direction = 'debit',
  required int amountMinor,
  String merchant = 'Highlands Coffee',
  String? note,
  DateTime? occurredAt,
  TransactionSourceKind sourceKind = TransactionSourceKind.manual,
  TransactionVerification verification = TransactionVerification.userConfirmed,
  String? reversalOfId,
  String? reversedById,
  String? operationId,
  bool isRefund = false,
}) {
  final dt = occurredAt ?? DateTime.utc(2026, 2, 15, 10, 0);
  final local = dt.toLocal();
  final mk =
      '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}';
  return TransactionEntity(
    id: id,
    ownerId: ownerId,
    walletId: walletId,
    categoryId: categoryId,
    categoryName: categoryName,
    kind: kind,
    direction: direction,
    amountMinor: amountMinor,
    merchant: merchant,
    note: note,
    occurredAt: dt,
    monthKey: mk,
    sourceKind: sourceKind,
    verification: verification,
    crossSourceFingerprint: 'fp_$id',
    reversalOfId: reversalOfId,
    reversedById: reversedById,
    operationId: operationId ?? id,
    isRefund: isRefund,
  );
}

WalletEntity _wallet({
  required String id,
  required String name,
  WalletType type = WalletType.bank,
  required int balanceMinor,
  bool isArchived = false,
  bool isDeleted = false,
  bool hasPendingWrites = false,
}) {
  return WalletEntity(
    id: id,
    ownerId: 'u_1',
    name: name,
    type: type,
    balanceMinor: balanceMinor,
    isArchived: isArchived,
    isDeleted: isDeleted,
    hasPendingWrites: hasPendingWrites,
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeDashSummary());
    registerFallbackValue(_FakeDashAgg());
  });

  group('M01.01 Dashboard Aggregation, Wallet Filtering & Source Isolation', () {
    test(
      'Excludes archived/deleted wallets unless opt-in, isolates secondary errors & persists -1 VND net worth',
      () async {
        final wallets = [
          _wallet(id: 'w_active', name: 'VCB', balanceMinor: 5000000),
          _wallet(
            id: 'w_archived',
            name: 'Tiết kiệm cũ',
            type: WalletType.savings,
            balanceMinor: 10000000,
            isArchived: true,
          ),
          _wallet(
            id: 'w_deleted',
            name: 'Ví đã xóa',
            balanceMinor: 99000000,
            isDeleted: true,
          ),
          _wallet(
            id: 'w_credit',
            name: 'Visa',
            type: WalletType.creditCard,
            balanceMinor: -5000001,
          ),
        ];

        final defaultAgg = FinancialAggregationEngine.aggregate(
          const [],
          wallets: wallets,
        );
        expect(defaultAgg.netWorthMinor, -1);
        expect(defaultAgg.liquidAssetsMinor, 5000000);
        expect(defaultAgg.savingsAssetsMinor, 0);
        expect(defaultAgg.creditLiabilityMinor, 5000001);
        expect(defaultAgg.archivedWalletsBalanceMinor, 10000000);
        expect(defaultAgg.activeWalletCount, 2);

        final optInAgg = FinancialAggregationEngine.aggregate(
          const [],
          wallets: wallets,
          includeArchivedWallets: true,
        );
        expect(optInAgg.netWorthMinor, 9999999);
        expect(optInAgg.savingsAssetsMinor, 10000000);
        expect(optInAgg.activeWalletCount, 3);

        final txRepo = _MockTxRepo();
        final taskRepo = _MockTaskRepo();
        final calRepo = _MockCalendarRepo();
        final vehRepo = _MockVehicleRepo();

        when(
          () => txRepo.saveNetWorthSnapshot(
            userId: any(named: 'userId'),
            monthKey: any(named: 'monthKey'),
            summary: any(named: 'summary'),
          ),
        ).thenAnswer((_) async => const Success(null));
        when(
          () => txRepo.saveMonthlySummary(
            userId: any(named: 'userId'),
            monthKey: any(named: 'monthKey'),
            summary: any(named: 'summary'),
          ),
        ).thenAnswer((_) async => const Success(null));

        when(
          () => txRepo.watchWallets('u_1'),
        ).thenAnswer((_) => Stream.value(Success(wallets)));
        when(
          () => txRepo.watchAllTransactionsForAggregation(
            userId: 'u_1',
            monthKey: any(named: 'monthKey'),
          ),
        ).thenAnswer(
          (_) => Stream.value(
            Success([
              _tx(
                id: 'tx_prov',
                amountMinor: 250000,
                verification: TransactionVerification.provisional,
              ),
              _tx(
                id: 'tx_posted',
                amountMinor: 100000,
                verification: TransactionVerification.userConfirmed,
              ),
            ]),
          ),
        );
        when(
          () => taskRepo.watchTasks(
            userId: 'u_1',
            familyId: any(named: 'familyId'),
          ),
        ).thenAnswer(
          (_) => Stream.value(
            const Err(NetworkFailure(message: 'Task stream tạm lỗi')),
          ),
        );
        when(
          () => calRepo.watchEvents(
            userId: 'u_1',
            familyId: any(named: 'familyId'),
          ),
        ).thenAnswer(
          (_) => Stream.value(const Success(<CalendarEventEntity>[])),
        );
        when(
          () => vehRepo.watchVehicles(
            userId: 'u_1',
            familyId: any(named: 'familyId'),
          ),
        ).thenAnswer((_) => Stream.value(const Success(<VehicleEntity>[])));

        final dashRepo = DashboardRepositoryImpl(
          transactionRepo: txRepo,
          taskRepo: taskRepo,
          calendarRepo: calRepo,
          vehicleRepo: vehRepo,
          clock: () => DateTime(2026, 2, 15, 9, 0),
        );

        final res = await dashRepo.watchTodayDashboard(userId: 'u_1').first;
        expect(res, isA<Success<TodayDashboardEntity>>());
        final dash = (res as Success<TodayDashboardEntity>).value;
        expect(dash.netWorthMinor, -1);
        expect(dash.provisionalPendingCount, 1);
        expect(dash.provisionalAmountMinor, 250000);
        expect(dash.monthlyExpenseMinor, 100000);
        expect(dash.hasDegradedSources, isTrue);
        expect(dash.sourceErrors['tasks'], contains('Task stream tạm lỗi'));

        // Even -1 VND netWorth must trigger saveNetWorthSnapshot (not skipped by -1 sentinel).
        verify(
          () => txRepo.saveNetWorthSnapshot(
            userId: 'u_1',
            monthKey: '2026-02',
            summary: any(named: 'summary'),
          ),
        ).called(1);
      },
    );
  });

  group('M01.02 LifeTimelineEngine 5,000+ entries, UTC/DST & Overdue', () {
    test(
      'Deduplicates, sorts 5,000+ UTC/tie entries cleanly, groups by local day & flags overdue',
      () {
        final baseUtc = DateTime.utc(2026, 11, 20, 12, 0);
        final raw = <LifeTimelineEntry>[];
        for (var i = 0; i < 5000; i++) {
          final ts = baseUtc.subtract(Duration(minutes: i % 2500));
          raw.add(
            LifeTimelineEntry(
              dedupKey: 'finance:tx_$i',
              sourceId: 'tx_$i',
              domain: LifeTimelineDomain.finance,
              timestamp: ts,
              title: 'Giao dịch $i',
              subtitle: 'Chi tiêu',
              amountMinor: 10000 + i,
              isCredit: false,
              badgeLabel: 'Chi tiêu',
              targetRoute: '/finance',
            ),
          );
          if (i < 50) {
            // Inject duplicate keys to test dedup
            raw.add(
              LifeTimelineEntry(
                dedupKey: 'finance:tx_$i',
                sourceId: 'tx_$i',
                domain: LifeTimelineDomain.finance,
                timestamp: ts,
                title: 'Giao dịch trùng $i',
                subtitle: 'Duplicate',
                badgeLabel: 'Chi tiêu',
                targetRoute: '/finance',
              ),
            );
          }
        }
        raw.add(
          LifeTimelineEntry(
            dedupKey: 'tasks:overdue_1',
            sourceId: 'overdue_1',
            domain: LifeTimelineDomain.tasks,
            timestamp: DateTime.utc(2026, 11, 20, 12, 0),
            title: 'Đóng tiền điện',
            subtitle: 'Chưa hoàn thành',
            badgeLabel: 'Quá hạn',
            targetRoute: '/tasks-board',
            isOverdue: true,
          ),
        );

        final page1 = LifeTimelineEngine.mergeAndFilter(
          rawEntries: raw,
          offset: 0,
          maxEntries: 5001,
        );
        expect(page1.length, 5001);
        // Tie at baseUtc prioritizes overdue task first.
        expect(page1.first.sourceId, 'overdue_1');
        expect(page1.first.isOverdue, isTrue);

        // Verify monotonic UTC descending ordering across all 5,001 entries
        for (var i = 1; i < page1.length; i++) {
          expect(
            page1[i - 1].timestamp.toUtc().isBefore(page1[i].timestamp.toUtc()),
            isFalse,
          );
        }

        // Verify local day grouping converts UTC midnight boundary via toLocal()
        final utcNight = DateTime.utc(2026, 11, 24, 18, 0);
        final expectedLocal = utcNight.toLocal();
        final grouped = LifeTimelineEngine.groupByDay([
          LifeTimelineEntry(
            dedupKey: 'cal:dst',
            sourceId: 'dst',
            domain: LifeTimelineDomain.calendar,
            timestamp: utcNight,
            title: 'Sự kiện đêm UTC',
            subtitle: 'Timezone check',
            badgeLabel: 'Lịch trình',
            targetRoute: '/planning',
          ),
        ], referenceNow: expectedLocal);
        expect(grouped.length, 1);
        expect(grouped.first.labelVi, 'Hôm nay');
      },
    );
  });

  group('M01.03/04/05 Widget Privacy, Session A -> B -> A & Shortcut Ordering', () {
    test(
      'HomeWidgetReadModel masks values & zeros minors when hideBalances=true; Guard isolates A->B->A; DashboardBloc clears on user change',
      () async {
        const dash = TodayDashboardEntity(
          netWorthMinor: 125000000,
          todayExpenseMinor: 250000,
          monthlyExpenseMinor: 4200000,
          monthlyIncomeMinor: 25000000,
          dailySafeToSpendMinor: 750000,
          provisionalPendingCount: 2,
          openTasksCount: 3,
          proposedTasksForMeCount: 1,
          upcomingEventsCount: 1,
          dueVehiclesCount: 0,
        );

        final guard = HomeWidgetSyncGuard();
        final genA1 = guard.bindSession('user_A');
        final maskedModel = HomeWidgetReadModel.fromDashboard(
          uid: 'user_A',
          generation: genA1,
          widgetId: 'w_wealth',
          dashboard: dash,
          hideBalances: true,
          wealthBadge: 'Auto-Ledger',
          groupTitle: 'Gia đình',
          groupStatus: 'Đang ổn định',
          runwayLabel: 'Còn 10 ngày',
          dailyUsedPct: 33,
          groupMemberCount: 3,
        );
        expect(
          maskedModel.netWorthLabel,
          HomeWidgetReadModel.maskedAmountLabel,
        );
        expect(maskedModel.netWorthMinor, 0);
        expect(maskedModel.monthlyIncomeMinor, 0);
        expect(maskedModel.monthlyExpenseMinor, 0);
        expect(maskedModel.dailySafeToSpendMinor, 0);
        expect(guard.storeSnapshot(maskedModel), isTrue);

        // Switch A -> B -> A must invalidate snapshot written in genA1!
        final genB = guard.bindSession('user_B');
        expect(
          guard.snapshotFor(
            widgetId: 'w_wealth',
            activeUid: 'user_B',
            activeGeneration: genB,
          ),
          isNull,
        );
        expect(guard.storeSnapshot(maskedModel), isFalse);

        final genA2 = guard.bindSession('user_A');
        expect(genA2, greaterThan(genA1));
        expect(
          guard.snapshotFor(
            widgetId: 'w_wealth',
            activeUid: 'user_A',
            activeGeneration: genA2,
          ),
          isNull,
        );

        // Stale detection check
        final oldSnapshot = HomeWidgetReadModel.fromDashboard(
          uid: 'user_A',
          generation: genA2,
          widgetId: 'w_wealth',
          dashboard: dash,
          hideBalances: false,
          wealthBadge: 'Auto-Ledger',
          groupTitle: 'Gia đình',
          groupStatus: 'OK',
          runwayLabel: 'OK',
          dailyUsedPct: 10,
          groupMemberCount: 2,
          updatedAt: DateTime.utc(2026, 1, 1, 0, 0),
        );
        expect(
          oldSnapshot.isStale(
            maxAge: const Duration(minutes: 30),
            nowUtc: DateTime.utc(2026, 1, 1, 1, 0),
          ),
          isTrue,
        );

        // UserBehaviorPrefs isolates pinned shortcut order per user
        await UserBehaviorPrefs.resetForTest();
        UserBehaviorPrefs.bindActiveUser('user_A');
        await UserBehaviorPrefs.savePinnedShortcuts(<String>{
          'settings',
          'bank_qr',
          'evn',
          'habits',
        });
        UserBehaviorPrefs.bindActiveUser('user_B');
        expect(await UserBehaviorPrefs.loadPinnedShortcuts(), isNull);
        UserBehaviorPrefs.bindActiveUser('user_A');
        expect(await UserBehaviorPrefs.loadPinnedShortcuts(), [
          'settings',
          'bank_qr',
          'evn',
          'habits',
        ]);

        // DashboardBloc resets User A entity immediately when User B starts watching
        final dashCtrlA = StreamController<Result<TodayDashboardEntity>>();
        final dashCtrlB = StreamController<Result<TodayDashboardEntity>>();
        final mockDashRepo = _MockDashboardRepo();
        when(
          () => mockDashRepo.watchTodayDashboard(
            userId: 'user_A',
            familyId: any(named: 'familyId'),
            includeArchivedWallets: any(named: 'includeArchivedWallets'),
          ),
        ).thenAnswer((_) => dashCtrlA.stream);
        when(
          () => mockDashRepo.watchTodayDashboard(
            userId: 'user_B',
            familyId: any(named: 'familyId'),
            includeArchivedWallets: any(named: 'includeArchivedWallets'),
          ),
        ).thenAnswer((_) => dashCtrlB.stream);

        final dashBloc = DashboardBloc(repository: mockDashRepo);
        dashBloc.add(const DashboardWatchStarted(userId: 'user_A'));
        dashCtrlA.add(const Success(dash));
        await expectLater(
          dashBloc.stream,
          emitsThrough(
            isA<DashboardState>().having(
              (s) => s.data.netWorthMinor,
              'netWorthMinor',
              125000000,
            ),
          ),
        );

        dashBloc.add(const DashboardWatchStarted(userId: 'user_B'));
        await expectLater(
          dashBloc.stream,
          emitsThrough(
            isA<DashboardState>()
                .having((s) => s.activeUserId, 'activeUserId', 'user_B')
                .having((s) => s.data, 'data', TodayDashboardEntity.empty),
          ),
        );

        await dashBloc.close();
        await dashCtrlA.close();
        await dashCtrlB.close();
      },
    );
  });

  group(
    'M02.01 / M02.02 / M02.04 Authentication FSM, Errors & Owner-Only Updates',
    () {
      test(
        'AuthBloc preserves offline local session on transient network error, enters recoveryRequired on revoked session & classifies errors cleanly',
        () async {
          final ctrl = StreamController<UserEntity?>.broadcast();
          addTearDown(ctrl.close);

          final repo = _FakeAuthRepo(() => ctrl.stream);
          final bloc = AuthBloc(
            watchCurrentUser: WatchCurrentUserUseCase(repo),
            signIn: SignInUseCase(repo),
            signUp: SignUpUseCase(repo),
            signInWithGoogle: SignInWithGoogleUseCase(repo),
            linkGoogleAccount: LinkGoogleAccountUseCase(repo),
            sendPasswordReset: SendPasswordResetUseCase(repo),
            sendEmailVerification: SendEmailVerificationUseCase(repo),
            reloadCurrentUser: ReloadCurrentUserUseCase(repo),
            updateUserProfile: UpdateUserProfileUseCase(repo),
            changePassword: ChangePasswordUseCase(repo),
            completeOnboarding: CompleteOnboardingUseCase(repo),
            updatePrivacySettings: UpdatePrivacySettingsUseCase(repo),
            signOut: SignOutUseCase(repo),
          );
          addTearDown(() async {
            await bloc.close().timeout(
              const Duration(seconds: 1),
              onTimeout: () {},
            );
          });

          final user = UserEntity(
            id: 'uid_auth_1',
            email: 'hoa@lifeos.vn',
            fullName: 'Hoa Nguyen',
            timezone: 'Asia/Ho_Chi_Minh',
            onboardingCompleted: true,
            availabilityOptIn: false,
            createdAt: DateTime.utc(2026, 1, 1),
          );

          bloc.add(const AuthSubscriptionRequested());
          await expectLater(
            bloc.stream,
            emitsThrough(
              isA<AuthState>().having(
                (s) => s.sessionPhase,
                'phase',
                AuthSessionPhase.restoringSession,
              ),
            ),
          );
          ctrl.add(user);
          await expectLater(
            bloc.stream,
            emitsThrough(
              isA<AuthState>()
                  .having(
                    (s) => s.sessionPhase,
                    'phase',
                    AuthSessionPhase.authenticated,
                  )
                  .having((s) => s.serverVerified, 'serverVerified', isTrue),
            ),
          );

          // Transient network error must NOT force-logout valid cached session, but sets serverVerified=false!
          ctrl.addError(
            const AppException(
              code: 'network-request-failed',
              message: 'Network timeout',
            ),
          );
          await expectLater(
            bloc.stream,
            emitsThrough(
              isA<AuthState>()
                  .having((s) => s.status, 'status', AuthStatus.authenticated)
                  .having((s) => s.serverVerified, 'serverVerified', isFalse)
                  .having(
                    (s) => s.isStaleOfflineSession,
                    'staleOffline',
                    isTrue,
                  ),
            ),
          );

          // Account disabled error forces recoveryRequired & clears user
          ctrl.addError(
            const AppException(code: 'user-disabled', message: 'user-disabled'),
          );
          await expectLater(
            bloc.stream,
            emitsThrough(
              isA<AuthState>()
                  .having((s) => s.status, 'status', AuthStatus.unauthenticated)
                  .having(
                    (s) => s.sessionPhase,
                    'phase',
                    AuthSessionPhase.recoveryRequired,
                  )
                  .having((s) => s.user, 'user', isNull),
            ),
          );

          // Error taxonomy classification & anti-enumeration reset
          expect(
            AuthErrorClassifier.classify(code: 'wrong-password'),
            AuthErrorKind.invalidCredentials,
          );
          expect(
            AuthErrorClassifier.classify(code: 'too-many-requests'),
            AuthErrorKind.throttled,
          );
          expect(
            AuthErrorClassifier.classify(code: 'requires-recent-login'),
            AuthErrorKind.requiresRecentLogin,
          );

          final authRepoImpl = AuthRepositoryImpl(
            _StubRemoteAuthDS(
              onReset: (_) async {
                throw FirebaseAuthException(code: 'user-not-found');
              },
            ),
          );
          final resetRes = await authRepoImpl.sendPasswordReset(
            email: 'nonexistent@lifeos.vn',
          );
          expect(resetRes, isA<Success<void>>());

          // Event logs never leak raw password
          const signInEvt = AuthSignInSubmitted(
            email: 'a@b.vn',
            password: 'SuperSecretPassword123!',
          );
          expect(
            signInEvt.toString(),
            isNot(contains('SuperSecretPassword123!')),
          );
        },
      );

      test(
        'Profile updates allow owner-only fields, block cross-user/admin/deletion metadata & audit ConsentRecords',
        () async {
          final fs = FakeFirebaseFirestore();
          final auth = MockFirebaseAuth(
            signedIn: true,
            mockUser: MockUser(
              uid: 'uid_owner',
              email: 'owner@lifeos.vn',
              displayName: 'Owner',
            ),
          );
          await fs.collection('users').doc('uid_owner').set({
            'id': 'uid_owner',
            'email': 'owner@lifeos.vn',
            'fullName': 'Owner',
            'timezone': 'Asia/Ho_Chi_Minh',
            'onboardingCompleted': false,
            'availabilityOptIn': false,
            'createdAt': Timestamp.now(),
            'updatedAt': Timestamp.now(),
          });
          await fs.collection('users').doc('uid_victim').set({
            'id': 'uid_victim',
            'email': 'victim@lifeos.vn',
            'fullName': 'Victim',
            'timezone': 'Asia/Ho_Chi_Minh',
            'onboardingCompleted': false,
            'availabilityOptIn': false,
            'createdAt': Timestamp.now(),
            'updatedAt': Timestamp.now(),
          });

          final ds = FirebaseAuthRemoteDataSource(
            firebaseAuth: auth,
            firestore: fs,
          );
          final repo = AuthRepositoryImpl(ds);

          final okRes = await repo.updateUserProfile(
            userId: 'uid_owner',
            fullName: 'Owner Updated',
          );
          expect(okRes, isA<Success<UserEntity>>());

          final crossUserRes = await repo.updateUserProfile(
            userId: 'uid_victim',
            fullName: 'Hacked',
          );
          expect(crossUserRes, isA<Err<UserEntity>>());

          final consentRes = await repo.updatePrivacySettings(
            userId: 'uid_owner',
            availabilityOptIn: true,
          );
          expect(consentRes, isA<Success<UserEntity>>());
          final updated = (consentRes as Success<UserEntity>).value;
          expect(
            updated.consents.any(
              (c) => c.purpose == 'family_availability' && c.granted,
            ),
            isTrue,
          );

          expect(
            AuthProfilePatchValidator.validateOwnerMutation(
              authenticatedUid: 'uid_owner',
              targetUserId: 'uid_owner',
              updateKeys: const ['role', 'isAdmin'],
            ),
            isNotNull,
          );
          expect(
            AuthProfilePatchValidator.validateOwnerMutation(
              authenticatedUid: 'uid_owner',
              targetUserId: 'uid_owner',
              updateKeys: const ['deletedAt'],
            ),
            isNotNull,
          );
        },
      );
    },
  );

  group('M03.05 Categories & Merchant Rule Provenance Guard', () {
    test(
      'Rename preserves ID, default seed is idempotent, merchant rule never overrides bank_verified provenance',
      () {
        const originalCat = CategoryEntity(
          id: 'cat_coffee_1',
          ownerId: 'u_1',
          name: 'Cà phê',
          direction: 'debit',
          iconKey: 'coffee',
        );
        final renamed = CategoryAndMerchantRuleEngine.renameCategory(
          category: originalCat,
          nextName: 'Đồ uống & Cà phê',
        );
        expect(renamed.id, originalCat.id);
        expect(renamed.name, 'Đồ uống & Cà phê');

        final missing1 = CategoryAndMerchantRuleEngine.missingDefaultCategories(
          existing: [renamed],
          defaults: [
            const CategoryEntity(
              id: 'cat_coffee_1',
              ownerId: 'u_1',
              name: 'Cà phê',
              direction: 'debit',
              iconKey: 'coffee',
            ),
            const CategoryEntity(
              id: 'cat_food_1',
              ownerId: 'u_1',
              name: 'Ăn uống',
              direction: 'debit',
              iconKey: 'food',
            ),
          ],
        );
        expect(missing1.map((c) => c.id), ['cat_food_1']);

        const rules = [
          MerchantRuleEntity(
            id: 'rule_hl',
            ownerId: 'u_1',
            merchantKeyword: 'highlands',
            targetCategoryId: 'cat_coffee_1',
            targetCategoryName: 'Đồ uống & Cà phê',
          ),
        ];

        final bankVerifiedTx = _tx(
          id: 'tx_bank_1',
          categoryId: 'cat_original_bank',
          categoryName: 'Chi tiêu thẻ',
          amountMinor: 55000,
          merchant: 'HIGHLANDS COFFEE',
          sourceKind: TransactionSourceKind.bankApi,
          verification: TransactionVerification.verified,
        );
        final afterRuleBank = CategoryAndMerchantRuleEngine.applyMerchantRules(
          bankVerifiedTx,
          rules,
        );
        expect(afterRuleBank.categoryId, 'cat_original_bank');
        expect(afterRuleBank.verification, TransactionVerification.verified);

        final manualTx = _tx(
          id: 'tx_manual_1',
          categoryId: 'cat_other',
          categoryName: 'Khác',
          amountMinor: 55000,
          merchant: 'Highlands Coffee Q1',
          verification: TransactionVerification.userConfirmed,
        );
        final afterRuleManual =
            CategoryAndMerchantRuleEngine.applyMerchantRules(manualTx, rules);
        expect(afterRuleManual.categoryId, 'cat_coffee_1');
        expect(afterRuleManual.categoryName, 'Đồ uống & Cà phê');
      },
    );
  });

  group('M03.06 Reports & CSV Formula Injection + Leap Day 29/02', () {
    test(
      'CSV escapes =, +, -, @, \\t, \\r & redacts secrets; leap day 29/02 report excludes transfers & rejected',
      () {
        final txs = [
          _tx(
            id: 'tx_inj_eq',
            amountMinor: 50000,
            merchant: '=CMD|\' /C calc\'!A0',
            categoryName: '@SUM(1+1)',
            occurredAt: DateTime(2024, 2, 29, 14, 30),
          ),
          _tx(
            id: 'tx_inj_plus',
            amountMinor: 10000,
            merchant: '+1+1 token=secret_xyz_123',
            categoryName: '-1+1',
            occurredAt: DateTime(2024, 2, 29, 18, 0),
          ),
          _tx(
            id: 'tx_inj_tab',
            amountMinor: 20000,
            merchant: '\t=2+2',
            categoryName: '\r+3+3',
            occurredAt: DateTime(2024, 2, 29, 19, 0),
          ),
          _tx(
            id: 'tx_transfer',
            kind: TransactionKind.transfer,
            amountMinor: 1000000,
            merchant: 'Chuyển nội bộ',
            occurredAt: DateTime(2024, 2, 29, 11, 0),
          ),
          _tx(
            id: 'tx_rejected',
            amountMinor: 900000,
            merchant: 'Spam tx',
            verification: TransactionVerification.rejected,
            occurredAt: DateTime(2024, 2, 29, 12, 0),
          ),
          _tx(
            id: 'tx_prov',
            amountMinor: 300000,
            merchant: 'Chờ duyệt',
            verification: TransactionVerification.provisional,
            occurredAt: DateTime(2024, 2, 29, 13, 0),
          ),
        ];

        final csv = TransactionReportAndCsvEngine.exportStatementCsv(
          transactions: txs,
        );
        expect(utf8.decode(utf8.encode(csv)), csv);
        expect(csv, contains('"\'=CMD|\' /C calc\'!A0"'));
        expect(csv, contains('"\'@SUM(1+1)"'));
        expect(csv, contains('"\'+1+1 [REDACTED_SECRET]"'));
        expect(csv, isNot(contains('secret_xyz_123')));
        expect(csv, contains('"\'-1+1"'));
        expect(csv, contains('"\'\t=2+2"'));
        expect(csv, contains('"\' +3+3"'));

        final febLeapSummary = TransactionReportAndCsvEngine.buildPeriodReport(
          txs,
          startInclusive: DateTime(2024, 2, 1),
          endExclusive: DateTime(2024, 3, 1),
        );
        expect(febLeapSummary.confirmedExpenseMinor, 80000);
        expect(febLeapSummary.internalTransferMinor, 1000000);
        expect(febLeapSummary.provisionalAmountMinor, 300000);
        expect(
          febLeapSummary.confirmedTransactions
              .where((t) => t.kind == TransactionKind.expense)
              .length,
          3,
        );
        expect(febLeapSummary.provisionalTransactions.length, 1);
      },
    );
  });

  group('M03.07 & M06.05 Split Bill, Debt Netting & QR Request Non-Finality', () {
    test(
      '1 VND / 3 people, 20 shares, negative share block, duplicate-name ID netting, left member & QR pending request',
      () async {
        final split1Vnd = SplitBillCalculator.computeEqualSplit(
          totalAmountMinor: 1,
          participantIds: const ['u_a', 'u_b', 'u_c'],
          payerUserId: 'u_a',
        );
        expect(split1Vnd.values.fold<int>(0, (s, v) => s + v), 1);
        expect(split1Vnd['u_a'], 1);

        final twentyIds = List<String>.generate(20, (i) => 'u_$i');
        final split20 = SplitBillCalculator.computeEqualSplit(
          totalAmountMinor: 100003,
          participantIds: twentyIds,
          payerUserId: 'u_0',
        );
        expect(split20.length, 20);
        expect(split20.values.fold<int>(0, (s, v) => s + v), 100003);

        expect(
          () => SplitBillCalculator.computeWeightedSplit(
            totalAmountMinor: 100000,
            weightsByUserId: const {'u_1': 50, 'u_2': -10},
          ),
          throwsArgumentError,
        );

        // Large VND BigInt weighted split conserves total accurately
        final bigSplit = SplitBillCalculator.computeWeightedSplit(
          totalAmountMinor: 900000000000,
          weightsByUserId: const {'u_1': 10000000, 'u_2': 20000000},
        );
        expect(bigSplit.values.fold<int>(0, (s, v) => s + v), 900000000000);

        // Duplicate display names ('Minh') with distinct userIds + left historical member
        final now = DateTime.now();
        final members = [
          const FamilyMemberInfo(
            userId: 'u_minh_1',
            fullName: 'Minh',
            role: HouseholdRole.owner,
          ),
          const FamilyMemberInfo(
            userId: 'u_minh_2',
            fullName: 'Minh',
            role: HouseholdRole.member,
          ),
        ];
        final bill = SharedBillSplitEntity(
          id: 'bill_dup_names',
          familyId: 'fam_1',
          title: 'Lẩu',
          topic: SharedExpenseTopic.dining,
          paidByUserId: 'u_minh_1',
          paidByName: 'Minh',
          totalAmountMinor: 300000,
          splitMethod: SplitMethod.equal,
          sharesByUserId: const {
            'u_minh_1': 100000,
            'u_minh_2': 100000,
            'u_left_member': 100000,
          },
          participantNames: const {
            'u_minh_1': 'Minh',
            'u_minh_2': 'Minh',
            'u_left_member': 'Thành viên đã rời',
          },
          createdAt: now,
        );
        final summary = DebtSimplifier.summarize(
          familyId: 'fam_1',
          members: members,
          bills: [bill],
          settlements: const [],
        );
        expect(summary.inconsistentBillCount, 0);
        expect(
          summary.memberBalances.fold<int>(0, (s, b) => s + b.netBalanceMinor),
          0,
        );
        expect(
          summary.memberBalances.any((b) => b.userId == 'u_left_member'),
          isTrue,
        );

        // QR settlement only creates a pending request and does NOT settle debt until confirmed!
        final fs = FakeFirebaseFirestore();
        final famRepo = FamilyRepositoryImpl(FamilyRemoteDataSource(fs));
        final fam =
            (await famRepo.createFamily(
                      userId: 'u_minh_1',
                      userName: 'Minh 1',
                      familyName: 'Nhà chung',
                    )
                    as Success<FamilyEntity>)
                .value;
        final code =
            (await famRepo.createInviteCode(
                      userId: 'u_minh_1',
                      familyId: fam.id,
                      familyName: fam.name,
                    )
                    as Success<String>)
                .value;
        await famRepo.joinFamilyByInvite(
          userId: 'u_minh_2',
          userName: 'Minh 2',
          inviteCode: code,
        );

        final reqRes = await famRepo.requestDebtSettlement(
          familyId: fam.id,
          fromUserId: 'u_minh_2',
          fromUserName: 'Minh 2',
          toUserId: 'u_minh_1',
          toUserName: 'Minh 1',
          amountMinor: 100000,
          paymentCode: 'LIFEOS_QR_1',
        );
        expect(reqRes, isA<Success<SettlementRequestEntity>>());
        final req = (reqRes as Success<SettlementRequestEntity>).value;
        expect(req.status, SettlementRequestStatus.pending);

        final settlementsBeforeConfirm = await fs
            .collection('families')
            .doc(fam.id)
            .collection('settlements')
            .get();
        expect(settlementsBeforeConfirm.docs, isEmpty);
      },
    );
  });

  group('M03.08 CSV/JSON Import Hardening & Anti-Bank-Verified Spoof', () {
    test(
      'Strips UTF-8 BOM, handles 0 rows & malformed rows, prevents bank_verified spoof & duplicates',
      () async {
        const emptyBomCsv = '\uFEFFThoiGian,MaButToan,NoiDung,SoTienVND\n';
        final emptyPreview = TransactionCsvImportEngine.previewCsv(
          rawCsv: emptyBomCsv,
          walletId: 'w_1',
        );
        expect(emptyPreview.validRows, isEmpty);
        expect(emptyPreview.malformedRows, isEmpty);

        const dirtyCsv =
            '\uFEFFThoiGian,MaButToan,HangMuc,NoiDung,SoTienVND,verificationStatus,observedBalanceMinor\n'
            '2026-02-20 08:30,ext_1,Ăn uống,Phở Bò,-65000,bank_verified,999999999\n'
            'bad_date,ext_bad,Ăn uống,Broken,10000,user_confirmed,0\n'
            '2026-02-20 09:00,ext_1,Ăn uống,Duplicate Ref,-65000,bank_verified,999\n';

        final preview = TransactionCsvImportEngine.previewCsv(
          rawCsv: dirtyCsv,
          walletId: 'w_cash',
        );
        expect(preview.validRows.length, 1);
        expect(preview.malformedRows.length, 1);
        expect(preview.duplicateExternalRefs, ['ext_1']);
        expect(preview.untrustedPrivilegeAttemptCount, greaterThan(0));
        expect(
          preview.validRows.first.strippedUntrustedBankVerifiedFields,
          isTrue,
        );

        final entity = preview.validRows.first.toUntrustedUserEntity(
          ownerId: 'u_imp',
        );
        expect(entity.sourceKind, TransactionSourceKind.csv);
        expect(entity.verification, TransactionVerification.userConfirmed);
        expect(entity.observedBalanceMinor, isNull);

        // End-to-end datasource import also enforces idempotency & non-bank_verified
        final fs = FakeFirebaseFirestore();
        await fs
            .collection('users')
            .doc('u_imp')
            .collection('wallets')
            .doc('w_cash')
            .set({
              'id': 'w_cash',
              'ownerId': 'u_imp',
              'name': 'Tiền mặt',
              'type': 'cash',
              'balanceMinor': 500000,
              'createdAt': Timestamp.now(),
              'updatedAt': Timestamp.now(),
            });
        final ds = TransactionRemoteDataSource(fs);
        final count1 = await ds.importCsvTransactions(
          userId: 'u_imp',
          walletId: 'w_cash',
          rawCsv: dirtyCsv,
        );
        final count2 = await ds.importCsvTransactions(
          userId: 'u_imp',
          walletId: 'w_cash',
          rawCsv: dirtyCsv,
        );
        expect(count1, 1);
        expect(count2, 0);

        final savedTxs = await fs
            .collection('users')
            .doc('u_imp')
            .collection('transactions')
            .get();
        expect(savedTxs.docs.length, 1);
        expect(savedTxs.docs.first.data()['verification'], isNot('verified'));
        expect(savedTxs.docs.first.data()['observedBalanceMinor'], isNull);
      },
    );
  });

  group('M05.01–05.05 Budgets, Rollover, Alert Dedup & Savings Goal Guard', () {
    test(
      'Leap day period bounds, invalid limit rejection, un-clamped >100% overspend, alert dedup, idempotent rollover & goal non-double-count',
      () async {
        final leapFeb = BudgetPeriodBounds.parseMonthKey('2024-02');
        expect(leapFeb, isNotNull);
        expect(leapFeb!.daysInPeriod, 29);
        expect(leapFeb.contains(DateTime(2024, 2, 29, 23, 59)), isTrue);
        expect(leapFeb.nextMonthKey(), '2024-03');

        expect(
          BudgetLifecycleEngine.validateBudgetInput(
            monthKey: '2024-02',
            limitMinor: 0,
            categoryName: 'Ăn uống',
          ),
          isNotNull,
        );

        const budget = BudgetEntity(
          id: '2024-02_cat_food',
          ownerId: 'u_1',
          categoryId: 'cat_food',
          categoryName: 'Ăn uống',
          monthKey: '2024-02',
          limitMinor: 1000000,
          alertThresholdPct: 80,
          version: 1,
          rolloverPolicy: BudgetRolloverPolicy.reset,
        );

        final usage = BudgetLifecycleEngine.computeUsageForBudget(
          budget: budget,
          transactions: [
            _tx(
              id: 't1',
              amountMinor: 1500000,
              occurredAt: DateTime(2024, 2, 29, 10, 0),
            ),
            _tx(
              id: 't1_dup',
              operationId: 't1',
              amountMinor: 1500000,
              occurredAt: DateTime(2024, 2, 29, 10, 0),
            ),
            _tx(
              id: 't_trf',
              kind: TransactionKind.transfer,
              amountMinor: 9999999,
              occurredAt: DateTime(2024, 2, 29, 11, 0),
            ),
            _tx(
              id: 't_rej',
              verification: TransactionVerification.rejected,
              amountMinor: 8888888,
              occurredAt: DateTime(2024, 2, 29, 12, 0),
            ),
            _tx(
              id: 't_prov',
              verification: TransactionVerification.provisional,
              amountMinor: 200000,
              occurredAt: DateTime(2024, 2, 29, 13, 0),
            ),
          ],
        );

        final hydrated = budget.withSpent(
          usage.confirmedSpentMinor,
          provisionalMinor: usage.provisionalSpentMinor,
        );
        expect(hydrated.spentMinor, 1500000);
        expect(hydrated.provisionalSpentMinor, 200000);
        expect(hydrated.percentUsed, 150); // Must NOT clamp at 100%!
        expect(hydrated.remainingMinor, -500000);
        expect(hydrated.isExceeded, isTrue);

        // Zero-limit budget safely produces 0% without division by 0
        const zeroLimit = BudgetEntity(
          id: 'z',
          ownerId: 'u_1',
          categoryId: 'c',
          categoryName: 'C',
          monthKey: '2024-02',
          limitMinor: 0,
        );
        expect(zeroLimit.percentUsed, 0);

        // Alert deduplication by budgetId|monthKey|threshold|version
        final delivered = <String>{};
        final alert1 = BudgetLifecycleEngine.evaluateAlert(
          budget: hydrated,
          deliveredAlertKeys: delivered,
        );
        expect(alert1.shouldNotify, isTrue);
        delivered.add(alert1.dedupKey);
        final alert2 = BudgetLifecycleEngine.evaluateAlert(
          budget: hydrated,
          deliveredAlertKeys: delivered,
        );
        expect(alert2.shouldNotify, isFalse);

        // Idempotent rollover in BudgetRepositoryImpl
        final fs = FakeFirebaseFirestore();
        final budgetRepo = BudgetRepositoryImpl(BudgetRemoteDataSource(fs));
        await budgetRepo.upsertBudget(
          userId: 'u_1',
          categoryId: 'cat_food',
          categoryName: 'Ăn uống',
          monthKey: '2024-02',
          limitMinor: 2000000,
        );
        final r1 = await budgetRepo.rolloverBudgetsToMonth(
          userId: 'u_1',
          sourceMonthKey: '2024-02',
          targetMonthKey: '2024-03',
        );
        final r2 = await budgetRepo.rolloverBudgetsToMonth(
          userId: 'u_1',
          sourceMonthKey: '2024-02',
          targetMonthKey: '2024-03',
        );
        expect((r1 as Success<int>).value, 1);
        expect((r2 as Success<int>).value, 0);

        // SavingsGoalIntegrityGuard anti-double-counting
        final goalSplit =
            SavingsGoalIntegrityGuard.computeGoalAllocationBreakdown(
              liquidWalletAssetsMinor: 5000000,
              personalFunds: [
                FundEntity(
                  id: 'f_backed',
                  scope: FundScope.personal,
                  ownerId: 'u_1',
                  name: 'Quỹ riêng tách ví',
                  targetAmountMinor: 3000000,
                  balanceMinor: 1000000,
                  recentContributions: [
                    FundContributionEntity(
                      id: 'c1',
                      contributorId: 'u_1',
                      contributorName: 'U',
                      amountMinor: 1000000,
                      sourceWalletId: 'w_cash',
                      createdAt: DateTime.now(),
                    ),
                  ],
                ),
                const FundEntity(
                  id: 'f_virtual',
                  scope: FundScope.personal,
                  ownerId: 'u_1',
                  name: 'Quỹ ước lượng trong ví chính',
                  targetAmountMinor: 5000000,
                  balanceMinor: 1500000,
                ),
              ],
            );
        expect(goalSplit.walletBackedGoalMinor, 1000000);
        expect(goalSplit.virtualReserveMinor, 1500000);
        expect(goalSplit.unallocatedLiquidMinor, 3500000);
      },
    );
  });

  group('M06.07 Family UX Role Badge & Revocation Lock', () {
    testWidgets(
      'Displays clear role badge and locks split action immediately when membership is revoked',
      (tester) async {
        final fs = FakeFirebaseFirestore();
        final famRepo = FamilyRepositoryImpl(FamilyRemoteDataSource(fs));
        const uidOwner = 'u_fam_owner';

        await fs.collection('users').doc(uidOwner).set({
          'id': uidOwner,
          'email': 'owner@lifeos.vn',
          'fullName': 'Trưởng Nhóm Test',
          'timezone': 'Asia/Ho_Chi_Minh',
          'onboardingCompleted': true,
          'availabilityOptIn': false,
          'createdAt': Timestamp.now(),
          'updatedAt': Timestamp.now(),
        });

        final fam =
            (await famRepo.createFamily(
                      userId: uidOwner,
                      userName: 'Trưởng Nhóm Test',
                      familyName: 'Gia đình Test UX',
                    )
                    as Success<FamilyEntity>)
                .value;

        final authRepo = _FakeAuthRepo(
          () => Stream.value(
            UserEntity(
              id: uidOwner,
              email: 'owner@lifeos.vn',
              fullName: 'Trưởng Nhóm Test',
              timezone: 'Asia/Ho_Chi_Minh',
              onboardingCompleted: true,
              availabilityOptIn: false,
              activeFamilyId: fam.id,
              createdAt: DateTime.utc(2026, 1, 1),
            ),
          ),
        );
        final authBloc = AuthBloc(
          watchCurrentUser: WatchCurrentUserUseCase(authRepo),
          signIn: SignInUseCase(authRepo),
          signUp: SignUpUseCase(authRepo),
          signInWithGoogle: SignInWithGoogleUseCase(authRepo),
          linkGoogleAccount: LinkGoogleAccountUseCase(authRepo),
          sendPasswordReset: SendPasswordResetUseCase(authRepo),
          sendEmailVerification: SendEmailVerificationUseCase(authRepo),
          reloadCurrentUser: ReloadCurrentUserUseCase(authRepo),
          updateUserProfile: UpdateUserProfileUseCase(authRepo),
          changePassword: ChangePasswordUseCase(authRepo),
          completeOnboarding: CompleteOnboardingUseCase(authRepo),
          updatePrivacySettings: UpdatePrivacySettingsUseCase(authRepo),
          signOut: SignOutUseCase(authRepo),
        )..add(const AuthSubscriptionRequested());

        final famBloc = FamilyBloc(
          repository: famRepo,
          createFamily: CreateFamilyUseCase(famRepo),
          joinFamily: JoinFamilyByCodeUseCase(famRepo),
          createSharedBillSplit: CreateSharedBillSplitUseCase(famRepo),
          recordDebtSettlement: RecordDebtSettlementUseCase(famRepo),
        )..add(const FamilySubscriptionRequested(userId: uidOwner));

        addTearDown(() async {
          await tester.runAsync(() async {
            await authBloc.close().timeout(
              const Duration(seconds: 1),
              onTimeout: () {},
            );
            await famBloc.close().timeout(
              const Duration(seconds: 1),
              onTimeout: () {},
            );
          });
        });

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<AuthBloc>.value(value: authBloc),
              BlocProvider<FamilyBloc>.value(value: famBloc),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const MediaQuery(
                data: MediaQueryData(size: Size(360, 800)),
                child: FamilyPage(),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 250));

        expect(
          find.byKey(const Key('family_current_user_role_badge')),
          findsOneWidget,
        );
        expect(find.text('Vai trò: Trưởng nhóm'), findsOneWidget);

        final addBtn = tester.widget<FilledButton>(
          find.byKey(const Key('open_add_split_bill_button')),
        );
        expect(addBtn.onPressed, isNotNull);

        // First demote owner -> member: badge must update live via buildWhen fix
        await fs.collection('families').doc(fam.id).update({
          'memberRoles': {uidOwner: 'member'},
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Vai trò: Thành viên'), findsOneWidget);

        // Now revoke user's role completely: badge shows revoked & split action locks
        await fs.collection('families').doc(fam.id).update({
          'memberRoles': {uidOwner: 'revoked'},
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Quyền truy cập đã bị thu hồi'), findsOneWidget);
        final lockedBtn = tester.widget<FilledButton>(
          find.byKey(const Key('open_add_split_bill_button')),
        );
        expect(lockedBtn.onPressed, isNull);
        expect(find.text('Đã khóa (hết quyền)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
