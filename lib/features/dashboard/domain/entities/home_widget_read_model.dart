import 'package:equatable/equatable.dart';
import '../../../../core/utils/vnd_amount.dart';
import 'dashboard_entities.dart';

/// Pure-Dart read model for Home-Screen Widgets (`M01.04`).
///
/// Security invariants:
/// - Explicitly bound to [uid] and monotonically increasing [generation] so
///   switching accounts (`A -> B -> A`) cannot surface stale balances.
/// - When [hideBalances] is `true`, all monetary strings are masked AND all
///   raw integer minor fields are redacted to `0`.
class HomeWidgetReadModel extends Equatable {
  static const String maskedAmountLabel = '•••••• ₫';

  final String uid;
  final int generation;
  final String widgetId;
  final bool hideBalances;
  final DateTime updatedAtUtc;
  final String netWorthLabel;
  final String monthlyIncomeLabel;
  final String monthlyExpenseLabel;
  final String todayExpenseLabel;
  final String safeDailyLabel;
  final int netWorthMinor;
  final int monthlyIncomeMinor;
  final int monthlyExpenseMinor;
  final int todayExpenseMinor;
  final int dailySafeToSpendMinor;
  final String wealthBadge;
  final String groupTitle;
  final String groupStatus;
  final String runwayLabel;
  final int dailyUsedPct;
  final int groupMemberCount;

  const HomeWidgetReadModel({
    required this.uid,
    required this.generation,
    required this.widgetId,
    required this.hideBalances,
    required this.updatedAtUtc,
    required this.netWorthLabel,
    required this.monthlyIncomeLabel,
    required this.monthlyExpenseLabel,
    required this.todayExpenseLabel,
    required this.safeDailyLabel,
    required this.netWorthMinor,
    required this.monthlyIncomeMinor,
    required this.monthlyExpenseMinor,
    required this.todayExpenseMinor,
    required this.dailySafeToSpendMinor,
    required this.wealthBadge,
    required this.groupTitle,
    required this.groupStatus,
    required this.runwayLabel,
    required this.dailyUsedPct,
    required this.groupMemberCount,
  });

