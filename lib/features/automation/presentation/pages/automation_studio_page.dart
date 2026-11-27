import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../../../core/constants/app_assets.dart';
import '../../../../core/utils/vnd_amount.dart';
import '../../../../core/widgets/lifeos_design_system.dart';
import '../../domain/entities/automation_entities.dart';
import '../bloc/automation_bloc.dart';

enum _AutomationStudioTab { rules, templates, auditAndDryRun }

class AutomationStudioPage extends StatefulWidget {
  const AutomationStudioPage({super.key});

  @override
  State<AutomationStudioPage> createState() => _AutomationStudioPageState();
}

class _AutomationStudioPageState extends State<AutomationStudioPage> {
  _AutomationStudioTab _activeTab = _AutomationStudioTab.rules;

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);
    return BlocConsumer<AutomationBloc, AutomationState>(
      listenWhen: (p, n) =>
          p.feedbackMessage != n.feedbackMessage && n.feedbackMessage != null,
      listener: (ctx, state) {
        if (state.feedbackMessage != null) {
          LifeOsTopToast.show(ctx, state.feedbackMessage!);
        }
      },
      builder: (context, state) {
        final activeRulesCount = state.rules.where((r) => r.enabled).length;
        return Scaffold(
          body: LifeOsMintWaveCanvas(
            child: SafeArea(
              child: Column(
                children: [
                  const LifeOsTopBrandHeader(
                    title: 'Tự động hóa Thông minh',
                    showBackButton: true,
                  ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: AppSpacing.maxContentWidth,
                        ),
                        child: ListView(
                          key: const Key('automation_studio_list_view'),
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.xs,
                            AppSpacing.md,
                            AppSpacing.xxl,
                          ),
                          children: [
                            LifeOsMintHeroCard(
                              child: Row(
                                children: [
                                  const BananaGlassIcon(
                                    assetPath: AppAssets.ic3dAiSpark,
                                    fallbackIcon: Icons.auto_fix_high_rounded,
                                    size: 44,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Liên kết Sự kiện Đa mô-đun',
                                          softWrap: true,
                                          style: TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w800,
                                            color: c.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'Đang bật $activeRulesCount/${state.rules.length} quy tắc · Luôn xin xác nhận & bảo vệ chống lặp.',
                                          softWrap: true,
                                          style: TextStyle(
                                            fontSize: 12.4,
                                            color: c.textSecondary,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            LifeOsSegmentedPills<_AutomationStudioTab>(
                              key: const Key('automation_studio_tabs'),
                              options: const [
                                (
                                  _AutomationStudioTab.rules,
                                  'Quy tắc',
                                  Icons.rule_rounded,
                                ),
                                (
                                  _AutomationStudioTab.templates,
                                  'Mẫu gợi ý',
                                  Icons.lightbulb_outline_rounded,
                                ),
                                (
                                  _AutomationStudioTab.auditAndDryRun,
                                  'Thử & Nhật ký',
                                  Icons.fact_check_outlined,
                                ),
                              ],
                              selected: _activeTab,
                              onChanged: (next) =>
                                  setState(() => _activeTab = next),
                            ),
                            if (state.errorBanner != null) ...[
                              const SizedBox(height: 10),
                              _ErrorBannerCard(message: state.errorBanner!),
                            ],
                            const SizedBox(height: 12),
                            if (_activeTab == _AutomationStudioTab.rules)
                              ..._buildRulesSection(context, state, c),
                            if (_activeTab == _AutomationStudioTab.templates)
                              ..._buildTemplatesSection(context, state, c),
                            if (_activeTab ==
                                _AutomationStudioTab.auditAndDryRun)
                              ..._buildAuditAndDryRunSection(context, state, c),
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
      },
    );
  }

  List<Widget> _buildRulesSection(
    BuildContext context,
    AutomationState state,
    TammySemanticColors c,
  ) {
    return <Widget>[
      if (state.suggestions.isNotEmpty) ...[
        Text(
          'Đề xuất đang chờ bạn xác nhận',
          softWrap: true,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        ...state.suggestions.map(
          (sug) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: LifeOsSoftCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    sug.headlineVi,
                    softWrap: true,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sug.detailVi,
                    softWrap: true,
                    style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: FilledButton.tonalIcon(
                          onPressed: () {
                            context.read<AutomationBloc>().add(
                              AutomationSuggestionConfirmed(sug),
                            );
                            context.push(sug.targetRoute);
                          },
                          icon: const Icon(Icons.check_rounded, size: 17),
                          label: const Text('Thực hiện', softWrap: true),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: OutlinedButton(
                          onPressed: () {
                            context.read<AutomationBloc>().add(
                              AutomationSuggestionDismissed(sug.suggestionId),
                            );
                          },
                          child: const Text('Bỏ qua', softWrap: true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
      ],
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Text(
            'Danh sách Quy tắc Tự động hóa',
            softWrap: true,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: c.textPrimary,
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: OutlinedButton.icon(
              key: const Key('automation_create_rule_button'),
              onPressed: () => _openRuleEditorSheet(context, state),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Tạo quy tắc', softWrap: true),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      ...state.rules.map(
        (rule) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _RuleCard(
            rule: rule,
            onToggle: (val) {
              context.read<AutomationBloc>().add(
                AutomationRuleToggled(ruleId: rule.id, enabled: val),
              );
            },
            onDryRun: () => _runRuleDryRunPreview(context, state, rule),
            onEdit: () => _openRuleEditorSheet(context, state, existing: rule),
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildTemplatesSection(
    BuildContext context,
    AutomationState state,
    TammySemanticColors c,
  ) {
    return <Widget>[
      LifeOsSoftCard(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Gợi ý mẫu theo thói quen trên máy',
                    softWrap: true,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Phân tích hoàn toàn cục bộ trên thiết bị, không tự bật quy tắc khi chưa có sự đồng ý của bạn.',
                    softWrap: true,
                    style: TextStyle(fontSize: 12.2, color: c.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              label: 'Bật hoặc tắt gợi ý mẫu tự động hóa cục bộ',
              child: Switch.adaptive(
                key: const Key('automation_opt_out_switch'),
                value: state.personalizationOptIn,
                activeTrackColor: c.primary,
                onChanged: (val) {
                  context.read<AutomationBloc>().add(
                    AutomationPersonalizationOptInToggled(val),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (!state.personalizationOptIn)
        LifeOsSoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.visibility_off_rounded, color: c.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Bạn đã tắt gợi ý tự động hóa cá nhân hóa',
                      softWrap: true,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.8,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Hệ thống không thu thập hay đề xuất mẫu theo hành vi. Bạn vẫn có thể tự tạo quy tắc thủ công trong mục Quy tắc.',
                softWrap: true,
                style: TextStyle(fontSize: 12.4, color: c.textSecondary),
              ),
            ],
          ),
        )
      else if (state.templateRecommendations.isEmpty)
        LifeOsSoftCard(
          child: Text(
            'Tất cả mẫu phù hợp đã được kích hoạt hoặc chưa có mẫu mới.',
            softWrap: true,
            style: TextStyle(fontSize: 12.6, color: c.textSecondary),
          ),
        )
      else
        ...state.templateRecommendations.map(
          (tpl) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: LifeOsSoftCard(
              key: Key('automation_template_${tpl.templateId}'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _StatusChip(
                        icon: Icons.auto_awesome_rounded,
                        label: tpl.category.labelVi,
                        tone: LifeOsAccentTone.blue,
                      ),
                      if (!tpl.isSupported)
                        const _StatusChip(
                          icon: Icons.block_rounded,
                          label: 'Không hỗ trợ',
                          tone: LifeOsAccentTone.coral,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tpl.titleVi,
                    softWrap: true,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tpl.descriptionVi,
                    softWrap: true,
                    style: TextStyle(fontSize: 12.4, color: c.textSecondary),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.surfaceRaised,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: c.border.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Text(
                      'Vì sao gợi ý: ${tpl.explainWhyVi}',
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 12.2,
                        color: c.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!tpl.isSupported && tpl.unsupportedReasonVi != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      tpl.unsupportedReasonVi!,
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 12.2,
                        color: c.error,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: OutlinedButton.icon(
                          onPressed: () => _runRuleDryRunPreview(
                            context,
                            state,
                            tpl.proposedRule.copyWith(enabled: true),
                          ),
                          icon: const Icon(Icons.play_arrow_rounded, size: 18),
                          label: const Text('Chạy thử trước', softWrap: true),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: FilledButton.tonalIcon(
                          key: Key('automation_enable_tpl_${tpl.templateId}'),
                          onPressed: tpl.isSupported
                              ? () {
                                  context.read<AutomationBloc>().add(
                                    AutomationTemplateActivated(tpl),
                                  );
                                }
                              : null,
                          icon: const Icon(
                            Icons.check_circle_outline,
                            size: 18,
                          ),
                          label: const Text('Bật quy tắc', softWrap: true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _buildAuditAndDryRunSection(
    BuildContext context,
    AutomationState state,
    TammySemanticColors c,
  ) {
    final dryRun = state.lastDryRunReport;
    return <Widget>[
      LifeOsSoftCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Mô phỏng Dry-Run (0 ghi sổ thật)',
              softWrap: true,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Kiểm tra quy tắc sẽ khớp bản ghi nào và sinh hành động gì trên tập dữ liệu giả lập trước khi kích hoạt.',
              softWrap: true,
              style: TextStyle(fontSize: 12.3, color: c.textSecondary),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: FilledButton.tonalIcon(
                key: const Key('automation_run_dry_run_btn'),
                onPressed: () => _runBatchDryRunPreview(context, state),
                icon: const Icon(Icons.science_outlined, size: 18),
                label: const Text('Chạy thử toàn bộ quy tắc', softWrap: true),
              ),
            ),
            if (dryRun != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _StatusChip(
                    icon: Icons.verified_user_outlined,
                    label: dryRun.mutatedRepository
                        ? 'Có ghi sổ'
                        : '0 thay đổi dữ liệu',
                    tone: LifeOsAccentTone.emerald,
                  ),
                  _StatusChip(
                    icon: Icons.bolt_rounded,
                    label:
                        'Khớp ${dryRun.matchedRecords.length}/${dryRun.totalEventsEvaluated} sự kiện',
                    tone: LifeOsAccentTone.blue,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ...dryRun.matchedRecords.map(
                (m) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '• ${m.ruleNameVi}: ${m.plannedHeadlineVi} (${m.matchedConditionsSummaryVi})',
                    softWrap: true,
                    style: TextStyle(
                      fontSize: 12.2,
                      color: c.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              if (dryRun.skippedOrDeniedRecords.isNotEmpty)
                LifeOsDetailsDiscloseSection(
                  label:
                      'Xem ${dryRun.skippedOrDeniedRecords.length} mục bỏ qua/chặn',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: dryRun.skippedOrDeniedRecords
                        .map(
                          (s) => Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              '• [${s.ruleId}] ${s.reasonVi}',
                              softWrap: true,
                              style: TextStyle(
                                fontSize: 12,
                                color: c.textSecondary,
                              ),
                            ),
                          ),
                        )
                        .toList(growable: false),
                  ),
                ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 14),
      Text(
        'Nhật ký Thực thi Bất biến & Hoàn tác Bù trừ',
        softWrap: true,
        style: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w800,
          color: c.textPrimary,
        ),
      ),
      const SizedBox(height: 8),
      if (state.audits.isEmpty)
        LifeOsSoftCard(
          child: Text(
            'Chưa có nhật ký thực thi nào.',
            softWrap: true,
            style: TextStyle(fontSize: 12.6, color: c.textSecondary),
          ),
        )
      else
        ...state.audits.take(25).map((audit) {
          final alreadyUndone = audit.isUndoneIn(state.audits);
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: LifeOsSoftCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _auditStatusBadge(audit.status),
                            const SizedBox(height: 6),
                            Text(
                              audit.summaryVi,
                              softWrap: true,
                              style: TextStyle(
                                fontSize: 12.8,
                                fontWeight: FontWeight.w700,
                                color: c.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (audit.status == AutomationAuditStatus.executed &&
                          !alreadyUndone)
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: TextButton(
                            key: Key('automation_undo_${audit.auditId}'),
                            onPressed: () {
                              context.read<AutomationBloc>().add(
                                AutomationAuditUndoRequested(audit.auditId),
                              );
                            },
                            child: const Text('Hoàn tác', softWrap: true),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  LifeOsDetailsDiscloseSection(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Truy vết: ${audit.sourceEventId} -> ${audit.ruleId} (v${audit.ruleVersion}) -> ${audit.actionId ?? '-'} -> ${audit.operationId ?? '-'}',
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 11.8,
                            color: c.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (audit.executedActions.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Đã làm: ${audit.executedActions.join(", ")}',
                            softWrap: true,
                            style: TextStyle(fontSize: 11.8, color: c.success),
                          ),
                        ],
                        if (audit.skippedActions.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Đã bỏ qua/chặn: ${audit.skippedActions.join(", ")}',
                            softWrap: true,
                            style: TextStyle(fontSize: 11.8, color: c.warning),
                          ),
                        ],
                        if (audit.redactedErrorVi != null &&
                            audit.redactedErrorVi!.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Lý do: ${audit.redactedErrorVi}',
                            softWrap: true,
                            style: TextStyle(fontSize: 11.8, color: c.error),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
    ];
  }

  Widget _auditStatusBadge(AutomationAuditStatus status) {
    return switch (status) {
      AutomationAuditStatus.executed => const _StatusChip(
        icon: Icons.check_circle_outline,
        label: 'Đã thực thi',
        tone: LifeOsAccentTone.emerald,
      ),
      AutomationAuditStatus.suggested => const _StatusChip(
        icon: Icons.pending_actions_rounded,
        label: 'Đề xuất chờ duyệt',
        tone: LifeOsAccentTone.blue,
      ),
      AutomationAuditStatus.undone => const _StatusChip(
        icon: Icons.undo_rounded,
        label: 'Hoàn tác bù trừ',
        tone: LifeOsAccentTone.purple,
      ),
      AutomationAuditStatus.blockedPermission ||
      AutomationAuditStatus.blockedUnverifiedSource ||
      AutomationAuditStatus.blockedInvalidRule => const _StatusChip(
        icon: Icons.gpp_bad_outlined,
        label: 'Bị chặn quyền/an toàn',
        tone: LifeOsAccentTone.coral,
      ),
      AutomationAuditStatus.blockedLoopGuard => const _StatusChip(
        icon: Icons.loop_rounded,
        label: 'Chặn vòng lặp',
        tone: LifeOsAccentTone.amber,
      ),
      AutomationAuditStatus.deferredQuietHours => const _StatusChip(
        icon: Icons.nights_stay_outlined,
        label: 'Hoãn giờ yên tĩnh',
        tone: LifeOsAccentTone.neutral,
      ),
      _ => const _StatusChip(
        icon: Icons.info_outline_rounded,
        label: 'Đã bỏ qua/hủy',
        tone: LifeOsAccentTone.neutral,
      ),
    };
  }

  void _runRuleDryRunPreview(
    BuildContext context,
    AutomationState state,
    AutomationRuleEntity rule,
  ) {
    final uid = state.userId ?? 'preview_user';
    final sample = _sampleFixtureForTrigger(uid, rule.triggerKind, rule);
    context.read<AutomationBloc>().add(
      AutomationDryRunRequested(
        fixtureEvents: <AutomationDomainEvent>[sample],
        previewRule: rule,
      ),
    );
    setState(() => _activeTab = _AutomationStudioTab.auditAndDryRun);
  }

  void _runBatchDryRunPreview(BuildContext context, AutomationState state) {
    final uid = state.userId ?? 'preview_user';
    final fixtures = state.rules
        .map((r) => _sampleFixtureForTrigger(uid, r.triggerKind, r))
        .toList(growable: false);
    context.read<AutomationBloc>().add(
      AutomationDryRunRequested(fixtureEvents: fixtures),
    );
  }

  AutomationDomainEvent _sampleFixtureForTrigger(
    String uid,
    AutomationTriggerKind trigger,
    AutomationRuleEntity rule,
  ) {
    final now = DateTime(2026, 11, 27, 10, 0);
    return switch (trigger) {
      AutomationTriggerKind.incomeSalaryReceived => AutomationDomainEvent(
        eventId: 'dryrun_${rule.id}_salary',
        triggerKind: trigger,
        actorUserId: uid,
        occurredAt: now,
        amountMinor: rule.minAmountMinor > 0 ? rule.minAmountMinor : 15000000,
        title: 'Lương mẫu (Dry-Run)',
      ),
      AutomationTriggerKind.budgetNearLimit => AutomationDomainEvent(
        eventId: 'dryrun_${rule.id}_budget',
        triggerKind: trigger,
        actorUserId: uid,
        occurredAt: now,
        budgetUsedPct: rule.thresholdPct,
        title: 'Ăn uống (Dry-Run)',
      ),
      AutomationTriggerKind.documentExpiringSoon => AutomationDomainEvent(
        eventId: 'dryrun_${rule.id}_doc',
        triggerKind: trigger,
        actorUserId: uid,
        occurredAt: now,
        daysUntilExpiry: rule.leadDays > 0 ? rule.leadDays - 1 : 7,
        title: 'Bảo hiểm xe (Dry-Run)',
      ),
      AutomationTriggerKind.calendarEventStartingSoon => AutomationDomainEvent(
        eventId: 'dryrun_${rule.id}_cal',
        triggerKind: trigger,
        actorUserId: uid,
        occurredAt: now,
        minutesUntilStart: 15,
        title: 'Họp định kỳ (Dry-Run)',
      ),
      _ => AutomationDomainEvent(
        eventId: 'dryrun_${rule.id}_generic',
        triggerKind: trigger,
        actorUserId: uid,
        occurredAt: now,
        amountMinor: rule.minAmountMinor > 0 ? rule.minAmountMinor : 150000,
        title: 'Dữ liệu mẫu ${trigger.labelVi}',
      ),
    };
  }

  Future<void> _openRuleEditorSheet(
    BuildContext context,
    AutomationState state, {
    AutomationRuleEntity? existing,
  }) async {
    final bloc = context.read<AutomationBloc>();
    final uid = state.userId ?? existing?.ownerId ?? 'u_local';
    final savedRule = await showModalBottomSheet<AutomationRuleEntity>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _BoundedRuleEditorSheet(ownerId: uid, existing: existing),
    );
    if (savedRule != null && context.mounted) {
      bloc.add(AutomationRuleSaved(savedRule));
    }
  }
}

class _RuleCard extends StatelessWidget {
  final AutomationRuleEntity rule;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDryRun;
  final VoidCallback onEdit;

  const _RuleCard({
    required this.rule,
    required this.onToggle,
    required this.onDryRun,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);
    final status = rule.runtimeStatus;
    final statusChip = switch (status) {
      AutomationRuleStatus.active => const _StatusChip(
        icon: Icons.check_circle_rounded,
        label: 'Đang bật',
        tone: LifeOsAccentTone.emerald,
      ),
      AutomationRuleStatus.disabled => const _StatusChip(
        icon: Icons.pause_circle_outline_rounded,
        label: 'Đã tắt',
        tone: LifeOsAccentTone.neutral,
      ),
      AutomationRuleStatus.stoppedError => const _StatusChip(
        icon: Icons.error_outline_rounded,
        label: 'Đã dừng do lỗi',
        tone: LifeOsAccentTone.coral,
      ),
    };

    return LifeOsSoftCard(
      key: Key('automation_rule_card_${rule.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rule.nameVi,
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 13.8,
                        fontWeight: FontWeight.w800,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rule.descriptionVi,
                      softWrap: true,
                      style: TextStyle(fontSize: 12.3, color: c.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        statusChip,
                        _StatusChip(
                          icon: rule.scope == AutomationRuleScope.family
                              ? Icons.groups_outlined
                              : Icons.person_outline_rounded,
                          label: rule.scope.labelVi,
                          tone: LifeOsAccentTone.blue,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch.adaptive(
                key: Key('automation_rule_switch_${rule.id}'),
                value: rule.enabled,
                activeTrackColor: c.primary,
                onChanged: status == AutomationRuleStatus.stoppedError
                    ? null
                    : onToggle,
              ),
            ],
          ),
          if (rule.validationErrorVi != null &&
              rule.validationErrorVi!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              rule.validationErrorVi!,
              softWrap: true,
              style: TextStyle(
                fontSize: 12,
                color: c.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 8),
          LifeOsDetailsDiscloseSection(
            toggleKey: Key('automation_rule_details_${rule.id}'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Kích hoạt: ${rule.triggerKind.labelVi} -> ${rule.actionKind.labelVi}',
                  softWrap: true,
                  style: TextStyle(fontSize: 12, color: c.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(
                  'Phiên bản v${rule.version} · Ưu tiên ${rule.priority} · Ngưỡng tối thiểu: ${VndAmount.format(rule.minAmountMinor)} · Xác nhận trước khi ghi: ${rule.requiresUserConfirmation ? "Bật" : "Không"}',
                  softWrap: true,
                  style: TextStyle(
                    fontSize: 11.8,
                    color: c.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: OutlinedButton.icon(
                        onPressed: onDryRun,
                        icon: const Icon(Icons.play_arrow_rounded, size: 17),
                        label: const Text('Chạy thử', softWrap: true),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: OutlinedButton.icon(
                        onPressed: onEdit,
                        icon: const Icon(Icons.tune_rounded, size: 17),
                        label: const Text('Chỉnh điều kiện', softWrap: true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BoundedRuleEditorSheet extends StatefulWidget {
  final String ownerId;
  final AutomationRuleEntity? existing;

  const _BoundedRuleEditorSheet({required this.ownerId, this.existing});

  @override
  State<_BoundedRuleEditorSheet> createState() =>
      _BoundedRuleEditorSheetState();
}

class _BoundedRuleEditorSheetState extends State<_BoundedRuleEditorSheet> {
  late TextEditingController _nameCtrl;
  late TextEditingController _minAmountCtrl;
  late AutomationTriggerKind _trigger;
  late AutomationActionKind _action;
  late int _thresholdPct;
  late int _leadDays;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _trigger = e?.triggerKind ?? AutomationTriggerKind.incomeSalaryReceived;
    _action =
        e?.actionKind ?? AutomationActionKind.suggestSalaryBudgetAllocation;
    _nameCtrl = TextEditingController(
      text: e?.nameVi ?? '${_trigger.labelVi} -> ${_action.labelVi}',
    );
    _minAmountCtrl = TextEditingController(
      text: '${e?.minAmountMinor ?? 100000}',
    );
    _thresholdPct = e?.thresholdPct ?? 80;
    _leadDays = e?.leadDays ?? 30;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _minAmountCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);
    final minAmt = int.tryParse(_minAmountCtrl.text.trim()) ?? 0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        MediaQuery.of(context).viewInsets.bottom + AppSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.existing == null
                  ? 'Tạo Quy tắc An toàn (DSL giới hạn)'
                  : 'Chỉnh sửa Quy tắc Tự động hóa',
              softWrap: true,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Tên quy tắc',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<AutomationTriggerKind>(
              initialValue: _trigger,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Khi xảy ra sự kiện',
                border: OutlineInputBorder(),
              ),
              items: AutomationTriggerKind.values
                  .map(
                    (t) => DropdownMenuItem(
                      value: t,
                      child: Text(t.labelVi, softWrap: true),
                    ),
                  )
                  .toList(growable: false),
              onChanged: widget.existing != null
                  ? null
                  : (v) {
                      if (v != null) setState(() => _trigger = v);
                    },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<AutomationActionKind>(
              initialValue: _action,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Hành động đề xuất (Allowlist)',
                border: OutlineInputBorder(),
              ),
              items: AutomationActionKind.values
                  .map(
                    (a) => DropdownMenuItem(
                      value: a,
                      child: Text(a.labelVi, softWrap: true),
                    ),
                  )
                  .toList(growable: false),
              onChanged: widget.existing != null
                  ? null
                  : (v) {
                      if (v != null) setState(() => _action = v);
                    },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _minAmountCtrl,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Ngưỡng số tiền tối thiểu (VND)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: c.surfaceRaised,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.border),
              ),
              child: Text(
                'Xem trước tác động: Khi "${_trigger.labelVi}" (>= ${VndAmount.format(minAmt < 0 ? 0 : minAmt)}), hệ thống tạo đề xuất "${_action.labelVi}" (luôn chờ xác nhận, không tự trừ tiền).',
                softWrap: true,
                style: TextStyle(
                  fontSize: 12.2,
                  color: c.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Hủy', softWrap: true),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: FilledButton(
                    onPressed: () {
                      final now = DateTime.now();
                      final parsedMin =
                          int.tryParse(_minAmountCtrl.text.trim()) ?? -1;
                      final base = widget.existing;
                      final rule = base != null
                          ? base.copyWith(
                              nameVi: _nameCtrl.text.trim(),
                              minAmountMinor: parsedMin,
                              thresholdPct: _thresholdPct,
                              leadDays: _leadDays,
                              updatedAt: now,
                            )
                          : AutomationRuleEntity(
                              id: 'custom_${now.millisecondsSinceEpoch}',
                              ownerId: widget.ownerId,
                              scope: AutomationRuleScope.personal,
                              nameVi: _nameCtrl.text.trim(),
                              descriptionVi:
                                  'Quy tắc tạo thủ công với cơ chế xác nhận an toàn.',
                              triggerKind: _trigger,
                              actionKind: _action,
                              enabled: true,
                              requiresUserConfirmation: true,
                              minAmountMinor: parsedMin,
                              thresholdPct: _thresholdPct,
                              leadDays: _leadDays,
                              createdAt: now,
                              updatedAt: now,
                            );
                      Navigator.of(context).pop(rule);
                    },
                    child: const Text('Lưu quy tắc', softWrap: true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final LifeOsAccentTone tone;

  const _StatusChip({
    required this.icon,
    required this.label,
    required this.tone,
  });

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = tone.resolve(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              softWrap: true,
              style: TextStyle(
                fontSize: 11.4,
                fontWeight: FontWeight.w700,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBannerCard extends StatelessWidget {
  final String message;

  const _ErrorBannerCard({required this.message});

  @override
  Widget build(BuildContext context) {
    final c = TammySemanticColors.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.errorSubtle,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.error.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: c.error, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              softWrap: true,
              style: TextStyle(
                fontSize: 12.4,
                fontWeight: FontWeight.w700,
                color: c.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
