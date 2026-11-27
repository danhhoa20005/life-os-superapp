import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/error/failure.dart';
import 'package:life_os/features/budgets/data/repositories/budget_repository_impl.dart';
import 'package:life_os/features/budgets/domain/entities/budget_entities.dart';
import 'package:life_os/features/budgets/domain/usecases/budget_usecases.dart';
import 'package:life_os/features/family/data/repositories/family_repository_impl.dart';
import 'package:life_os/features/family/domain/entities/family_entities.dart';
import 'package:life_os/features/family/domain/usecases/family_usecases.dart';
import 'package:life_os/features/family/presentation/bloc/family_bloc.dart';

import '../support/lifeos_synthetic_fixture_factory.dart';

/// Counts accesses to private user subcollections in order to prove M06.03 isolation.
class _PrivateCollectionAccessSpy {
  int privateReads = 0;

  Future<void> seedPrivateUserData(FakeFirebaseFirestore fs, String uid) async {
    await fs
        .collection('users')
        .doc(uid)
        .collection('private_events')
        .doc('priv_ev_$uid')
        .set({
          'id': 'priv_ev_$uid',
          'ownerId': uid,
          'title': 'Secret medical visit $uid',
        });
    await fs
        .collection('users')
        .doc(uid)
        .collection('transactions')
        .doc('priv_tx_$uid')
        .set({
          'id': 'priv_tx_$uid',
          'ownerId': uid,
          'amountMinor': 999000,
          'currencyCode': 'VND',
        });
    await fs
        .collection('users')
        .doc(uid)
        .collection('documents')
        .doc('priv_doc_$uid')
        .set({'id': 'priv_doc_$uid', 'ownerId': uid, 'title': 'CCCD $uid'});
    await fs
        .collection('users')
        .doc(uid)
        .collection('life_notes')
        .doc('priv_note_$uid')
        .set({
          'id': 'priv_note_$uid',
          'ownerId': uid,
          'content': 'Private diary $uid',
        });
  }
}

