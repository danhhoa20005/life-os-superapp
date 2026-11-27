import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../../../core/services/native_secure_vault_bridge.dart';
import '../../../../core/utils/vnd_amount.dart';
import '../../../../core/widgets/lifeos_design_system.dart';
import '../../../authentication/presentation/bloc/auth_bloc.dart';
import '../../../dashboard/presentation/bloc/dashboard_bloc.dart';
import '../bloc/pro_utilities_bloc.dart';

class ProUtilityToolEntry {
  final String id;
  final String route;
  final String badge;
  final String title;
  final String subtitle;
  final IconData icon;
  final LifeOsAccentTone tone;

  const ProUtilityToolEntry({
    required this.id,
    required this.route,
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tone,
  });
}

/// UID-scoped pinned & recent Pro tool preferences with strict isolation across accounts.
class ProUtilitiesHubPrefsStore {
  static final Map<String, ({Set<String> pinned, List<String> recent})>
  _memoryByUid = {};

  static String _vaultKey(String userId) => 'pro_hub_prefs_v1_$userId';

  static ({Set<String> pinned, List<String> recent}) readMemory(String userId) {
    if (userId.trim().isEmpty) {
      return (pinned: <String>{}, recent: const <String>[]);
    }
    final found = _memoryByUid[userId];
    if (found == null) {
      return (pinned: <String>{}, recent: const <String>[]);
    }
    return (
      pinned: Set<String>.from(found.pinned),
      recent: List<String>.from(found.recent),
    );
  }

  static Future<({Set<String> pinned, List<String> recent})> loadForUser(
    String userId,
  ) async {
    if (userId.trim().isEmpty) {
      return (pinned: <String>{}, recent: const <String>[]);
    }
    final inMem = _memoryByUid[userId];
    if (inMem != null) {
      return readMemory(userId);
    }
    try {
      final raw = await NativeSecureVaultBridge.instance.readSecret(
        _vaultKey(userId),
      );
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> && decoded['uid'] == userId) {
          final pinned = ((decoded['pinned'] as List?) ?? const [])
              .map((e) => e.toString())
              .toSet();
          final recent = ((decoded['recent'] as List?) ?? const [])
              .map((e) => e.toString())
              .toList();
          _memoryByUid[userId] = (pinned: pinned, recent: recent);
          return readMemory(userId);
        }
      }
    } catch (_) {
      // Ignore unavailable native bridge in pure unit tests.
    }
    return (pinned: <String>{}, recent: const <String>[]);
  }

  static Future<({Set<String> pinned, List<String> recent})> togglePinned(
    String userId,
    String toolId,
  ) async {
    if (userId.trim().isEmpty) {
      return (pinned: <String>{}, recent: const <String>[]);
    }
    final curr = readMemory(userId);
    if (curr.pinned.contains(toolId)) {
      curr.pinned.remove(toolId);
    } else {
      curr.pinned.add(toolId);
    }
    _memoryByUid[userId] = curr;
    await _persist(userId, curr);
    return readMemory(userId);
  }

  static Future<({Set<String> pinned, List<String> recent})> recordVisited(
    String userId,
    String toolId,
  ) async {
    if (userId.trim().isEmpty) {
      return (pinned: <String>{}, recent: const <String>[]);
    }
    final curr = readMemory(userId);
    final nextRecent = <String>[
      toolId,
      ...curr.recent.where((id) => id != toolId),
    ].take(4).toList();
    final updated = (pinned: curr.pinned, recent: nextRecent);
    _memoryByUid[userId] = updated;
    await _persist(userId, updated);
    return readMemory(userId);
  }

  static Future<void> _persist(
    String userId,
    ({Set<String> pinned, List<String> recent}) data,
  ) async {
    try {
      await NativeSecureVaultBridge.instance.writeSecret(
        key: _vaultKey(userId),
        value: jsonEncode(<String, dynamic>{
          'uid': userId,
          'pinned': data.pinned.toList(),
          'recent': data.recent,
        }),
      );
    } catch (_) {
      // Ignore unavailable native bridge in pure unit tests.
    }
  }

  static void resetForTest() {
    _memoryByUid.clear();
  }
}

/// Unified Hub surfacing all Paid-Market Replacement Suites natively inside LifeOS (`0₫`).
class ProUtilitiesHubPage extends StatefulWidget {
  const ProUtilitiesHubPage({super.key});

