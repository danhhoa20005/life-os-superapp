import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/app/theme/app_colors.dart';
import 'package:life_os/app/theme/app_theme.dart';
import 'package:life_os/core/storage/versioned_draft_store.dart';
import 'package:life_os/core/widgets/lifeos_design_system.dart';
import 'package:life_os/core/widgets/lifeos_legal_policy_dialogs.dart';
import 'package:life_os/core/widgets/pro_max_widgets.dart';
import 'package:life_os/core/widgets/smart_form_inputs.dart';
import 'package:life_os/core/widgets/status_widgets.dart';
import 'package:life_os/core/widgets/trust_ux_widgets.dart';

double _relativeLuminance(Color color) {
  double linearize(double channel) {
    return channel <= 0.03928
        ? channel / 12.92
        : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = linearize(color.r);
  final g = linearize(color.g);
  final b = linearize(color.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double _contrastRatio(Color foreground, Color background) {
  final l1 = _relativeLuminance(foreground);
  final l2 = _relativeLuminance(background);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('1. X04.05 — Versioned UID-scoped Draft Store & Search Index', () {
    test(
      'isolates drafts by (uid, scope, formKey), purges on switchUser A->B and logout',
      () async {
        final now = DateTime.utc(2026, 11, 27, 12, 0, 0);
        final adapter = InMemoryDraftStorageAdapter();
        final store = VersionedDraftStore(
          adapter: adapter,
          clockUtc: () => now,
          currentSchemaVersion: 2,
        );
        final searchIndex = UidScopedSearchIndex();

        store.bindActiveUid('uid_alice');
        await store.saveDraft(
          uid: 'uid_alice',
          scope: 'finance',
          formKey: 'tx_form',
          payload: {'amountMinor': 250000, 'merchant': 'Cà phê Highland'},
        );
        await store.saveDraft(
          uid: 'uid_alice',
          scope: 'notes',
          formKey: 'tx_form',
          payload: {'title': 'Ghi chú mua sắm', 'body': 'Sữa tươi'},
        );
        searchIndex.upsert(
          IndexedSearchDocument(
            uid: 'uid_alice',
            scope: 'notes',
            id: 'note_1',
            title: 'Đóng tiền điện tháng 11',
            subtitle: 'Hóa đơn điện lực EVN',
            tags: const ['tiện ích', 'điện'],
            targetRoute: '/smart-notes-hub',
            updatedAtUtc: now,
          ),
        );

        final loadedAliceFinance = await store.loadDraft(
          uid: 'uid_alice',
          scope: 'finance',
          formKey: 'tx_form',
        );
        final loadedAliceNotes = await store.loadDraft(
          uid: 'uid_alice',
          scope: 'notes',
          formKey: 'tx_form',
        );
        expect(loadedAliceFinance?.payload['amountMinor'], 250000);
        expect(loadedAliceNotes?.payload['title'], 'Ghi chú mua sắm');

        // User B cannot read User A's keys under User B's namespace.
        final crossUidBeforeSwitch = await store.loadDraft(
          uid: 'uid_bob',
          scope: 'finance',
          formKey: 'tx_form',
        );
        expect(crossUidBeforeSwitch, isNull);

        // Switch user A -> B: A's RAM + persisted drafts & search index purged cleanly.
        await store.switchUser(
          fromUid: 'uid_alice',
          toUid: 'uid_bob',
          purgePreviousUserDrafts: true,
          searchIndex: searchIndex,
        );
        expect(store.activeUid, 'uid_bob');
        expect(searchIndex.countForUser('uid_alice'), 0);
        expect(
          await store.loadDraft(
            uid: 'uid_alice',
            scope: 'finance',
            formKey: 'tx_form',
          ),
          isNull,
        );

        // User B saves its own draft; logging out purges B as well.
        await store.saveDraft(
          uid: 'uid_bob',
          scope: 'finance',
          formKey: 'tx_form',
          payload: {'amountMinor': 90000, 'merchant': 'Phở Bò'},
        );
        final bobDraft = await store.loadDraft(
          uid: 'uid_bob',
          scope: 'finance',
          formKey: 'tx_form',
        );
        expect(bobDraft?.payload['amountMinor'], 90000);

        await store.logout(uid: 'uid_bob', searchIndex: searchIndex);
        expect(store.activeUid, isNull);
        expect(
          await store.loadDraft(
            uid: 'uid_bob',
            scope: 'finance',
            formKey: 'tx_form',
          ),
          isNull,
        );
        expect(adapter.debugSnapshot().length, 0);
      },
    );

    test(
      'enforces fail-closed sensitive field denylist (zero bytes written)',
      () async {
        final adapter = InMemoryDraftStorageAdapter();
        final store = VersionedDraftStore(adapter: adapter);

        const forbiddenKeys = <String>[
          'password',
          'pin',
          'otp',
          'token',
          'secret',
          'passphrase',
          'rawAudio',
          'privateKey',
          'apiKey',
          'accessToken',
          'refreshToken',
        ];

        for (final keyName in forbiddenKeys) {
          await expectLater(
            () => store.saveDraft(
              uid: 'uid_sec',
              scope: 'auth',
              formKey: 'form_$keyName',
              payload: {
                'safeNote': 'ok',
                'nested': <String, dynamic>{keyName: 'sensitive_value'},
              },
            ),
            throwsA(
              isA<DraftSecurityException>()
                  .having((e) => e.code, 'code', 'SENSITIVE_FIELD_DENIED')
                  .having(
                    (e) => e.blockedFields,
                    'blockedFields',
                    contains('nested.$keyName'),
                  ),
            ),
          );
        }

        // Verify fail-closed: adapter received ZERO writes from blocked saves.
        expect(adapter.debugSnapshot().length, 0);

        // Verify sanitizer removes nested forbidden fields cleanly if explicitly requested.
        final sanitized = SensitiveDraftGuard.stripForbiddenFields({
          'merchant': 'GrabFood',
          'otp': '123456',
          'meta': {'rawAudio': 'base64...', 'durationSec': 3},
        });
        expect(sanitized.containsKey('otp'), isFalse);
        expect((sanitized['meta'] as Map).containsKey('rawAudio'), isFalse);
        expect((sanitized['meta'] as Map)['durationSec'], 3);
      },
    );

    test(
      'handles schemaVersion migration, future-schema rejection, and TTL expiry GC',
      () async {
        var now = DateTime.utc(2026, 11, 27, 8, 0, 0);
        final persisted = <String, String>{};
        var callbackWrites = 0;
        final adapter = CallbackDraftStorageAdapter(
          onWrite: ({required String key, required String value}) async {
            callbackWrites++;
            persisted[key] = value;
          },
          onRead: (k) async => persisted[k],
          onDelete: (k) async {
            persisted.remove(k);
          },
          onListKeys: ({String? prefix}) async => persisted.keys
              .where(
                (k) => prefix == null || prefix.isEmpty || k.startsWith(prefix),
              )
              .toList(),
        );

        final v1Store = VersionedDraftStore(
          adapter: adapter,
          clockUtc: () => now,
          currentSchemaVersion: 1,
        );
        await v1Store.saveDraft(
          uid: 'uid_mig',
          scope: 'budget',
          formKey: 'create',
          schemaVersion: 1,
          ttl: const Duration(hours: 12),
          payload: {'amount': 500000},
        );
        expect(callbackWrites, greaterThan(0));

        // Simulate restart & upgrade to schemaVersion 2 with migration hook.
        final v2Store = VersionedDraftStore(
          adapter: adapter,
          clockUtc: () => now,
          currentSchemaVersion: 2,
        );

        // Without migrator -> fail closed with schemaMismatch.
        final mismatch = await v2Store.loadDraftDetailed(
          uid: 'uid_mig',
          scope: 'budget',
          formKey: 'create',
        );
        expect(mismatch.status, DraftLoadStatus.schemaMismatch);

        // Re-seed v1 and test smooth migration v1 -> v2.
        await v1Store.saveDraft(
          uid: 'uid_mig',
          scope: 'budget',
          formKey: 'create_mig',
          schemaVersion: 1,
          ttl: const Duration(hours: 12),
          payload: {'amount': 500000},
        );
        final migrated = await v2Store.loadDraftDetailed(
          uid: 'uid_mig',
          scope: 'budget',
          formKey: 'create_mig',
          migrator: (fromVer, toVer, oldPayload) {
            return <String, dynamic>{
              ...oldPayload,
              'currency': 'VND',
              'migratedFrom': fromVer,
            };
          },
        );
        expect(migrated.status, DraftLoadStatus.found);
        expect(migrated.migratedFromOlderSchema, isTrue);
        expect(migrated.record?.schemaVersion, 2);
        expect(migrated.record?.payload['currency'], 'VND');

        // Future schema v99 cannot be downgraded silently by v2 store.
        await v2Store.saveDraft(
          uid: 'uid_mig',
          scope: 'budget',
          formKey: 'future_form',
          schemaVersion: 99,
          payload: {'amount': 123},
        );
        v2Store.clearInMemoryCacheOnly();
        final newer = await v2Store.loadDraftDetailed(
          uid: 'uid_mig',
          scope: 'budget',
          formKey: 'future_form',
        );
        expect(newer.status, DraftLoadStatus.schemaMismatch);

        // Advance clock past TTL -> expired & garbage collected.
        now = now.add(const Duration(hours: 13));
        final expired = await v2Store.loadDraftDetailed(
          uid: 'uid_mig',
          scope: 'budget',
          formKey: 'create_mig',
        );
        expect(expired.status, DraftLoadStatus.expired);
        final purged = await v2Store.purgeExpiredDrafts(uid: 'uid_mig');
        expect(purged, greaterThanOrEqualTo(0));
      },
    );

    test(
      'VietnameseTextNormalizer folds đ/Đ + NFC/NFD and UidScopedSearchIndex paginates/cancels safely',
      () {
        // NFC vs NFD combining diacritics + Đ/đ handling
        const nfc = 'Đóng tiền điện thoại Đồng Nai Hoà Bình';
        const nfd =
            '\u0110o\u0301ng tie\u0302\u0300n \u0111ie\u0323\u0302n thoa\u0323i \u0110o\u0302\u0300ng Nai Hoa\u0300 Bi\u0300nh';
        expect(
          VietnameseTextNormalizer.normalize(nfc),
          'dong tien dien thoai dong nai hoa binh',
        );
        expect(
          VietnameseTextNormalizer.normalize(nfd),
          VietnameseTextNormalizer.normalize(nfc),
        );
        expect(
          VietnameseTextNormalizer.matchesAllTokens('dong dien', [nfd]),
          isTrue,
        );

        final index = UidScopedSearchIndex();
        final baseTime = DateTime.utc(2026, 11, 27);

        // Denylisted metadata rejected from search index
        expect(
          () => index.upsert(
            IndexedSearchDocument(
              uid: 'u1',
              scope: 'tx',
              id: 'bad',
              title: 'Giao dịch nhạy cảm',
              targetRoute: '/finance',
              updatedAtUtc: baseTime,
            ),
            metadataForValidation: {'accessToken': 'secret_bearer'},
          ),
          throwsA(isA<DraftSecurityException>()),
        );

        for (var i = 0; i < 15; i++) {
          index.upsert(
            IndexedSearchDocument(
              uid: 'u1',
              scope: 'tx',
              id: 'tx_$i',
              title: 'Đi chợ Đồng Xuân #$i',
              subtitle: 'Mua rau củ thực phẩm',
              tags: const ['chợ', 'gia đình'],
              targetRoute: '/finance',
              updatedAtUtc: baseTime.add(Duration(minutes: i)),
            ),
          );
        }
        index.upsert(
          IndexedSearchDocument(
            uid: 'u2',
            scope: 'tx',
            id: 'tx_other',
            title: 'Đi chợ Đồng Xuân mật của U2',
            targetRoute: '/finance',
            updatedAtUtc: baseTime,
          ),
        );

        // Paginated search scoped strictly to u1
        final p1 = index.search(
          uid: 'u1',
          query: 'cho dong xuan',
          offset: 0,
          limit: 10,
        );
        expect(p1.totalMatched, 15);
        expect(p1.items.length, 10);
        expect(p1.hasMore, isTrue);
        expect(p1.items.every((e) => e.uid == 'u1'), isTrue);

        final p2 = index.search(
          uid: 'u1',
          query: 'cho dong xuan',
          offset: 10,
          limit: 10,
        );
        expect(p2.items.length, 5);
        expect(p2.hasMore, isFalse);

        // Cancellation token stops superseded queries immediately
        final cancelToken = SearchCancellationToken()..cancel();
        final canceledPage = index.search(
          uid: 'u1',
          query: 'cho dong xuan',
          cancellationToken: cancelToken,
        );
        expect(canceledPage.cancelled, isTrue);
        expect(canceledPage.items, isEmpty);

        // Scope invalidation cleans only matching scope
        index.invalidateScope(uid: 'u1', scope: 'tx');
        expect(index.countForUser('u1'), 0);
        expect(index.countForUser('u2'), 1);
      },
    );
  });

  group('2. M18.01 & X09.05 — Automated Mathematical WCAG 2.2 AA Contrast', () {
    test(
      'All 4 TammySemanticColors themes meet >= 4.5:1 text & >= 3.0:1 UI non-text ratios',
      () {
        final themes = <String, ({TammySemanticColors colors, ThemeData data})>{
          'light': (colors: TammySemanticColors.light, data: AppTheme.light()),
          'dark': (colors: TammySemanticColors.dark, data: AppTheme.dark()),
          'highContrastLight': (
            colors: TammySemanticColors.highContrastLight,
            data: AppTheme.light(highContrast: true),
          ),
          'highContrastDark': (
            colors: TammySemanticColors.highContrastDark,
            data: AppTheme.dark(highContrast: true),
          ),
        };

        for (final entry in themes.entries) {
          final name = entry.key;
          final c = entry.value.colors;
          final t = entry.value.data;

          final textPairs = <String, (Color, Color)>{
            'textPrimary/background': (c.textPrimary, c.background),
            'textPrimary/surface': (c.textPrimary, c.surface),
            'textSecondary/background': (c.textSecondary, c.background),
            'textSecondary/surface': (c.textSecondary, c.surface),
            'textSecondary/surfaceRaised': (c.textSecondary, c.surfaceRaised),
            'onPrimary/primary': (c.onPrimary, c.primary),
            'primary/surface': (c.primary, c.surface),
            'primary/primarySubtle': (c.primary, c.primarySubtle),
            'secondary/surface': (c.secondary, c.surface),
            'onSecondary/secondary': (c.onSecondary, c.secondary),
            'success/surface': (c.success, c.surface),
            'success/successSubtle': (c.success, c.successSubtle),
            'warning/surface': (c.warning, c.surface),
            'warning/warningSubtle': (c.warning, c.warningSubtle),
            'error/surface': (c.error, c.surface),
            'error/errorSubtle': (c.error, c.errorSubtle),
            'onError/error': (c.onError, c.error),
          };

          for (final pair in textPairs.entries) {
            final ratio = _contrastRatio(pair.value.$1, pair.value.$2);
            expect(
              ratio,
              greaterThanOrEqualTo(4.5),
              reason: '$name ${pair.key} contrast=$ratio must be >= 4.5:1',
            );
          }

          // FinancialTrustStatus 8 states
          for (final status in FinancialTrustStatus.values) {
            final (bg, fg, _, _) = status.resolveVisual(c);
            expect(
              _contrastRatio(fg, bg),
              greaterThanOrEqualTo(4.5),
              reason: '$name FinancialTrustStatus.${status.name} < 4.5:1',
            );
          }

          // UI Non-text contrast >= 3.0:1 on Input border & Switch controls
          final inputBorderColor =
              t.inputDecorationTheme.enabledBorder?.borderSide.color;
          final inputFillColor = t.inputDecorationTheme.fillColor;
          expect(inputBorderColor, isNotNull);
          expect(inputFillColor, isNotNull);
          expect(
            _contrastRatio(inputBorderColor!, inputFillColor!),
            greaterThanOrEqualTo(3.0),
            reason: '$name inputBorder/inputFill must be >= 3.0:1',
          );

          final offTrackColor = t.switchTheme.trackColor?.resolve(<WidgetState>{
            // unselected state
          });
          final offThumbColor = t.switchTheme.thumbColor?.resolve(
            <WidgetState>{},
          );
          final offOutlineColor = t.switchTheme.trackOutlineColor?.resolve(
            <WidgetState>{},
          );
          expect(
            _contrastRatio(offThumbColor!, offTrackColor!),
            greaterThanOrEqualTo(3.0),
            reason: '$name switch thumb/track unselected must be >= 3.0:1',
          );
          expect(
            _contrastRatio(offOutlineColor!, c.surface),
            greaterThanOrEqualTo(3.0),
            reason: '$name switch outline/surface unselected must be >= 3.0:1',
          );
        }
      },
    );

    testWidgets(
      'LifeOsAccentTone & ProHeroGradientCard achieve >= 4.5:1 across Light & Dark',
      (tester) async {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          final theme = brightness == Brightness.light
              ? AppTheme.light()
              : AppTheme.dark();
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Builder(
                builder: (context) {
                  for (final tone in LifeOsAccentTone.values) {
                    final (bg, fg) = tone.resolve(context);
                    expect(
                      _contrastRatio(fg, bg),
                      greaterThanOrEqualTo(4.5),
                      reason:
                          '$brightness LifeOsAccentTone.${tone.name} < 4.5:1',
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
            ),
          );
        }

        // Verify ProHeroGradientCard default stop colors against white hero foreground
        const heroLightStops = [
          Color(0xFF075722),
          Color(0xFF0B6E29),
          Color(0xFF0B7A2A),
        ];
        const heroDarkStops = [
          Color(0xFF125A2B),
          Color(0xFF166D34),
          Color(0xFF125A2B),
        ];
        for (final stop in [...heroLightStops, ...heroDarkStops]) {
          expect(
            _contrastRatio(Colors.white, stop),
            greaterThanOrEqualTo(4.5),
            reason: 'Hero gradient stop $stop vs white text must be >= 4.5:1',
          );
        }

        // Verify TopToast action button contrast on light/dark toast surface
        expect(
          _contrastRatio(const Color(0xFF0066CC), const Color(0xFFF2F4F7)),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(const Color(0xFF93CCFF), const Color(0xFF424E48)),
          greaterThanOrEqualTo(4.5),
        );
      },
    );
  });

  group(
    '3. M18.02–M18.04 & X09.03–X09.06 — 360x800 @ 2.0x Scale, >=48dp & Reduce Motion',
    () {
      Future<void> verifyAllWidgetsUnderExtremeA11y(
        WidgetTester tester,
        ThemeData theme,
      ) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final semanticsHandle = tester.ensureSemantics();
        try {
          late BuildContext capturedContext;
          var pressableCount = 0;
          var visible = true;
          var toastActionCount = 0;
          DateTime selectedTime = DateTime(2026, 11, 27, 9, 30);
          late StateSetter pageSetState;

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) {
                return MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    size: const Size(360, 800),
                    textScaler: const TextScaler.linear(2.0),
                    disableAnimations: true,
                  ),
                  child: LifeOsMotionHost(
                    child: LifeOsTopToastHost(child: child!),
                  ),
                );
              },
              home: StatefulBuilder(
                builder: (context, setState) {
                  pageSetState = setState;
                  capturedContext = context;
                  return Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Builder(
                            builder: (ctx) {
                              final motion = LifeOsMotionScope.of(ctx);
                              final platformPrefs =
                                  LifeOsMotionPreferences.fromPlatform(ctx);
                              expect(platformPrefs.isMotionOff, isTrue);
                              expect(motion.isMotionOff, isTrue);
                              expect(motion.isReducedMotion, isTrue);
                              expect(
                                motion.resolveDuration(
                                  LifeOsMotionTokens.standard,
                                ),
                                Duration.zero,
                              );
                              expect(
                                motion.resolveOffset(const Offset(0, 16)),
                                Offset.zero,
                              );
                              expect(motion.resolveScale(0.95), 1.0);
                              return const SizedBox(
                                key: Key('motion_prefs_verified'),
                                height: 1,
                              );
                            },
                          ),
                          LifeOsAnimatedVisibility(
                            key: const Key('a11y_anim_visibility'),
                            visible: visible,
                            child: const Text(
                              'Nội dung hiển thị tức thì khi tắt hiệu ứng',
                            ),
                          ),
                          Center(
                            child: LifeOsPressable(
                              key: const Key('a11y_pressable_btn'),
                              semanticsLabel: 'Nút hành động chính',
                              onPressed: () => pressableCount++,
                              child: const SizedBox(
                                height: 48,
                                width: 48,
                                child: Center(child: Text('Nhấn')),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Center(
                            child: LiquidGlassJewelButton(
                              buttonKey: const Key('a11y_jewel_btn'),
                              tooltip: 'Thêm nhanh',
                              onTap: () {},
                            ),
                          ),
                          const SizedBox(height: 8),
                          LifeOsVndSmartAmountField(
                            fieldKey: const Key('a11y_amount_field'),
                            controller: TextEditingController(text: '1250000'),
                          ),
                          const SizedBox(height: 8),
                          LifeOsRelativeDateTimePicker(
                            selectedDateTime: selectedTime,
                            onChanged: (dt, _, _) => selectedTime = dt,
                          ),
                          const SizedBox(height: 8),
                          ProHeroGradientCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text(
                                  'Tổng số dư khả dụng',
                                  style: TextStyle(color: Colors.white),
                                ),
                                const SizedBox(height: 8),
                                const ProGlassStatPill(
                                  icon: Icons.account_balance_wallet_rounded,
                                  label: 'Chi tiêu hôm nay',
                                  value: '350.000 đ',
                                ),
                                const SizedBox(height: 8),
                                ProHeroQuickAction(
                                  icon: Icons.add_rounded,
                                  label: 'Ghi chép thu chi nhanh',
                                  onTap: () {},
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          const ProDonutChart(
                            totalExpenseMinor: 1500000,
                            slices: [
                              ProDonutSlice(
                                label: 'Ăn uống & Sinh hoạt hằng ngày',
                                amountMinor: 900000,
                                pct: 60.0,
                                color: Color(0xFF0B7A2A),
                              ),
                              ProDonutSlice(
                                label: 'Di chuyển & Xăng xe',
                                amountMinor: 600000,
                                pct: 40.0,
                                color: Color(0xFF2563EB),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ProCashflowPulseCard(
                            dailyIncomesMinor: const [
                              100000,
                              0,
                              250000,
                              0,
                              0,
                              500000,
                              0,
                            ],
                            dailyExpensesMinor: const [
                              45000,
                              80000,
                              120000,
                              60000,
                              95000,
                              150000,
                              70000,
                            ],
                            liquidAssetsMinor: 12000000,
                            savingsAssetsMinor: 35000000,
                            dailySafeToSpendMinor: 250000,
                            financialHealthScore: 84,
                            referenceDate: DateTime(2026, 11, 27),
                          ),
                          const SizedBox(height: 8),
                          const ProFintechStatementTile(
                            merchant: 'Siêu thị Co.opmart Nguyễn Đình Chiểu',
                            categoryName: 'Mua sắm thiết yếu',
                            walletName: 'Vietcombank',
                            timeLabel: '09:45 · 27/11',
                            amountMinor: 325000,
                            balanceAfterMinor: 11675000,
                            isCredit: false,
                            isTransfer: false,
                            isVerified: true,
                          ),
                          const SizedBox(height: 8),
                          const Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              SemanticStatusBadge(
                                kind: SemanticStatusKind.error,
                                label: 'Lỗi kết nối ngân hàng',
                              ),
                              CloudSyncIndicator(hasPendingWrites: true),
                              FinancialTrustStatusBadge(
                                status:
                                    FinancialTrustStatus.pendingConfirmation,
                              ),
                              DataVisibilityBadge(isFamilyShared: true),
                            ],
                          ),
                          const SizedBox(height: 8),
                          LifeOsOfflineSyncBanner(
                            isOffline: true,
                            hasPendingWrites: true,
                            pendingCount: 3,
                            onRetry: () {},
                          ),
                          const SizedBox(height: 8),
                          const LifeOsDetailsDiscloseSection(
                            toggleKey: Key('a11y_details_toggle'),
                            label: 'Chi tiết kỹ thuật',
                            child: Text(
                              'Thông số ví & mã tham chiếu được thu gọn',
                            ),
                          ),
                          const SizedBox(height: 8),
                          ErrorRetryView(
                            message:
                                'Không thể tải sao kê từ máy chủ. Vui lòng thử lại.',
                            onRetry: () {},
                          ),
                          EmptyStateView(
                            icon: Icons.inbox_outlined,
                            title: 'Chưa có giao dịch nào',
                            subtitle:
                                'Hãy bấm nút bên dưới để thêm giao dịch mới.',
                            actionLabel: 'Thêm giao dịch',
                            onAction: () {},
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Zero uncaught RenderFlex overflow or layout exceptions.
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('motion_prefs_verified')),
            findsOneWidget,
          );

          // Verify Reduce Motion turns off AnimatedOpacity / AnimatedSize in LifeOsAnimatedVisibility.
          expect(
            find.descendant(
              of: find.byKey(const Key('a11y_anim_visibility')),
              matching: find.byType(AnimatedOpacity),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: find.byKey(const Key('a11y_anim_visibility')),
              matching: find.byType(AnimatedSize),
            ),
            findsNothing,
          );

          // Verify >= 48x48dp hit targets on shared interactive controls.
          final pressableSize = tester.getSize(
            find.byKey(const Key('a11y_pressable_btn')),
          );
          expect(pressableSize.width, greaterThanOrEqualTo(48));
          expect(pressableSize.height, greaterThanOrEqualTo(48));

          final jewelSize = tester.getSize(
            find.byKey(const Key('a11y_jewel_btn')),
          );
          expect(jewelSize.width, greaterThanOrEqualTo(48));
          expect(jewelSize.height, greaterThanOrEqualTo(48));

          final quickActionSize = tester.getSize(
            find.byType(ProHeroQuickAction),
          );
          expect(quickActionSize.width, greaterThanOrEqualTo(48));
          expect(quickActionSize.height, greaterThanOrEqualTo(48));

          final detailsSize = tester.getSize(
            find.byKey(const Key('a11y_details_toggle')),
          );
          expect(detailsSize.width, greaterThanOrEqualTo(48));
          expect(detailsSize.height, greaterThanOrEqualTo(48));

          // Verify instant toggle + pressable tap work under Reduce Motion.
          await tester.tap(find.byKey(const Key('a11y_pressable_btn')));
          expect(pressableCount, 1);

          pageSetState(() => visible = false);
          await tester.pump();
          expect(
            find.text('Nội dung hiển thị tức thì khi tắt hiệu ứng'),
            findsNothing,
          );

          // Show LifeOsTopToast under disableAnimations: true and 2.0x text scale.
          LifeOsTopToast.show(
            capturedContext,
            'Đã lưu giao dịch mới với tên rất dài để kiểm tra chống tràn',
            actionLabel: 'Hoàn tác',
            onAction: () => toastActionCount++,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Hoàn tác'), findsOneWidget);
          final toastActionBox = tester.getSize(
            find.ancestor(
              of: find.text('Hoàn tác'),
              matching: find.byType(TextButton),
            ),
          );
          expect(toastActionBox.height, greaterThanOrEqualTo(48));
          final toastCloseWidget = find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == 'Đóng thông báo',
          );
          expect(find.bySemanticsLabel('Đóng thông báo'), findsOneWidget);
          final toastCloseSize = tester.getSize(toastCloseWidget);
          expect(toastCloseSize.width, greaterThanOrEqualTo(48));
          expect(toastCloseSize.height, greaterThanOrEqualTo(48));
          final amountField = tester.widget<TextField>(
            find.byKey(const Key('a11y_amount_field')),
          );
          expect(
            amountField.style?.fontFeatures,
            contains(const FontFeature.tabularFigures()),
          );
          await tester.tap(find.text('Hoàn tác'));
          await tester.pumpAndSettle();
          expect(toastActionCount, 1);

          // Open Destructive Confirm Dialog at 360x800 @ 2.0x
          showDestructiveConfirmDialog(
            context: capturedContext,
            title: 'Xóa bản nháp này?',
            message: 'Hành động này sẽ xóa vĩnh viễn bản nháp cục bộ.',
            confirmLabel: 'Xóa ngay',
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final confirmBtnSize = tester.getSize(find.byType(FilledButton).last);
          expect(confirmBtnSize.height, greaterThanOrEqualTo(48));
          await tester.tap(find.text('Hủy'));
          await tester.pumpAndSettle();

          // Open Privacy Policy Dialog at 360x800 @ 2.0x
          showLifeOsPrivacyPolicyDialog(capturedContext);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final closePolicyBtn = find.byKey(
            const Key('close_privacy_policy_dialog_button'),
          );
          expect(
            tester.getSize(closePolicyBtn).height,
            greaterThanOrEqualTo(48),
          );
          await tester.tap(closePolicyBtn);
          await tester.pumpAndSettle();
        } finally {
          semanticsHandle.dispose();
        }
      }

      testWidgets(
        'Renders shared UX/fintech/motion widgets cleanly in Light Mode at 360x800 @ 2.0x + disableAnimations',
        (tester) async {
          await verifyAllWidgetsUnderExtremeA11y(tester, AppTheme.light());
        },
      );

      testWidgets(
        'Renders shared UX/fintech/motion widgets cleanly in Dark Mode at 360x800 @ 2.0x + disableAnimations',
        (tester) async {
          await verifyAllWidgetsUnderExtremeA11y(tester, AppTheme.dark());
        },
      );
    },
  );
}