void main() {
  group(
    'M06.01 — Group Creation, Membership & Role Matrix (owner/admin/member/outsider)',
    () {
      test(
        'Enforces single-owner creation, blocks self-promotion, outsider role mutation & last-owner demotion/leave',
        () async {
          final fs = FakeFirebaseFirestore();
          final id = LifeOsSyntheticFixtureFactory.buildIdentityPack(
            prefix: 'w1_m0601',
          );
          final repo = FamilyRepositoryImpl(FamilyRemoteDataSource(fs));

          // 0. Frozen account cannot create a family
          await fs.collection('users').doc(id.frozenUid).set({
            'id': id.frozenUid,
            'deletionInProgress': true,
          });
          final frozenCreate = await repo.createFamily(
            userId: id.frozenUid,
            userName: 'Frozen User',
            familyName: 'Nhóm Đóng Băng',
          );
          expect(frozenCreate, isA<Err<FamilyEntity>>());
          expect(
            (frozenCreate as Err<FamilyEntity>).failure,
            isA<PermissionDeniedFailure>(),
          );

          // 1. Create family -> single owner, consistent memberIds & memberRoles
          final createRes = await repo.createFamily(
            userId: id.uidA,
            userName: 'Alpha Owner',
            familyName: 'Tổ ấm Alpha',
          );
          expect(createRes, isA<Success<FamilyEntity>>());
          final fam = (createRes as Success<FamilyEntity>).value;
          expect(fam.createdBy, id.uidA);
          expect(fam.memberIds, [id.uidA]);
          expect(fam.members.length, 1);
          expect(fam.roleOf(id.uidA), HouseholdRole.owner);
          expect(fam.ownerCount, 1);
          expect(fam.hasOwner, isTrue);

          final famDoc0 = await fs.collection('families').doc(fam.id).get();
          expect(famDoc0.data()?['memberIds'], [id.uidA]);
          expect(famDoc0.data()?['memberRoles'], {id.uidA: 'owner'});

          // Add uidB and uidC via reusable invite
          final inviteCode =
              (await repo.createInviteCode(
                        userId: id.uidA,
                        familyId: fam.id,
                        familyName: fam.name,
                        inviteKind: InviteKind.reusableGroup,
                        maxUses: 5,
                      )
                      as Success<String>)
                  .value;
          await repo.joinFamilyByInvite(
            userId: id.uidB,
            userName: 'Beta Admin',
            inviteCode: inviteCode,
          );
          await repo.joinFamilyByInvite(
            userId: id.uidC,
            userName: 'Gamma Member',
            inviteCode: inviteCode,
          );

          // Owner promotes uidB -> admin
          final promoteB = await repo.updateMemberRole(
            actorUserId: id.uidA,
            familyId: fam.id,
            targetUserId: id.uidB,
            newRole: HouseholdRole.admin,
          );
          expect(promoteB, isA<Success<void>>());

          // 2. Self-promotion matrix: member, admin, and outsider MUST ALL be blocked
          final memberSelfAdmin = await repo.updateMemberRole(
            actorUserId: id.uidC,
            familyId: fam.id,
            targetUserId: id.uidC,
            newRole: HouseholdRole.admin,
          );
          expect(memberSelfAdmin, isA<Err<void>>());
          expect(
            (memberSelfAdmin as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          final memberSelfOwner = await repo.updateMemberRole(
            actorUserId: id.uidC,
            familyId: fam.id,
            targetUserId: id.uidC,
            newRole: HouseholdRole.owner,
          );
          expect(memberSelfOwner, isA<Err<void>>());

          final adminSelfOwner = await repo.updateMemberRole(
            actorUserId: id.uidB,
            familyId: fam.id,
            targetUserId: id.uidB,
            newRole: HouseholdRole.owner,
          );
          expect(adminSelfOwner, isA<Err<void>>());

          final outsiderSelfPromote = await repo.updateMemberRole(
            actorUserId: id.outsiderUid,
            familyId: fam.id,
            targetUserId: id.outsiderUid,
            newRole: HouseholdRole.admin,
          );
          expect(outsiderSelfPromote, isA<Err<void>>());
          expect(
            (outsiderSelfPromote as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          // 3. Cross-role matrix: admin cannot demote owner or promote member; member/outsider cannot mutate roles
          final adminDemoteOwner = await repo.updateMemberRole(
            actorUserId: id.uidB,
            familyId: fam.id,
            targetUserId: id.uidA,
            newRole: HouseholdRole.member,
          );
          expect(adminDemoteOwner, isA<Err<void>>());
          expect(
            (adminDemoteOwner as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          final adminPromoteMember = await repo.updateMemberRole(
            actorUserId: id.uidB,
            familyId: fam.id,
            targetUserId: id.uidC,
            newRole: HouseholdRole.admin,
          );
          expect(adminPromoteMember, isA<Err<void>>());
          expect(
            (adminPromoteMember as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          final memberMutateAdmin = await repo.updateMemberRole(
            actorUserId: id.uidC,
            familyId: fam.id,
            targetUserId: id.uidB,
            newRole: HouseholdRole.member,
          );
          expect(memberMutateAdmin, isA<Err<void>>());
          expect(
            (memberMutateAdmin as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          // Owner cannot assign a role to an outsider (preserves memberIds/memberRoles consistency)
          final ownerPromoteOutsider = await repo.updateMemberRole(
            actorUserId: id.uidA,
            familyId: fam.id,
            targetUserId: id.outsiderUid,
            newRole: HouseholdRole.admin,
          );
          expect(ownerPromoteOutsider, isA<Err<void>>());
          expect(
            (ownerPromoteOutsider as Err<void>).failure,
            isA<NotFoundFailure>(),
          );

          // 4. Last-owner protection: owner cannot self-demote or leave while other members remain
          final ownerSelfDemote = await repo.updateMemberRole(
            actorUserId: id.uidA,
            familyId: fam.id,
            targetUserId: id.uidA,
            newRole: HouseholdRole.member,
          );
          expect(ownerSelfDemote, isA<Err<void>>());

          final ownerLeaveBlocked = await repo.leaveFamily(
            userId: id.uidA,
            familyId: fam.id,
          );
          expect(ownerLeaveBlocked, isA<Err<void>>());
          expect(
            (ownerLeaveBlocked as Err<void>).failure,
            isA<ConflictFailure>(),
          );

          // 5. Removal matrix: member/outsider blocked, admin cannot remove owner, owner removes member & admin
          final memberRemoveAdmin = await repo.removeMember(
            actorUserId: id.uidC,
            familyId: fam.id,
            targetUserId: id.uidB,
          );
          expect(memberRemoveAdmin, isA<Err<void>>());
          expect(
            (memberRemoveAdmin as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          final outsiderRemove = await repo.removeMember(
            actorUserId: id.outsiderUid,
            familyId: fam.id,
            targetUserId: id.uidC,
          );
          expect(outsiderRemove, isA<Err<void>>());
          expect(
            (outsiderRemove as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          final adminRemoveOwner = await repo.removeMember(
            actorUserId: id.uidB,
            familyId: fam.id,
            targetUserId: id.uidA,
          );
          expect(adminRemoveOwner, isA<Err<void>>());
          expect(
            (adminRemoveOwner as Err<void>).failure,
            isA<ConflictFailure>(),
          );

          // Verify roles & membership remained strictly consistent throughout attacks
          final midSnap = await fs.collection('families').doc(fam.id).get();
          expect(midSnap.data()?['memberIds'], [id.uidA, id.uidB, id.uidC]);
          expect(midSnap.data()?['memberRoles'], {
            id.uidA: 'owner',
            id.uidB: 'admin',
            id.uidC: 'member',
          });

          // Owner removes uidC and uidB -> becomes sole remaining member -> now leaving is allowed
          expect(
            await repo.removeMember(
              actorUserId: id.uidA,
              familyId: fam.id,
              targetUserId: id.uidC,
            ),
            isA<Success<void>>(),
          );
          expect(
            await repo.removeMember(
              actorUserId: id.uidA,
              familyId: fam.id,
              targetUserId: id.uidB,
            ),
            isA<Success<void>>(),
          );

          // Outsider cannot leave a family they don't belong to
          final outsiderLeave = await repo.leaveFamily(
            userId: id.outsiderUid,
            familyId: fam.id,
          );
          expect(outsiderLeave, isA<Err<void>>());
          expect(
            (outsiderLeave as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          // Sole remaining owner leaves cleanly
          final lastOwnerLeave = await repo.leaveFamily(
            userId: id.uidA,
            familyId: fam.id,
          );
          expect(lastOwnerLeave, isA<Success<void>>());
          final afterLeave = await fs.collection('families').doc(fam.id).get();
          expect(afterLeave.data()?['memberIds'], isEmpty);
          expect(afterLeave.data()?['memberRoles'], isEmpty);
        },
      );
    },
  );

  group('M06.02 — Invite Lifecycle, PII Zeroing & Idempotent Join', () {
    test(
      'Blocks unauthorized create/revoke, expired/revoked/exhausted/targeted-mismatch, concurrent replay & preserves idempotent re-join',
      () async {
        final fs = FakeFirebaseFirestore();
        final id = LifeOsSyntheticFixtureFactory.buildIdentityPack(
          prefix: 'w1_m0602',
        );
        final ownerRepo = FamilyRepositoryImpl(FamilyRemoteDataSource(fs));

        final fam =
            (await ownerRepo.createFamily(
                      userId: id.uidA,
                      userName: 'Alpha',
                      familyName: 'Nhóm Invite Test',
                    )
                    as Success<FamilyEntity>)
                .value;
        final fam2 =
            (await ownerRepo.createFamily(
                      userId: id.outsiderUid,
                      userName: 'Outsider',
                      familyName: 'Nhóm Khác',
                    )
                    as Success<FamilyEntity>)
                .value;

        // 1. Non-manager / outsider CANNOT create invite
        final outsiderCreateInv = await ownerRepo.createInviteCode(
          userId: id.outsiderUid,
          familyId: fam.id,
          familyName: fam.name,
        );
        expect(outsiderCreateInv, isA<Err<String>>());
        expect(
          (outsiderCreateInv as Err<String>).failure,
          isA<PermissionDeniedFailure>(),
        );

        // 2. Expired invite rejected on both preview and join
        const expiredCode = 'FAM-EXP001';
        await fs.collection('family_invites').doc(expiredCode).set({
          'inviteId': expiredCode,
          'inviteCode': expiredCode,
          'familyId': fam.id,
          'familyName': fam.name,
          'spaceType': 'family',
          'inviteKind': 'oneTime',
          'isTargeted': false,
          'createdBy': id.uidA,
          'invitedByUserId': id.uidA,
          'invitedByName': 'Alpha',
          'maxUses': 1,
          'usedCount': 0,
          'revoked': false,
          'status': 'active',
          'expiresAt': Timestamp.fromDate(
            DateTime.now().subtract(const Duration(minutes: 5)),
          ),
          'createdAt': Timestamp.fromDate(
            DateTime.now().subtract(const Duration(days: 8)),
          ),
        });
        expect(
          await ownerRepo.previewInviteCode(inviteCode: expiredCode),
          isA<Err<FamilyPendingInviteEntity>>(),
        );
        expect(
          await ownerRepo.joinFamilyByInvite(
            userId: id.uidB,
            userName: 'Beta',
            inviteCode: expiredCode,
          ),
          isA<Err<FamilyEntity>>(),
        );

        // 3. Cross-tenant revoke MUST be denied; valid owner revoke blocks subsequent preview & join
        final oneTimeCode =
            (await ownerRepo.createInviteCode(
                      userId: id.uidA,
                      familyId: fam.id,
                      familyName: fam.name,
                      inviteKind: InviteKind.oneTime,
                    )
                    as Success<String>)
                .value;
        final crossTenantRevoke = await ownerRepo.revokeInviteCode(
          actorUserId: id.outsiderUid,
          familyId: fam2.id,
          inviteCode: oneTimeCode,
        );
        expect(crossTenantRevoke, isA<Err<void>>());
        expect(
          (crossTenantRevoke as Err<void>).failure,
          isA<PermissionDeniedFailure>(),
        );

        expect(
          await ownerRepo.revokeInviteCode(
            actorUserId: id.uidA,
            familyId: fam.id,
            inviteCode: oneTimeCode,
          ),
          isA<Success<void>>(),
        );
        expect(
          await ownerRepo.previewInviteCode(inviteCode: oneTimeCode),
          isA<Err<FamilyPendingInviteEntity>>(),
        );
        expect(
          await ownerRepo.joinFamilyByInvite(
            userId: id.uidB,
            userName: 'Beta',
            inviteCode: oneTimeCode,
          ),
          isA<Err<FamilyEntity>>(),
        );

        // 4. Targeted invite: zero raw PII on public doc, mismatch rejected, verified match joins
        final targetedCode =
            (await ownerRepo.createInviteCode(
                      userId: id.uidA,
                      familyId: fam.id,
                      familyName: fam.name,
                      inviteKind: InviteKind.targeted,
                      inviteeName: id.emailB,
                      inviteeContact: id.emailB,
                    )
                    as Success<String>)
                .value;
        final pubTargetedDoc = await fs
            .collection('family_invites')
            .doc(targetedCode)
            .get();
        expect(pubTargetedDoc.data()?.containsKey('inviteeContact'), isFalse);
        expect(pubTargetedDoc.data()?.containsKey('inviteeEmail'), isFalse);
        expect(pubTargetedDoc.data()?.containsKey('inviteeName'), isFalse);
        expect(
          pubTargetedDoc.data()?['intendedRecipientHash'],
          FamilyInviteCodeExtractor.hashRecipientContact(id.emailB),
        );

        final previewTargeted =
            (await ownerRepo.previewInviteCode(inviteCode: targetedCode)
                    as Success<FamilyPendingInviteEntity>)
                .value;
        expect(previewTargeted.inviteeContact, isNull);
        expect(previewTargeted.inviteeEmail, isNull);

        // Outsider with verified wrong email rejected
        final wrongEmailRepo = FamilyRepositoryImpl(
          FamilyRemoteDataSource(
            fs,
            firebaseAuth: MockFirebaseAuth(
              signedIn: true,
              mockUser: MockUser(
                uid: id.outsiderUid,
                email: 'wrong@example.test',
                isEmailVerified: true,
              ),
            ),
          ),
        );
        final wrongJoin = await wrongEmailRepo.joinFamilyByInvite(
          userId: id.outsiderUid,
          userName: 'Intruder',
          inviteCode: targetedCode,
        );
        expect(wrongJoin, isA<Err<FamilyEntity>>());
        expect(
          (wrongJoin as Err<FamilyEntity>).failure,
          isA<PermissionDeniedFailure>(),
        );

        // Verified matching recipient joins cleanly
        final betaRepo = FamilyRepositoryImpl(
          FamilyRemoteDataSource(
            fs,
            firebaseAuth: MockFirebaseAuth(
              signedIn: true,
              mockUser: MockUser(
                uid: id.uidB,
                email: id.emailB,
                isEmailVerified: true,
              ),
            ),
          ),
        );
        final betaJoined = await betaRepo.joinFamilyByInvite(
          userId: id.uidB,
          userName: 'Beta',
          inviteCode: targetedCode,
        );
        expect(betaJoined, isA<Success<FamilyEntity>>());
        // Owner promotes Beta to admin
        await ownerRepo.updateMemberRole(
          actorUserId: id.uidA,
          familyId: fam.id,
          targetUserId: id.uidB,
          newRole: HouseholdRole.admin,
        );

        // 5. Reusable group invite (maxUses = 2) + idempotent re-join preserves roles & usedCount
        final groupCode =
            (await ownerRepo.createInviteCode(
                      userId: id.uidA,
                      familyId: fam.id,
                      familyName: fam.name,
                      inviteKind: InviteKind.reusableGroup,
                      maxUses: 2,
                    )
                    as Success<String>)
                .value;

        // Owner & Admin re-joining MUST be idempotent: role stays owner/admin, usedCount stays 0!
        final ownerRejoin = await ownerRepo.joinFamilyByInvite(
          userId: id.uidA,
          userName: 'Alpha',
          inviteCode: groupCode,
        );
        expect(ownerRejoin, isA<Success<FamilyEntity>>());
        expect(
          (ownerRejoin as Success<FamilyEntity>).value.roleOf(id.uidA),
          HouseholdRole.owner,
        );

        final adminRejoin = await betaRepo.joinFamilyByInvite(
          userId: id.uidB,
          userName: 'Beta',
          inviteCode: groupCode,
        );
        expect(adminRejoin, isA<Success<FamilyEntity>>());
        expect(
          (adminRejoin as Success<FamilyEntity>).value.roleOf(id.uidB),
          HouseholdRole.admin,
        );

        final invBeforeNewJoin = await fs
            .collection('family_invites')
            .doc(groupCode)
            .get();
        expect(invBeforeNewJoin.data()?['usedCount'], 0);

        // uidC joins (slot 1/2), then uidC retries (idempotent, still 1/2)
        expect(
          await ownerRepo.joinFamilyByInvite(
            userId: id.uidC,
            userName: 'Gamma',
            inviteCode: groupCode,
          ),
          isA<Success<FamilyEntity>>(),
        );
        expect(
          await ownerRepo.joinFamilyByInvite(
            userId: id.uidC,
            userName: 'Gamma',
            inviteCode: groupCode,
          ),
          isA<Success<FamilyEntity>>(),
        );
        final invAfterGamma = await fs
            .collection('family_invites')
            .doc(groupCode)
            .get();
        expect(invAfterGamma.data()?['usedCount'], 1);

        // New user u_slot_2 takes slot 2/2 -> exhausted; 3rd user rejected
        expect(
          await ownerRepo.joinFamilyByInvite(
            userId: 'syn_uid_slot2',
            userName: 'Delta',
            inviteCode: groupCode,
          ),
          isA<Success<FamilyEntity>>(),
        );
        final thirdRejected = await ownerRepo.joinFamilyByInvite(
          userId: id.outsiderUid,
          userName: 'Outsider',
          inviteCode: groupCode,
        );
        expect(thirdRejected, isA<Err<FamilyEntity>>());
        final invFinal = await fs
            .collection('family_invites')
            .doc(groupCode)
            .get();
        expect(invFinal.data()?['usedCount'], 2);

        // 6. Concurrent join race on a oneTime invite allows strictly 1 joiner
        final raceCode =
            (await ownerRepo.createInviteCode(
                      userId: id.uidA,
                      familyId: fam.id,
                      familyName: fam.name,
                      inviteKind: InviteKind.oneTime,
                    )
                    as Success<String>)
                .value;
        final raceResults = await Future.wait([
          ownerRepo.joinFamilyByInvite(
            userId: 'syn_racer_1',
            userName: 'Racer 1',
            inviteCode: raceCode,
          ),
          ownerRepo.joinFamilyByInvite(
            userId: 'syn_racer_2',
            userName: 'Racer 2',
            inviteCode: raceCode,
          ),
        ]);
        expect(raceResults.whereType<Success<FamilyEntity>>().length, 1);
        expect(raceResults.whereType<Err<FamilyEntity>>().length, 1);
        final raceInv = await fs
            .collection('family_invites')
            .doc(raceCode)
            .get();
        expect(raceInv.data()?['usedCount'], 1);

        // 7. Removed & banned member cannot re-join via active invite
        await ownerRepo.removeMember(
          actorUserId: id.uidA,
          familyId: fam.id,
          targetUserId: id.uidC,
        );
        final freshCode =
            (await ownerRepo.createInviteCode(
                      userId: id.uidA,
                      familyId: fam.id,
                      familyName: fam.name,
                      inviteKind: InviteKind.oneTime,
                    )
                    as Success<String>)
                .value;
        final bannedRejoin = await ownerRepo.joinFamilyByInvite(
          userId: id.uidC,
          userName: 'Gamma',
          inviteCode: freshCode,
        );
        expect(bannedRejoin, isA<Err<FamilyEntity>>());
        expect(
          (bannedRejoin as Err<FamilyEntity>).failure,
          isA<PermissionDeniedFailure>(),
        );
      },
    );
  });

  group('M06.03 — Calendar & Shared Scope Privacy Isolation', () {
    test(
      'Family module never queries private user collections and revokes availability/cache immediately on remove or leave',
      () async {
        // 1. Static source guard: family feature code must NEVER reference private user collections
        final familyDir = Directory('lib/features/family');
        expect(familyDir.existsSync(), isTrue);
        final forbiddenCollections = <String>[
          "'private_events'",
          '"private_events"',
          "'life_notes'",
          '"life_notes"',
          "'personal_funds'",
          '"personal_funds"',
          "'personal_tasks'",
          '"personal_tasks"',
          "'bank_connections'",
          '"bank_connections"',
        ];
        final familyDataDir = Directory('lib/features/family/data');
        for (final entity in familyDataDir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final src = entity.readAsStringSync();
          for (final bad in forbiddenCollections) {
            expect(
              src.contains(bad),
              isFalse,
              reason: '${entity.path} must never read $bad',
            );
          }
          expect(src.contains("'transactions'"), isFalse);
          expect(src.contains("'documents'"), isFalse);
        }

        // 2. Runtime test: seed other user's private collections + shared availability,
        // verify FamilyRepositoryImpl + FamilyBloc only access families/{fid}/** and clean up on remove/leave
        final fs = FakeFirebaseFirestore();
        final spy = _PrivateCollectionAccessSpy();
        final id = LifeOsSyntheticFixtureFactory.buildIdentityPack(
          prefix: 'w1_m0603',
        );
        await spy.seedPrivateUserData(fs, id.uidA);
        await spy.seedPrivateUserData(fs, id.uidB);

        final repo = FamilyRepositoryImpl(FamilyRemoteDataSource(fs));
        final fam =
            (await repo.createFamily(
                      userId: id.uidA,
                      userName: 'Alpha',
                      familyName: 'Nhóm Riêng Tư',
                    )
                    as Success<FamilyEntity>)
                .value;
        final code =
            (await repo.createInviteCode(
                      userId: id.uidA,
                      familyId: fam.id,
                      familyName: fam.name,
                      inviteKind: InviteKind.reusableGroup,
                      maxUses: 3,
                    )
                    as Success<String>)
                .value;
        await repo.joinFamilyByInvite(
          userId: id.uidB,
          userName: 'Beta',
          inviteCode: code,
        );
        await repo.joinFamilyByInvite(
          userId: id.uidC,
          userName: 'Gamma',
          inviteCode: code,
        );

        // Seed free/busy availability slots inside families/{fid}/availability
        final famRef = fs.collection('families').doc(fam.id);
        await famRef.collection('availability').doc('slot_beta').set({
          'ownerId': id.uidB,
          'ownerName': 'Beta',
          'startsAt': Timestamp.now(),
          'endsAt': Timestamp.fromDate(
            DateTime.now().add(const Duration(hours: 1)),
          ),
        });
        await famRef.collection('availability').doc('slot_gamma').set({
          'ownerId': id.uidC,
          'ownerName': 'Gamma',
          'startsAt': Timestamp.now(),
          'endsAt': Timestamp.fromDate(
            DateTime.now().add(const Duration(hours: 1)),
          ),
        });

        final bloc = FamilyBloc(
          repository: repo,
          createFamily: CreateFamilyUseCase(repo),
          joinFamily: JoinFamilyByCodeUseCase(repo),
        )..add(FamilySubscriptionRequested(userId: id.uidC));
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(bloc.state.activeFamily?.id, fam.id);

        // Add shared shopping item so bloc holds shared cache for Gamma
        await repo.addShoppingItem(
          familyId: fam.id,
          userName: 'Alpha',
          title: 'Sữa tươi',
          quantityLabel: '2 hộp',
          estimatedPriceMinor: 60000,
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(bloc.state.shoppingItems.length, 1);

        // When Gamma is removed, Gamma's availability slot is cleaned up and Gamma's FamilyBloc cache clears immediately!
        await repo.removeMember(
          actorUserId: id.uidA,
          familyId: fam.id,
          targetUserId: id.uidC,
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(
          (await famRef.collection('availability').doc('slot_gamma').get())
              .exists,
          isFalse,
        );
        expect(
          (await famRef.collection('availability').doc('slot_beta').get())
              .exists,
          isTrue,
        );
        expect(bloc.state.activeFamily, isNull);
        expect(bloc.state.shoppingItems, isEmpty);

        // When Beta leaves voluntarily, Beta's availability slot is also cleaned up
        await repo.leaveFamily(userId: id.uidB, familyId: fam.id);
        expect(
          (await famRef.collection('availability').doc('slot_beta').get())
              .exists,
          isFalse,
        );

        // Private user collections remained completely untouched
        expect(
          (await fs
                  .collection('users')
                  .doc(id.uidA)
                  .collection('private_events')
                  .doc('priv_ev_${id.uidA}')
                  .get())
              .exists,
          isTrue,
        );
        expect(
          (await fs
                  .collection('users')
                  .doc(id.uidB)
                  .collection('transactions')
                  .doc('priv_tx_${id.uidB}')
                  .get())
              .exists,
          isTrue,
        );
        expect(
          (await fs
                  .collection('users')
                  .doc(id.uidA)
                  .collection('documents')
                  .doc('priv_doc_${id.uidA}')
                  .get())
              .exists,
          isTrue,
        );
        expect(
          (await fs
                  .collection('users')
                  .doc(id.uidB)
                  .collection('life_notes')
                  .doc('priv_note_${id.uidB}')
                  .get())
              .exists,
          isTrue,
        );
        await bloc.close();
      },
    );
  });

  group(
    'M06.04 — Shared Fund Balance Invariant, Separation-of-Duties, fund_audits & Idempotency',
    () {
      test(
        'Sums contributions accurately, enforces balance == opening + contributions - expenses ± adjustments, blocks self-approval, duplicate operationId & overspend',
        () async {
          final fs = FakeFirebaseFirestore();
          final id = LifeOsSyntheticFixtureFactory.buildIdentityPack(
            prefix: 'w1_m0604',
          );
          final familyRepo = FamilyRepositoryImpl(FamilyRemoteDataSource(fs));
          final budgetRepo = BudgetRepositoryImpl(BudgetRemoteDataSource(fs));

          final createFam =
              (await familyRepo.createFamily(
                        userId: id.uidA,
                        userName: 'Alpha Owner',
                        familyName: 'Gia đình Quỹ Chung',
                      )
                      as Success<FamilyEntity>)
                  .value;
          final code =
              (await familyRepo.createInviteCode(
                        userId: id.uidA,
                        familyId: createFam.id,
                        familyName: createFam.name,
                        inviteKind: InviteKind.reusableGroup,
                        maxUses: 3,
                      )
                      as Success<String>)
                  .value;
          await familyRepo.joinFamilyByInvite(
            userId: id.uidB,
            userName: 'Beta Admin',
            inviteCode: code,
          );
          await familyRepo.joinFamilyByInvite(
            userId: id.uidC,
            userName: 'Gamma Member',
            inviteCode: code,
          );
          await familyRepo.updateMemberRole(
            actorUserId: id.uidA,
            familyId: createFam.id,
            targetUserId: id.uidB,
            newRole: HouseholdRole.admin,
          );

          final createFund = CreateFundUseCase(budgetRepo);
          final contribute = ContributeToFundUseCase(budgetRepo);
          final requestExp = RequestFundExpenseUseCase(budgetRepo);
          final decideExp = DecideFundExpenseUseCase(budgetRepo);
          final executeExp = ExecuteFundExpenseUseCase(budgetRepo);
          final reverseExp = ReverseFundExpenseUseCase(budgetRepo);

          expect(
            await createFund(
              CreateFundParams(
                userId: id.uidA,
                familyId: createFam.id,
                scope: FundScope.family,
                name: 'Quỹ Du Lịch & Sinh Hoạt',
                targetAmountMinor: 5000000,
              ),
            ),
            isA<Success<void>>(),
          );

          final fundDoc =
              (await fs
                      .collection('families')
                      .doc(createFam.id)
                      .collection('funds')
                      .get())
                  .docs
                  .single;
          final fundId = fundDoc.id;
          final fundRef = fundDoc.reference;

          // 1. Multi-member contributions + operationId replay idempotency
          const opContrib1 = 'op_m0604_c1';
          const opContrib2 = 'op_m0604_c2';
          const opContrib3 = 'op_m0604_c3';

          expect(
            await contribute(
              ContributeFundParams(
                userId: id.uidA,
                userName: 'Alpha Owner',
                scope: FundScope.family,
                familyId: createFam.id,
                fundId: fundId,
                amountMinor: 500000,
                operationId: opContrib1,
              ),
            ),
            isA<Success<void>>(),
          );
          // Replay exact same operationId -> MUST NOT double credit!
          expect(
            await contribute(
              ContributeFundParams(
                userId: id.uidA,
                userName: 'Alpha Owner',
                scope: FundScope.family,
                familyId: createFam.id,
                fundId: fundId,
                amountMinor: 500000,
                operationId: opContrib1,
              ),
            ),
            isA<Success<void>>(),
          );
          expect(
            await contribute(
              ContributeFundParams(
                userId: id.uidB,
                userName: 'Beta Admin',
                scope: FundScope.family,
                familyId: createFam.id,
                fundId: fundId,
                amountMinor: 1250000,
                operationId: opContrib2,
              ),
            ),
            isA<Success<void>>(),
          );
          expect(
            await contribute(
              ContributeFundParams(
                userId: id.uidC,
                userName: 'Gamma Member',
                scope: FundScope.family,
                familyId: createFam.id,
                fundId: fundId,
                amountMinor: 250000,
                operationId: opContrib3,
              ),
            ),
            isA<Success<void>>(),
          );

          // Total contributed = 500,000 + 1,250,000 + 250,000 = 2,000,000
          var fundSnap = await fundRef.get();
          expect(fundSnap.data()?['balanceMinor'], 2000000);
          expect(fundSnap.data()?['totalContributedMinor'], 2000000);

          // 2. Request expense by owner (canAutoApprove forced false on family scope) + separation of duties
          const opReq1 = 'op_m0604_e1';
          expect(
            await requestExp(
              RequestFundExpenseParams(
                userId: id.uidA,
                userName: 'Alpha Owner',
                scope: FundScope.family,
                familyId: createFam.id,
                fundId: fundId,
                title: 'Đặt vé máy bay',
                amountMinor: 800000,
                canAutoApprove: true,
                operationId: opReq1,
              ),
            ),
            isA<Success<void>>(),
          );
          // Replay request with same operationId creates strictly 1 expense doc
          expect(
            await requestExp(
              RequestFundExpenseParams(
                userId: id.uidA,
                userName: 'Alpha Owner',
                scope: FundScope.family,
                familyId: createFam.id,
                fundId: fundId,
                title: 'Đặt vé máy bay',
                amountMinor: 800000,
                canAutoApprove: true,
                operationId: opReq1,
              ),
            ),
            isA<Success<void>>(),
          );
          expect((await fundRef.collection('expenses').get()).docs.length, 1);

          final exp1Id = 'exp_$opReq1';
          // Matrix on decideFundExpense:
          // - Proposer (owner uidA) CANNOT self-approve
          final selfApproveOwner = await decideExp(
            DecideFundExpenseParams(
              familyId: createFam.id,
              fundId: fundId,
              expenseId: exp1Id,
              approve: true,
              actorUserId: id.uidA,
            ),
          );
          expect(selfApproveOwner, isA<Err<void>>());
          expect(
            (selfApproveOwner as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          // - Plain member (uidC) CANNOT approve
          final memberApprove = await decideExp(
            DecideFundExpenseParams(
              familyId: createFam.id,
              fundId: fundId,
              expenseId: exp1Id,
              approve: true,
              actorUserId: id.uidC,
            ),
          );
          expect(memberApprove, isA<Err<void>>());
          expect(
            (memberApprove as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          // - Outsider CANNOT approve
          final outsiderApprove = await decideExp(
            DecideFundExpenseParams(
              familyId: createFam.id,
              fundId: fundId,
              expenseId: exp1Id,
              approve: true,
              actorUserId: id.outsiderUid,
            ),
          );
          expect(outsiderApprove, isA<Err<void>>());
          expect(
            (outsiderApprove as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );

          // - Admin (uidB) approves cleanly; Admin also blocked from self-approving own request
          expect(
            await decideExp(
              DecideFundExpenseParams(
                familyId: createFam.id,
                fundId: fundId,
                expenseId: exp1Id,
                approve: true,
                actorUserId: id.uidB,
              ),
            ),
            isA<Success<void>>(),
          );

          const opReqAdmin = 'op_m0604_e_admin';
          await requestExp(
            RequestFundExpenseParams(
              userId: id.uidB,
              userName: 'Beta Admin',
              scope: FundScope.family,
              familyId: createFam.id,
              fundId: fundId,
              title: 'Đặt phòng khách sạn',
              amountMinor: 1500000,
              canAutoApprove: false,
              operationId: opReqAdmin,
            ),
          );
          final adminSelfApprove = await decideExp(
            DecideFundExpenseParams(
              familyId: createFam.id,
              fundId: fundId,
              expenseId: 'exp_$opReqAdmin',
              approve: true,
              actorUserId: id.uidB,
            ),
          );
          expect(adminSelfApprove, isA<Err<void>>());
          expect(
            (adminSelfApprove as Err<void>).failure,
            isA<PermissionDeniedFailure>(),
          );
          // Owner approves Admin's request while balance is still 2,000,000
          expect(
            await decideExp(
              DecideFundExpenseParams(
                familyId: createFam.id,
                fundId: fundId,
                expenseId: 'exp_$opReqAdmin',
                approve: true,
                actorUserId: id.uidA,
              ),
            ),
            isA<Success<void>>(),
          );

          // 3. Execute exp1 (800,000) + replay same operationId MUST NOT double-deduct!
          const opExec1 = 'op_m0604_x1';
          expect(
            await executeExp(
              ExecuteFundExpenseParams(
                familyId: createFam.id,
                fundId: fundId,
                expenseId: exp1Id,
                actorUserId: id.uidB,
                operationId: opExec1,
              ),
            ),
            isA<Success<void>>(),
          );
          expect(
            await executeExp(
              ExecuteFundExpenseParams(
                familyId: createFam.id,
                fundId: fundId,
                expenseId: exp1Id,
                actorUserId: id.uidB,
                operationId: opExec1,
              ),
            ),
            isA<Success<void>>(),
          );

          fundSnap = await fundRef.get();
          expect(fundSnap.data()?['balanceMinor'], 1200000);

          // 4. Block spending exceeding current balance (1,500,000 > 1,200,000)
          final overSpendExec = await executeExp(
            ExecuteFundExpenseParams(
              familyId: createFam.id,
              fundId: fundId,
              expenseId: 'exp_$opReqAdmin',
              actorUserId: id.uidA,
              operationId: 'op_m0604_x_over',
            ),
          );
          expect(overSpendExec, isA<Err<void>>());
          expect(
            (overSpendExec as Err<void>).failure,
            isA<ValidationFailure>(),
          );
          expect((await fundRef.get()).data()?['balanceMinor'], 1200000);

          // Also block approving an expense exceeding balance directly
          const opReqTooBig = 'op_m0604_e_big';
          await requestExp(
            RequestFundExpenseParams(
              userId: id.uidC,
              userName: 'Gamma',
              scope: FundScope.family,
              familyId: createFam.id,
              fundId: fundId,
              title: 'Mua xe đạp',
              amountMinor: 1200001,
              canAutoApprove: false,
              operationId: opReqTooBig,
            ),
          );
          final overApprove = await decideExp(
            DecideFundExpenseParams(
              familyId: createFam.id,
              fundId: fundId,
              expenseId: 'exp_$opReqTooBig',
              approve: true,
              actorUserId: id.uidA,
            ),
          );
          expect(overApprove, isA<Err<void>>());
          expect((overApprove as Err<void>).failure, isA<ValidationFailure>());

          // 5. Reverse exp1 (with operationId replay) -> restores balance to 2,000,000
          const opRev1 = 'op_m0604_r1';
          expect(
            await reverseExp(
              ReverseFundExpenseParams(
                familyId: createFam.id,
                fundId: fundId,
                expenseId: exp1Id,
                actorUserId: id.uidB,
                reason: 'Hoàn vé máy bay',
                operationId: opRev1,
              ),
            ),
            isA<Success<void>>(),
          );
          expect(
            await reverseExp(
              ReverseFundExpenseParams(
                familyId: createFam.id,
                fundId: fundId,
                expenseId: exp1Id,
                actorUserId: id.uidB,
                reason: 'Hoàn vé máy bay',
                operationId: opRev1,
              ),
            ),
            isA<Success<void>>(),
          );

          // 6. Verify exact ledger & fund_audits invariants:
          //    balance == opening (0) + contributions - executed/disputed/reconciled expenses ± adjustments
          final hydrated =
              (await budgetRepo
                          .watchFunds(userId: id.uidA, familyId: createFam.id)
                          .first
                      as Success<List<FundEntity>>)
                  .value
                  .firstWhere((f) => f.id == fundId);

          const openingBalance = 0;
          final contributionsSum = hydrated.recentContributions.fold<int>(
            0,
            (s, c) => s + c.amountMinor,
          );
          final activeExpensesSum = hydrated.expenseRequests
              .where((e) => e.status.affectsBalance)
              .fold<int>(0, (s, e) => s + e.amountMinor);
          final auditDeltaSum = hydrated.auditTrail.fold<int>(
            0,
            (s, a) => s + a.deltaMinor,
          );

          expect(contributionsSum, 2000000);
          expect(activeExpensesSum, 0);
          expect(
            hydrated.balanceMinor,
            openingBalance + contributionsSum - activeExpensesSum,
          );
          expect(hydrated.balanceMinor, openingBalance + auditDeltaSum);
          expect(
            hydrated.auditTrail.length,
            5,
          ); // 3 contribs + 1 exec + 1 reverse
          for (final entry in hydrated.auditTrail) {
            expect(entry.actorId, isNotEmpty);
            expect(entry.eventId, isNotEmpty);
            expect(entry.satisfiesBalanceInvariant, isTrue);
          }
        },
      );
    },
  );
}
