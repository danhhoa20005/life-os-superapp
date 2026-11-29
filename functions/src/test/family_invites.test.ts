import * as assert from "node:assert/strict";
import { describe, it } from "node:test";
import * as admin from "firebase-admin";
import { Timestamp } from "firebase-admin/firestore";
import { runAccountDeletion, verifySharedReferencesClean } from "../accountDeletion";
import {
  FamilyInviteCoordinator,
  FamilyInviteError,
  hashRecipientContact,
  InMemoryFamilyInviteStore,
  normalizeRecipientContact,
  sanitizePublicInviteeName
} from "../familyInvites";

describe("Family Invites Cloud Functions — FIX-002 & FIX-003 (3 Modes, Race Condition, Rate Limit & PII Zeroing)", () => {
  function seedStore(nowMs: number) {
    const store = new InMemoryFamilyInviteStore();
    store.families.set("fam_1", {
      id: "fam_1",
      name: "Tổ ấm Minh & Lan",
      spaceType: "family",
      createdBy: "owner_1",
      memberIds: ["owner_1"],
      memberRoles: { owner_1: "owner" },
      memberNames: { owner_1: "Minh" },
      pendingInvites: {}
    });
    return { store, coordinator: new FamilyInviteCoordinator(store, () => nowMs) };
  }

  it("1. Creates targeted invite WITHOUT leaking raw contact PII on public family_invites and normalizes VN phones/emails", async () => {
    const nowMs = Date.parse("2026-11-25T10:00:00Z");
    const { store, coordinator } = seedStore(nowMs);

    assert.equal(normalizeRecipientContact("  Lan@LifeOS.vn "), "lan@lifeos.vn");
    assert.equal(normalizeRecipientContact("+84 909 123 456"), "0909123456");
    assert.equal(normalizeRecipientContact("0909-123.456"), "0909123456");
    assert.equal(
      hashRecipientContact("+84 909 123 456"),
      hashRecipientContact("0909 123 456")
    );
    assert.equal(sanitizePublicInviteeName("lan@lifeos.vn"), undefined);
    assert.equal(sanitizePublicInviteeName("0909 123 456"), undefined);
    assert.equal(sanitizePublicInviteeName("Trần Lan"), "Trần Lan");

    const created = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "targeted",
      inviteeName: "Trần Lan",
      inviteeContact: "+84 909 123 456"
    });

    assert.equal(created.inviteKind, "targeted");
    assert.equal(created.maxUses, 1);

    const publicDoc = store.invites.get(created.inviteCode)!;
    assert.equal("inviteeContact" in publicDoc, false);
    assert.equal(publicDoc.intendedRecipientHash, hashRecipientContact("0909123456"));
    assert.equal(publicDoc.status, "active");

    // Internal family.pendingInvites NEVER exposes raw contact PII — stores masked contact only
    const internalPending = store.families.get("fam_1")!.pendingInvites[created.inviteCode]!;
    assert.equal("inviteeContact" in internalPending, false);
    assert.equal(internalPending.inviteeContactMasked, "*******3456");

    // Preview rejects outsider on targeted invite WITHOUT leaking familyName/invitedByName/inviteeName
    await assert.rejects(
      () =>
        coordinator.previewFamilyInvite({
          actorUserId: "uid_intruder",
          inviteCode: `Mời bạn tham gia: ${created.inviteCode.toLowerCase()}`,
          authPhone: "0911111111"
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "PERMISSION_DENIED" &&
        !err.message.includes("Tổ ấm Minh & Lan") &&
        !err.message.includes("Minh") &&
        !err.message.includes("Trần Lan")
    );

    // Authorized targeted recipient (matching normalized VN phone) CAN preview minimal safe payload
    const preview = await coordinator.previewFamilyInvite({
      actorUserId: "uid_lan",
      inviteCode: `Mời bạn tham gia: ${created.inviteCode.toLowerCase()}`,
      authPhone: "0909 123 456"
    });
    assert.equal(preview.familyName, "Tổ ấm Minh & Lan");
    assert.equal(preview.isTargeted, true);
    assert.equal(preview.maxUses, 1);
    assert.equal(preview.usedCount, 0);
    assert.equal("intendedRecipientHash" in preview, false);

    // Wrong recipient rejected (PERMISSION_DENIED)
    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "uid_intruder",
          userName: "Kẻ lạ",
          inviteCode: created.inviteCode,
          authEmail: "intruder@lifeos.vn",
          authEmailVerified: true,
          authPhoneNumber: "0911111111"
        }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "PERMISSION_DENIED"
    );

    // Email-targeted invite MUST reject unverified email claims (`authEmailVerified !== true`)
    const emailInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "targeted",
      inviteeName: "Linh Email",
      inviteeContact: "linh@lifeos.vn"
    });
    const emailPending = store.families.get("fam_1")!.pendingInvites[emailInv.inviteCode]!;
    assert.equal("inviteeContact" in emailPending, false);
    assert.equal(emailPending.inviteeContactMasked, "li***@lifeos.vn");

    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "uid_unverified",
          userName: "Linh Fake",
          inviteCode: emailInv.inviteCode,
          authEmail: "linh@lifeos.vn",
          authEmailVerified: false
        }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "PERMISSION_DENIED"
    );
    await coordinator.joinFamilyByInvite({
      actorUserId: "uid_linh",
      userName: "Linh",
      inviteCode: emailInv.inviteCode,
      authEmail: "linh@lifeos.vn",
      authEmailVerified: true
    });
    assert.equal(store.families.get("fam_1")!.memberRoles.uid_linh, "member");

    // Banned user cannot redeem invite
    const openInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "reusableGroup",
      maxUses: 5
    });
    const famBeforeBan = store.families.get("fam_1")!;
    store.families.set("fam_1", {
      ...famBeforeBan,
      bannedUserIds: ["uid_banned"]
    });
    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "uid_banned",
          userName: "Banned",
          inviteCode: openInv.inviteCode
        }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "PERMISSION_DENIED"
    );

    // Right recipient with local phone format matches normalized hash & joins as 'member'
    const joined = await coordinator.joinFamilyByInvite({
      actorUserId: "uid_lan",
      userName: "Trần Lan",
      inviteCode: created.inviteCode,
      authPhoneNumber: "0909 123 456"
    });
    assert.equal(joined.role, "member");
    assert.equal(joined.remainingUses, 0);
    assert.equal(store.invites.get(created.inviteCode)!.status, "consumed");
    assert.equal(store.families.get("fam_1")!.memberRoles.uid_lan, "member");
  });

  it("2. Prevents concurrent race condition when 2 users join the same oneTime (maxUses=1) invite simultaneously", async () => {
    const nowMs = Date.parse("2026-11-25T10:00:00Z");
    const { store, coordinator } = seedStore(nowMs);

    const created = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "oneTime"
    });

    const results = await Promise.allSettled([
      coordinator.joinFamilyByInvite({
        actorUserId: "user_a",
        userName: "User A",
        inviteCode: created.inviteCode
      }),
      coordinator.joinFamilyByInvite({
        actorUserId: "user_b",
        userName: "User B",
        inviteCode: created.inviteCode
      })
    ]);

    const fulfilled = results.filter((r) => r.status === "fulfilled");
    const rejected = results.filter((r) => r.status === "rejected");
    assert.equal(fulfilled.length, 1);
    assert.equal(rejected.length, 1);
    assert.equal(store.invites.get(created.inviteCode)!.usedCount, 1);
    assert.equal(store.invites.get(created.inviteCode)!.status, "consumed");
    assert.equal(store.families.get("fam_1")!.memberIds.length, 2);
  });

  it("3. Supports reusableGroup invites up to maxUses, blocks expired/revoked codes, and enforces UID rate-limit", async () => {
    let clockMs = Date.parse("2026-11-25T10:00:00Z");
    const store = new InMemoryFamilyInviteStore();
    store.families.set("fam_1", {
      id: "fam_1",
      name: "Nhà Trọ A1",
      spaceType: "roommates",
      createdBy: "owner_1",
      memberIds: ["owner_1"],
      memberRoles: { owner_1: "owner" },
      memberNames: { owner_1: "Minh" },
      pendingInvites: {}
    });
    const coordinator = new FamilyInviteCoordinator(store, () => clockMs);

    // Non-manager cannot create invite
    await assert.rejects(
      () =>
        coordinator.createFamilyInvite({
          actorUserId: "outsider",
          familyId: "fam_1",
          inviteKind: "oneTime"
        }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "PERMISSION_DENIED"
    );

    const groupInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "reusableGroup",
      maxUses: 3,
      ttlDays: 2
    });
    assert.equal(groupInv.maxUses, 3);

    await coordinator.joinFamilyByInvite({
      actorUserId: "u_1",
      userName: "Bạn 1",
      inviteCode: groupInv.inviteCode
    });
    await coordinator.joinFamilyByInvite({
      actorUserId: "u_2",
      userName: "Bạn 2",
      inviteCode: groupInv.inviteCode
    });
    // Existing member idempotent re-join does NOT waste 3rd slot!
    const idem = await coordinator.joinFamilyByInvite({
      actorUserId: "u_2",
      userName: "Bạn 2",
      inviteCode: groupInv.inviteCode
    });
    assert.equal(idem.alreadyMember, true);
    assert.equal(store.invites.get(groupInv.inviteCode)!.usedCount, 2);

    await coordinator.joinFamilyByInvite({
      actorUserId: "u_3",
      userName: "Bạn 3",
      inviteCode: groupInv.inviteCode
    });
    assert.equal(store.invites.get(groupInv.inviteCode)!.status, "consumed");

    // 4th user is rejected
    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "u_4",
          userName: "Bạn 4",
          inviteCode: groupInv.inviteCode
        }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "FAILED_PRECONDITION"
    );

    // Revoke test
    const revInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "oneTime"
    });
    await coordinator.revokeFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteCode: revInv.inviteCode
    });
    assert.equal(store.invites.get(revInv.inviteCode)!.status, "revoked");
    await assert.rejects(
      () => coordinator.previewFamilyInvite({ actorUserId: "u_5", inviteCode: revInv.inviteCode }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "FAILED_PRECONDITION"
    );

    // Expiry test (advance server clock past ttlDays=1)
    const expInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "oneTime",
      ttlDays: 1
    });
    clockMs += 25 * 60 * 60 * 1000;
    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "u_late",
          userName: "Đến muộn",
          inviteCode: expInv.inviteCode
        }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "FAILED_PRECONDITION"
    );

    // Brute-force rate limit test (> 10 failed attempts within 60s -> RESOURCE_EXHAUSTED)
    for (let i = 0; i < 10; i++) {
      await assert.rejects(
        () => coordinator.previewFamilyInvite({ actorUserId: "brute_uid", inviteCode: `FAM-FAKE0${i}` }),
        (err: unknown) => err instanceof FamilyInviteError && err.code === "NOT_FOUND"
      );
    }
    await assert.rejects(
      () => coordinator.previewFamilyInvite({ actorUserId: "brute_uid", inviteCode: "FAM-FAKE99" }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "RESOURCE_EXHAUSTED"
    );
  });

  it("4. Finding 2 — Enforces inviteeUid, verified inviteeEmail, unverified email denial message & open invites", async () => {
    const nowMs = Date.parse("2026-11-25T10:00:00Z");
    const { store, coordinator } = seedStore(nowMs);

    // 4a. inviteeUid targeted invite: only matching UID joins; matching email with wrong UID denied
    const uidInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "targeted",
      inviteeName: "Bob",
      inviteeUid: "u_bob_target"
    });
    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "u_other",
          userName: "Fake Bob",
          inviteCode: uidInv.inviteCode,
          authEmail: "bob@lifeos.vn",
          authEmailVerified: true
        }),
      (err: unknown) => err instanceof FamilyInviteError && err.code === "PERMISSION_DENIED"
    );
    const bobJoin = await coordinator.joinFamilyByInvite({
      actorUserId: "u_bob_target",
      userName: "Bob",
      inviteCode: uidInv.inviteCode
    });
    assert.equal(bobJoin.ok, true);

    // 4b. Unverified matching email on intendedRecipientHash invite yields explicit Vietnamese verification prompt
    const hashInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "targeted",
      inviteeName: "Chi",
      inviteeContact: "Chi@LifeOS.vn"
    });
    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "u_chi",
          userName: "Chi",
          inviteCode: hashInv.inviteCode,
          authEmail: "chi@lifeos.vn",
          authEmailVerified: false
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "PERMISSION_DENIED" &&
        err.message.includes("Cần xác minh email trước khi tham gia nhóm")
    );
    const chiJoin = await coordinator.joinFamilyByInvite({
      actorUserId: "u_chi",
      userName: "Chi",
      inviteCode: hashInv.inviteCode,
      authEmail: "chi@lifeos.vn",
      authEmailVerified: true
    });
    assert.equal(chiJoin.ok, true);

    // 4c. Legacy/direct targeted invite with inviteeEmail requires verified matching email
    store.invites.set("FAM-MAILRAW1", {
      inviteId: "FAM-MAILRAW1",
      inviteCode: "FAM-MAILRAW1",
      familyId: "fam_1",
      familyName: "Tổ ấm Minh & Lan",
      spaceType: "family",
      inviteKind: "targeted",
      isTargeted: true,
      createdBy: "owner_1",
      invitedByUserId: "owner_1",
      invitedByName: "Minh",
      inviteeEmail: "Mai@LifeOS.vn",
      maxUses: 1,
      usedCount: 0,
      consumedBy: null,
      consumedAtMs: null,
      revoked: false,
      revokedBy: null,
      revokedAtMs: null,
      status: "active",
      expiresAtMs: nowMs + 86400_000,
      createdAtMs: nowMs,
      updatedAtMs: nowMs
    });
    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "u_mai",
          userName: "Mai",
          inviteCode: "FAM-MAILRAW1",
          authEmail: "mai@lifeos.vn",
          authEmailVerified: false
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "PERMISSION_DENIED" &&
        err.message.includes("Cần xác minh email trước khi tham gia nhóm")
    );
    const maiJoin = await coordinator.joinFamilyByInvite({
      actorUserId: "u_mai",
      userName: "Mai",
      inviteCode: "FAM-MAILRAW1",
      authEmail: "mai@lifeos.vn",
      authEmailVerified: true
    });
    assert.equal(maiJoin.ok, true);

    // 4d. Open invite works without verified email
    const openInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "oneTime"
    });
    const openJoin = await coordinator.joinFamilyByInvite({
      actorUserId: "u_open",
      userName: "Khách",
      inviteCode: openInv.inviteCode
    });
    assert.equal(openJoin.ok, true);
  });

  it("5. FAM-002 — Enforces targeted recipient policy on previewFamilyInvite without leaking group metadata and charges rate limit", async () => {
    const nowMs = Date.parse("2026-11-28T10:00:00Z");
    const { store, coordinator } = seedStore(nowMs);

    const hashEmailInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      invitedByName: "Minh Chủ Nhóm",
      inviteKind: "targeted",
      inviteeName: "Bích Ngọc",
      inviteeContact: "ngoc@lifeos.vn"
    });
    const uidInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      invitedByName: "Minh Chủ Nhóm",
      inviteKind: "targeted",
      inviteeName: "Tuấn UID",
      inviteeUid: "u_tuan_target"
    });

    // Outsider with no matching claim -> PERMISSION_DENIED, no metadata leak, rate-limit incremented
    await assert.rejects(
      () =>
        coordinator.previewFamilyInvite({
          actorUserId: "u_outsider_preview",
          inviteCode: hashEmailInv.inviteCode,
          authEmail: "other@lifeos.vn",
          authEmailVerified: true
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "PERMISSION_DENIED" &&
        !err.message.includes("Tổ ấm Minh & Lan") &&
        !err.message.includes("Minh Chủ Nhóm") &&
        !err.message.includes("Bích Ngọc")
    );
    assert.equal((await store.getRateLimit("u_outsider_preview"))?.failedCount, 1);

    // Matching email WITHOUT email_verified === true -> PERMISSION_DENIED, no metadata leak, rate-limit incremented
    await assert.rejects(
      () =>
        coordinator.previewFamilyInvite({
          actorUserId: "u_ngoc_unverified",
          inviteCode: hashEmailInv.inviteCode,
          authEmail: "ngoc@lifeos.vn",
          authEmailVerified: false
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "PERMISSION_DENIED" &&
        !err.message.includes("Tổ ấm Minh & Lan") &&
        !err.message.includes("Minh Chủ Nhóm") &&
        !err.message.includes("Bích Ngọc")
    );
    assert.equal((await store.getRateLimit("u_ngoc_unverified"))?.failedCount, 1);

    // Matching verified email -> succeeds and releases reservation without incrementing failedCount
    const verifiedPreview = await coordinator.previewFamilyInvite({
      actorUserId: "u_ngoc_verified",
      inviteCode: hashEmailInv.inviteCode,
      authEmail: "Ngoc@LifeOS.vn",
      authEmailVerified: true
    });
    assert.equal(verifiedPreview.familyName, "Tổ ấm Minh & Lan");
    assert.equal(verifiedPreview.inviteeName, "Bích Ngọc");
    assert.equal((await store.getRateLimit("u_ngoc_verified"))?.failedCount ?? 0, 0);
    assert.equal((await store.getRateLimit("u_ngoc_verified"))?.reservedCount ?? 0, 0);

    // UID-targeted invite rejects wrong UID on preview and allows matching UID
    await assert.rejects(
      () =>
        coordinator.previewFamilyInvite({
          actorUserId: "u_wrong_uid",
          inviteCode: uidInv.inviteCode
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "PERMISSION_DENIED" &&
        !err.message.includes("Tổ ấm Minh & Lan") &&
        !err.message.includes("Tuấn UID")
    );
    const uidPreview = await coordinator.previewFamilyInvite({
      actorUserId: "u_tuan_target",
      inviteCode: uidInv.inviteCode
    });
    assert.equal(uidPreview.familyName, "Tổ ấm Minh & Lan");
  });

  it("6. FAM-003 — Enforces atomic rate limit across concurrent previewFamilyInvite & joinFamilyByInvite bursts (zero lost updates)", async () => {
    const nowMs = Date.parse("2026-11-28T11:00:00Z");
    const { store, coordinator } = seedStore(nowMs);

    // 20 concurrent invalid previewFamilyInvite calls: strictly 10 reach lookup (NOT_FOUND), 10 rejected upfront (RESOURCE_EXHAUSTED)
    const previewBurst = await Promise.allSettled(
      Array.from({ length: 20 }, (_, i) =>
        coordinator.previewFamilyInvite({
          actorUserId: "u_burst_preview",
          inviteCode: `FAM-BRST${String(i).padStart(2, "0")}`
        })
      )
    );
    const previewNotFound = previewBurst.filter(
      (r) => r.status === "rejected" && r.reason instanceof FamilyInviteError && r.reason.code === "NOT_FOUND"
    );
    const previewExhausted = previewBurst.filter(
      (r) =>
        r.status === "rejected" &&
        r.reason instanceof FamilyInviteError &&
        r.reason.code === "RESOURCE_EXHAUSTED"
    );
    assert.equal(previewNotFound.length, 10);
    assert.equal(previewExhausted.length, 10);
    const rlPreview = await store.getRateLimit("u_burst_preview");
    assert.equal(rlPreview?.failedCount, 10);
    assert.equal(rlPreview?.reservedCount ?? 0, 0);

    // 15 concurrent invalid joinFamilyByInvite calls: strictly 10 fail at lookup, 5 blocked with RESOURCE_EXHAUSTED
    const joinBurst = await Promise.allSettled(
      Array.from({ length: 15 }, (_, i) =>
        coordinator.joinFamilyByInvite({
          actorUserId: "u_burst_join",
          userName: "Attacker",
          inviteCode: `FAM-JOIN${String(i).padStart(2, "0")}`
        })
      )
    );
    const joinNotFound = joinBurst.filter(
      (r) => r.status === "rejected" && r.reason instanceof FamilyInviteError && r.reason.code === "NOT_FOUND"
    );
    const joinExhausted = joinBurst.filter(
      (r) =>
        r.status === "rejected" &&
        r.reason instanceof FamilyInviteError &&
        r.reason.code === "RESOURCE_EXHAUSTED"
    );
    assert.equal(joinNotFound.length, 10);
    assert.equal(joinExhausted.length, 5);
    const rlJoin = await store.getRateLimit("u_burst_join");
    assert.equal(rlJoin?.failedCount, 10);
    assert.equal(rlJoin?.reservedCount ?? 0, 0);
  });

  it("7. FAM-004 — Blocks create/preview/join/revoke when account_deletion_tombstones/{uid} exists (Admin SDK freeze)", async () => {
    const nowMs = Date.parse("2026-11-28T12:00:00Z");
    const { store, coordinator } = seedStore(nowMs);

    const activeInv = await coordinator.createFamilyInvite({
      actorUserId: "owner_1",
      familyId: "fam_1",
      inviteKind: "reusableGroup",
      maxUses: 5
    });

    // Freeze owner_1 and u_frozen_joiner via deletion tombstones
    store.accountDeletionTombstones.set("owner_1", { uid: "owner_1", status: "deleting" });
    store.accountDeletionTombstones.set("u_frozen_joiner", { uid: "u_frozen_joiner", status: "deleting" });

    // Frozen owner CANNOT create or revoke invites
    await assert.rejects(
      () =>
        coordinator.createFamilyInvite({
          actorUserId: "owner_1",
          familyId: "fam_1",
          inviteKind: "oneTime"
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "FAILED_PRECONDITION" &&
        err.message.includes("ACCOUNT_DELETION_IN_PROGRESS")
    );
    await assert.rejects(
      () =>
        coordinator.revokeFamilyInvite({
          actorUserId: "owner_1",
          familyId: "fam_1",
          inviteCode: activeInv.inviteCode
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "FAILED_PRECONDITION" &&
        err.message.includes("ACCOUNT_DELETION_IN_PROGRESS")
    );
    assert.equal(store.invites.get(activeInv.inviteCode)?.revoked, false);

    // Frozen joiner CANNOT preview or join active invite, and does NOT mutate rateLimits
    await assert.rejects(
      () =>
        coordinator.previewFamilyInvite({
          actorUserId: "u_frozen_joiner",
          inviteCode: activeInv.inviteCode
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "FAILED_PRECONDITION" &&
        err.message.includes("ACCOUNT_DELETION_IN_PROGRESS")
    );
    await assert.rejects(
      () =>
        coordinator.joinFamilyByInvite({
          actorUserId: "u_frozen_joiner",
          userName: "Frozen User",
          inviteCode: activeInv.inviteCode
        }),
      (err: unknown) =>
        err instanceof FamilyInviteError &&
        err.code === "FAILED_PRECONDITION" &&
        err.message.includes("ACCOUNT_DELETION_IN_PROGRESS")
    );
    assert.equal(store.invites.get(activeInv.inviteCode)?.usedCount, 0);
    assert.equal(store.families.get("fam_1")?.memberIds.includes("u_frozen_joiner"), false);
    assert.equal(await store.getRateLimit("u_frozen_joiner"), null);
  });

  it("8. FAM-004 — Multi-member account deletion purges departing user's pendingInvites, family_invites & availability and verifies clean", async () => {
    const docs = new Map<string, Record<string, unknown>>();
    const cloneVal = <T>(v: T): T => {
      if (v === null || v === undefined) return v;
      if (v instanceof Timestamp) return Timestamp.fromMillis(v.toMillis()) as unknown as T;
      if (Array.isArray(v)) return v.map((i) => cloneVal(i)) as unknown as T;
      if (typeof v === "object") {
        const out: Record<string, unknown> = {};
        for (const [k, val] of Object.entries(v as Record<string, unknown>)) out[k] = cloneVal(val);
        return out as T;
      }
      return v;
    };
    const isSentinel = (v: unknown, name: string) => {
      if (!v || typeof v !== "object") return false;
      const ctor = (v as { constructor?: { name?: string } }).constructor?.name ?? "";
      const method = (v as { methodName?: string }).methodName ?? "";
      return ctor.toLowerCase().includes(name.toLowerCase()) || method.toLowerCase().includes(name.toLowerCase());
    };
    const applyPatch = (base: Record<string, unknown>, patch: Record<string, unknown>) => {
      const next = cloneVal(base);
      for (const [rawKey, rawVal] of Object.entries(patch)) {
        const parts = rawKey.split(".");
        let cursor: Record<string, unknown> = next;
        for (let i = 0; i < parts.length - 1; i++) {
          const p = parts[i];
          if (!cursor[p] || typeof cursor[p] !== "object" || Array.isArray(cursor[p])) cursor[p] = {};
          cursor = cursor[p] as Record<string, unknown>;
        }
        const leaf = parts[parts.length - 1];
        if (isSentinel(rawVal, "delete")) {
          delete cursor[leaf];
        } else if (isSentinel(rawVal, "arrayRemove")) {
          const els = ((rawVal as { elements?: unknown[] }).elements ?? []) as unknown[];
          const cur = Array.isArray(cursor[leaf]) ? (cursor[leaf] as unknown[]) : [];
          cursor[leaf] = cur.filter((item) => !els.includes(item));
        } else {
          cursor[leaf] = cloneVal(rawVal);
        }
      }
      return next;
    };
    const makeDocRef = (path: string) => ({
      path,
      id: path.split("/").pop()!,
      collection: (sub: string) => makeColRef(`${path}/${sub}`),
      listCollections: async () => {
        const prefix = `${path}/`;
        const names = new Set<string>();
        for (const k of docs.keys()) {
          if (!k.startsWith(prefix)) continue;
          const rest = k.slice(prefix.length);
          const idx = rest.indexOf("/");
          if (idx > 0) names.add(rest.slice(0, idx));
        }
        return Array.from(names).map((n) => makeColRef(`${path}/${n}`));
      },
      get: async () => {
        const raw = docs.get(path);
        return { id: path.split("/").pop()!, ref: makeDocRef(path), exists: raw !== undefined, data: () => (raw ? cloneVal(raw) : undefined) };
      },
      set: async (data: Record<string, unknown>, opts?: { merge?: boolean }) => {
        const ex = docs.get(path);
        docs.set(path, opts?.merge && ex ? { ...cloneVal(ex), ...cloneVal(data) } : cloneVal(data));
      },
      update: async (patch: Record<string, unknown>) => {
        const ex = docs.get(path);
        if (!ex) throw new Error(`NOT_FOUND: ${path}`);
        docs.set(path, applyPatch(ex, patch));
      },
      delete: async () => {
        docs.delete(path);
      }
    });
    const makeQuery = (colPath: string, filters: Array<{ f: string; op: string; v: unknown }> = [], lim?: number) => ({
      where: (f: string, op: string, v: unknown) => makeQuery(colPath, [...filters, { f, op, v }], lim),
      limit: (n: number) => makeQuery(colPath, filters, n),
      get: async () => {
        const prefix = `${colPath}/`;
        const matched = [];
        for (const [p, data] of docs.entries()) {
          if (!p.startsWith(prefix)) continue;
          const rest = p.slice(prefix.length);
          if (rest.includes("/")) continue;
          const ok = filters.every(({ f, op, v }) => {
            const val = data[f];
            if (op === "==") return val === v;
            if (op === "<=") return typeof val === "number" && typeof v === "number" && val <= v;
            if (op === "array-contains") return Array.isArray(val) && val.includes(v);
            return false;
          });
          if (ok) {
            matched.push({ id: rest, ref: makeDocRef(p), exists: true, data: () => cloneVal(data) });
          }
        }
        const sliced = lim !== undefined ? matched.slice(0, lim) : matched;
        return { docs: sliced, empty: sliced.length === 0, size: sliced.length };
      }
    });
    const makeColRef = (colPath: string) => ({
      ...makeQuery(colPath),
      doc: (id: string) => makeDocRef(`${colPath}/${id}`)
    });
    const miniDb = {
      collection: (colPath: string) => makeColRef(colPath),
      doc: (p: string) => makeDocRef(p),
      batch: () => {
        const ops: Array<() => void> = [];
        return {
          delete: (ref: { path: string }) => ops.push(() => docs.delete(ref.path)),
          commit: async () => {
            for (const op of ops) op();
          }
        };
      },
      recursiveDelete: async (ref: { path: string }) => {
        docs.delete(ref.path);
        const prefix = `${ref.path}/`;
        for (const k of Array.from(docs.keys())) {
          if (k.startsWith(prefix)) docs.delete(k);
        }
      },
      runTransaction: async <T>(fn: (tx: unknown) => Promise<T>): Promise<T> => {
        const ops: Array<() => void> = [];
        const tx = {
          get: async (target: { get: () => Promise<unknown> }) => target.get(),
          set: (ref: { path: string }, data: Record<string, unknown>, opts?: { merge?: boolean }) =>
            ops.push(() => {
              const ex = docs.get(ref.path);
              docs.set(ref.path, opts?.merge && ex ? { ...cloneVal(ex), ...cloneVal(data) } : cloneVal(data));
            }),
          update: (ref: { path: string }, patch: Record<string, unknown>) =>
            ops.push(() => {
              const ex = docs.get(ref.path);
              if (!ex) throw new Error(`NOT_FOUND: ${ref.path}`);
              docs.set(ref.path, applyPatch(ex, patch));
            }),
          delete: (ref: { path: string }) => ops.push(() => docs.delete(ref.path))
        };
        const out = await fn(tx);
        for (const op of ops) op();
        return out;
      }
    } as unknown as admin.firestore.Firestore;

    const uid = "u_depart_admin";
    const ownerUid = "u_keep_owner";
    const famId = "fam_multi_cleanup";
    const nowMs = Date.parse("2026-11-28T13:00:00Z");

    await miniDb.collection("users").doc(uid).set({ id: uid, fullName: "Departing Admin" });
    await miniDb.collection("families").doc(famId).set({
      id: famId,
      createdBy: ownerUid,
      memberIds: [ownerUid, uid],
      memberRoles: { [ownerUid]: "owner", [uid]: "admin" },
      memberNames: { [ownerUid]: "Owner", [uid]: "Departing Admin" },
      pendingInvites: {
        "FAM-DEPART1": { inviteCode: "FAM-DEPART1", createdBy: uid, invitedByUserId: uid },
        "FAM-OWNERKEEP": { inviteCode: "FAM-OWNERKEEP", createdBy: ownerUid, invitedByUserId: ownerUid }
      }
    });
    await miniDb.collection("families").doc(famId).collection("availability").doc("av_depart").set({ ownerId: uid });
    await miniDb.collection("families").doc(famId).collection("availability").doc("av_owner").set({ ownerId: ownerUid });
    await miniDb.collection("family_invites").doc("FAM-DEPART1").set({
      inviteCode: "FAM-DEPART1",
      familyId: famId,
      createdBy: uid,
      invitedByUserId: uid
    });
    await miniDb.collection("family_invites").doc("FAM-TARGET-DEL").set({
      inviteCode: "FAM-TARGET-DEL",
      familyId: famId,
      createdBy: ownerUid,
      invitedByUserId: ownerUid,
      inviteeUid: uid
    });
    await miniDb.collection("family_invites").doc("FAM-OWNERKEEP").set({
      inviteCode: "FAM-OWNERKEEP",
      familyId: famId,
      createdBy: ownerUid,
      invitedByUserId: ownerUid
    });

    const delRes = await runAccountDeletion(miniDb, uid, { nowMs, requireAuthDeletion: false });
    assert.equal(delRes.ok, true);
    assert.equal(delRes.verifiedClean, true);

    const famAfter = (await miniDb.collection("families").doc(famId).get()).data()!;
    assert.deepEqual(famAfter.memberIds, [ownerUid]);
    assert.equal((famAfter.memberRoles as Record<string, unknown>)[uid], undefined);
    assert.equal((famAfter.pendingInvites as Record<string, unknown>)["FAM-DEPART1"], undefined);
    assert.ok((famAfter.pendingInvites as Record<string, unknown>)["FAM-OWNERKEEP"]);
    assert.equal((await miniDb.collection("families").doc(famId).collection("availability").doc("av_depart").get()).exists, false);
    assert.equal((await miniDb.collection("families").doc(famId).collection("availability").doc("av_owner").get()).exists, true);
    assert.equal((await miniDb.collection("family_invites").doc("FAM-DEPART1").get()).exists, false);
    assert.equal((await miniDb.collection("family_invites").doc("FAM-TARGET-DEL").get()).exists, false);
    assert.equal((await miniDb.collection("family_invites").doc("FAM-OWNERKEEP").get()).exists, true);

    // verifySharedReferencesClean detects any leftover pendingInvites or family_invites for departing user
    const targets = [{ familyId: famId, action: "remove_member" as const }];
    assert.equal(await verifySharedReferencesClean(miniDb, uid, targets), true);
    await miniDb.collection("families").doc(famId).update({
      "pendingInvites.FAM-STRAGGLER": { inviteCode: "FAM-STRAGGLER", createdBy: uid }
    });
    assert.equal(await verifySharedReferencesClean(miniDb, uid, targets), false);
    await miniDb.collection("families").doc(famId).update({
      "pendingInvites.FAM-STRAGGLER": admin.firestore.FieldValue.delete()
    });
    assert.equal(await verifySharedReferencesClean(miniDb, uid, targets), true);
  });
});