  /// Canonical deduplicated Pro Utilities tool registry (unique ids & unique routes).
  static const List<ProUtilityToolEntry> toolRegistry = <ProUtilityToolEntry>[
    ProUtilityToolEntry(
      id: 'subs_warranty',
      route: '/subscriptions-warranty',
      badge: 'Thuê bao & Thiết bị',
      title: 'Radar Gói Đăng ký & Phiếu Bảo hành',
      subtitle: 'Theo dõi phí gia hạn hằng tháng và hạn bảo hành đồ gia dụng.',
      icon: Icons.radar_rounded,
      tone: LifeOsAccentTone.emerald,
    ),
    ProUtilityToolEntry(
      id: 'wealth_tools',
      route: '/wealth-tools',
      badge: 'Tài chính cá nhân',
      title: 'Quét Bill AI, Tính Lãi Vay & Tự do FIRE',
      subtitle:
          'Tách nhanh hóa đơn, tính lịch trả góp và lập mục tiêu tiết kiệm.',
      icon: Icons.calculate_outlined,
      tone: LifeOsAccentTone.blue,
    ),
    ProUtilityToolEntry(
      id: 'habits_focus',
      route: '/habits-focus',
      badge: 'Thói quen mỗi ngày',
      title: 'Chuỗi Thói quen, Uống Nước & Pomodoro',
      subtitle:
          'Đồng hồ tập trung 25p/45p, nhắc uống nước và giữ kỷ luật chi tiêu.',
      icon: Icons.local_fire_department_outlined,
      tone: LifeOsAccentTone.amber,
    ),
    ProUtilityToolEntry(
      id: 'social_travel',
      route: '/social-ledger-travel',
      badge: 'Gia đình & Chuyến đi',
      title: 'Sổ Hiếu Hỷ & Hành lý Du lịch',
      subtitle: 'Ghi chép tiền mừng cưới hai chiều và danh sách đồ mang đi xa.',
      icon: Icons.card_giftcard_rounded,
      tone: LifeOsAccentTone.purple,
    ),
  ];

  @override
  State<ProUtilitiesHubPage> createState() => _ProUtilitiesHubPageState();
}

class _ProUtilitiesHubPageState extends State<ProUtilitiesHubPage> {
  String? _loadedUserId;
  Set<String> _pinnedIds = <String>{};
  List<String> _recentIds = const <String>[];

  void _syncUser(String userId) {
    if (_loadedUserId == userId) return;
    _loadedUserId = userId;
    _pinnedIds = <String>{};
    _recentIds = const <String>[];
    if (userId.isEmpty) return;
    ProUtilitiesHubPrefsStore.loadForUser(userId).then((loaded) {
      if (!mounted || _loadedUserId != userId) return;
      setState(() {
        _pinnedIds = loaded.pinned;
        _recentIds = loaded.recent;
      });
    });
  }

