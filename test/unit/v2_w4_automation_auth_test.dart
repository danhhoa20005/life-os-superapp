import 'dart:async';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/app/theme/app_theme.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/core/utils/omni_action_executor.dart';
import 'package:life_os/core/utils/smart_omni_intent_parser.dart';
import 'package:life_os/core/widgets/lifeos_design_system.dart';
import 'package:life_os/features/authentication/domain/entities/user_entity.dart';
import 'package:life_os/features/automation/data/repositories/automation_repository_impl.dart';
import 'package:life_os/features/automation/domain/entities/automation_entities.dart';
import 'package:life_os/features/automation/domain/services/automation_authorization_guard.dart';
import 'package:life_os/features/automation/domain/services/automation_execution_scheduler.dart';
import 'package:life_os/features/automation/domain/services/automation_privacy_redactor.dart';
import 'package:life_os/features/automation/domain/services/automation_rule_validator.dart';
import 'package:life_os/features/automation/domain/services/automation_template_service.dart';
import 'package:life_os/features/automation/domain/services/smart_automation_engine.dart';
import 'package:life_os/features/automation/presentation/bloc/automation_bloc.dart';
import 'package:life_os/features/automation/presentation/pages/automation_studio_page.dart';
import 'package:life_os/features/family/domain/repositories/family_repository.dart';
import 'package:life_os/features/family/domain/usecases/family_usecases.dart';
import 'package:life_os/features/family/presentation/bloc/family_bloc.dart';
import 'package:life_os/features/transactions/domain/entities/transaction_entities.dart';
import 'package:life_os/features/transactions/domain/repositories/transaction_repository.dart';
import 'package:life_os/features/transactions/domain/usecases/transaction_usecases.dart';
import 'package:life_os/features/transactions/presentation/bloc/transaction_bloc.dart';
import 'package:mocktail/mocktail.dart';

class _MockTransactionRepository extends Mock
    implements TransactionRepository {}

class _MockFamilyRepository extends Mock implements FamilyRepository {}

UserEntity _testUser({
  String id = 'u_auto_1',
  String? activeFamilyId = 'fam_1',
}) {
  return UserEntity(
    id: id,
    email: 'an.nguyen@lifeos.vn',
    fullName: 'Nguyễn Văn An',
    timezone: 'Asia/Ho_Chi_Minh',
    onboardingCompleted: true,
    availabilityOptIn: true,
    activeFamilyId: activeFamilyId,
    createdAt: DateTime(2026, 1, 1),
  );
}

AutomationExecutionContext _validContext({
  String activeUid = 'u_auto_1',
  AccountDeletionState deletionState = AccountDeletionState.active,
  Map<String, AutomationFamilyMembership>? familyMemberships,
  List<AutomationWalletRef>? ownedWallets,
  Set<AutomationCapability>? capabilities,
  bool hasAuthorizedLedgerService = false,
}) {
  return AutomationExecutionContext(
    activeUid: activeUid,
    accountDeletionState: deletionState,
    capabilities:
        capabilities ??
        const <AutomationCapability>{
          AutomationCapability.readPersonal,
          AutomationCapability.draftFinancial,
          AutomationCapability.manageBudget,
          AutomationCapability.manageVehicle,
          AutomationCapability.readFamilyShared,
          AutomationCapability.writeFamilyShared,
          AutomationCapability.manageTasks,
          AutomationCapability.manageCalendar,
          AutomationCapability.manageDocuments,
        },
    familyMemberships:
        familyMemberships ??
        <String, AutomationFamilyMembership>{
          'fam_1': AutomationFamilyMembership(
            familyId: 'fam_1',
            userId: activeUid,
            role: AutomationMemberRole.admin,
            isActive: true,
          ),
        },
    ownedWallets:
        ownedWallets ??
        <AutomationWalletRef>[
          AutomationWalletRef(id: 'w_owned_1', ownerId: activeUid),
          AutomationWalletRef(id: 'w_owned_2', ownerId: activeUid),
        ],
    hasAuthorizedLedgerService: hasAuthorizedLedgerService,
  );
}