  factory HomeWidgetReadModel.fromDashboard({
    required String uid,
    required int generation,
    required String widgetId,
    required TodayDashboardEntity dashboard,
    required bool hideBalances,
    required String wealthBadge,
    required String groupTitle,
    required String groupStatus,
    required String runwayLabel,
    required int dailyUsedPct,
    required int groupMemberCount,
    DateTime? updatedAt,
  }) {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) {
      throw ArgumentError.value(uid, 'uid', 'Widget read model requires uid');
    }
    final tsUtc = (updatedAt ?? dashboard.updatedAt ?? DateTime.now()).toUtc();
    if (hideBalances) {
      return HomeWidgetReadModel(
        uid: cleanUid,
        generation: generation,
        widgetId: widgetId,
        hideBalances: true,
        updatedAtUtc: tsUtc,
        netWorthLabel: maskedAmountLabel,
        monthlyIncomeLabel: '+$maskedAmountLabel',
        monthlyExpenseLabel: '-$maskedAmountLabel',
        todayExpenseLabel: maskedAmountLabel,
        safeDailyLabel: maskedAmountLabel,
        netWorthMinor: 0,
        monthlyIncomeMinor: 0,
        monthlyExpenseMinor: 0,
        todayExpenseMinor: 0,
        dailySafeToSpendMinor: 0,
        wealthBadge: wealthBadge,
        groupTitle: groupTitle,
        groupStatus: 'Chế độ riêng tư đang bật',
        runwayLabel: runwayLabel,
        dailyUsedPct: 0,
        groupMemberCount: groupMemberCount,
      );
    }
    return HomeWidgetReadModel(
      uid: cleanUid,
      generation: generation,
      widgetId: widgetId,
      hideBalances: false,
      updatedAtUtc: tsUtc,
      netWorthLabel: VndAmount.format(dashboard.netWorthMinor),
      monthlyIncomeLabel: '+${VndAmount.format(dashboard.monthlyIncomeMinor)}',
      monthlyExpenseLabel:
          '-${VndAmount.format(dashboard.monthlyExpenseMinor)}',
      todayExpenseLabel: VndAmount.format(dashboard.todayExpenseMinor),
      safeDailyLabel: VndAmount.format(dashboard.dailySafeToSpendMinor),
      netWorthMinor: dashboard.netWorthMinor,
      monthlyIncomeMinor: dashboard.monthlyIncomeMinor,
      monthlyExpenseMinor: dashboard.monthlyExpenseMinor,
      todayExpenseMinor: dashboard.todayExpenseMinor,
      dailySafeToSpendMinor: dashboard.dailySafeToSpendMinor,
      wealthBadge: wealthBadge,
      groupTitle: groupTitle,
      groupStatus: groupStatus,
      runwayLabel: runwayLabel,
      dailyUsedPct: dailyUsedPct,
      groupMemberCount: groupMemberCount,
    );
  }

  bool isStale({
    Duration maxAge = const Duration(minutes: 30),
    DateTime? nowUtc,
  }) {
    final ref = (nowUtc ?? DateTime.now()).toUtc();
    return ref.difference(updatedAtUtc) > maxAge;
  }

  bool matchesSession({
    required String? activeUid,
    required int activeGeneration,
  }) {
    if (activeUid == null || activeUid.trim().isEmpty) return false;
    return uid == activeUid.trim() && generation == activeGeneration;
  }

  @override
  List<Object?> get props => [
    uid,
    generation,
    widgetId,
    hideBalances,
    updatedAtUtc,
    netWorthLabel,
    monthlyIncomeLabel,
    monthlyExpenseLabel,
    todayExpenseLabel,
    safeDailyLabel,
    netWorthMinor,
    monthlyIncomeMinor,
    monthlyExpenseMinor,
    todayExpenseMinor,
    dailySafeToSpendMinor,
    wealthBadge,
    groupTitle,
    groupStatus,
    runwayLabel,
    dailyUsedPct,
    groupMemberCount,
  ];
}

/// Coordinates multi-account snapshot isolation (`A -> B -> A`) and privacy cache invalidation.
class HomeWidgetSyncGuard {
  String? _activeUid;
  int _generation = 0;
  final Map<String, HomeWidgetReadModel> _snapshots =
      <String, HomeWidgetReadModel>{};

  String? get activeUid => _activeUid;
  int get generation => _generation;
  Map<String, HomeWidgetReadModel> get snapshots =>
      Map<String, HomeWidgetReadModel>.unmodifiable(_snapshots);

  /// Binds a user session, bumping generation and purging any prior user's cache.
  int bindSession(String? uid) {
    final normalized = (uid == null || uid.trim().isEmpty) ? null : uid.trim();
    if (_activeUid != normalized) {
      _snapshots.clear();
      _generation += 1;
      _activeUid = normalized;
    }
    return _generation;
  }

  /// Clears all widget read-models on sign-out and bumps generation so any
  /// re-login (even back to the same account `A -> B -> A`) starts fresh.
  void clearOnSignOut() {
    _snapshots.clear();
    _generation += 1;
    _activeUid = null;
  }

  bool storeSnapshot(HomeWidgetReadModel model) {
    if (!model.matchesSession(
      activeUid: _activeUid,
      activeGeneration: _generation,
    )) {
      return false;
    }
    _snapshots[model.widgetId] = model;
    return true;
  }

  HomeWidgetReadModel? snapshotFor({
    required String widgetId,
    required String? activeUid,
    required int activeGeneration,
  }) {
    final item = _snapshots[widgetId];
    if (item == null) return null;
    if (!item.matchesSession(
      activeUid: activeUid,
      activeGeneration: activeGeneration,
    )) {
      return null;
    }
    return item;
  }
}