  String _metricForTool(
    String toolId, {
    required int subscriptionsCount,
    required int warrantiesCount,
    required int netWorthMinor,
    required int habitsCount,
    required int completedPomodoros,
    required int giftGaveMinor,
    required int giftReceivedMinor,
  }) => switch (toolId) {
    'subs_warranty' =>
      '$subscriptionsCount gói đăng ký · $warrantiesCount phiếu bảo hành',
    'wealth_tools' => 'Tài sản ròng: ${VndAmount.format(netWorthMinor)}',
    'habits_focus' =>
      '$habitsCount thói quen · $completedPomodoros phiên hôm nay',
    'social_travel' =>
      'Đi mừng: ${VndAmount.formatCompact(giftGaveMinor)} · Nhận: ${VndAmount.formatCompact(giftReceivedMinor)}',
    _ => '',
  };

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);
    var userId = '';
    try {
      userId = context.select((AuthBloc b) => b.state.user?.id ?? '');
    } catch (_) {}
    _syncUser(userId);

    final proSummary = context.select((ProUtilitiesBloc b) {
      final s = b.state;
      return (
        monthlySubBurnMinor: s.totalMonthlySubBurnMinor,
        waterMl: s.todayWellness.waterMl,
        focusMinutes: s.todayWellness.focusMinutes,
        giftCount: s.giftEntries.length,
        subscriptionsCount: s.subscriptionsOnly.length,
        warrantiesCount: s.warrantiesOnly.length,
        habitsCount: s.habits.length,
        completedPomodoros: s.todayWellness.completedPomodoros,
        giftGaveMinor: s.totalGiftGaveMinor,
        giftReceivedMinor: s.totalGiftReceivedMinor,
      );
    });
    final netWorthMinor = context.select(
      (DashboardBloc b) => b.state.data.netWorthMinor,
    );

    // Order pinned tools first cleanly without duplicating entries.
    final orderedTools = <ProUtilityToolEntry>[
      ...ProUtilitiesHubPage.toolRegistry.where(
        (t) => _pinnedIds.contains(t.id),
      ),
      ...ProUtilitiesHubPage.toolRegistry.where(
        (t) => !_pinnedIds.contains(t.id),
      ),
    ];

    return Scaffold(
      body: LifeOsMintWaveCanvas(
        child: SafeArea(
          child: Column(
            children: [
              const LifeOsTopBrandHeader(
                title: 'Tiện ích Pro Tích hợp',
                showBackButton: true,
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppSpacing.maxContentWidth,
                    ),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        4,
                        AppSpacing.md,
                        AppSpacing.xxl,
                      ),
                      children: [
                        // 1. Summary Card
                        LifeOsMintHeroCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const LifeOsIconSquircle(
                                    icon: Icons.workspace_premium_rounded,
                                    tone: LifeOsAccentTone.emerald,
                                    solidFill: true,
                                    size: 46,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Công cụ Quản lý Nâng cao',
                                          style: TextStyle(
                                            fontSize: 16.5,
                                            fontWeight: FontWeight.w800,
                                            color: c.textPrimary,
                                          ),
                                        ),
                                        Text(
                                          'Thuê bao · Lãi vay · Thói quen · Sổ Hiếu Hỷ',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: c.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 22),
                              IntrinsicHeight(
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: _MiniHubMetric(
                                        label: 'Phí định kỳ/tháng',
                                        value: VndAmount.formatCompact(
                                          proSummary.monthlySubBurnMinor,
                                        ),
                                        color: c.primary,
                                      ),
                                    ),
                                    VerticalDivider(
                                      width: 12,
                                      color: c.separator,
                                    ),
                                    Expanded(
                                      child: _MiniHubMetric(
                                        label: 'Nước & Tập trung',
                                        value:
                                            '${proSummary.waterMl}ml · ${proSummary.focusMinutes}p',
                                        color: c.primary,
                                      ),
                                    ),
                                    VerticalDivider(
                                      width: 12,
                                      color: c.separator,
                                    ),
                                    Expanded(
                                      child: _MiniHubMetric(
                                        label: 'Sổ Hiếu Hỷ',
                                        value: '${proSummary.giftCount} mục',
                                        color: c.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (_recentIds.isNotEmpty) ...[
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: _recentIds
                                .map(
                                  (rid) => ProUtilitiesHubPage.toolRegistry
                                      .where((t) => t.id == rid)
                                      .firstOrNull,
                                )
                                .whereType<ProUtilityToolEntry>()
                                .map(
                                  (tool) => ActionChip(
                                    avatar: Icon(tool.icon, size: 15),
                                    label: Text('Gần đây: ${tool.badge}'),
                                    onPressed: () {
                                      if (userId.isNotEmpty) {
                                        ProUtilitiesHubPrefsStore.recordVisited(
                                          userId,
                                          tool.id,
                                        );
                                      }
                                      context.push(tool.route);
                                    },
                                  ),
                                )
                                .toList(),
                          ),
                          const SizedBox(height: 12),
                        ],
                        for (final tool in orderedTools) ...[
                          _ProSuiteModuleCard(
                            icon: tool.icon,
                            tone: tool.tone,
                            replacesBadge: tool.badge,
                            title: tool.title,
                            subtitle: tool.subtitle,
                            metricLine: _metricForTool(
                              tool.id,
                              subscriptionsCount: proSummary.subscriptionsCount,
                              warrantiesCount: proSummary.warrantiesCount,
                              netWorthMinor: netWorthMinor,
                              habitsCount: proSummary.habitsCount,
                              completedPomodoros: proSummary.completedPomodoros,
                              giftGaveMinor: proSummary.giftGaveMinor,
                              giftReceivedMinor: proSummary.giftReceivedMinor,
                            ),
                            isPinned: _pinnedIds.contains(tool.id),
                            onTogglePin: userId.isEmpty
                                ? null
                                : () async {
                                    final next =
                                        await ProUtilitiesHubPrefsStore.togglePinned(
                                          userId,
                                          tool.id,
                                        );
                                    if (!mounted) return;
                                    setState(() {
                                      _pinnedIds = next.pinned;
                                      _recentIds = next.recent;
                                    });
                                  },
                            onTap: () {
                              if (userId.isNotEmpty) {
                                ProUtilitiesHubPrefsStore.recordVisited(
                                  userId,
                                  tool.id,
                                ).then((next) {
                                  if (!mounted) return;
                                  setState(() {
                                    _pinnedIds = next.pinned;
                                    _recentIds = next.recent;
                                  });
                                });
                              }
                              context.push(tool.route);
                            },
                          ),
                          const SizedBox(height: 12),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniHubMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MiniHubMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            label,
            style: TextStyle(fontSize: 11.5, color: c.textSecondary),
          ),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13.8,
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _ProSuiteModuleCard extends StatelessWidget {
  final IconData icon;
  final LifeOsAccentTone tone;
  final String replacesBadge;
  final String title;
  final String subtitle;
  final String metricLine;
  final VoidCallback onTap;
  final bool isPinned;
  final VoidCallback? onTogglePin;

  const _ProSuiteModuleCard({
    required this.icon,
    required this.tone,
    required this.replacesBadge,
    required this.title,
    required this.subtitle,
    required this.metricLine,
    required this.onTap,
    this.isPinned = false,
    this.onTogglePin,
  });

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);
    return LifeOsSoftCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              LifeOsIconSquircle(
                icon: icon,
                tone: tone,
                size: 46,
                iconSize: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LifeOsStatusPill(label: replacesBadge, tone: tone),
                    const SizedBox(height: 5),
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: c.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTogglePin != null)
                IconButton(
                  tooltip: isPinned ? 'Bỏ ghim công cụ' : 'Ghim công cụ',
                  onPressed: onTogglePin,
                  icon: Icon(
                    isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                    size: 18,
                    color: isPinned ? c.primary : c.textSecondary,
                  ),
                ),
              Icon(Icons.chevron_right_rounded, color: c.textSecondary),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 13,
              height: 1.38,
              color: c.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: c.surfaceRaised,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.auto_graph_rounded, size: 15, color: c.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    metricLine,
                    softWrap: true,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