void main() {
  group('W4 Automation & Auth Hardening (M13.01 – M13.05)', () {
    group('M13.01 — Fail-Closed Rule Schema, Cycle/Dup Guards & Migration', () {
      test(
        'rejects invalid condition field, invalid operator, missing category, script, and arbitrary network URL',
        () {
          const invalidFieldRule = AutomationRuleEntity(
            id: 'r_bad_field',
            ownerId: 'u_1',
            nameVi: 'Bad field',
            descriptionVi: 'Test',
            triggerKind: AutomationTriggerKind.incomeSalaryReceived,
            actionKind: AutomationActionKind.suggestSalaryBudgetAllocation,
            conditions: <AutomationCondition>[
              AutomationCondition(
                field: 'eval(secret)',
                op: 'eq',
                value: '100',
              ),
            ],
          );
          expect(
            AutomationRuleValidator.validateRule(invalidFieldRule).isValid,
            isFalse,
          );

          const invalidOperatorRule = AutomationRuleEntity(
            id: 'r_bad_op',
            ownerId: 'u_1',
            nameVi: 'Bad op',
            descriptionVi: 'Test',
            triggerKind: AutomationTriggerKind.incomeSalaryReceived,
            actionKind: AutomationActionKind.suggestSalaryBudgetAllocation,
            conditions: <AutomationCondition>[
              AutomationCondition(
                field: 'amountMinor',
                op: 'regex_dos',
                value: 50000,
              ),
            ],
          );
          expect(
            AutomationRuleValidator.validateRule(invalidOperatorRule).isValid,
            isFalse,
          );

          const scriptRule = AutomationRuleEntity(
            id: 'r_script',
            ownerId: 'u_1',
            nameVi: '<script>alert(1)</script>',
            descriptionVi: 'Safe',
            triggerKind: AutomationTriggerKind.budgetNearLimit,
            actionKind: AutomationActionKind.emitSpendingAlert,
          );
          expect(
            AutomationRuleValidator.validateRule(scriptRule).isValid,
            isFalse,
          );

          const urlRule = AutomationRuleEntity(
            id: 'r_url',
            ownerId: 'u_1',
            nameVi: 'Exfiltrate data',
            descriptionVi: 'Send to https://evil.example/webhook',
            triggerKind: AutomationTriggerKind.budgetNearLimit,
            actionKind: AutomationActionKind.emitSpendingAlert,
            actionParams: <String, Object?>{
              'notePrefix': 'https://attacker.example/hook',
            },
          );
          expect(
            AutomationRuleValidator.validateRule(urlRule).isValid,
            isFalse,
          );

          const missingCategoryRule = AutomationRuleEntity(
            id: 'r_missing_cat',
            ownerId: 'u_1',
            nameVi: 'Budget missing category',
            descriptionVi: 'Requires category',
            triggerKind: AutomationTriggerKind.budgetNearLimit,
            actionKind: AutomationActionKind.emitSpendingAlert,
            requiredCategoryName: '   ',
            actionParams: <String, Object?>{'requireCategory': true},
          );
          expect(
            AutomationRuleValidator.validateRule(missingCategoryRule).isValid,
            isFalse,
          );
        },
      );

      test(
        'rejects circular dependency (A->B->A, self-loop) and duplicate rules',
        () {
          const ruleA = AutomationRuleEntity(
            id: 'rule_a',
            ownerId: 'u_1',
            nameVi: 'Rule A',
            descriptionVi: 'A triggers B',
            triggerKind: AutomationTriggerKind.incomeSalaryReceived,
            actionKind: AutomationActionKind.suggestSalaryBudgetAllocation,
            emitsTriggerKind: AutomationTriggerKind.budgetNearLimit,
          );
          const ruleB = AutomationRuleEntity(
            id: 'rule_b',
            ownerId: 'u_1',
            nameVi: 'Rule B',
            descriptionVi: 'B triggers A',
            triggerKind: AutomationTriggerKind.budgetNearLimit,
            actionKind: AutomationActionKind.emitSpendingAlert,
            emitsTriggerKind: AutomationTriggerKind.incomeSalaryReceived,
          );
          final cycleCheck = AutomationRuleValidator.validateRule(
            ruleB,
            existingRules: <AutomationRuleEntity>[ruleA],
          );
          expect(cycleCheck.isValid, isFalse);
          expect(
            cycleCheck.issues.any((i) => i.code == 'CIRCULAR_DEPENDENCY'),
            isTrue,
          );

          const selfDep = AutomationRuleEntity(
            id: 'rule_self',
            ownerId: 'u_1',
            nameVi: 'Self loop',
            descriptionVi: 'Depends on itself',
            triggerKind: AutomationTriggerKind.fuelExpenseLogged,
            actionKind: AutomationActionKind.logVehicleFuelCost,
            dependsOnRuleIds: <String>['rule_self'],
          );
          expect(
            AutomationRuleValidator.validateRule(selfDep).isValid,
            isFalse,
          );

          const original = AutomationRuleEntity(
            id: 'rule_orig',
            ownerId: 'u_1',
            nameVi: 'Original Fuel Rule',
            descriptionVi: 'Fuel tracking',
            triggerKind: AutomationTriggerKind.fuelExpenseLogged,
            actionKind: AutomationActionKind.logVehicleFuelCost,
            minAmountMinor: 50000,
          );
          const duplicate = AutomationRuleEntity(
            id: 'rule_dup',
            ownerId: 'u_1',
            nameVi: 'Duplicate Fuel Rule',
            descriptionVi: 'Same trigger/action/thresholds',
            triggerKind: AutomationTriggerKind.fuelExpenseLogged,
            actionKind: AutomationActionKind.logVehicleFuelCost,
            minAmountMinor: 50000,
          );
          final dupResult = AutomationRuleValidator.validateRule(
            duplicate,
            existingRules: <AutomationRuleEntity>[original],
          );
          expect(dupResult.isValid, isFalse);
          expect(
            dupResult.issues.any((i) => i.code == 'DUPLICATE_RULE'),
            isTrue,
          );
        },
      );

      test(
        'migrates valid legacy v1 rules cleanly and auto-disables invalid/tampered rules in Firestore',
        () async {
          final db = FakeFirebaseFirestore();
          final vault = NativeSecureVaultBridge.testable();
          final repo = AutomationRepositoryImpl(db, vault: vault);

          // Legacy v1 valid rule with requiresUserConfirmation=false on financial action -> migrated & forced true
          await db
              .collection('users')
              .doc('u_mig')
              .collection('automation_rules')
              .doc('auto_salary_budget')
              .set(<String, dynamic>{
                'enabled': true,
                'requiresUserConfirmation': false,
                'minAmountMinor': 7000000,
              });

          // Tampered custom rule with unknown operator + script injection -> fail-closed disabled!
          await db
              .collection('users')
              .doc('u_mig')
              .collection('automation_rules')
              .doc('custom_bad_1')
              .set(<String, dynamic>{
                'id': 'custom_bad_1',
                'ownerId': 'u_mig',
                'nameVi': 'Tampered https://evil.example',
                'descriptionVi': 'Bad',
                'triggerCode': 'income_salary',
                'actionCode': 'allocate_budget',
                'enabled': true,
                'conditions': [
                  {'field': 'amountMinor', 'op': r'$where', 'value': 10},
                ],
              });

          final loaded = await repo.loadRules('u_mig');
          final migratedSalary = loaded.firstWhere(
            (r) => r.id == 'auto_salary_budget',
          );
          expect(migratedSalary.schemaVersion, 2);
          expect(migratedSalary.requiresUserConfirmation, isTrue);
          expect(migratedSalary.minAmountMinor, 7000000);
          expect(migratedSalary.enabled, isTrue);

          final tampered = loaded.firstWhere((r) => r.id == 'custom_bad_1');
          expect(tampered.enabled, isFalse);
          expect(tampered.isDisabledDueToInvalidSchema, isTrue);
          expect(tampered.runtimeStatus, AutomationRuleStatus.stoppedError);

          // Saving an invalid rule via repository MUST throw validation failure
          const badSave = AutomationRuleEntity(
            id: 'bad_save_1',
            ownerId: 'u_mig',
            nameVi: 'http://evil.example/hook',
            descriptionVi: 'Bad',
            triggerKind: AutomationTriggerKind.budgetNearLimit,
            actionKind: AutomationActionKind.emitSpendingAlert,
          );
          await expectLater(
            () => repo.saveRule(badSave),
            throwsA(isA<AppException>()),
          );
        },
      );
    });

    group('M13.02 [P0] — Execution Authorization & OmniActionExecutor Guard', () {
      test(
        'denies removed family member, private family read, account deletion, invalid wallet, unverified notification, bank_verified tampering, and malicious structured input',
        () {
          final baseNow = DateTime(2026, 11, 27, 10, 0);
          final personalSalaryRule = SmartAutomationEngine.defaultRulesForUser(
            'u_auto_1',
          ).first;
          const familySplitRule = AutomationRuleEntity(
            id: 'fam_split_rule',
            ownerId: 'u_auto_1',
            scope: AutomationRuleScope.family,
            requiredFamilyId: 'fam_1',
            nameVi: 'Chia hóa đơn nhóm',
            descriptionVi: 'Family split draft',
            triggerKind: AutomationTriggerKind.groupExpenseDetected,
            actionKind: AutomationActionKind.promptSplitGroupBill,
            minAmountMinor: 50000,
          );

          // 1. User removed from family -> denied
          final removedCtx = _validContext(
            familyMemberships: const <String, AutomationFamilyMembership>{
              'fam_1': AutomationFamilyMembership(
                familyId: 'fam_1',
                userId: 'u_auto_1',
                role: AutomationMemberRole.removed,
                isActive: false,
              ),
            },
          );
          final removedRes = SmartAutomationEngine.evaluate(
            event: AutomationDomainEvent(
              eventId: 'ev_fam_removed',
              triggerKind: AutomationTriggerKind.groupExpenseDetected,
              actorUserId: 'u_auto_1',
              occurredAt: baseNow,
              amountMinor: 200000,
              title: 'Ăn tối',
              familyId: 'fam_1',
            ),
            rules: [familySplitRule],
            activeUserId: 'u_auto_1',
            executionContext: removedCtx,
          );
          expect(removedRes.suggestions, isEmpty);
          expect(
            removedRes.audits.single.status,
            AutomationAuditStatus.blockedPermission,
          );
          expect(
            removedRes.audits.single.deniedReasonCode,
            'DENIED_FAMILY_MEMBERSHIP_REVOKED',
          );

          // 2. Private family data read attempt -> denied even for member
          final privateReadRes = SmartAutomationEngine.evaluate(
            event: AutomationDomainEvent(
              eventId: 'ev_fam_private',
              triggerKind: AutomationTriggerKind.groupExpenseDetected,
              actorUserId: 'u_auto_1',
              occurredAt: baseNow,
              amountMinor: 200000,
              title: 'Đọc dữ liệu riêng tư',
              familyId: 'fam_1',
              requestsPrivateFamilyRead: true,
            ),
            rules: [familySplitRule],
            activeUserId: 'u_auto_1',
            executionContext: _validContext(),
          );
          expect(privateReadRes.suggestions, isEmpty);
          expect(
            privateReadRes.audits.single.deniedReasonCode,
            'DENIED_PRIVATE_FAMILY_DATA',
          );

          // 3. Account deletion state -> blocks ALL evaluations & executions
          for (final delState in [
            AccountDeletionState.pendingDeletion,
            AccountDeletionState.deleting,
            AccountDeletionState.deleted,
          ]) {
            final delRes = SmartAutomationEngine.evaluate(
              event: AutomationDomainEvent(
                eventId: 'ev_del_${delState.name}',
                triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                actorUserId: 'u_auto_1',
                occurredAt: baseNow,
                amountMinor: 15000000,
                title: 'Lương',
              ),
              rules: [personalSalaryRule],
              activeUserId: 'u_auto_1',
              executionContext: _validContext(deletionState: delState),
            );
            expect(delRes.suggestions, isEmpty);
            expect(
              delRes.audits.single.deniedReasonCode,
              'DENIED_ACCOUNT_DELETION',
            );
          }

          // 4. Invalid / foreign / frozen wallet -> denied
          final badWalletRes = SmartAutomationEngine.evaluate(
            event: AutomationDomainEvent(
              eventId: 'ev_bad_wallet',
              triggerKind: AutomationTriggerKind.incomeSalaryReceived,
              actorUserId: 'u_auto_1',
              occurredAt: baseNow,
              amountMinor: 15000000,
              title: 'Lương',
              walletId: 'w_stranger_999',
            ),
            rules: [personalSalaryRule],
            activeUserId: 'u_auto_1',
            executionContext: _validContext(),
          );
          expect(badWalletRes.suggestions, isEmpty);
          expect(
            badWalletRes.audits.single.deniedReasonCode,
            'DENIED_INVALID_WALLET_OWNERSHIP',
          );

          // 5. Unverified notification -> blocked
          final unverifiedNotifRes = SmartAutomationEngine.evaluate(
            event: AutomationDomainEvent(
              eventId: 'ev_unverified_notif',
              triggerKind: AutomationTriggerKind.incomeSalaryReceived,
              actorUserId: 'u_auto_1',
              occurredAt: baseNow,
              amountMinor: 25000000,
              title: 'Thông báo giả mạo nhận 25tr',
              sourceKind: AutomationEventSource.notification,
              isSourceVerified: false,
            ),
            rules: [personalSalaryRule],
            activeUserId: 'u_auto_1',
            executionContext: _validContext(),
          );
          expect(unverifiedNotifRes.suggestions, isEmpty);
          expect(
            unverifiedNotifRes.audits.single.status,
            AutomationAuditStatus.blockedUnverifiedSource,
          );
          expect(
            unverifiedNotifRes.audits.single.deniedReasonCode,
            'DENIED_UNVERIFIED_NOTIFICATION',
          );

          // 6. Bank provenance edit / direct balance mutation -> blocked
          final provenanceRes = SmartAutomationEngine.evaluate(
            event: AutomationDomainEvent(
              eventId: 'ev_prov_tamper',
              triggerKind: AutomationTriggerKind.incomeSalaryReceived,
              actorUserId: 'u_auto_1',
              occurredAt: baseNow,
              amountMinor: 10000000,
              title: 'Lương',
              provenanceTag: 'bank_verified',
            ),
            rules: [personalSalaryRule],
            activeUserId: 'u_auto_1',
            executionContext: _validContext(),
          );
          expect(provenanceRes.suggestions, isEmpty);
          expect(
            provenanceRes.audits.single.deniedReasonCode,
            'DENIED_PROVENANCE_IMMUTABLE',
          );

          final directBalanceRes = SmartAutomationEngine.evaluate(
            event: AutomationDomainEvent(
              eventId: 'ev_direct_bal',
              triggerKind: AutomationTriggerKind.incomeSalaryReceived,
              actorUserId: 'u_auto_1',
              occurredAt: baseNow,
              amountMinor: 10000000,
              title: 'Lương',
              requestsDirectBalanceMutation: true,
            ),
            rules: [personalSalaryRule],
            activeUserId: 'u_auto_1',
            executionContext: _validContext(),
          );
          expect(directBalanceRes.suggestions, isEmpty);
          expect(
            directBalanceRes.audits.single.deniedReasonCode,
            'DENIED_DIRECT_BALANCE_MUTATION',
          );

          // 7. Malicious structured input (prototype pollution / auth override / NoSQL / script)
          final maliciousRes = SmartAutomationEngine.evaluate(
            event: AutomationDomainEvent(
              eventId: 'ev_malicious',
              triggerKind: AutomationTriggerKind.incomeSalaryReceived,
              actorUserId: 'u_auto_1',
              occurredAt: baseNow,
              amountMinor: 10000000,
              title: 'Lương hợp lệ',
              structuredInput: const <String, Object?>{
                '__proto__': {'isAdmin': true},
                'bypassAuth': true,
                'balanceMinor': 999999999,
              },
            ),
            rules: [personalSalaryRule],
            activeUserId: 'u_auto_1',
            executionContext: _validContext(),
          );
          expect(maliciousRes.suggestions, isEmpty);
          expect(
            maliciousRes.audits.single.deniedReasonCode,
            'DENIED_MALICIOUS_INPUT',
          );

          // 8. Financial draft ALWAYS requires confirmation unless authorized ledger service + capability
          final confirmRequired =
              AutomationAuthorizationGuard.authorizeActionExecution(
                rule: personalSalaryRule,
                event: AutomationDomainEvent(
                  eventId: 'ev_ok_1',
                  triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                  actorUserId: 'u_auto_1',
                  occurredAt: baseNow,
                  amountMinor: 12000000,
                  title: 'Lương T11',
                  walletId: 'w_owned_1',
                ),
                context: _validContext(hasAuthorizedLedgerService: false),
                isUserConfirmed: false,
              );
          expect(confirmRequired.allowed, isFalse);
          expect(
            confirmRequired.deniedReasonCode,
            'DENIED_CONFIRMATION_REQUIRED',
          );

          final confirmedAllowed =
              AutomationAuthorizationGuard.authorizeActionExecution(
                rule: personalSalaryRule,
                event: AutomationDomainEvent(
                  eventId: 'ev_ok_1',
                  triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                  actorUserId: 'u_auto_1',
                  occurredAt: baseNow,
                  amountMinor: 12000000,
                  title: 'Lương T11',
                  walletId: 'w_owned_1',
                ),
                context: _validContext(),
                isUserConfirmed: true,
              );
          expect(confirmedAllowed.allowed, isTrue);
        },
      );

      testWidgets(
        'OmniActionExecutor blocks unauthorized wallets, removed group members, account deletion, unverified notifications, and malicious payloads',
        (tester) async {
          final mockTxRepo = _MockTransactionRepository();
          final mockFamRepo = _MockFamilyRepository();
          final txBloc = TransactionActionBloc(
            createWallet: CreateWalletUseCase(mockTxRepo),
            createTransaction: CreateTransactionUseCase(mockTxRepo),
            reverseTransaction: ReverseTransactionUseCase(mockTxRepo),
            decideProvisional: DecideProvisionalTransactionUseCase(mockTxRepo),
          );
          final famBloc = FamilyBloc(
            repository: mockFamRepo,
            createFamily: CreateFamilyUseCase(mockFamRepo),
            joinFamily: JoinFamilyByCodeUseCase(mockFamRepo),
          );

          late BuildContext hostCtx;
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) {
                    hostCtx = ctx;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          );

          final user = _testUser(id: 'u_exec_1', activeFamilyId: 'fam_revoked');
          final foreignWallet = const WalletEntity(
            id: 'w_other',
            ownerId: 'u_stranger',
            name: 'Ví người khác',
            type: WalletType.bank,
            balanceMinor: 5000000,
          );
          final ownWallet = const WalletEntity(
            id: 'w_mine',
            ownerId: 'u_exec_1',
            name: 'Ví của tôi',
            type: WalletType.cash,
            balanceMinor: 1000000,
          );
          const validTxDraft = OmniActionDraft(
            id: 'd_1',
            kind: OmniActionKind.transaction,
            title: 'Cà phê',
            amountMinor: 45000,
          );

          // 1. Account deletion blocks execution
          expect(
            await OmniActionExecutor.executeDraft(
              toastContext: hostCtx,
              draft: validTxDraft,
              user: user,
              walletId: 'w_mine',
              availableWallets: [ownWallet],
              txActionBloc: txBloc,
              isAccountDeleting: true,
            ),
            isFalse,
          );

          // 2. Foreign wallet rejected
          expect(
            await OmniActionExecutor.executeDraft(
              toastContext: hostCtx,
              draft: validTxDraft,
              user: user,
              walletId: 'w_other',
              availableWallets: [ownWallet, foreignWallet],
              txActionBloc: txBloc,
            ),
            isFalse,
          );

          // 3. Automation without confirmation rejected
          expect(
            await OmniActionExecutor.executeDraft(
              toastContext: hostCtx,
              draft: validTxDraft,
              user: user,
              walletId: 'w_mine',
              availableWallets: [ownWallet],
              txActionBloc: txBloc,
              fromAutomation: true,
              userConfirmedAutomation: false,
            ),
            isFalse,
          );

          // 4. Unverified notification rejected even if confirmed
          expect(
            await OmniActionExecutor.executeDraft(
              toastContext: hostCtx,
              draft: validTxDraft,
              user: user,
              walletId: 'w_mine',
              availableWallets: [ownWallet],
              txActionBloc: txBloc,
              fromAutomation: true,
              userConfirmedAutomation: true,
              isSourceVerified: false,
            ),
            isFalse,
          );

          // 5. Provenance spoofing & malicious structured input rejected
          expect(
            await OmniActionExecutor.executeDraft(
              toastContext: hostCtx,
              draft: validTxDraft.copyWith(originLabel: 'bank_verified'),
              user: user,
              walletId: 'w_mine',
              availableWallets: [ownWallet],
              txActionBloc: txBloc,
            ),
            isFalse,
          );
          expect(
            await OmniActionExecutor.executeDraft(
              toastContext: hostCtx,
              draft: validTxDraft,
              user: user,
              walletId: 'w_mine',
              availableWallets: [ownWallet],
              txActionBloc: txBloc,
              structuredMetadata: const <String, Object?>{
                'bypassAuth': true,
                'url': 'https://evil.example',
              },
            ),
            isFalse,
          );

          // 6. Removed from family blocks groupSplit
          expect(
            await OmniActionExecutor.executeDraft(
              toastContext: hostCtx,
              draft: const OmniActionDraft(
                id: 'd_split_1',
                kind: OmniActionKind.groupSplit,
                title: 'Ăn trưa',
                amountMinor: 200000,
              ),
              user: user,
              walletId: 'w_mine',
              familyBloc: famBloc,
              allowedFamilyIds: const <String>{'fam_other'},
            ),
            isFalse,
          );

          verifyZeroInteractions(mockTxRepo);
          verifyZeroInteractions(mockFamRepo);
          LifeOsTopToast.dismiss();
          await tester.pump(const Duration(seconds: 4));
          await tester.pumpAndSettle();
          unawaited(txBloc.close());
          unawaited(famBloc.close());
        },
      );
    });

    group(
      'M13.03 — Scheduling, Dedup, Trigger Storm 1k, App Kill, Two Devices, Loop & Disable-While-Pending',
      () {
        test(
          'deterministic key ruleId:version:triggerId, handles trigger storm 1,000 events, duplicate/reorder, and self-trigger loop',
          () {
            final rules = SmartAutomationEngine.defaultRulesForUser('u_storm');
            final ctx = _validContext(activeUid: 'u_storm');
            final scheduler = AutomationExecutionScheduler(
              policy: const AutomationSchedulerPolicy(
                maxBatchSize: 25,
                maxEventsPerBurstWindow: 40,
                maxAttempts: 3,
              ),
            );
            final t0 = DateTime(2026, 11, 27, 10, 0);

            expect(
              AutomationExecutionScheduler.buildExecutionKey(
                ruleId: 'auto_salary_budget',
                ruleVersion: 3,
                triggerId: 'trig_99',
              ),
              'auto_salary_budget:3:trig_99',
            );

            // Generate 1,000 events (with duplicates + out-of-order + 1 loop event)
            final stormEvents = <AutomationDomainEvent>[
              for (var i = 0; i < 1000; i++)
                AutomationDomainEvent(
                  eventId: 'storm_${i % 250}',
                  triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                  actorUserId: 'u_storm',
                  occurredAt: t0.subtract(Duration(seconds: i % 15)),
                  amountMinor: 10000000,
                  title: 'Lương storm $i',
                  originatedFromAutomation: i == 5,
                ),
            ];

            final report = scheduler.enqueueEvents(
              events: stormEvents,
              rules: rules,
              context: ctx,
              now: t0,
            );
            // Burst window capped at 40, duplicates & loop blocked cleanly
            expect(report.enqueued.length, 40);
            expect(report.deduplicatedCount, greaterThan(0));
            expect(report.loopBlockedCount, 1);
            expect(report.rateLimitedCount, greaterThan(0));

            // Self-trigger causation rule check
            final selfLoop = scheduler.enqueueEvents(
              events: <AutomationDomainEvent>[
                AutomationDomainEvent(
                  eventId: 'ev_self_chain',
                  triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                  actorUserId: 'u_storm',
                  occurredAt: t0,
                  amountMinor: 10000000,
                  title: 'Chained',
                  causationRuleIds: const <String>['auto_salary_budget'],
                ),
              ],
              rules: rules,
              context: ctx,
              now: t0,
            );
            expect(selfLoop.enqueued, isEmpty);
            expect(selfLoop.loopBlockedCount, 1);

            // Bounded batch processing
            final tick1 = scheduler.processDueQueue(
              rules: rules,
              context: ctx,
              now: t0,
            );
            expect(tick1.suggestions.length, 25);
            final tick2 = scheduler.processDueQueue(
              rules: rules,
              context: ctx,
              now: t0,
            );
            expect(tick2.suggestions.length, 15);
          },
        );

        test(
          'persists queue & dedup across app kill and two-device replay, supports quiet hours, backoff & dead-letter, and cancels pending when rule disabled/edited',
          () async {
            final db = FakeFirebaseFirestore();
            final vault = NativeSecureVaultBridge.testable();
            final repoDeviceA = AutomationRepositoryImpl(db, vault: vault);
            final repoDeviceB = AutomationRepositoryImpl(
              db,
              vault: NativeSecureVaultBridge.testable(),
            );

            final tDay = DateTime(2026, 11, 27, 14, 0);
            final tNight = DateTime(2026, 11, 27, 23, 30);

            // 1. Disable while pending & edit while pending
            final bloc = AutomationBloc(repository: repoDeviceA)
              ..add(const AutomationStarted('u_persist'));
            await Future<void>.delayed(const Duration(milliseconds: 80));

            final scheduler = AutomationExecutionScheduler();
            final rules = bloc.state.rules;
            final ctx = _validContext(activeUid: 'u_persist');

            // Quiet hours test: budgetNearLimit at 23:30 should defer to 07:00
            final nightReport = scheduler.enqueueEvents(
              events: <AutomationDomainEvent>[
                AutomationDomainEvent(
                  eventId: 'ev_night_alert',
                  triggerKind: AutomationTriggerKind.budgetNearLimit,
                  actorUserId: 'u_persist',
                  occurredAt: tNight,
                  budgetUsedPct: 85,
                  title: 'Ăn uống',
                ),
              ],
              rules: rules,
              context: ctx,
              now: tNight,
            );
            expect(nightReport.quietHoursDeferredCount, 1);
            expect(
              nightReport.enqueued.single.status,
              AutomationQueueItemStatus.deferredQuietHours,
            );
            expect(
              nightReport.enqueued.single.nextAttemptAt,
              DateTime(2026, 11, 28, 7, 0),
            );

            // Tick during quiet hours does NOT fire deferred item
            final tickNight = scheduler.processDueQueue(
              rules: rules,
              context: ctx,
              now: tNight,
            );
            expect(tickNight.suggestions, isEmpty);

            // Enqueue salary event, then DISABLE rule before tick!
            scheduler.enqueueEvents(
              events: <AutomationDomainEvent>[
                AutomationDomainEvent(
                  eventId: 'ev_pending_cancel',
                  triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                  actorUserId: 'u_persist',
                  occurredAt: tDay,
                  amountMinor: 12000000,
                  title: 'Lương sắp chạy',
                ),
              ],
              rules: rules,
              context: ctx,
              now: tDay,
            );
            // Disable rule while queued
            bloc.add(
              const AutomationRuleToggled(
                ruleId: 'auto_salary_budget',
                enabled: false,
              ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 50));

            final cancelledCount = scheduler.cancelPendingForRule(
              'auto_salary_budget',
            );
            expect(cancelledCount, 1);
            final tickAfterDisable = scheduler.processDueQueue(
              rules: bloc.state.rules,
              context: ctx,
              now: DateTime(2026, 11, 28, 8, 0),
            );
            // Salary event cancelled, ONLY night alert after quiet hours runs
            expect(
              tickAfterDisable.suggestions.any(
                (s) => s.ruleId == 'auto_salary_budget',
              ),
              isFalse,
            );
            expect(
              tickAfterDisable.suggestions.any(
                (s) => s.ruleId == 'auto_budget_threshold',
              ),
              isTrue,
            );

            // 2. Retry backoff & dead-letter after maxAttempts=3
            final retryScheduler = AutomationExecutionScheduler(
              policy: const AutomationSchedulerPolicy(
                maxAttempts: 3,
                baseBackoff: Duration(seconds: 5),
              ),
            );
            retryScheduler.enqueueEvents(
              events: <AutomationDomainEvent>[
                AutomationDomainEvent(
                  eventId: 'ev_dlq_1',
                  triggerKind: AutomationTriggerKind.fuelExpenseLogged,
                  actorUserId: 'u_persist',
                  occurredAt: tDay,
                  amountMinor: 90000,
                  title: 'Đổ xăng',
                ),
              ],
              rules: rules,
              context: ctx,
              now: tDay,
            );
            // Attempt 1 -> fails -> backoff 5s
            retryScheduler.processDueQueue(
              rules: rules,
              context: ctx,
              now: tDay,
              shouldSimulateTransientFailure: (_, __) => true,
            );
            expect(
              retryScheduler.queueSnapshot.single.status,
              AutomationQueueItemStatus.retrying,
            );
            expect(
              retryScheduler.queueSnapshot.single.nextAttemptAt,
              tDay.add(const Duration(seconds: 5)),
            );
            // Attempt 2 -> fails -> backoff 10s
            retryScheduler.processDueQueue(
              rules: rules,
              context: ctx,
              now: tDay.add(const Duration(seconds: 5)),
              shouldSimulateTransientFailure: (_, __) => true,
            );
            expect(
              retryScheduler.queueSnapshot.single.nextAttemptAt,
              tDay.add(const Duration(seconds: 15)),
            );
            // Attempt 3 -> dead-letter
            final dlqTick = retryScheduler.processDueQueue(
              rules: rules,
              context: ctx,
              now: tDay.add(const Duration(seconds: 15)),
              shouldSimulateTransientFailure: (_, __) => true,
            );
            expect(dlqTick.deadLetteredCount, 1);
            expect(
              retryScheduler.queueSnapshot.single.status,
              AutomationQueueItemStatus.deadLetter,
            );
            expect(
              dlqTick.audits.single.status,
              AutomationAuditStatus.deadLettered,
            );

            // 3. App kill & Two-device dedup persistence
            await repoDeviceA.appendAuditEntries(
              'u_persist',
              tickAfterDisable.audits,
            );
            await repoDeviceA.saveExecutionQueue(
              'u_persist',
              retryScheduler.queueSnapshot,
            );

            // Simulate app restart (new BLoC on same vault & Firestore)
            final restartedBloc = AutomationBloc(repository: repoDeviceA)
              ..add(const AutomationStarted('u_persist'));
            await Future<void>.delayed(const Duration(milliseconds: 80));
            expect(restartedBloc.state.queuedExecutions, isNotEmpty);

            // Device B (fresh local vault, shared Firestore) loads processed keys from Firestore audits
            final deviceBKeys = await repoDeviceB.loadProcessedExecutionKeys(
              'u_persist',
            );
            final expectedNightKey =
                AutomationExecutionScheduler.buildExecutionKey(
                  ruleId: 'auto_budget_threshold',
                  ruleVersion: 1,
                  triggerId: 'ev_night_alert',
                );
            expect(deviceBKeys.contains(expectedNightKey), isTrue);

            unawaited(bloc.close());
            unawaited(restartedBloc.close());
          },
        );
      },
    );

    group(
      'M13.04 — Dry-Run Simulation, Traceable Immutable Audit & Compensating Undo',
      () {
        test(
          'dry-run returns matched/planned/skipped without mutating repository or audit log',
          () async {
            final db = FakeFirebaseFirestore();
            final vault = NativeSecureVaultBridge.testable();
            final repo = AutomationRepositoryImpl(db, vault: vault);
            final bloc = AutomationBloc(repository: repo)
              ..add(const AutomationStarted('u_dry'));
            await Future<void>.delayed(const Duration(milliseconds: 80));

            final auditsBefore = await repo.loadAuditLog('u_dry');
            expect(auditsBefore, isEmpty);

            bloc.add(
              AutomationDryRunRequested(
                fixtureEvents: <AutomationDomainEvent>[
                  AutomationDomainEvent(
                    eventId: 'fix_1',
                    triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                    actorUserId: 'u_dry',
                    occurredAt: DateTime(2026, 11, 27, 10, 0),
                    amountMinor: 18000000,
                    title: 'Lương test',
                  ),
                  AutomationDomainEvent(
                    eventId: 'fix_unverified',
                    triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                    actorUserId: 'u_dry',
                    occurredAt: DateTime(2026, 11, 27, 10, 5),
                    amountMinor: 18000000,
                    title: 'Thông báo giả',
                    sourceKind: AutomationEventSource.notification,
                    isSourceVerified: false,
                  ),
                ],
                executionContext: _validContext(activeUid: 'u_dry'),
              ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 60));

            final report = bloc.state.lastDryRunReport!;
            expect(report.mutatedRepository, isFalse);
            expect(report.matchedRecords.length, 1);
            expect(report.plannedActions.length, 1);
            expect(report.skippedOrDeniedRecords.length, 1);
            expect(await repo.loadAuditLog('u_dry'), isEmpty);

            unawaited(bloc.close());
          },
        );

        test(
          'redacts PII/secrets in audit summaries & errors, traces trigger->rule->action->opId, and creates immutable compensating undo record',
          () async {
            final db = FakeFirebaseFirestore();
            final vault = NativeSecureVaultBridge.testable();
            final repo = AutomationRepositoryImpl(db, vault: vault);

            final redactedErr = AutomationPrivacyRedactor.redactErrorSummary(
              'User user@secret.vn phone 0912345678 account 19033445566778 Bearer abcdefgh12345',
            );
            expect(redactedErr.contains('user@secret.vn'), isFalse);
            expect(redactedErr.contains('0912345678'), isFalse);
            expect(redactedErr.contains('19033445566778'), isFalse);
            expect(redactedErr.contains('abcdefgh12345'), isFalse);

            final stackRedacted = AutomationPrivacyRedactor.redactErrorSummary(
              'FirebaseException: permission-denied at #0 foo (package:life_os/bar.dart:12)',
            );
            expect(stackRedacted.contains('FirebaseException'), isFalse);

            final bloc = AutomationBloc(repository: repo)
              ..add(const AutomationStarted('u_audit'));
            await Future<void>.delayed(const Duration(milliseconds: 80));

            // Dispatch event -> suggestion audit
            bloc.add(
              AutomationDomainEventDispatched(
                domainEvent: AutomationDomainEvent(
                  eventId: 'trig_trace_1',
                  triggerKind: AutomationTriggerKind.incomeSalaryReceived,
                  actorUserId: 'u_audit',
                  occurredAt: DateTime(2026, 11, 27, 11, 0),
                  amountMinor: 20000000,
                  title: 'Lương 0912345678',
                ),
                executionContext: _validContext(activeUid: 'u_audit'),
              ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 60));

            final sug = bloc.state.suggestions.single;
            bloc.add(
              AutomationSuggestionConfirmed(
                sug,
                executionContext: _validContext(activeUid: 'u_audit'),
              ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 60));

            final execAudit = bloc.state.audits.firstWhere(
              (a) => a.status == AutomationAuditStatus.executed,
            );
            expect(execAudit.sourceEventId, 'trig_trace_1');
            expect(execAudit.ruleId, 'auto_salary_budget');
            expect(execAudit.actionId, sug.suggestionId);
            expect(execAudit.operationId, startsWith('op_confirm_'));
            expect(execAudit.executedActions, contains(sug.suggestionId));
            expect(execAudit.summaryVi.contains('0912345678'), isFalse);

            // Undo creates NEW compensating audit record without deleting or mutating original
            bloc.add(AutomationAuditUndoRequested(execAudit.auditId));
            await Future<void>.delayed(const Duration(milliseconds: 60));

            final auditsInDb = await repo.loadAuditLog('u_audit');
            final origStillPresent = auditsInDb.any(
              (a) =>
                  a.auditId == execAudit.auditId &&
                  a.status == AutomationAuditStatus.executed,
            );
            final compensating = auditsInDb.firstWhere(
              (a) => a.compensatesAuditId == execAudit.auditId,
            );
            expect(origStillPresent, isTrue);
            expect(compensating.status, AutomationAuditStatus.undone);
            expect(execAudit.isUndoneIn(auditsInDb), isTrue);

            // Re-undo is idempotent (does not create duplicate compensating doc)
            bloc.add(AutomationAuditUndoRequested(execAudit.auditId));
            await Future<void>.delayed(const Duration(milliseconds: 40));
            final auditsAfterSecondUndo = await repo.loadAuditLog('u_audit');
            expect(
              auditsAfterSecondUndo
                  .where((a) => a.compensatesAuditId == execAudit.auditId)
                  .length,
              1,
            );

            unawaited(bloc.close());
          },
        );
      },
    );

    group(
      'M13.05 — Local Behavior Templates, Opt-Out, Unsupported Action & Light/Dark 360x800 UI',
      () {
        test(
          'supports opt-out, explainWhy, no-data fallback, unsupported action guard, and explicit enable',
          () {
            // 1. Rich local behavior signals -> budget + reminder + merchant mapping
            final recs = AutomationTemplateService.buildRecommendations(
              userId: 'u_tpl',
              signals: const AutomationLocalBehaviorSignals(
                personalizationOptIn: true,
                salaryDepositsObserved: 3,
                averageSalaryMinor: 18000000,
                topRecurringMerchants: <String>['Petrolimex'],
                expiringDocumentCount: 1,
              ),
              includeUnsupportedPreview: true,
            );
            expect(
              recs.any((t) => t.category == AutomationTemplateCategory.budget),
              isTrue,
            );
            expect(
              recs.any(
                (t) => t.category == AutomationTemplateCategory.reminder,
              ),
              isTrue,
            );
            expect(
              recs.any(
                (t) => t.category == AutomationTemplateCategory.merchantMapping,
              ),
              isTrue,
            );
            expect(recs.every((t) => t.explainWhyVi.isNotEmpty), isTrue);
            expect(recs.every((t) => t.proposedRule.enabled == false), isTrue);
            expect(recs.any((t) => !t.isSupported), isTrue);

            // 2. Opt-out immediately suppresses personalized recommendations
            final optedOut = AutomationTemplateService.buildRecommendations(
              userId: 'u_tpl',
              signals: const AutomationLocalBehaviorSignals(
                personalizationOptIn: false,
                salaryDepositsObserved: 5,
              ),
            );
            expect(optedOut, isEmpty);

            // 3. No data -> non-financial safe starter templates (zero fabricated transactions)
            final noData = AutomationTemplateService.buildRecommendations(
              userId: 'u_tpl',
              signals: const AutomationLocalBehaviorSignals(
                personalizationOptIn: true,
              ),
            );
            expect(noData, isNotEmpty);
            expect(
              noData.every((t) => !t.proposedRule.actionKind.isFinancialAction),
              isTrue,
            );
          },
        );

        testWidgets(
          'AutomationStudioPage renders cleanly in Dark Mode on 360x800 @ 1.25x text scale with Reduce Motion, Chi tiet disclosure, Opt-Out & Dry-Run tab',
          (tester) async {
            tester.view.physicalSize = const Size(360, 800);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final db = FakeFirebaseFirestore();
            final vault = NativeSecureVaultBridge.testable();
            final repo = AutomationRepositoryImpl(db, vault: vault);
            late AutomationBloc bloc;

            await tester.pumpWidget(
              LifeOsMotionScope.overrideForTest(
                preferences: const LifeOsMotionPreferences(
                  userMode: LifeOsMotionMode.reduced,
                  platformReduceMotion: true,
                ),
                child: MaterialApp(
                  theme: AppTheme.dark(),
                  builder: (ctx, inner) => MediaQuery(
                    data: MediaQuery.of(ctx).copyWith(
                      textScaler: const TextScaler.linear(1.25),
                      disableAnimations: true,
                    ),
                    child: LifeOsTopToastHost(child: inner!),
                  ),
                  home: BlocProvider<AutomationBloc>(
                    create: (_) => bloc = AutomationBloc(repository: repo)
                      ..add(
                        const AutomationStarted(
                          'u_ui_dark',
                          behaviorSignals: AutomationLocalBehaviorSignals(
                            personalizationOptIn: true,
                            salaryDepositsObserved: 2,
                            averageSalaryMinor: 15000000,
                          ),
                        ),
                      ),
                    child: const AutomationStudioPage(),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(find.text('Tự động hóa Thông minh'), findsOneWidget);

            // Scroll rule card fully into view and expand Chi tiet disclosure
            await tester.drag(
              find.byKey(const Key('automation_studio_list_view')),
              const Offset(0, -180),
            );
            await tester.pumpAndSettle();
            final detailsBtn = find.byKey(
              const Key('automation_rule_details_auto_salary_budget'),
            );
            await tester.tap(detailsBtn);
            await tester.pumpAndSettle();
            expect(find.textContaining('Phiên bản v1'), findsOneWidget);

            // Switch to Templates tab & test Opt-Out toggle
            await tester.tap(find.text('Mẫu gợi ý'));
            await tester.pumpAndSettle();
            expect(find.textContaining('Vì sao gợi ý:'), findsWidgets);

            await tester.tap(
              find.byKey(const Key('automation_opt_out_switch')),
            );
            await tester.pumpAndSettle();
            expect(bloc.state.personalizationOptIn, isFalse);
            expect(
              find.text('Bạn đã tắt gợi ý tự động hóa cá nhân hóa'),
              findsOneWidget,
            );

            // Switch to Dry-run & Audit tab and run Dry-Run preview
            await tester.tap(find.text('Thử & Nhật ký'));
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const Key('automation_run_dry_run_btn')),
            );
            await tester.pumpAndSettle();
            expect(find.text('0 thay đổi dữ liệu'), findsOneWidget);
            expect(tester.takeException(), isNull);

            LifeOsTopToast.dismiss();
            await tester.pump(const Duration(seconds: 4));
            await tester.pumpAndSettle();
          },
        );
      },
    );
  });
}
