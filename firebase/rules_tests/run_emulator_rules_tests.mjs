import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';

const PROJECT_ID = 'demo-life-os';
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8188';
const BASE_URL = `http://${EMULATOR_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const COMMIT_URL = `${BASE_URL}:commit`;

function sha256Hex(input) {
  return crypto.createHash('sha256').update(input, 'utf8').digest('hex');
}

function makeEmulatorJwt(authSpec) {
  const uid = typeof authSpec === 'string' ? authSpec : authSpec.uid;
  const claims = typeof authSpec === 'object' && authSpec !== null ? authSpec.claims ?? {} : {};
  const header = Buffer.from(JSON.stringify({ alg: 'none', typ: 'JWT' })).toString('base64url');
  const payload = Buffer.from(
    JSON.stringify({
      iss: `https://securetoken.google.com/${PROJECT_ID}`,
      aud: PROJECT_ID,
      user_id: uid,
      sub: uid,
      ...claims,
      iat: Math.floor(Date.now() / 1000) - 60,
      exp: Math.floor(Date.now() / 1000) + 3600,
    }),
  ).toString('base64url');
  return `${header}.${payload}.`;
}

function toFirestoreValue(v) {
  if (v === null || v === undefined) return { nullValue: null };
  if (v instanceof Date) return { timestampValue: v.toISOString() };
  if (typeof v === 'string') return { stringValue: v };
  if (typeof v === 'number') {
    return Number.isInteger(v) ? { integerValue: String(v) } : { doubleValue: v };
  }
  if (typeof v === 'boolean') return { booleanValue: v };
  if (Array.isArray(v)) {
    return { arrayValue: { values: v.map((item) => toFirestoreValue(item)) } };
  }
  if (typeof v === 'object') {
    return { mapValue: { fields: toFirestoreFields(v) } };
  }
  return { stringValue: String(v) };
}

function toFirestoreFields(obj) {
  const fields = {};
  for (const [k, v] of Object.entries(obj)) {
    fields[k] = toFirestoreValue(v);
  }
  return fields;
}

async function firestoreRequest(method, docPath, { uid = null, data = null } = {}) {
  const headers = { 'Content-Type': 'application/json' };
  if (uid) headers.Authorization = `Bearer ${makeEmulatorJwt(uid)}`;
  const url = `${BASE_URL}/${docPath}`;
  const res = await fetch(url, {
    method,
    headers,
    body: data ? JSON.stringify({ fields: toFirestoreFields(data) }) : undefined,
  });
  return res.status;
}

async function firestoreAdminRequest(method, docPath, { data = null } = {}) {
  const headers = {
    'Content-Type': 'application/json',
    Authorization: 'Bearer owner',
  };
  const url = `${BASE_URL}/${docPath}`;
  const res = await fetch(url, {
    method,
    headers,
    body: data ? JSON.stringify({ fields: toFirestoreFields(data) }) : undefined,
  });
  return res.status;
}

async function firestoreCommitBatch(uid, writes) {
  const res = await firestoreCommitBatchResponse(uid, writes);
  return res.status;
}

async function firestoreCommitBatchResponse(uid, writes, transaction = null) {
  const headers = { 'Content-Type': 'application/json' };
  if (uid) headers.Authorization = `Bearer ${makeEmulatorJwt(uid)}`;
  const formattedWrites = writes.map((w) => {
    const docName = `projects/${PROJECT_ID}/databases/(default)/documents/${w.path}`;
    if (w.delete === true) {
      const delObj = { delete: docName };
      if (w.exists !== undefined) {
        delObj.currentDocument = { exists: w.exists };
      } else if (w.updateTime) {
        delObj.currentDocument = { updateTime: w.updateTime };
      }
      return delObj;
    }
    const writeObj = {
      update: {
        name: docName,
        fields: toFirestoreFields(w.data),
      },
    };
    if (Array.isArray(w.updateMask) && w.updateMask.length > 0) {
      writeObj.updateMask = { fieldPaths: w.updateMask };
    }
    if (w.exists !== undefined) {
      writeObj.currentDocument = { exists: w.exists };
    } else if (w.updateTime) {
      writeObj.currentDocument = { updateTime: w.updateTime };
    }
    return writeObj;
  });
  const payload = { writes: formattedWrites };
  if (transaction) payload.transaction = transaction;
  const res = await fetch(COMMIT_URL, {
    method: 'POST',
    headers,
    body: JSON.stringify(payload),
  });
  return res;
}

async function firestoreGetDoc(uid, docPath, transaction = null) {
  const headers = {};
  if (uid) headers.Authorization = `Bearer ${makeEmulatorJwt(uid)}`;
  const qs = transaction ? `?transaction=${encodeURIComponent(transaction)}` : '';
  const res = await fetch(`${BASE_URL}/${docPath}${qs}`, { method: 'GET', headers });
  const body = res.ok ? await res.json() : null;
  return { status: res.status, doc: body };
}

async function firestoreBeginTransaction(uid) {
  const headers = { 'Content-Type': 'application/json' };
  if (uid) headers.Authorization = `Bearer ${makeEmulatorJwt(uid)}`;
  const res = await fetch(`${BASE_URL}:beginTransaction`, {
    method: 'POST',
    headers,
    body: JSON.stringify({ options: { readWrite: {} } }),
  });
  if (!res.ok) throw new Error(`beginTransaction failed: ${res.status}`);
  const json = await res.json();
  return json.transaction;
}

describe('Real Firebase Firestore Emulator — Full firestore.rules Verification', () => {
  it('1. Denies unauthenticated access across personal and family collections', async () => {
    assert.equal(await firestoreRequest('GET', 'users/user_a'), 403);
    assert.equal(await firestoreRequest('GET', 'families/fam_1'), 403);
    assert.equal(await firestoreRequest('GET', 'family_invites'), 403);
  });

  it('2. Allows owner access, blocks cross-user & family-owner snooping on private_events/wallets, and blocks tx delete', async () => {
    assert.equal(
      await firestoreRequest('PATCH', 'users/member_a', {
        uid: 'member_a',
        data: { id: 'member_a', email: 'a@lifeos.vn', fullName: 'Minh' },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', 'users/member_a/private_events/ev_1', {
        uid: 'member_a',
        data: { id: 'ev_1', ownerId: 'member_a', title: 'Khám riêng tư' },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', 'users/member_a/transactions/tx_1', {
        uid: 'member_a',
        data: {
          id: 'tx_1',
          ownerId: 'member_a',
          amountMinor: 85000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      200,
    );

    // Invalid amountMinor = 0 must be rejected (403)
    assert.equal(
      await firestoreRequest('PATCH', 'users/member_a/transactions/tx_zero', {
        uid: 'member_a',
        data: {
          id: 'tx_zero',
          ownerId: 'member_a',
          amountMinor: 0,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      403,
    );

    // Hard delete on transaction must be rejected (403)
    assert.equal(
      await firestoreRequest('DELETE', 'users/member_a/transactions/tx_1', { uid: 'member_a' }),
      403,
    );

    // Family owner creates shared household and invites member_a cleanly
    assert.equal(
      await firestoreRequest('PATCH', 'families/fam_shared', {
        uid: 'owner_b',
        data: {
          id: 'fam_shared',
          name: 'Gia đình B',
          createdBy: 'owner_b',
          memberIds: ['owner_b'],
          memberRoles: { owner_b: 'owner' },
        },
      }),
      200,
    );
    const privInv = `FAM-PRIV-${Date.now()}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${privInv}`, {
        uid: 'owner_b',
        data: {
          inviteCode: privInv,
          familyId: 'fam_shared',
          createdBy: 'owner_b',
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: new Date(Date.now() + 3600000),
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch('member_a', [
        {
          path: `family_invites/${privInv}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: 'member_a',
            consumedAt: new Date(),
            status: 'consumed',
            updatedAt: new Date(),
          },
        },
        {
          path: 'families/fam_shared',
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: ['owner_b', 'member_a'],
            memberRoles: { owner_b: 'owner', member_a: 'member' },
            lastJoinedInviteCode: privInv,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // Family owner_b STILL cannot read member_a's private_events!
    assert.equal(
      await firestoreRequest('GET', 'users/member_a/private_events/ev_1', { uid: 'owner_b' }),
      403,
    );
  });

  it('3. Enforces FIX-002/003 atomic non-member join, zero PII on family_invites, maxUses/expiry/revocation, RBAC & leave', async () => {
    const suffix = Date.now();
    const famId = `fam_${suffix}`;
    const futureDate = new Date(Date.now() + 24 * 3600 * 1000);

    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}`, {
        uid: 'owner_1',
        data: {
          id: famId,
          name: 'Tổ ấm 1',
          createdBy: 'owner_1',
          memberIds: ['owner_1'],
          memberRoles: { owner_1: 'owner' },
          memberNames: { owner_1: 'Chủ nhóm' },
        },
      }),
      200,
    );

    // FIX-003: Listing family_invites directory is forbidden even when signed in (403)!
    assert.equal(await firestoreRequest('GET', 'family_invites', { uid: 'user_2' }), 403);

    // FIX-003: Creating an invite that leaks raw `inviteeContact` on public `family_invites` -> DENIED (403)!
    const piiCode = `FAM-PII-${suffix}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${piiCode}`, {
        uid: 'owner_1',
        data: {
          inviteCode: piiCode,
          familyId: famId,
          createdBy: 'owner_1',
          inviteeContact: 'secret@lifeos.vn',
          maxUses: 1,
          usedCount: 0,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      403,
    );

    // Valid open one-time invite creation (no raw contact PII!) -> 200
    const invCode = `FAM-JOIN-${suffix}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${invCode}`, {
        uid: 'owner_1',
        data: {
          inviteCode: invCode,
          familyId: famId,
          createdBy: 'owner_1',
          inviteKind: 'oneTime',
          isTargeted: false,
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );

    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/funds/fund_1`, {
        uid: 'owner_1',
        data: {
          id: 'fund_1',
          ownerId: 'owner_1',
          familyId: famId,
          name: 'Quỹ Tết',
          balanceMinor: 0,
          targetAmountMinor: 1000000,
          createdAt: new Date(),
        },
      }),
      200,
    );

    // FIX-002: Non-member user_2 CANNOT read families/{famId} before joining (403)
    assert.equal(await firestoreRequest('GET', `families/${famId}`, { uid: 'user_2' }), 403);
    // FIX-002: Non-member user_2 CAN preview public family_invites/{invCode} (200)
    assert.equal(await firestoreRequest('GET', `family_invites/${invCode}`, { uid: 'user_2' }), 200);

    // Bypass attempt 1: Standalone family update WITHOUT consuming invite in same batch -> DENIED (403)!
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}`, {
        uid: 'user_2',
        data: {
          id: famId,
          name: 'Tổ ấm 1',
          createdBy: 'owner_1',
          memberIds: ['owner_1', 'user_2'],
          memberRoles: { owner_1: 'owner', user_2: 'member' },
          memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan' },
          lastJoinedInviteCode: invCode,
        },
      }),
      403,
    );

    // Bypass attempt 2: Atomic batch trying to self-escalate role to 'owner' -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch('user_2', [
        {
          path: `family_invites/${invCode}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: 'user_2',
            consumedAt: new Date(),
            status: 'consumed',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_2'],
            memberRoles: { owner_1: 'owner', user_2: 'owner' },
            memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan' },
            lastJoinedInviteCode: invCode,
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // Legitimate atomic batch join as 'member' -> SUCCEEDS (200)!
    assert.equal(
      await firestoreCommitBatch('user_2', [
        {
          path: `family_invites/${invCode}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: 'user_2',
            consumedAt: new Date(),
            status: 'consumed',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_2'],
            memberRoles: { owner_1: 'owner', user_2: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan' },
            lastJoinedInviteCode: invCode,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // Replay attempt on already-consumed one-time code (usedCount == maxUses == 1) -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch('user_replay', [
        {
          path: `family_invites/${invCode}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 2,
            consumedBy: 'user_replay',
            consumedAt: new Date(),
            status: 'consumed',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_2', 'user_replay'],
            memberRoles: { owner_1: 'owner', user_2: 'member', user_replay: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan', user_replay: 'Kẻ giả mạo' },
            lastJoinedInviteCode: invCode,
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // user_2 can now read shared fund and create positive-int split_bills & settlements
    assert.equal(
      await firestoreRequest('GET', `families/${famId}/funds/fund_1`, { uid: 'user_2' }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_1`, {
        uid: 'user_2',
        data: {
          id: 'bill_1',
          familyId: famId,
          title: 'Ăn tối & Nước giặt',
          paidByUserId: 'user_2',
          totalAmountMinor: 240000,
          sharesByUserId: { owner_1: 120000, user_2: 120000 },
          status: 'open',
        },
      }),
      200,
    );
    // AUD-002: Unilateral debtor settlement creation MUST fail (403); creditor confirmation succeeds (200)!
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/st_forged_debtor`, {
        uid: 'owner_1',
        data: {
          id: 'st_forged_debtor',
          familyId: famId,
          fromUserId: 'owner_1',
          toUserId: 'user_2',
          amountMinor: 120000,
          paymentCode: 'SEVQR LIFEOS SPLIT01',
        },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/st_1`, {
        uid: 'user_2',
        data: {
          id: 'st_1',
          familyId: famId,
          fromUserId: 'owner_1',
          toUserId: 'user_2',
          amountMinor: 120000,
          paymentCode: 'SEVQR LIFEOS SPLIT01',
        },
      }),
      200,
    );
    // Settlement records are immutable (DELETE must be rejected with 403!)
    assert.equal(
      await firestoreRequest('DELETE', `families/${famId}/settlements/st_1`, { uid: 'owner_1' }),
      403,
    );
    // Non-member outsider_9 is strictly denied reading split_bills (403!)
    assert.equal(
      await firestoreRequest('GET', `families/${famId}/split_bills/bill_1`, { uid: 'outsider_9' }),
      403,
    );

    // Reusable group invite (`maxUses: 2`): user_3 and user_4 join, user_5 is blocked!
    const invCodeGroup = `FAM-GRP-${suffix}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${invCodeGroup}`, {
        uid: 'owner_1',
        data: {
          inviteCode: invCodeGroup,
          familyId: famId,
          createdBy: 'owner_1',
          maxUses: 2,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );

    // Expired invite creation is rejected (403); revoked invite cannot be consumed (403)
    const invCodeExpired = `FAM-EXP-${suffix}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${invCodeExpired}`, {
        uid: 'owner_1',
        data: {
          inviteCode: invCodeExpired,
          familyId: famId,
          createdBy: 'owner_1',
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: new Date(Date.now() - 60 * 1000),
        },
      }),
      403,
    );
    const invCodeRevoked = `FAM-REV-${suffix}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${invCodeRevoked}`, {
        uid: 'owner_1',
        data: {
          inviteCode: invCodeRevoked,
          familyId: famId,
          createdBy: 'owner_1',
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${invCodeRevoked}`, {
        uid: 'owner_1',
        data: {
          inviteCode: invCodeRevoked,
          familyId: famId,
          createdBy: 'owner_1',
          maxUses: 1,
          usedCount: 0,
          revoked: true,
          status: 'revoked',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch('user_3', [
        {
          path: `family_invites/${invCodeRevoked}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: 'user_3',
            consumedAt: new Date(),
            status: 'consumed',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_2', 'user_3'],
            memberRoles: { owner_1: 'owner', user_2: 'member', user_3: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan', user_3: 'Hùng' },
            lastJoinedInviteCode: invCodeRevoked,
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // Existing plain member (user_2) AND manager (owner_1) cannot burn or tamper usedCount on an active invite -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch('user_2', [
        {
          path: `family_invites/${invCodeGroup}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: 'user_2',
            consumedAt: new Date(),
            status: 'active',
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch('owner_1', [
        {
          path: `family_invites/${invCodeGroup}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: 'owner_1',
            consumedAt: new Date(),
            status: 'active',
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // SEC-03: Join with valid invite code BUT tampering family name -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch('user_3', [
        {
          path: `family_invites/${invCodeGroup}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: 'user_3',
            consumedAt: new Date(),
            status: 'active',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['name', 'memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            name: 'TÊN BỊ GIẢ MẠO',
            memberIds: ['owner_1', 'user_2', 'user_3'],
            memberRoles: { owner_1: 'owner', user_2: 'member', user_3: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan', user_3: 'Hùng' },
            lastJoinedInviteCode: invCodeGroup,
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // Clean atomic join for user_3 (slot 1 of 2, status stays 'active') -> 200
    assert.equal(
      await firestoreCommitBatch('user_3', [
        {
          path: `family_invites/${invCodeGroup}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: 'user_3',
            consumedAt: new Date(),
            status: 'active',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_2', 'user_3'],
            memberRoles: { owner_1: 'owner', user_2: 'member', user_3: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan', user_3: 'Hùng' },
            lastJoinedInviteCode: invCodeGroup,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // Clean atomic join for user_4 (slot 2 of 2, status becomes 'consumed') -> 200
    assert.equal(
      await firestoreCommitBatch('user_4', [
        {
          path: `family_invites/${invCodeGroup}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 2,
            consumedBy: 'user_4',
            consumedAt: new Date(),
            status: 'consumed',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_2', 'user_3', 'user_4'],
            memberRoles: { owner_1: 'owner', user_2: 'member', user_3: 'member', user_4: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan', user_3: 'Hùng', user_4: 'Mai' },
            lastJoinedInviteCode: invCodeGroup,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // user_5 tries exceeding maxUses (3 > 2) -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch('user_5', [
        {
          path: `family_invites/${invCodeGroup}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 3,
            consumedBy: 'user_5',
            consumedAt: new Date(),
            status: 'consumed',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_2', 'user_3', 'user_4', 'user_5'],
            memberRoles: { owner_1: 'owner', user_2: 'member', user_3: 'member', user_4: 'member', user_5: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_2: 'Lan', user_3: 'Hùng', user_4: 'Mai', user_5: 'Nam' },
            lastJoinedInviteCode: invCodeGroup,
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // SEC-04: user_3 tries to forge settlement between owner_1 and user_2 -> DENIED (403)!
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/st_forged`, {
        uid: 'user_3',
        data: {
          id: 'st_forged',
          familyId: famId,
          fromUserId: 'owner_1',
          toUserId: 'user_2',
          amountMinor: 120000,
          paymentCode: 'FORGED',
        },
      }),
      403,
    );

    // Two-step settlement_requests: debtor user_2 creates 'pending', 3rd-party user_3 cannot confirm, creditor owner_1 confirms!
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlement_requests/req_1`, {
        uid: 'user_2',
        data: {
          id: 'req_1',
          familyId: famId,
          fromUserId: 'user_2',
          toUserId: 'owner_1',
          amountMinor: 50000,
          paymentCode: 'LIFEOS SPLIT01',
          status: 'pending',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlement_requests/req_1`, {
        uid: 'user_3',
        data: {
          id: 'req_1',
          familyId: famId,
          fromUserId: 'user_2',
          toUserId: 'owner_1',
          amountMinor: 50000,
          paymentCode: 'LIFEOS SPLIT01',
          status: 'confirmed',
          confirmedBy: 'user_3',
          confirmedAt: new Date(),
        },
      }),
      403,
    );
    assert.equal(
      await firestoreCommitBatch('owner_1', [
        {
          path: `families/${famId}/settlement_requests/req_1`,
          exists: true,
          updateMask: ['status', 'confirmedBy', 'confirmedAt', 'settlementId'],
          data: {
            status: 'confirmed',
            confirmedBy: 'owner_1',
            confirmedAt: new Date(),
            settlementId: 'stl_req_req_1',
          },
        },
        {
          path: `families/${famId}/settlements/stl_req_req_1`,
          exists: false,
          data: {
            id: 'stl_req_req_1',
            familyId: famId,
            fromUserId: 'user_2',
            toUserId: 'owner_1',
            amountMinor: 50000,
            paymentCode: 'LIFEOS SPLIT01',
            settlementRequestId: 'req_1',
          },
        },
      ]),
      200,
    );

    // SEC-02: Owner promotes user_3 to 'admin', then user_3 tries to self-escalate to 'owner' or demote owner_1 -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch('owner_1', [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberRoles', 'updatedAt'],
          data: {
            memberRoles: { owner_1: 'owner', user_2: 'member', user_3: 'admin', user_4: 'member' },
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );
    assert.equal(
      await firestoreCommitBatch('user_3', [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberRoles', 'updatedAt'],
          data: {
            memberRoles: { owner_1: 'member', user_2: 'member', user_3: 'owner', user_4: 'member' },
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // SEC-01: user_2 leaves family AND tries to tamper user_3's role -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch('user_2', [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_3', 'user_4'],
            memberRoles: { owner_1: 'owner', user_3: 'member', user_4: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_3: 'Hùng', user_4: 'Mai' },
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // Legitimate user_2 voluntary leave -> immediately denied reading shared fund (403)!
    assert.equal(
      await firestoreCommitBatch('user_2', [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'updatedAt'],
          data: {
            memberIds: ['owner_1', 'user_3', 'user_4'],
            memberRoles: { owner_1: 'owner', user_3: 'admin', user_4: 'member' },
            memberNames: { owner_1: 'Chủ nhóm', user_3: 'Hùng', user_4: 'Mai' },
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );
    assert.equal(
      await firestoreRequest('GET', `families/${famId}/funds/fund_1`, { uid: 'user_2' }),
      403,
    );
  });

  it('4. T20 & T23 — Isolates devices, bank_connections, financial_notifications & blocks client access to server-only collections', async () => {
    // Owner A registers own FCM device & privacy settings -> 200
    assert.equal(
      await firestoreRequest('PATCH', 'users/bank_user_a/devices/dev_pixel9', {
        uid: 'bank_user_a',
        data: {
          deviceId: 'dev_pixel9',
          ownerId: 'bank_user_a',
          fcmToken: 'tok_a_123',
          pushEnabled: true,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', 'users/bank_user_a/notification_preferences/settings', {
        uid: 'bank_user_a',
        data: {
          ownerId: 'bank_user_a',
          hideAmountOnLockscreen: true,
        },
      }),
      200,
    );

    // Client CANNOT forge a verified `sepay` + `connected` bank_connection directly -> 403!
    assert.equal(
      await firestoreRequest('PATCH', 'users/bank_user_a/bank_connections/forged_conn', {
        uid: 'bank_user_a',
        data: {
          ownerId: 'bank_user_a',
          provider: 'sepay',
          status: 'connected',
          bankCode: 'VCB',
        },
      }),
      403,
    );

    // User B CANNOT read or write User A's devices, preferences, bank_connections, or financial_notifications -> 403!
    assert.equal(
      await firestoreRequest('GET', 'users/bank_user_a/devices/dev_pixel9', { uid: 'bank_user_b' }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', 'users/bank_user_a/devices/dev_hijack', {
        uid: 'bank_user_b',
        data: { deviceId: 'dev_hijack', ownerId: 'bank_user_a', fcmToken: 'evil' },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('GET', 'users/bank_user_a/notification_preferences/settings', {
        uid: 'bank_user_b',
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('GET', 'users/bank_user_a/financial_notifications/n1', {
        uid: 'bank_user_b',
      }),
      403,
    );

    // Server-only collections are strictly inaccessible to ALL client users -> 403!
    assert.equal(
      await firestoreRequest('GET', 'server_bank_connections/conn_1', { uid: 'bank_user_a' }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', 'sepay_webhook_inbox/ev_1', {
        uid: 'bank_user_a',
        data: { state: 'PROCESSED' },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('GET', 'notification_outbox/out_1', { uid: 'bank_user_a' }),
      403,
    );
    assert.equal(
      await firestoreRequest('GET', 'bank_reconciliation_jobs/job_1', { uid: 'bank_user_a' }),
      403,
    );
    assert.equal(
      await firestoreRequest('GET', 'family_invite_rate_limits/bank_user_a', { uid: 'bank_user_a' }),
      403,
    );
  });

  it('5. Section 40 & FIX-007 — Requires ledger_audit on wallet balance mutations & locks verified transaction core fields', async () => {
    const uid = `ledger_u_${Date.now()}`;
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_main`, {
        uid,
        data: {
          id: 'w_main',
          ownerId: uid,
          name: 'VCB Chính',
          balanceMinor: 1000000,
        },
      }),
      200,
    );

    // Changing balanceMinor WITHOUT lastAuditId -> DENIED (403)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_main`, {
        uid,
        data: {
          id: 'w_main',
          ownerId: uid,
          name: 'VCB Chính',
          balanceMinor: 9999999,
          updatedAt: new Date(),
        },
      }),
      403,
    );

    // Changing balanceMinor WITH non-existent lastAuditId -> DENIED (403)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_main`, {
        uid,
        data: {
          id: 'w_main',
          ownerId: uid,
          name: 'VCB Chính',
          balanceMinor: 9999999,
          lastAuditId: 'aud_ghost',
          updatedAt: new Date(),
        },
      }),
      403,
    );

    // Changing balanceMinor WITH atomic ledger_audit + matching transaction in same batch -> SUCCEEDS (200)!
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_aud_1`,
          exists: false,
          data: {
            id: 'tx_aud_1',
            ownerId: uid,
            walletId: 'w_main',
            kind: 'income',
            direction: 'credit',
            amountMinor: 500000,
            currencyCode: 'VND',
            verification: 'userConfirmed',
            sourceKind: 'manual',
          },
        },
        {
          path: `users/${uid}/ledger_audits/aud_1`,
          exists: false,
          data: {
            id: 'aud_1',
            txId: 'tx_aud_1',
            ownerId: uid,
            walletId: 'w_main',
            previousBalanceMinor: 1000000,
            deltaMinor: 500000,
            newBalanceMinor: 1500000,
            createdAt: new Date(),
          },
        },
        {
          path: `users/${uid}/wallets/w_main`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: {
            balanceMinor: 1500000,
            lastAuditId: 'aud_1',
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // Updating wallet metadata WITHOUT changing balanceMinor -> SUCCEEDS (200)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_main`, {
        uid,
        data: {
          id: 'w_main',
          ownerId: uid,
          name: 'VCB Lương 2026',
          balanceMinor: 1500000,
          lastAuditId: 'aud_1',
          updatedAt: new Date(),
        },
      }),
      200,
    );

    // Verified bank transaction: client CANNOT create bankApi/bankWebhook directly (M7),
    // must be created by Admin SDK (Cloud Functions backend), and its core fields are strictly immutable!
    const verifiedTx = {
      id: 'tx_ver_1',
      ownerId: uid,
      walletId: 'w_main',
      categoryName: 'Lương & Thu nhập',
      kind: 'income',
      direction: 'credit',
      amountMinor: 500000,
      currencyCode: 'VND',
      verification: 'verified',
      verificationStatus: 'VERIFIED',
      sourceKind: 'bankApi',
      externalTransactionId: 'sepay_9988',
      referenceCode: 'FT20269988',
      observedBalanceMinor: 1500000,
      note: 'Nhận chuyển khoản',
    };
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_ver_1`, {
        uid,
        data: verifiedTx,
      }),
      403,
    );
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/transactions/tx_ver_1`, {
        data: verifiedTx,
      }),
      200,
    );

    // Tampering amountMinor, walletId, kind, verification, externalTransactionId, referenceCode, or observedBalanceMinor -> ALL DENIED (403)!
    for (const [field, badVal] of [
      ['amountMinor', 9000000],
      ['walletId', 'w_other'],
      ['kind', 'expense'],
      ['verification', 'userConfirmed'],
      ['externalTransactionId', 'forged_ext'],
      ['referenceCode', 'FORGED_REF'],
      ['observedBalanceMinor', 9999999],
    ]) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/transactions/tx_ver_1`, {
          uid,
          data: { ...verifiedTx, [field]: badVal },
        }),
        403,
        `Expected 403 when mutating verified field '${field}'`,
      );
    }

    // Mutating categoryName & note metadata on verified transaction -> SUCCEEDS (200)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_ver_1`, {
        uid,
        data: {
          ...verifiedTx,
          categoryName: 'Thưởng dự án',
          note: 'Đã phân loại lại',
          updatedAt: new Date(),
        },
      }),
      200,
    );

    // Client CANNOT mutate verificationStatus/reversedById on server-verified bankApi transaction -> DENIED (403)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_ver_1`, {
        uid,
        data: {
          ...verifiedTx,
          categoryName: 'Thưởng dự án',
          note: 'Đã phân loại lại',
          reversedById: 'rev_tx_ver_1',
          verificationStatus: 'REVERSED',
          updatedAt: new Date(),
        },
      }),
      403,
    );

    // Client CAN reverse a manual userConfirmed transaction -> SUCCEEDS (200)!
    const manualTxForRev = {
      id: 'tx_man_rev_1',
      ownerId: uid,
      walletId: 'w_main',
      kind: 'expense',
      direction: 'debit',
      amountMinor: 120000,
      currencyCode: 'VND',
      verification: 'userConfirmed',
      verificationStatus: 'USER_CONFIRMED',
      sourceKind: 'manual',
    };
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_man_rev_1`, {
        uid,
        data: manualTxForRev,
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_man_rev_1`, {
        uid,
        data: {
          ...manualTxForRev,
          reversedById: 'rev_tx_man_rev_1',
          verificationStatus: 'REVERSED',
          updatedAt: new Date(),
        },
      }),
      200,
    );
  });

  async function seedFamilyWithRoles(prefix) {
    const suffix = `${prefix}_${Date.now()}_${Math.floor(Math.random() * 10000)}`;
    const famId = `fam_${suffix}`;
    const ownerId = `owner_${suffix}`;
    const adminId = `admin_${suffix}`;
    const memberId = `member_${suffix}`;
    const outsiderId = `outsider_${suffix}`;
    const futureDate = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000);

    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}`, {
        uid: ownerId,
        data: {
          id: famId,
          name: 'Gia đình Kiểm thử P0',
          spaceType: 'family',
          createdBy: ownerId,
          memberIds: [ownerId],
          memberRoles: { [ownerId]: 'owner' },
          memberNames: { [ownerId]: 'Trưởng nhóm' },
        },
      }),
      200,
    );

    const invCode = `FAM-${suffix.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 12)}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${invCode}`, {
        uid: ownerId,
        data: {
          inviteCode: invCode,
          familyId: famId,
          createdBy: ownerId,
          maxUses: 5,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );

    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `family_invites/${invCode}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: adminId,
            consumedAt: new Date(),
            status: 'active',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: [ownerId, adminId],
            memberRoles: { [ownerId]: 'owner', [adminId]: 'member' },
            memberNames: { [ownerId]: 'Trưởng nhóm', [adminId]: 'Quản trị B' },
            lastJoinedInviteCode: invCode,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `family_invites/${invCode}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 2,
            consumedBy: memberId,
            consumedAt: new Date(),
            status: 'active',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: [ownerId, adminId, memberId],
            memberRoles: { [ownerId]: 'owner', [adminId]: 'member', [memberId]: 'member' },
            memberNames: { [ownerId]: 'Trưởng nhóm', [adminId]: 'Quản trị B', [memberId]: 'Thành viên C' },
            lastJoinedInviteCode: invCode,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // Promote adminId to 'admin'
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberRoles', 'updatedAt'],
          data: {
            memberRoles: { [ownerId]: 'owner', [adminId]: 'admin', [memberId]: 'member' },
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    return { famId, ownerId, adminId, memberId, outsiderId, invCode };
  }

  it('6. P0 Attack 1 (AUD-001) — Blocks non-zero fund creation, phantom fund balance tampering, and requires atomic fund_audits + contributions', async () => {
    const { famId, ownerId, memberId } = await seedFamilyWithRoles('p0_fund');

    // Attack 1a: Create fund with forged initial balance > 0 -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/funds/fund_bad`, {
        uid: ownerId,
        data: {
          id: 'fund_bad',
          ownerId,
          familyId: famId,
          name: 'Quỹ Ma',
          balanceMinor: 5000000,
          targetAmountMinor: 10000000,
        },
      }),
      403,
    );

    // Create valid zero-balance fund -> 200
    const createdAt = new Date();
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/funds/fund_good`, {
        uid: ownerId,
        data: {
          id: 'fund_good',
          ownerId,
          familyId: famId,
          name: 'Quỹ Sinh hoạt',
          balanceMinor: 0,
          targetAmountMinor: 5000000,
          createdAt,
        },
      }),
      200,
    );

    // Attack 1b: Direct PATCH increasing balanceMinor without contribution/fund_audits -> 403
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/funds/fund_good`,
          exists: true,
          updateMask: ['balanceMinor', 'updatedAt'],
          data: { balanceMinor: 9999999, updatedAt: new Date() },
        },
      ]),
      403,
    );

    // Attack 1c: Contribution + fund update with mismatched fund_audit delta -> 403
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/funds/fund_good/contributions/c_bad`,
          exists: false,
          data: { id: 'c_bad', fundId: 'fund_good', contributorId: memberId, amountMinor: 200000 },
        },
        {
          path: `families/${famId}/funds/fund_good/fund_audits/fa_bad`,
          exists: false,
          data: {
            id: 'fa_bad',
            fundId: 'fund_good',
            actorId: memberId,
            previousBalanceMinor: 0,
            deltaMinor: 900000,
            newBalanceMinor: 900000,
          },
        },
        {
          path: `families/${famId}/funds/fund_good`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'lastEventType', 'lastEventId'],
          data: {
            balanceMinor: 900000,
            lastAuditId: 'fa_bad',
            lastEventType: 'contribution',
            lastEventId: 'c_bad',
          },
        },
      ]),
      403,
    );

    // Legitimate atomic contribution batch -> 200
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/funds/fund_good/contributions/c_1`,
          exists: false,
          data: { id: 'c_1', fundId: 'fund_good', contributorId: memberId, amountMinor: 500000 },
        },
        {
          path: `families/${famId}/funds/fund_good/fund_audits/fa_1`,
          exists: false,
          data: {
            id: 'fa_1',
            fundId: 'fund_good',
            actorId: memberId,
            previousBalanceMinor: 0,
            deltaMinor: 500000,
            newBalanceMinor: 500000,
          },
        },
        {
          path: `families/${famId}/funds/fund_good`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'lastEventType', 'lastEventId', 'updatedAt'],
          data: {
            balanceMinor: 500000,
            lastAuditId: 'fa_1',
            lastEventType: 'contribution',
            lastEventId: 'c_1',
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );
  });

  it('7. P0 Attack 2 (AUD-001) — Enforces 9-state expense FSM, separation-of-duties (self-approval blocked), and immutable ledger deletes', async () => {
    const { famId, ownerId, adminId, memberId } = await seedFamilyWithRoles('p0_exp');
    const createdAt = new Date();
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/funds/f_exp`, {
        uid: ownerId,
        data: {
          id: 'f_exp',
          ownerId,
          familyId: famId,
          name: 'Quỹ Chi Tiêu',
          balanceMinor: 0,
          targetAmountMinor: 2000000,
          createdAt,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}/funds/f_exp/contributions/c_seed`,
          exists: false,
          data: { id: 'c_seed', fundId: 'f_exp', contributorId: ownerId, amountMinor: 1000000 },
        },
        {
          path: `families/${famId}/funds/f_exp/fund_audits/fa_seed`,
          exists: false,
          data: {
            id: 'fa_seed',
            fundId: 'f_exp',
            actorId: ownerId,
            previousBalanceMinor: 0,
            deltaMinor: 1000000,
            newBalanceMinor: 1000000,
          },
        },
        {
          path: `families/${famId}/funds/f_exp`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'lastEventType', 'lastEventId'],
          data: {
            balanceMinor: 1000000,
            lastAuditId: 'fa_seed',
            lastEventType: 'contribution',
            lastEventId: 'c_seed',
          },
        },
      ]),
      200,
    );

    // Owner creates a draft expense -> 200
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/funds/f_exp/expenses/exp_1`, {
        uid: ownerId,
        data: {
          id: 'exp_1',
          fundId: 'f_exp',
          requesterId: ownerId,
          title: 'Mua đồ dùng nháp',
          amountMinor: 200000,
          status: 'draft',
          createdAt,
        },
      }),
      200,
    );
    // Edit draft title/amount and submit -> 200
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}/funds/f_exp/expenses/exp_1`,
          exists: true,
          updateMask: ['title', 'amountMinor', 'status', 'updatedAt'],
          data: {
            title: 'Mua thực phẩm tuần',
            amountMinor: 300000,
            status: 'pending_approval',
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // Attack 2a: Self-approval by requester (even though owner!) in multi-member family -> 403
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}/funds/f_exp/expenses/exp_1`,
          exists: true,
          updateMask: ['status', 'decidedBy', 'updatedAt'],
          data: { status: 'approved', decidedBy: ownerId, updatedAt: new Date() },
        },
      ]),
      403,
    );

    // Attack 2b: Plain member trying to approve -> 403
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/funds/f_exp/expenses/exp_1`,
          exists: true,
          updateMask: ['status', 'decidedBy', 'updatedAt'],
          data: { status: 'approved', decidedBy: memberId, updatedAt: new Date() },
        },
      ]),
      403,
    );

    // Attack 2c: Tampering amountMinor once past draft -> 403
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}/funds/f_exp/expenses/exp_1`,
          exists: true,
          updateMask: ['status', 'decidedBy', 'amountMinor', 'updatedAt'],
          data: { status: 'approved', decidedBy: adminId, amountMinor: 900000, updatedAt: new Date() },
        },
      ]),
      403,
    );

    // Manager B (adminId != ownerId) approves -> 200
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}/funds/f_exp/expenses/exp_1`,
          exists: true,
          updateMask: ['status', 'decidedBy', 'updatedAt'],
          data: { status: 'approved', decidedBy: adminId, updatedAt: new Date() },
        },
      ]),
      200,
    );

    // Execute approved -> executed atomically with fund debit & fund_audits -> 200
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}/funds/f_exp/fund_audits/fa_exec_1`,
          exists: false,
          data: {
            id: 'fa_exec_1',
            fundId: 'f_exp',
            actorId: adminId,
            previousBalanceMinor: 1000000,
            deltaMinor: -300000,
            newBalanceMinor: 700000,
          },
        },
        {
          path: `families/${famId}/funds/f_exp/expenses/exp_1`,
          exists: true,
          updateMask: ['status', 'executedBy', 'updatedAt'],
          data: { status: 'executed', executedBy: adminId, updatedAt: new Date() },
        },
        {
          path: `families/${famId}/funds/f_exp`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'lastEventType', 'lastEventId'],
          data: {
            balanceMinor: 700000,
            lastAuditId: 'fa_exec_1',
            lastEventType: 'expense_executed',
            lastEventId: 'exp_1',
          },
        },
      ]),
      200,
    );

    // Regular member disputes executed expense -> 200
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/funds/f_exp/expenses/exp_1`,
          exists: true,
          updateMask: ['status', 'disputedBy', 'disputeReason', 'updatedAt'],
          data: {
            status: 'disputed',
            disputedBy: memberId,
            disputeReason: 'Hóa đơn thiếu mục',
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // Manager reverses disputed -> reversed atomically restoring balance -> 200
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}/funds/f_exp/fund_audits/fa_rev_1`,
          exists: false,
          data: {
            id: 'fa_rev_1',
            fundId: 'f_exp',
            actorId: adminId,
            previousBalanceMinor: 700000,
            deltaMinor: 300000,
            newBalanceMinor: 1000000,
          },
        },
        {
          path: `families/${famId}/funds/f_exp/expenses/exp_1`,
          exists: true,
          updateMask: ['status', 'updatedAt'],
          data: { status: 'reversed', updatedAt: new Date() },
        },
        {
          path: `families/${famId}/funds/f_exp`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'lastEventType', 'lastEventId'],
          data: {
            balanceMinor: 1000000,
            lastAuditId: 'fa_rev_1',
            lastEventType: 'expense_reversed',
            lastEventId: 'exp_1',
          },
        },
      ]),
      200,
    );

    // Delete on expenses/contributions/fund_audits strictly denied -> 403
    assert.equal(await firestoreRequest('DELETE', `families/${famId}/funds/f_exp/expenses/exp_1`, { uid: ownerId }), 403);
    assert.equal(await firestoreRequest('DELETE', `families/${famId}/funds/f_exp/contributions/c_seed`, { uid: ownerId }), 403);
    assert.equal(await firestoreRequest('DELETE', `families/${famId}/funds/f_exp/fund_audits/fa_seed`, { uid: ownerId }), 403);
  });

  it('8. P0 Attack 3 (AUD-002) — Blocks unilateral debtor settlements, bank_transfer forgery, non-creditor reversals & duplicate reversal replay', async () => {
    const { famId, ownerId, memberId } = await seedFamilyWithRoles('p0_stl');

    // Attack 3a: Unilateral bank_transfer forgery -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/st_bank_forge`, {
        uid: memberId,
        data: {
          id: 'st_bank_forge',
          familyId: famId,
          fromUserId: 'bank_transfer',
          toUserId: memberId,
          amountMinor: 500000,
          paymentCode: 'FAKE_BANK',
        },
      }),
      403,
    );

    // Attack 3b: Debtor creates direct settlement without creditor consent -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/st_debtor_self`, {
        uid: memberId,
        data: {
          id: 'st_debtor_self',
          familyId: famId,
          fromUserId: memberId,
          toUserId: ownerId,
          amountMinor: 200000,
          paymentCode: 'PAY_FAKE',
        },
      }),
      403,
    );

    // Creditor creates direct settlement -> 200
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/st_valid`, {
        uid: ownerId,
        data: {
          id: 'st_valid',
          familyId: famId,
          fromUserId: memberId,
          toUserId: ownerId,
          amountMinor: 200000,
          paymentCode: 'CASH_OK',
        },
      }),
      200,
    );

    // Attack 3c: Plain debtor tries to reverse settlement -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/rev_st_valid`, {
        uid: memberId,
        data: {
          id: 'rev_st_valid',
          familyId: famId,
          fromUserId: ownerId,
          toUserId: memberId,
          amountMinor: 200000,
          paymentCode: 'REV_CASH_OK',
          reversalOfId: 'st_valid',
        },
      }),
      403,
    );

    // Creditor creates deterministic single reversal -> 200
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/rev_st_valid`, {
        uid: ownerId,
        data: {
          id: 'rev_st_valid',
          familyId: famId,
          fromUserId: ownerId,
          toUserId: memberId,
          amountMinor: 200000,
          paymentCode: 'REV_CASH_OK',
          reversalOfId: 'st_valid',
        },
      }),
      200,
    );

    // Attack 3d: Reversing a reversal (double reversal chain) -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlements/rev_rev_st_valid`, {
        uid: ownerId,
        data: {
          id: 'rev_rev_st_valid',
          familyId: famId,
          fromUserId: memberId,
          toUserId: ownerId,
          amountMinor: 200000,
          paymentCode: 'REV_2',
          reversalOfId: 'rev_st_valid',
        },
      }),
      403,
    );
  });

  it('9. P0 Attack 4 (AUD-003) — Enforces member shares on split_bills & blocks deleting settled or locked bills', async () => {
    const { famId, ownerId, memberId, outsiderId } = await seedFamilyWithRoles('p0_bill');

    // Attack 4a: Non-member participant in sharesByUserId -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_bad_member`, {
        uid: ownerId,
        data: {
          id: 'bill_bad_member',
          familyId: famId,
          title: 'Tiền rác',
          paidByUserId: ownerId,
          totalAmountMinor: 100000,
          sharesByUserId: { [ownerId]: 50000, [outsiderId]: 50000 },
          status: 'open',
        },
      }),
      403,
    );

    // Attack 4b: Create already settled bill -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_settled_create`, {
        uid: ownerId,
        data: {
          id: 'bill_settled_create',
          familyId: famId,
          title: 'Hóa đơn đóng sẵn',
          paidByUserId: ownerId,
          totalAmountMinor: 100000,
          sharesByUserId: { [ownerId]: 50000, [memberId]: 50000 },
          status: 'settled',
        },
      }),
      403,
    );

    // Valid open bill -> update to settled -> DELETE must be DENIED (403) even for owner!
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_lock`, {
        uid: ownerId,
        data: {
          id: 'bill_lock',
          familyId: famId,
          title: 'Tiền điện',
          paidByUserId: ownerId,
          totalAmountMinor: 300000,
          sharesByUserId: { [ownerId]: 150000, [memberId]: 150000 },
          status: 'open',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}/split_bills/bill_lock`,
          exists: true,
          updateMask: ['status'],
          data: { status: 'settled' },
        },
      ]),
      200,
    );
    assert.equal(
      await firestoreRequest('DELETE', `families/${famId}/split_bills/bill_lock`, { uid: ownerId }),
      403,
    );
  });

  it('10. P0 Attack 5 & 6 (AUD-004, AUD-005) — Blocks availability/doc hijacks, pre-seeded ghosts, and banned member rejoin', async () => {
    const { famId, ownerId, adminId, memberId, invCode } = await seedFamilyWithRoles('p0_rbac');

    // Attack 5a: memberId creates availability, adminId CANNOT hijack/update it -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/availability/slot_c`, {
        uid: memberId,
        data: { id: 'slot_c', ownerId: memberId, label: 'Rảnh tối' },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}/availability/slot_c`,
          exists: true,
          updateMask: ['label'],
          data: { label: 'Bị sửa trộm' },
        },
      ]),
      403,
    );

    // Attack 5b: memberId uploads doc, another non-manager member CANNOT overwrite or forge uploadedBy
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/documents/doc_1`, {
        uid: adminId,
        data: { id: 'doc_1', familyId: famId, uploadedBy: adminId, title: 'Giấy tờ xe' },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/documents/doc_1`,
          exists: true,
          updateMask: ['title'],
          data: { title: 'Sửa trái phép' },
        },
      ]),
      403,
    );

    // Attack 6a: Pre-seeded ghost members on create -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/fam_ghost_${Date.now()}`, {
        uid: ownerId,
        data: {
          id: 'fam_ghost',
          name: 'Nhóm Ma',
          createdBy: ownerId,
          memberIds: [ownerId, 'ghost_uid'],
          memberRoles: { [ownerId]: 'owner', ghost_uid: 'admin' },
        },
      }),
      403,
    );

    // Attack 6b: Owner removes & bans memberId -> memberId CANNOT rejoin even with active invCode -> 403
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'bannedUserIds', 'lastRemovedMemberId'],
          data: {
            memberIds: [ownerId, adminId],
            memberRoles: { [ownerId]: 'owner', [adminId]: 'admin' },
            memberNames: { [ownerId]: 'Trưởng nhóm', [adminId]: 'Quản trị B' },
            bannedUserIds: [memberId],
            lastRemovedMemberId: memberId,
          },
        },
      ]),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `family_invites/${invCode}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 3,
            consumedBy: memberId,
            consumedAt: new Date(),
            status: 'active',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: [ownerId, adminId, memberId],
            memberRoles: { [ownerId]: 'owner', [adminId]: 'admin', [memberId]: 'member' },
            memberNames: { [ownerId]: 'Trưởng nhóm', [adminId]: 'Quản trị B', [memberId]: 'Quay lại' },
            lastJoinedInviteCode: invCode,
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );
  });

  it('11. P0 Attack 7 & 8 (AUD-010, AUD-021, SEC-05, SEC-06) — Blocks wallet audit replay/math skew, extended verified tx lock, and client deletionInProgress writes', async () => {
    const uid = `u_p0_ledger_${Date.now()}`;
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}`, {
        uid,
        data: { id: uid, fullName: 'Minh' },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_1`, {
        uid,
        data: { id: 'w_1', ownerId: uid, name: 'Ví Chính', balanceMinor: 1000000 },
      }),
      200,
    );

    // Valid audit_1 with matching transaction -> 200
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_aud_1`,
          exists: false,
          data: {
            id: 'tx_aud_1',
            ownerId: uid,
            walletId: 'w_1',
            kind: 'expense',
            direction: 'debit',
            amountMinor: 200000,
            currencyCode: 'VND',
            verification: 'userConfirmed',
            sourceKind: 'manual',
          },
        },
        {
          path: `users/${uid}/ledger_audits/aud_1`,
          exists: false,
          data: {
            id: 'aud_1',
            txId: 'tx_aud_1',
            ownerId: uid,
            walletId: 'w_1',
            previousBalanceMinor: 1000000,
            deltaMinor: -200000,
            newBalanceMinor: 800000,
          },
        },
        {
          path: `users/${uid}/wallets/w_1`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 800000, lastAuditId: 'aud_1', updatedAt: new Date() },
        },
      ]),
      200,
    );

    // Attack 7a: Wallet update reusing existing lastAuditId (`aud_1`) -> 403
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/wallets/w_1`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 9999999, lastAuditId: 'aud_1', updatedAt: new Date() },
        },
      ]),
      403,
    );

    // Attack 7b: Wallet update with inconsistent audit math -> 403
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_bad_math`,
          exists: false,
          data: {
            id: 'tx_bad_math',
            ownerId: uid,
            walletId: 'w_1',
            kind: 'income',
            direction: 'credit',
            amountMinor: 100000,
            currencyCode: 'VND',
            verification: 'userConfirmed',
            sourceKind: 'manual',
          },
        },
        {
          path: `users/${uid}/ledger_audits/aud_bad_math`,
          exists: false,
          data: {
            id: 'aud_bad_math',
            txId: 'tx_bad_math',
            ownerId: uid,
            walletId: 'w_1',
            previousBalanceMinor: 800000,
            deltaMinor: 100000,
            newBalanceMinor: 5000000,
          },
        },
        {
          path: `users/${uid}/wallets/w_1`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 5000000, lastAuditId: 'aud_bad_math', updatedAt: new Date() },
        },
      ]),
      403,
    );

    // Attack 7c: Verified tx extended immutable fields (occurredAt, balanceAfterMinor, monthKey)
    const txTime = new Date();
    const verTx = {
      id: 'tx_ext_lock',
      ownerId: uid,
      walletId: 'w_1',
      kind: 'expense',
      amountMinor: 200000,
      currencyCode: 'VND',
      verification: 'verified',
      verificationStatus: 'VERIFIED',
      sourceKind: 'bankApi',
      monthKey: '2026-11',
      occurredAt: txTime,
      balanceAfterMinor: 800000,
      isRefund: false,
    };
    // SEC-01: Client CANNOT create VERIFIED tx (403); Admin SDK seeds it (200)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_ext_lock`, { uid, data: verTx }),
      403,
    );
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/transactions/tx_ext_lock`, { data: verTx }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_ext_lock`,
          exists: true,
          updateMask: ['monthKey'],
          data: { monthKey: '2026-01' },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_ext_lock`,
          exists: true,
          updateMask: ['balanceAfterMinor'],
          data: { balanceAfterMinor: 9999999 },
        },
      ]),
      403,
    );

    // Attack 8 (AUD-021 & SEC-05): Client CANNOT set deletionInProgress: true/false, and ledger_audits remains append-only (DELETE 403)!
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}`,
          exists: true,
          updateMask: ['deletionInProgress'],
          data: { deletionInProgress: true },
        },
      ]),
      403,
    );
    assert.equal(await firestoreRequest('DELETE', `users/${uid}/ledger_audits/aud_1`, { uid }), 403);
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}`,
          exists: true,
          updateMask: ['deletionInProgress'],
          data: { deletionInProgress: false },
        },
      ]),
      403,
    );
  });

  it('12. P0 Attack 9, 10 & 11 (AUD-011, Cross-Collection & Concurrency) — Blocks ownerId mutation, assignee task escalation, verifies cross-wallet fund debit and concurrent optimistic lock', async () => {
    const { famId, ownerId, adminId, memberId } = await seedFamilyWithRoles('p0_conc');

    // Attack 9: Tasks assignee-only restricted fields & recurring task spawn
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/tasks/task_1`, {
        uid: ownerId,
        data: {
          id: 'task_1',
          familyId: famId,
          createdBy: ownerId,
          assigneeId: memberId,
          title: 'Đóng tiền nước',
          status: 'accepted',
        },
      }),
      200,
    );
    // Assignee cannot tamper task title -> 403
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/tasks/task_1`,
          exists: true,
          updateMask: ['status', 'title'],
          data: { status: 'done', title: 'Sửa tiêu đề' },
        },
      ]),
      403,
    );
    // Assignee completes task & spawns recurring occurrence with createdBy == memberId -> 200
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/tasks/task_1`,
          exists: true,
          updateMask: ['status', 'updatedAt'],
          data: { status: 'done', updatedAt: new Date() },
        },
        {
          path: `families/${famId}/tasks/task_2`,
          exists: false,
          data: {
            id: 'task_2',
            familyId: famId,
            createdBy: memberId,
            originalCreatorId: ownerId,
            assigneeId: memberId,
            title: 'Đóng tiền nước',
            status: 'accepted',
          },
        },
      ]),
      200,
    );

    // Owner cannot mutate ownerId on shared_events/vehicles/bills -> 403; vehicle owner can delete maintenances -> 200
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/shared_events/ev_1`, {
        uid: memberId,
        data: { id: 'ev_1', ownerId: memberId, title: 'Họp nhà' },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/shared_events/ev_1`,
          exists: true,
          updateMask: ['ownerId'],
          data: { ownerId: adminId },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/vehicles/veh_1`, {
        uid: memberId,
        data: { id: 'veh_1', ownerId: memberId, name: 'SH Mode' },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/vehicles/veh_1`,
          exists: true,
          updateMask: ['ownerId'],
          data: { ownerId: adminId },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/vehicles/veh_1/maintenances/m_1`, {
        uid: ownerId,
        data: { id: 'm_1', serviceTitle: 'Thay nhớt', costMinor: 150000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('DELETE', `families/${famId}/vehicles/veh_1/maintenances/m_1`, { uid: memberId }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/bills/bill_r1`, {
        uid: memberId,
        data: { id: 'bill_r1', ownerId: memberId, title: 'Internet' },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/bills/bill_r1`,
          exists: true,
          updateMask: ['ownerId'],
          data: { ownerId: adminId },
        },
      ]),
      403,
    );

    // Attack 10: Atomic wallet -> family fund contribution in a single batch!
    assert.equal(
      await firestoreRequest('PATCH', `users/${memberId}/wallets/w_src`, {
        uid: memberId,
        data: { id: 'w_src', ownerId: memberId, name: 'Ví C', balanceMinor: 1000000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/funds/f_shared`, {
        uid: ownerId,
        data: {
          id: 'f_shared',
          ownerId,
          familyId: famId,
          name: 'Quỹ Chung',
          balanceMinor: 0,
          targetAmountMinor: 5000000,
          createdAt: new Date(),
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `users/${memberId}/wallets/w_src`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 750000, lastAuditId: 'aud_wf_1', updatedAt: new Date() },
        },
        {
          path: `users/${memberId}/ledger_audits/aud_wf_1`,
          exists: false,
          data: {
            id: 'aud_wf_1',
            txId: 'tx_wf_1',
            ownerId: memberId,
            walletId: 'w_src',
            previousBalanceMinor: 1000000,
            deltaMinor: -250000,
            newBalanceMinor: 750000,
          },
        },
        {
          path: `users/${memberId}/transactions/tx_wf_1`,
          exists: false,
          data: {
            id: 'tx_wf_1',
            ownerId: memberId,
            walletId: 'w_src',
            amountMinor: 250000,
            currencyCode: 'VND',
            kind: 'expense',
            verification: 'userConfirmed',
            sourceKind: 'manual',
          },
        },
        {
          path: `families/${famId}/funds/f_shared/contributions/c_wf_1`,
          exists: false,
          data: { id: 'c_wf_1', fundId: 'f_shared', contributorId: memberId, amountMinor: 250000 },
        },
        {
          path: `families/${famId}/funds/f_shared/fund_audits/fa_wf_1`,
          exists: false,
          data: {
            id: 'fa_wf_1',
            fundId: 'f_shared',
            actorId: memberId,
            previousBalanceMinor: 0,
            deltaMinor: 250000,
            newBalanceMinor: 250000,
          },
        },
        {
          path: `families/${famId}/funds/f_shared`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'lastEventType', 'lastEventId'],
          data: {
            balanceMinor: 250000,
            lastAuditId: 'fa_wf_1',
            lastEventType: 'contribution',
            lastEventId: 'c_wf_1',
          },
        },
      ]),
      200,
    );

    // Attack 11: Concurrent optimistic transactions racing on same approved expense -> AT MOST ONE wins (no lost update / double debit)!
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/funds/f_shared/expenses/exp_race`, {
        uid: memberId,
        data: {
          id: 'exp_race',
          fundId: 'f_shared',
          requesterId: memberId,
          title: 'Chi đua tranh',
          amountMinor: 200000,
          status: 'approved',
        },
      }),
      403, // Also confirms cannot create already-approved expense!
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/funds/f_shared/expenses/exp_race`, {
        uid: memberId,
        data: {
          id: 'exp_race',
          fundId: 'f_shared',
          requesterId: memberId,
          title: 'Chi đua tranh',
          amountMinor: 200000,
          status: 'pending_approval',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}/funds/f_shared/expenses/exp_race`,
          exists: true,
          updateMask: ['status', 'decidedBy'],
          data: { status: 'approved', decidedBy: adminId },
        },
      ]),
      200,
    );

    const fundSnap = await firestoreGetDoc(ownerId, `families/${famId}/funds/f_shared`);
    assert.equal(fundSnap.status, 200);
    const snapUpdateTime = fundSnap.doc.updateTime;

    const raceWrites = (execUid, suffix) => [
      {
        path: `families/${famId}/funds/f_shared/fund_audits/fa_race_${suffix}`,
        exists: false,
        data: {
          id: `fa_race_${suffix}`,
          fundId: 'f_shared',
          actorId: execUid,
          previousBalanceMinor: 250000,
          deltaMinor: -200000,
          newBalanceMinor: 50000,
        },
      },
      {
        path: `families/${famId}/funds/f_shared/expenses/exp_race`,
        exists: true,
        updateMask: ['status', 'executedBy'],
        data: { status: 'executed', executedBy: execUid },
      },
      {
        path: `families/${famId}/funds/f_shared`,
        updateTime: snapUpdateTime,
        updateMask: ['balanceMinor', 'lastAuditId', 'lastEventType', 'lastEventId'],
        data: {
          balanceMinor: 50000,
          lastAuditId: `fa_race_${suffix}`,
          lastEventType: 'expense_executed',
          lastEventId: 'exp_race',
        },
      },
    ];

    const [r1, r2] = await Promise.all([
      firestoreCommitBatchResponse(ownerId, raceWrites(ownerId, 'a')),
      firestoreCommitBatchResponse(adminId, raceWrites(adminId, 'b')),
    ]);
    const okCount = [r1.status, r2.status].filter((s) => s === 200).length;
    assert.equal(okCount, 1, `Expected strictly 1 winner in concurrent debit race, got statuses [${r1.status}, ${r2.status}]`);
    const finalFund = await firestoreGetDoc(ownerId, `families/${famId}/funds/f_shared`);
    assert.equal(Number(finalFund.doc.fields.balanceMinor.integerValue), 50000);
  });

  it('13. Finding 2 — Enforces targeted invite recipient binding (inviteeUid, verified inviteeEmail, intendedRecipientHash) & atomic member/useCount updates', async () => {
    const suffix = `f2_${Date.now()}`;
    const famId = `fam_${suffix}`;
    const ownerId = `owner_${suffix}`;
    const futureDate = new Date(Date.now() + 24 * 3600 * 1000);

    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}`, {
        uid: ownerId,
        data: {
          id: famId,
          name: 'Nhóm Đích Danh',
          createdBy: ownerId,
          memberIds: [ownerId],
          memberRoles: { [ownerId]: 'owner' },
          memberNames: { [ownerId]: 'Minh' },
        },
      }),
      200,
    );

    // 13a. Targeted invite using intendedRecipientHash (zero raw PII) for email lan@lifeos.vn
    const hashCode = `FAM-HASH-${suffix}`;
    const lanHash = sha256Hex('lan@lifeos.vn');
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${hashCode}`, {
        uid: ownerId,
        data: {
          inviteCode: hashCode,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'targeted',
          isTargeted: true,
          intendedRecipientHash: lanHash,
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );

    // Helper for join batch (preserves prior memberNames so unchangedMapExceptSelfJoin holds)
    const knownMemberNames = { [ownerId]: 'Minh' };
    const joinWrites = (joinUid, joinName, code, prevMembers, nextUsed, nextStatus) => [
      {
        path: `family_invites/${code}`,
        exists: true,
        updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
        data: {
          usedCount: nextUsed,
          consumedBy: joinUid,
          consumedAt: new Date(),
          status: nextStatus,
          updatedAt: new Date(),
        },
      },
      {
        path: `families/${famId}`,
        exists: true,
        updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
        data: {
          memberIds: [...prevMembers, joinUid],
          memberRoles: Object.fromEntries([
            ...prevMembers.map((id) => [id, id === ownerId ? 'owner' : 'member']),
            [joinUid, 'member'],
          ]),
          memberNames: Object.fromEntries([
            ...prevMembers.map((id) => [id, knownMemberNames[id] ?? id]),
            [joinUid, joinName],
          ]),
          lastJoinedInviteCode: code,
          updatedAt: new Date(),
        },
      },
    ];

    // Unverified email with matching address MUST BE DENIED (403)
    assert.equal(
      await firestoreCommitBatch(
        { uid: `u_unver_${suffix}`, claims: { email: 'lan@lifeos.vn', email_verified: false } },
        joinWrites(`u_unver_${suffix}`, 'Lan Unverified', hashCode, [ownerId], 1, 'consumed'),
      ),
      403,
    );

    // Different user with verified wrong email MUST BE DENIED (403)
    assert.equal(
      await firestoreCommitBatch(
        { uid: `u_other_${suffix}`, claims: { email: 'intruder@lifeos.vn', email_verified: true } },
        joinWrites(`u_other_${suffix}`, 'Intruder', hashCode, [ownerId], 1, 'consumed'),
      ),
      403,
    );

    // Non-atomic: incrementing invite usedCount WITHOUT updating family memberIds MUST BE DENIED (403)
    const lanUid = `u_lan_${suffix}`;
    assert.equal(
      await firestoreCommitBatch(
        { uid: lanUid, claims: { email: 'Lan@LifeOS.vn', email_verified: true } },
        [joinWrites(lanUid, 'Lan', hashCode, [ownerId], 1, 'consumed')[0]],
      ),
      403,
    );

    // Non-atomic: updating family memberIds WITHOUT incrementing invite usedCount MUST BE DENIED (403)
    assert.equal(
      await firestoreCommitBatch(
        { uid: lanUid, claims: { email: 'Lan@LifeOS.vn', email_verified: true } },
        [joinWrites(lanUid, 'Lan', hashCode, [ownerId], 1, 'consumed')[1]],
      ),
      403,
    );

    // Verified matching email (case-insensitive) in atomic batch SUCCEEDS (200)
    assert.equal(
      await firestoreCommitBatch(
        { uid: lanUid, claims: { email: 'Lan@LifeOS.vn', email_verified: true } },
        joinWrites(lanUid, 'Lan', hashCode, [ownerId], 1, 'consumed'),
      ),
      200,
    );
    knownMemberNames[lanUid] = 'Lan';

    // 13b. Targeted invite with inviteeUid: only matching UID joins; matching email with different UID is denied
    const uidCode = `FAM-UID-${suffix}`;
    const targetUid = `u_uidtarget_${suffix}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${uidCode}`, {
        uid: ownerId,
        data: {
          inviteCode: uidCode,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'targeted',
          isTargeted: true,
          inviteeUid: targetUid,
          inviteeEmail: 'bob@lifeos.vn',
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(
        { uid: `u_wrong_uid_${suffix}`, claims: { email: 'bob@lifeos.vn', email_verified: true } },
        joinWrites(`u_wrong_uid_${suffix}`, 'Wrong UID', uidCode, [ownerId, lanUid], 1, 'consumed'),
      ),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(
        { uid: targetUid, claims: {} },
        joinWrites(targetUid, 'Bob', uidCode, [ownerId, lanUid], 1, 'consumed'),
      ),
      200,
    );
    knownMemberNames[targetUid] = 'Bob';

    // 13c. Targeted invite with inviteeEmail (no inviteeUid): requires email_verified == true and lowercased match
    const emailCode = `FAM-MAIL-${suffix}`;
    const mailUid = `u_mail_${suffix}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${emailCode}`, {
        uid: ownerId,
        data: {
          inviteCode: emailCode,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'targeted',
          isTargeted: true,
          inviteeEmail: 'Mai.Nguyen@LifeOS.vn',
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(
        { uid: mailUid, claims: { email: 'mai.nguyen@lifeos.vn', email_verified: false } },
        joinWrites(mailUid, 'Mai', emailCode, [ownerId, lanUid, targetUid], 1, 'consumed'),
      ),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(
        { uid: mailUid, claims: { email: 'mai.nguyen@lifeos.vn', email_verified: true } },
        joinWrites(mailUid, 'Mai', emailCode, [ownerId, lanUid, targetUid], 1, 'consumed'),
      ),
      200,
    );
    knownMemberNames[mailUid] = 'Mai';

    // 13d. Open invite still works without email verification
    const openCode = `FAM-OPEN-${suffix}`;
    const openUid = `u_open_${suffix}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${openCode}`, {
        uid: ownerId,
        data: {
          inviteCode: openCode,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'oneTime',
          isTargeted: false,
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(
        openUid,
        joinWrites(openUid, 'Open Joiner', openCode, [ownerId, lanUid, targetUid, mailUid], 1, 'consumed'),
      ),
      200,
    );
  });

  it('14. Finding 7 — Enforces split_bills shares integer >= 0, sum == totalAmountMinor & max 20 participants on create AND update', async () => {
    const { famId, ownerId, adminId, memberId } = await seedFamilyWithRoles('f7_split');

    // Valid 100,000 VND split among 3 to the last dong (33,334 + 33,333 + 33,333 = 100,000) -> 200
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_100k`, {
        uid: ownerId,
        data: {
          id: 'bill_100k',
          familyId: famId,
          title: 'Cà phê 3 người',
          paidByUserId: ownerId,
          totalAmountMinor: 100000,
          sharesByUserId: { [ownerId]: 33334, [adminId]: 33333, [memberId]: 33333 },
          status: 'open',
        },
      }),
      200,
    );

    // Mismatched sum on create (33,333 * 3 = 99,999 != 100,000) -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_bad_sum`, {
        uid: ownerId,
        data: {
          id: 'bill_bad_sum',
          familyId: famId,
          title: 'Lệch 1 đồng',
          paidByUserId: ownerId,
          totalAmountMinor: 100000,
          sharesByUserId: { [ownerId]: 33333, [adminId]: 33333, [memberId]: 33333 },
          status: 'open',
        },
      }),
      403,
    );

    // Negative share on create -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_neg`, {
        uid: ownerId,
        data: {
          id: 'bill_neg',
          familyId: famId,
          title: 'Phần âm',
          paidByUserId: ownerId,
          totalAmountMinor: 100000,
          sharesByUserId: { [ownerId]: 120000, [memberId]: -20000 },
          status: 'open',
        },
      }),
      403,
    );

    // Non-integer float share on create -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_float`, {
        uid: ownerId,
        data: {
          id: 'bill_float',
          familyId: famId,
          title: 'Phần số lẻ thập phân',
          paidByUserId: ownerId,
          totalAmountMinor: 100000,
          sharesByUserId: { [ownerId]: 50000.5, [memberId]: 49999.5 },
          status: 'open',
        },
      }),
      403,
    );

    // Mismatched sum on update (changing totalAmountMinor without adjusting shares) -> DENIED (403)
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}/split_bills/bill_100k`,
          exists: true,
          updateMask: ['totalAmountMinor'],
          data: { totalAmountMinor: 150000 },
        },
      ]),
      403,
    );

    // Valid update adjusting both totalAmountMinor and sharesByUserId so sum matches -> 200
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}/split_bills/bill_100k`,
          exists: true,
          updateMask: ['totalAmountMinor', 'sharesByUserId'],
          data: {
            totalAmountMinor: 150000,
            sharesByUserId: { [ownerId]: 50000, [adminId]: 50000, [memberId]: 50000 },
          },
        },
      ]),
      200,
    );

    // Exceeding max 20 participants -> DENIED (403)
    const fam21Id = `fam_21_${Date.now()}`;
    const m21 = Array.from({ length: 21 }, (_, i) => `m21_${i}`);
    assert.equal(
      await firestoreRequest('PATCH', `families/${fam21Id}`, {
        uid: m21[0],
        data: {
          id: fam21Id,
          name: 'Nhóm 21 người',
          createdBy: m21[0],
          memberIds: [m21[0]],
          memberRoles: { [m21[0]]: 'owner' },
        },
      }),
      200,
    );
    const inv21 = `FAM-21-${Date.now()}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${inv21}`, {
        uid: m21[0],
        data: {
          inviteCode: inv21,
          familyId: fam21Id,
          createdBy: m21[0],
          maxUses: 25,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: new Date(Date.now() + 86400000),
        },
      }),
      200,
    );
    const curMembers = [m21[0]];
    const curRoles = { [m21[0]]: 'owner' };
    for (let i = 1; i < 21; i++) {
      curMembers.push(m21[i]);
      curRoles[m21[i]] = 'member';
      assert.equal(
        await firestoreCommitBatch(m21[i], [
          {
            path: `family_invites/${inv21}`,
            exists: true,
            updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
            data: {
              usedCount: i,
              consumedBy: m21[i],
              consumedAt: new Date(),
              status: 'active',
              updatedAt: new Date(),
            },
          },
          {
            path: `families/${fam21Id}`,
            exists: true,
            updateMask: ['memberIds', 'memberRoles', 'lastJoinedInviteCode', 'updatedAt'],
            data: {
              memberIds: [...curMembers],
              memberRoles: { ...curRoles },
              lastJoinedInviteCode: inv21,
              updatedAt: new Date(),
            },
          },
        ]),
        200,
      );
    }
    const shares21 = Object.fromEntries(m21.map((id) => [id, 10000]));
    assert.equal(
      await firestoreRequest('PATCH', `families/${fam21Id}/split_bills/bill_21`, {
        uid: m21[0],
        data: {
          id: 'bill_21',
          familyId: fam21Id,
          title: 'Quá 20 người',
          paidByUserId: m21[0],
          totalAmountMinor: 210000,
          sharesByUserId: shares21,
          status: 'open',
        },
      }),
      403,
    );
    // 20 participants exact sum -> 200
    const shares20 = Object.fromEntries(m21.slice(0, 20).map((id) => [id, 10000]));
    assert.equal(
      await firestoreRequest('PATCH', `families/${fam21Id}/split_bills/bill_20`, {
        uid: m21[0],
        data: {
          id: 'bill_20',
          familyId: fam21Id,
          title: 'Đúng 20 người',
          paidByUserId: m21[0],
          totalAmountMinor: 200000,
          sharesByUserId: shares20,
          status: 'open',
        },
      }),
      200,
    );
  });

  it('15. M7 — Blocks client-forged verifiedByBank / bankWebhook / bankApi on create & escalation on update while permitting metadata edits', async () => {
    const uid = `m7_user_${Date.now()}`;
    const otherUid = `m7_other_${Date.now()}`;

    // Client create with verification: 'verifiedByBank' -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_forged_vbb`, {
        uid,
        data: {
          id: 'tx_forged_vbb',
          ownerId: uid,
          walletId: 'w_1',
          kind: 'income',
          direction: 'credit',
          amountMinor: 1000000,
          currencyCode: 'VND',
          verification: 'verifiedByBank',
          sourceKind: 'manual',
        },
      }),
      403,
    );

    // Client create with sourceKind: 'bankWebhook' or 'bankApi' -> DENIED (403)
    for (const sk of ['bankWebhook', 'bankApi']) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/transactions/tx_forged_${sk}`, {
          uid,
          data: {
            id: `tx_forged_${sk}`,
            ownerId: uid,
            walletId: 'w_1',
            kind: 'income',
            direction: 'credit',
            amountMinor: 500000,
            currencyCode: 'VND',
            verification: 'provisional',
            sourceKind: sk,
          },
        }),
        403,
        `Expected 403 when creating client tx with sourceKind='${sk}'`,
      );
    }

    // Valid client manual transaction -> 200
    const manualTx = {
      id: 'tx_manual_m7',
      ownerId: uid,
      walletId: 'w_1',
      kind: 'expense',
      direction: 'debit',
      amountMinor: 150000,
      currencyCode: 'VND',
      currency: 'VND',
      verification: 'userConfirmed',
      verificationStatus: 'USER_CONFIRMED',
      sourceKind: 'manual',
      categoryName: 'Ăn uống',
      note: 'Cơm trưa',
    };
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_manual_m7`, {
        uid,
        data: manualTx,
      }),
      200,
    );

    // Client update escalating manual tx to verification='verifiedByBank' -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_manual_m7`, {
        uid,
        data: { ...manualTx, verification: 'verifiedByBank' },
      }),
      403,
    );

    // Client update escalating sourceKind to 'bankWebhook' or 'bankApi' -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_manual_m7`, {
        uid,
        data: { ...manualTx, sourceKind: 'bankWebhook' },
      }),
      403,
    );

    // Admin SDK seeds a genuine `verifiedByBank` + `bankWebhook` transaction -> 200
    const adminBankTx = {
      id: 'tx_admin_vbb',
      ownerId: uid,
      walletId: 'w_bank_1',
      kind: 'income',
      direction: 'credit',
      amountMinor: 2500000,
      currencyCode: 'VND',
      currency: 'VND',
      verification: 'verifiedByBank',
      verificationStatus: 'VERIFIED',
      sourceKind: 'bankWebhook',
      categoryId: 'cat_inc',
      categoryName: 'Thu nhập khác',
      merchant: 'VCB Chuyển khoản',
      note: 'Từ Admin SDK',
    };
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/transactions/tx_admin_vbb`, {
        data: adminBankTx,
      }),
      200,
    );

    // Client CANNOT mutate protected core fields on verifiedByBank tx -> 403
    for (const [field, badVal] of [
      ['verification', 'userConfirmed'],
      ['sourceKind', 'manual'],
      ['amountMinor', 9999999],
      ['direction', 'debit'],
      ['walletId', 'w_other'],
      ['currency', 'USD'],
      ['currencyCode', 'USD'],
    ]) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/transactions/tx_admin_vbb`, {
          uid,
          data: { ...adminBankTx, [field]: badVal },
        }),
        403,
        `Expected 403 when mutating '${field}' on verifiedByBank tx`,
      );
    }

    // Owner CAN update user-editable metadata (`categoryId`, `categoryName`, `merchant`, `note`, `updatedAt`) -> 200
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_admin_vbb`, {
        uid,
        data: {
          ...adminBankTx,
          categoryId: 'cat_salary',
          categoryName: 'Lương & Thu nhập',
          merchant: 'Công ty ABC',
          note: 'Lương tháng 11',
          updatedAt: new Date(),
        },
      }),
      200,
    );

    // Other user still denied -> 403
    assert.equal(
      await firestoreRequest('GET', `users/${uid}/transactions/tx_admin_vbb`, { uid: otherUid }),
      403,
    );
  });

  it('16. H5 & SEC-05 — Allows owner read/delete of daily_preferences & legacy medical cleanup paths while locking personal_funds/*/fund_audits delete', async () => {
    const uid = `h5_owner_${Date.now()}`;
    const otherUid = `h5_other_${Date.now()}`;

    // 16a. daily_preferences: owner can create/read/update/delete; other user denied
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/daily_preferences/hydration_reminder`, {
        uid,
        data: { ownerId: uid, reminderEnabled: true, targetWaterMl: 2200 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('GET', `users/${uid}/daily_preferences/hydration_reminder`, { uid }),
      200,
    );
    assert.equal(
      await firestoreRequest('GET', `users/${uid}/daily_preferences/hydration_reminder`, { uid: otherUid }),
      403,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/daily_preferences/hydration_reminder`, { uid: otherUid }),
      403,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/daily_preferences/hydration_reminder`, { uid }),
      200,
    );

    // 16b. Legacy medical cleanup paths (`medications`, `health_logs`, `medical_profiles`):
    //      Client create/update blocked (403); Admin seeds legacy docs -> owner can read & delete (200); other user denied (403)
    for (const col of ['medications', 'health_logs', 'medical_profiles']) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/${col}/legacy_doc_1`, {
          uid,
          data: { id: 'legacy_doc_1', ownerId: uid, note: 'legacy' },
        }),
        403,
        `Expected client write to legacy path '${col}' to be denied (403)`,
      );

      assert.equal(
        await firestoreAdminRequest('PATCH', `users/${uid}/${col}/legacy_doc_1`, {
          data: { id: 'legacy_doc_1', ownerId: uid, note: 'legacy_seeded' },
        }),
        200,
      );

      assert.equal(
        await firestoreRequest('GET', `users/${uid}/${col}/legacy_doc_1`, { uid }),
        200,
      );
      assert.equal(
        await firestoreRequest('GET', `users/${uid}/${col}/legacy_doc_1`, { uid: otherUid }),
        403,
      );
      assert.equal(
        await firestoreRequest('DELETE', `users/${uid}/${col}/legacy_doc_1`, { uid: otherUid }),
        403,
      );
      assert.equal(
        await firestoreRequest('DELETE', `users/${uid}/${col}/legacy_doc_1`, { uid }),
        200,
      );
    }

    // 16c. personal_funds/{fundId}/fund_audits/{auditId}: owner can create/read/delete; updates blocked; other user denied
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/personal_funds/pf_1`, {
        uid,
        data: { id: 'pf_1', ownerId: uid, name: 'Quỹ dự phòng', balanceMinor: 1000000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/personal_funds/pf_1/fund_audits/fa_1`, {
        uid,
        data: { id: 'fa_1', ownerId: uid, deltaMinor: 1000000, newBalanceMinor: 1000000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('GET', `users/${uid}/personal_funds/pf_1/fund_audits/fa_1`, { uid }),
      200,
    );
    assert.equal(
      await firestoreRequest('GET', `users/${uid}/personal_funds/pf_1/fund_audits/fa_1`, { uid: otherUid }),
      403,
    );
    // Audit update is immutable (403)
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/personal_funds/pf_1/fund_audits/fa_1`,
          exists: true,
          updateMask: ['deltaMinor'],
          data: { deltaMinor: 999 },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/personal_funds/pf_1/fund_audits/fa_1`, { uid: otherUid }),
      403,
    );
    // SEC-05: fund_audits is an immutable financial audit log -> client DELETE denied (403)
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/personal_funds/pf_1/fund_audits/fa_1`, { uid }),
      403,
    );

    // 16d. Server-only account_deletion_jobs is locked from all client access -> 403
    assert.equal(
      await firestoreRequest('GET', `account_deletion_jobs/${uid}`, { uid }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `account_deletion_jobs/${uid}`, {
        uid,
        data: { status: 'completed' },
      }),
      403,
    );
  });

  it('17. DEL-03 & DEL-04 — Blocks direct client DELETE /users/{uid} and freezes ALL client writes while account_deletion_tombstones/{uid} exists', async () => {
    const suffix = Date.now();
    const uid = `del_rules_${suffix}`;

    // Create user profile + wallet + manual transaction
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}`, {
        uid,
        data: { id: uid, fullName: 'Minh', email: 'minh@lifeos.vn' },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_1`, {
        uid,
        data: { id: 'w_1', ownerId: uid, name: 'Ví Chính', balanceMinor: 500000 },
      }),
      200,
    );

    // DEL-03: Direct client DELETE /users/{uid} MUST BE DENIED (403)
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}`, { uid }),
      403,
    );

    // Server-only tombstones & api_rate_limits are locked from all client reads/writes -> 403
    assert.equal(
      await firestoreRequest('PATCH', `account_deletion_tombstones/${uid}`, {
        uid,
        data: { uid, status: 'deleting' },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('GET', `account_deletion_tombstones/${uid}`, { uid }),
      403,
    );
    assert.equal(
      await firestoreRequest('GET', `api_rate_limits/deleteUserAccountData_${uid}`, { uid }),
      403,
    );

    // DEL-04: Admin SDK writes deletion tombstone -> freezes ALL client writes on profile & subcollections!
    assert.equal(
      await firestoreAdminRequest('PATCH', `account_deletion_tombstones/${uid}`, {
        data: { uid, status: 'deleting', startedAtMs: Date.now(), expiresAtMs: Date.now() + 86400000 },
      }),
      200,
    );

    // Client write to wallets, transactions, daily_preferences, life_notes, or profile doc MUST BE DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_new`, {
        uid,
        data: { id: 'w_new', ownerId: uid, name: 'Ví mới', balanceMinor: 100000 },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_frozen`, {
        uid,
        data: {
          id: 'tx_frozen',
          ownerId: uid,
          walletId: 'w_1',
          amountMinor: 50000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/daily_preferences/pref_1`, {
        uid,
        data: { ownerId: uid, targetWaterMl: 2000 },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}`, {
        uid,
        data: { id: uid, fullName: 'Resurrected', email: 'minh@lifeos.vn' },
      }),
      403,
    );

    // Even after Admin deletes `users/{uid}` and sets tombstone to `deleted`, client CANNOT resurrect `users/{uid}` (403)!
    assert.equal(
      await firestoreAdminRequest('DELETE', `users/${uid}`),
      200,
    );
    assert.equal(
      await firestoreAdminRequest('PATCH', `account_deletion_tombstones/${uid}`, {
        data: { uid, status: 'deleted', completedAtMs: Date.now(), expiresAtMs: Date.now() + 86400000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}`, {
        uid,
        data: { id: uid, fullName: 'Ghost Resurrection' },
      }),
      403,
    );
  });

  it('18. SEC-01 — Locks ALL verified/VERIFIED/verifiedByBank/verified_by_bank, wrong types & server sourceKinds on create and update', async () => {
    const uid = `sec01_u_${Date.now()}`;

    // Client create with every disallowed verification value/type -> ALL DENIED (403)
    for (const badVerif of ['verified', 'VERIFIED', 'verifiedByBank', 'verified_by_bank', 'custom', 123, true]) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/transactions/tx_bad_v_${String(badVerif)}`, {
          uid,
          data: {
            id: `tx_bad_v_${String(badVerif)}`,
            ownerId: uid,
            walletId: 'w_1',
            amountMinor: 100000,
            currencyCode: 'VND',
            verification: badVerif,
            sourceKind: 'manual',
          },
        }),
        403,
        `Expected 403 when creating tx with verification=${String(badVerif)}`,
      );
    }

    // Client create with disallowed verificationStatus: 'VERIFIED' -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_bad_vs`, {
        uid,
        data: {
          id: 'tx_bad_vs',
          ownerId: uid,
          walletId: 'w_1',
          amountMinor: 100000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          verificationStatus: 'VERIFIED',
          sourceKind: 'manual',
        },
      }),
      403,
    );

    // Client create with disallowed server sourceKinds -> ALL DENIED (403)
    for (const badSource of ['bankWebhook', 'bankApi', 'sepayWebhook', 'sepayApi', 'unknown', 42]) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/transactions/tx_bad_sk_${String(badSource)}`, {
          uid,
          data: {
            id: `tx_bad_sk_${String(badSource)}`,
            ownerId: uid,
            walletId: 'w_1',
            amountMinor: 100000,
            currencyCode: 'VND',
            verification: 'userConfirmed',
            sourceKind: badSource,
          },
        }),
        403,
        `Expected 403 when creating tx with sourceKind=${String(badSource)}`,
      );
    }

    // Valid client create with 'userConfirmed' / 'manual' -> ALLOWED (200)
    const manualTx = {
      id: 'tx_sec01_ok',
      ownerId: uid,
      walletId: 'w_1',
      kind: 'expense',
      direction: 'debit',
      amountMinor: 250000,
      currencyCode: 'VND',
      verification: 'userConfirmed',
      verificationStatus: 'USER_CONFIRMED',
      sourceKind: 'manual',
      categoryName: 'Ăn uống',
      note: 'Bún bò',
    };
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_sec01_ok`, {
        uid,
        data: manualTx,
      }),
      200,
    );

    // Client update trying to escalate manual tx to 'verified' / 'VERIFIED' / 'verifiedByBank' / 'bankWebhook' -> ALL DENIED (403)
    for (const patchData of [
      { verification: 'verified' },
      { verification: 'VERIFIED' },
      { verification: 'verifiedByBank' },
      { verification: 'verified_by_bank' },
      { verificationStatus: 'VERIFIED' },
      { sourceKind: 'bankWebhook' },
      { sourceKind: 'bankApi' },
      { sourceKind: 'sepayApi' },
    ]) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/transactions/tx_sec01_ok`, {
          uid,
          data: { ...manualTx, ...patchData },
        }),
        403,
        `Expected 403 when updating manual tx with ${JSON.stringify(patchData)}`,
      );
    }

    // Admin SDK seeds server-verified transaction (`verification: 'verified'`, `sourceKind: 'bankWebhook'`)
    const serverTx = {
      id: 'tx_sec01_server',
      ownerId: uid,
      walletId: 'w_bank',
      kind: 'income',
      direction: 'credit',
      amountMinor: 5000000,
      currency: 'VND',
      currencyCode: 'VND',
      verification: 'verified',
      verificationStatus: 'VERIFIED',
      sourceKind: 'bankWebhook',
      externalTransactionId: 'sepay_777',
      referenceCode: 'FT777',
      observedBalanceMinor: 15000000,
      occurredAt: new Date(),
      monthKey: '2026-11',
      balanceAfterMinor: 15000000,
      splitLines: [],
      isRefund: false,
      ledgerApplied: true,
      categoryId: 'cat_1',
      categoryName: 'Thu nhập',
      merchant: 'VCB',
      note: 'Nhận tiền',
    };
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/transactions/tx_sec01_server`, {
        data: serverTx,
      }),
      200,
    );

    // Mutating ANY non-metadata field on server-verified tx -> DENIED (403)
    for (const [field, badVal] of [
      ['amountMinor', 1],
      ['direction', 'debit'],
      ['walletId', 'w_hack'],
      ['currencyCode', 'USD'],
      ['isRefund', true],
      ['ledgerApplied', false],
      ['verificationStatus', 'REVERSED'],
      ['sourceKind', 'manual'],
    ]) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/transactions/tx_sec01_server`, {
          uid,
          data: { ...serverTx, [field]: badVal },
        }),
        403,
        `Expected 403 when mutating '${field}' on server-verified tx`,
      );
    }

    // Mutating ONLY metadata (`categoryId`, `categoryName`, `merchant`, `note`, `updatedAt`) -> ALLOWED (200)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_sec01_server`, {
        uid,
        data: {
          ...serverTx,
          categoryId: 'cat_salary',
          categoryName: 'Lương',
          merchant: 'Công ty XYZ',
          note: 'Lương T11',
          updatedAt: new Date(),
        },
      }),
      200,
    );
  });

  it('19. SEC-02 — Enforces ledger_audits txId/walletId/math, append-only automation_audits & wallet deletion guards', async () => {
    const uid = `sec02_u_${Date.now()}`;

    // ledger_audits: missing txId -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_no_tx`, {
        uid,
        data: {
          id: 'la_no_tx',
          ownerId: uid,
          walletId: 'w_1',
          previousBalanceMinor: 1000,
          deltaMinor: 500,
          newBalanceMinor: 1500,
        },
      }),
      403,
    );
    // ledger_audits: missing walletId -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_no_w`, {
        uid,
        data: {
          id: 'la_no_w',
          ownerId: uid,
          txId: 'tx_1',
          previousBalanceMinor: 1000,
          deltaMinor: 500,
          newBalanceMinor: 1500,
        },
      }),
      403,
    );
    // ledger_audits: math mismatch -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_bad_math`, {
        uid,
        data: {
          id: 'la_bad_math',
          ownerId: uid,
          txId: 'tx_1',
          walletId: 'w_1',
          previousBalanceMinor: 1000,
          deltaMinor: 500,
          newBalanceMinor: 2000,
        },
      }),
      403,
    );
    // ledger_audits: orphan txId (transaction does not exist) -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_orphan`, {
        uid,
        data: {
          id: 'la_orphan',
          ownerId: uid,
          txId: 'tx_1',
          walletId: 'w_1',
          previousBalanceMinor: 1000,
          deltaMinor: 500,
          newBalanceMinor: 1500,
        },
      }),
      403,
    );
    // Create matching wallet w_1 & transaction tx_1 -> then ledger_audits: valid -> 200; update & delete -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_1`, {
        uid,
        data: { id: 'w_1', ownerId: uid, name: 'Ví Chính', balanceMinor: 1000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_1`, {
        uid,
        data: {
          id: 'tx_1',
          ownerId: uid,
          walletId: 'w_1',
          kind: 'income',
          direction: 'credit',
          amountMinor: 500,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_ok`, {
        uid,
        data: {
          id: 'la_ok',
          ownerId: uid,
          txId: 'tx_1',
          walletId: 'w_1',
          previousBalanceMinor: 1000,
          deltaMinor: 500,
          newBalanceMinor: 1500,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/ledger_audits/la_ok`,
          exists: true,
          updateMask: ['deltaMinor'],
          data: { deltaMinor: 999 },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/ledger_audits/la_ok`, { uid }),
      403,
    );

    // automation_audits: create & read -> 200; update & delete -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/automation_audits/aa_1`, {
        uid,
        data: { auditId: 'aa_1', status: 'suggested', summaryVi: 'Cảnh báo chi tiêu' },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('GET', `users/${uid}/automation_audits/aa_1`, { uid }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/automation_audits/aa_1`,
          exists: true,
          updateMask: ['status'],
          data: { status: 'undone' },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/automation_audits/aa_1`, { uid }),
      403,
    );

    // wallets: linked wallet rejects direct delete (403); active wallet with hasTransactions rejects delete (403); archived unlinked wallet allows delete (200)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_linked`, {
        uid,
        data: {
          id: 'w_linked',
          ownerId: uid,
          name: 'VCB Liên kết',
          balanceMinor: 0,
          linkedBankConnectionId: 'conn_vcb_1',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/wallets/w_linked`, { uid }),
      403,
    );

    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_active_tx`, {
        uid,
        data: {
          id: 'w_active_tx',
          ownerId: uid,
          name: 'Ví Có GD',
          balanceMinor: 0,
          hasTransactions: true,
          archived: false,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/wallets/w_active_tx`, { uid }),
      403,
    );
    // Soft archive then delete -> 200
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/wallets/w_active_tx`,
          exists: true,
          updateMask: ['archived'],
          data: { archived: true },
        },
      ]),
      200,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/wallets/w_active_tx`, { uid }),
      200,
    );
  });

  it('20. SEC-03 — Hardens financial_notifications, source_events, bank_connections & payment_orders', async () => {
    const uid = `sec03_u_${Date.now()}`;

    // 20a. financial_notifications: Admin seeds verified push -> client CAN mark isRead: true (200), DENIES tampering amountMinor/verificationStatus (403)
    const notifData = {
      id: 'notif_1',
      ownerId: uid,
      amountMinor: 500000,
      bankCode: 'VCB',
      direction: 'credit',
      verificationStatus: 'VERIFIED',
      sourceKind: 'bankWebhook',
      isRead: false,
      dismissed: false,
    };
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/financial_notifications/notif_1`, {
        data: notifData,
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/financial_notifications/notif_1`,
          exists: true,
          updateMask: ['isRead', 'readAt', 'updatedAt'],
          data: { isRead: true, readAt: new Date(), updatedAt: new Date() },
        },
      ]),
      200,
    );
    for (const [field, badVal] of [
      ['amountMinor', 99999999],
      ['bankCode', 'FAKE'],
      ['direction', 'debit'],
      ['verificationStatus', 'REJECTED'],
    ]) {
      assert.equal(
        await firestoreCommitBatch(uid, [
          {
            path: `users/${uid}/financial_notifications/notif_1`,
            exists: true,
            updateMask: [field],
            data: { [field]: badVal },
          },
        ]),
        403,
        `Expected 403 when updating financial_notifications.${field}`,
      );
    }

    // 20b. source_events: client create android_notification -> 200; client delete -> 403; client create/overwrite sepay_webhook -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/source_events/ev_android_1`, {
        uid,
        data: { eventKey: 'ev_android_1', source: 'android_notification', status: 'provisional_created' },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/source_events/ev_android_1`, { uid }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/source_events/ev_forged_srv`, {
        uid,
        data: { eventKey: 'ev_forged_srv', source: 'sepay_webhook', status: 'verified_processed' },
      }),
      403,
    );
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/source_events/ev_srv_1`, {
        data: { eventKey: 'ev_srv_1', source: 'sepay_webhook', status: 'verified_processed' },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/source_events/ev_srv_1`, {
        uid,
        data: { eventKey: 'ev_srv_1', source: 'android_notification', status: 'hijacked' },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('DELETE', `users/${uid}/source_events/ev_srv_1`, { uid }),
      403,
    );

    // 20c. bank_connections: client create -> 403; Admin seeds connected -> client CANNOT forge connected/granted (403); client CAN mark pendingRevocation (200)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/bank_connections/conn_new`, {
        uid,
        data: { ownerId: uid, provider: 'sepay', status: 'connected', consentStatus: 'granted' },
      }),
      403,
    );
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/bank_connections/conn_1`, {
        data: {
          id: 'conn_1',
          ownerId: uid,
          provider: 'sepay',
          bankCode: 'VCB',
          status: 'connected',
          consentStatus: 'granted',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/bank_connections/conn_1`,
          exists: true,
          updateMask: ['status', 'consentStatus'],
          data: { status: 'connected', consentStatus: 'granted' },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/bank_connections/conn_1`,
          exists: true,
          updateMask: ['status', 'consentStatus', 'revocationRequestedAt', 'lastRevocationError', 'updatedAt'],
          data: {
            status: 'pendingRevocation',
            consentStatus: 'revocation_pending',
            revocationRequestedAt: new Date(),
            lastRevocationError: 'network-timeout',
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );

    // 20d. payment_orders: valid create -> 200; partial update -> 200; immutable field mutation or status/verification 'verified' -> 403
    const orderCreatedAt = new Date();
    const orderBase = {
      id: 'ord_1',
      ownerId: uid,
      walletId: 'w_vcb',
      bankBin: '970436',
      bankCode: 'VCB',
      accountNumber: '0071000886868',
      amountMinor: 300000,
      receivedAmountMinor: 0,
      paymentCode: 'LO123456',
      emvQrPayload: '000201',
      status: 'pending',
      createdAt: orderCreatedAt,
    };
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/payment_orders/ord_1`, {
        uid,
        data: orderBase,
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/payment_orders/ord_1`,
          exists: true,
          updateMask: ['status', 'receivedAmountMinor', 'updatedAt'],
          data: { status: 'partial', receivedAmountMinor: 100000, updatedAt: new Date() },
        },
      ]),
      200,
    );
    for (const [field, badVal] of [
      ['amountMinor', 1],
      ['walletId', 'w_hack'],
      ['bankCode', 'MB'],
      ['accountNumber', '9999999'],
      ['paymentCode', 'LOHACKED'],
      ['status', 'verified'],
      ['verification', 'verified'],
    ]) {
      assert.equal(
        await firestoreCommitBatch(uid, [
          {
            path: `users/${uid}/payment_orders/ord_1`,
            exists: true,
            updateMask: [field],
            data: { [field]: badVal },
          },
        ]),
        403,
        `Expected 403 when mutating payment_orders.${field}`,
      );
    }
  });

  it('21. SEC-05 — Removes client deletionInProgress authority, enforces user lifecycle allowlist, denies immutable financial deletes, and freezes family writes under tombstone', async () => {
    const suffix = Date.now();
    const uid = `sec05_u_${suffix}`;

    // 21a. Creating users/{uid} with server-owned lifecycle fields MUST be DENIED (403)
    for (const [field, val] of [
      ['deletionInProgress', true],
      ['deletionStartedAt', new Date()],
      ['accountFrozen', true],
      ['deletedAt', new Date()],
      ['serverRole', 'admin'],
      ['role', 'admin'],
      ['password', 'plaintext_pw'],
    ]) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}_bad_${field}`, {
          uid: `${uid}_bad_${field}`,
          data: { id: `${uid}_bad_${field}`, fullName: 'Minh', [field]: val },
        }),
        403,
        `Expected 403 when creating users doc with '${field}'`,
      );
    }

    // Valid user creation -> 200
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}`, {
        uid,
        data: { id: uid, fullName: 'Minh', email: 'minh@lifeos.vn' },
      }),
      200,
    );

    // Updating users/{uid} to set/modify server-owned lifecycle fields MUST be DENIED (403)
    for (const [field, val] of [
      ['deletionInProgress', true],
      ['deletionStartedAt', new Date()],
      ['accountFrozen', true],
      ['deletedAt', new Date()],
      ['serverRole', 'superadmin'],
      ['role', 'owner'],
    ]) {
      assert.equal(
        await firestoreCommitBatch(uid, [
          {
            path: `users/${uid}`,
            exists: true,
            updateMask: [field],
            data: { [field]: val },
          },
        ]),
        403,
        `Expected 403 when updating users doc field '${field}'`,
      );
    }

    // 21b. Seed immutable financial docs AND Admin-seed `deletionInProgress: true` on users/{uid}:
    //      Client DELETE on immutable financial collections MUST STILL BE DENIED (403)!
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}`, {
        data: { id: uid, fullName: 'Minh', deletionInProgress: true },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_imm`, {
        uid,
        data: {
          id: 'tx_imm',
          ownerId: uid,
          walletId: 'w_1',
          kind: 'expense',
          amountMinor: 50000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/net_worth_snapshots/2026-11`, {
        uid,
        data: { id: '2026-11', ownerId: uid, netWorthMinor: 1000000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/monthly_summaries/2026-11`, {
        uid,
        data: { id: '2026-11', ownerId: uid, incomeMinor: 1000000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/source_claims/claim_1`, {
        uid,
        data: { id: 'claim_1', ownerId: uid },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/personal_funds/pf_s5`, {
        uid,
        data: { id: 'pf_s5', ownerId: uid, balanceMinor: 0 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/personal_funds/pf_s5/fund_audits/fa_s5`, {
        uid,
        data: { id: 'fa_s5', ownerId: uid, deltaMinor: 100000, newBalanceMinor: 100000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/personal_funds/pf_s5/contributions/c_s5`, {
        uid,
        data: { id: 'c_s5', ownerId: uid, amountMinor: 100000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/personal_funds/pf_s5/expenses/e_s5`, {
        uid,
        data: { id: 'e_s5', ownerId: uid, amountMinor: 50000 },
      }),
      200,
    );

    for (const delPath of [
      `users/${uid}/transactions/tx_imm`,
      `users/${uid}/net_worth_snapshots/2026-11`,
      `users/${uid}/monthly_summaries/2026-11`,
      `users/${uid}/source_claims/claim_1`,
      `users/${uid}/personal_funds/pf_s5/fund_audits/fa_s5`,
      `users/${uid}/personal_funds/pf_s5/contributions/c_s5`,
      `users/${uid}/personal_funds/pf_s5/expenses/e_s5`,
    ]) {
      assert.equal(
        await firestoreRequest('DELETE', delPath, { uid }),
        403,
        `Expected 403 deleting immutable financial doc '${delPath}' even with deletionInProgress: true`,
      );
    }

    // 21c. Frozen user under `account_deletion_tombstones/{uid}` CANNOT write to ANY family/shared path!
    const { famId, ownerId, memberId, invCode } = await seedFamilyWithRoles('sec05_fam');
    assert.equal(
      await firestoreAdminRequest('PATCH', `account_deletion_tombstones/${memberId}`, {
        data: { uid: memberId, status: 'deleting', startedAtMs: Date.now(), expiresAtMs: Date.now() + 86400000 },
      }),
      200,
    );

    // Frozen member cannot create a new family -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/fam_frozen_${suffix}`, {
        uid: memberId,
        data: {
          id: `fam_frozen_${suffix}`,
          name: 'Frozen Family',
          createdBy: memberId,
          memberIds: [memberId],
          memberRoles: { [memberId]: 'owner' },
        },
      }),
      403,
    );
    // Frozen member cannot leave/update family -> 403
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'updatedAt'],
          data: {
            memberIds: [ownerId],
            memberRoles: { [ownerId]: 'owner' },
            memberNames: { [ownerId]: 'Trưởng nhóm' },
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );
    // Frozen member cannot write split_bills, settlement_requests, availability, documents, tasks, shared_events, shopping_items -> 403
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/split_bills/bill_frozen`, {
        uid: memberId,
        data: {
          id: 'bill_frozen',
          familyId: famId,
          title: 'Frozen bill',
          paidByUserId: memberId,
          totalAmountMinor: 100000,
          sharesByUserId: { [ownerId]: 50000, [memberId]: 50000 },
          status: 'open',
        },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/settlement_requests/req_frozen`, {
        uid: memberId,
        data: {
          id: 'req_frozen',
          familyId: famId,
          fromUserId: memberId,
          toUserId: ownerId,
          amountMinor: 50000,
          status: 'pending',
        },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/availability/av_frozen`, {
        uid: memberId,
        data: { id: 'av_frozen', ownerId: memberId, label: 'Frozen' },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/documents/doc_frozen`, {
        uid: memberId,
        data: { id: 'doc_frozen', familyId: famId, uploadedBy: memberId, title: 'Frozen' },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/tasks/task_frozen`, {
        uid: memberId,
        data: { id: 'task_frozen', createdBy: memberId, title: 'Frozen' },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/shared_events/ev_frozen`, {
        uid: memberId,
        data: { id: 'ev_frozen', ownerId: memberId, title: 'Frozen' },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/shopping_items/shop_frozen`, {
        uid: memberId,
        data: { id: 'shop_frozen', title: 'Sữa' },
      }),
      403,
    );

    // Frozen owner cannot create/update/delete family_invites; frozen outsider cannot consume invite -> 403
    assert.equal(
      await firestoreAdminRequest('PATCH', `account_deletion_tombstones/${ownerId}`, {
        data: { uid: ownerId, status: 'deleting', startedAtMs: Date.now(), expiresAtMs: Date.now() + 86400000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/FAM-FRZ-${suffix}`, {
        uid: ownerId,
        data: {
          inviteCode: `FAM-FRZ-${suffix}`,
          familyId: famId,
          createdBy: ownerId,
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: new Date(Date.now() + 3600000),
        },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('DELETE', `family_invites/${invCode}`, { uid: ownerId }),
      403,
    );
  });

  it('22. SEC-06 & FIN-01 — Enforces ledger_audit tx+wallet binding, wallet protective immutability, server tx provenance lock & linked adjustment/refund creation', async () => {
    const uid = `sec06_u_${Date.now()}`;

    // Seed two wallets: w_a (linked + hasTransactions) and w_b
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_a`, {
        uid,
        data: {
          id: 'w_a',
          ownerId: uid,
          name: 'VCB Chính',
          balanceMinor: 1000000,
          linkedBankConnectionId: 'conn_vcb_99',
          hasTransactions: true,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_b`, {
        uid,
        data: { id: 'w_b', ownerId: uid, name: 'Tiền mặt', balanceMinor: 500000 },
      }),
      200,
    );

    // 22a. Client CANNOT create wallet with server-observed balance metadata -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_bad_obs`, {
        uid,
        data: {
          id: 'w_bad_obs',
          ownerId: uid,
          name: 'Ví giả',
          balanceMinor: 500000,
          observedBankBalanceMinor: 500000,
        },
      }),
      403,
    );

    // 22b. Wallet update mutating linkedBankConnectionId, clearing hasTransactions, or mutating observed metadata -> DENIED (403)
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/wallets/w_a`,
          exists: true,
          updateMask: ['linkedBankConnectionId'],
          data: { linkedBankConnectionId: '' },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/wallets/w_a`,
          exists: true,
          updateMask: ['hasTransactions'],
          data: { hasTransactions: false },
        },
      ]),
      403,
    );
    for (const [field, val] of [
      ['observedBankBalanceMinor', 9999999],
      ['lastObservedBalanceAtEpochMs', Date.now()],
      ['lastObservedBalanceEventId', 'ev_forged'],
    ]) {
      assert.equal(
        await firestoreCommitBatch(uid, [
          {
            path: `users/${uid}/wallets/w_a`,
            exists: true,
            updateMask: [field],
            data: { [field]: val },
          },
        ]),
        403,
        `Expected 403 mutating wallet.${field}`,
      );
    }

    // 22c. Ledger audit binding: orphan audit (missing txId doc) -> 403; mismatched walletId -> 403; wallet pointing to other wallet's audit -> 403
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/ledger_audits/aud_orphan`,
          exists: false,
          data: {
            id: 'aud_orphan',
            ownerId: uid,
            txId: 'tx_nonexistent',
            walletId: 'w_a',
            previousBalanceMinor: 1000000,
            deltaMinor: 100000,
            newBalanceMinor: 1100000,
          },
        },
        {
          path: `users/${uid}/wallets/w_a`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 1100000, lastAuditId: 'aud_orphan', updatedAt: new Date() },
        },
      ]),
      403,
    );

    // Mismatched walletId: tx belongs to w_b, audit claims w_a -> 403!
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_wb_only`,
          exists: false,
          data: {
            id: 'tx_wb_only',
            ownerId: uid,
            walletId: 'w_b',
            kind: 'income',
            direction: 'credit',
            amountMinor: 100000,
            currencyCode: 'VND',
            verification: 'userConfirmed',
            sourceKind: 'manual',
          },
        },
        {
          path: `users/${uid}/ledger_audits/aud_mismatch`,
          exists: false,
          data: {
            id: 'aud_mismatch',
            ownerId: uid,
            txId: 'tx_wb_only',
            walletId: 'w_a',
            previousBalanceMinor: 1000000,
            deltaMinor: 100000,
            newBalanceMinor: 1100000,
          },
        },
        {
          path: `users/${uid}/wallets/w_a`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 1100000, lastAuditId: 'aud_mismatch', updatedAt: new Date() },
        },
      ]),
      403,
    );

    // Transfer audit for targetWalletId (`w_b`) alongside `w_a` -> ALLOWED (200)!
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_xfer_1`,
          exists: false,
          data: {
            id: 'tx_xfer_1',
            ownerId: uid,
            walletId: 'w_a',
            targetWalletId: 'w_b',
            kind: 'transfer',
            direction: 'debit',
            amountMinor: 200000,
            currencyCode: 'VND',
            verification: 'userConfirmed',
            sourceKind: 'manual',
          },
        },
        {
          path: `users/${uid}/ledger_audits/aud_xfer_src`,
          exists: false,
          data: {
            id: 'aud_xfer_src',
            ownerId: uid,
            txId: 'tx_xfer_1',
            walletId: 'w_a',
            previousBalanceMinor: 1000000,
            deltaMinor: -200000,
            newBalanceMinor: 800000,
          },
        },
        {
          path: `users/${uid}/ledger_audits/aud_xfer_dst`,
          exists: false,
          data: {
            id: 'aud_xfer_dst',
            ownerId: uid,
            txId: 'tx_xfer_1',
            walletId: 'w_b',
            previousBalanceMinor: 500000,
            deltaMinor: 200000,
            newBalanceMinor: 700000,
          },
        },
        {
          path: `users/${uid}/wallets/w_a`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 800000, lastAuditId: 'aud_xfer_src', updatedAt: new Date() },
        },
        {
          path: `users/${uid}/wallets/w_b`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 700000, lastAuditId: 'aud_xfer_dst', updatedAt: new Date() },
        },
      ]),
      200,
    );

    // Wallet pointing lastAuditId to an audit belonging to another wallet -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_for_b`,
          exists: false,
          data: {
            id: 'tx_for_b',
            ownerId: uid,
            walletId: 'w_b',
            kind: 'income',
            direction: 'credit',
            amountMinor: 100000,
            currencyCode: 'VND',
            verification: 'userConfirmed',
            sourceKind: 'manual',
          },
        },
        {
          path: `users/${uid}/ledger_audits/aud_for_b`,
          exists: false,
          data: {
            id: 'aud_for_b',
            ownerId: uid,
            txId: 'tx_for_b',
            walletId: 'w_b',
            previousBalanceMinor: 800000,
            deltaMinor: 100000,
            newBalanceMinor: 900000,
          },
        },
        {
          path: `users/${uid}/wallets/w_a`,
          exists: true,
          updateMask: ['balanceMinor', 'lastAuditId', 'updatedAt'],
          data: { balanceMinor: 900000, lastAuditId: 'aud_for_b', updatedAt: new Date() },
        },
      ]),
      403,
    );

    // 22d. Server-only provenance fields forbidden on transaction create -> ALL DENIED (403);
    //      client passbook `balanceAfterMinor` (int) is allowed on manual create, but locked on confirmed/bank txs!
    for (const [field, val] of [
      ['externalTransactionId', 'sepay_forged_1'],
      ['providerEventKey', 'sepay_conn_1'],
      ['observedBalanceMinor', 9999999],
      ['bankVerifiedAt', new Date()],
    ]) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/transactions/tx_prov_${field}`, {
          uid,
          data: {
            id: `tx_prov_${field}`,
            ownerId: uid,
            walletId: 'w_a',
            kind: 'income',
            amountMinor: 100000,
            currencyCode: 'VND',
            verification: 'userConfirmed',
            sourceKind: 'manual',
            [field]: val,
          },
        }),
        403,
        `Expected 403 creating tx with server provenance field '${field}'`,
      );
    }

    // Legitimate manual create with passbook balanceAfterMinor -> ALLOWED (200),
    // but post-creation tampering of balanceAfterMinor on userConfirmed tx -> DENIED (403)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_manual_passbook`, {
        uid,
        data: {
          id: 'tx_manual_passbook',
          ownerId: uid,
          walletId: 'w_a',
          kind: 'expense',
          amountMinor: 50000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
          ledgerApplied: true,
          balanceAfterMinor: 750000,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_manual_passbook`,
          exists: true,
          updateMask: ['balanceAfterMinor'],
          data: { balanceAfterMinor: 9999999 },
        },
      ]),
      403,
    );

    // Arbitrary ledgerApplied toggle while staying provisional -> DENIED (403),
    // while legitimate provisional -> userConfirmed approval with ledgerApplied: false -> true -> ALLOWED (200)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_la_false`, {
        uid,
        data: {
          id: 'tx_la_false',
          ownerId: uid,
          walletId: 'w_a',
          kind: 'expense',
          amountMinor: 50000,
          currencyCode: 'VND',
          verification: 'provisional',
          sourceKind: 'manual',
          ledgerApplied: false,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_la_false`,
          exists: true,
          updateMask: ['ledgerApplied'],
          data: { ledgerApplied: true },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_la_false`,
          exists: true,
          updateMask: ['verification', 'verificationStatus', 'ledgerApplied', 'balanceAfterMinor', 'updatedAt'],
          data: {
            verification: 'userConfirmed',
            verificationStatus: 'USER_CONFIRMED',
            ledgerApplied: true,
            balanceAfterMinor: 700000,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );
    // Once userConfirmed, toggling ledgerApplied back to false -> DENIED (403)!
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_la_false`,
          exists: true,
          updateMask: ['ledgerApplied'],
          data: { ledgerApplied: false },
        },
      ]),
      403,
    );

    // 22e. FIN-01: Linked adjustment/refund/reversal allowed ONLY when linked to existing tx + manual + userConfirmed;
    //      original server-verified tx stays 100% immutable except user annotations!
    const srvOrig = {
      id: 'tx_srv_orig',
      ownerId: uid,
      walletId: 'w_a',
      kind: 'expense',
      direction: 'debit',
      amountMinor: 400000,
      currencyCode: 'VND',
      verification: 'verified',
      verificationStatus: 'VERIFIED',
      sourceKind: 'bankApi',
      externalTransactionId: 'sepay_orig_1',
      ledgerApplied: true,
      note: 'Thanh toán gốc',
    };
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/transactions/tx_srv_orig`, {
        data: srvOrig,
      }),
      200,
    );

    // Unlinked refund or ghost adjustmentOfTxId -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_bad_refund_1`, {
        uid,
        data: {
          id: 'tx_bad_refund_1',
          ownerId: uid,
          walletId: 'w_a',
          kind: 'refund',
          direction: 'credit',
          amountMinor: 400000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_bad_refund_2`, {
        uid,
        data: {
          id: 'tx_bad_refund_2',
          ownerId: uid,
          walletId: 'w_a',
          kind: 'adjustment',
          adjustmentOfTxId: 'tx_ghost_id',
          direction: 'credit',
          amountMinor: 100000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      403,
    );

    // Valid linked refund & adjustment & reversal against server-verified original tx -> ALLOWED (200)!
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_fin01_refund`, {
        uid,
        data: {
          id: 'tx_fin01_refund',
          ownerId: uid,
          walletId: 'w_a',
          kind: 'refund',
          adjustmentOfTxId: 'tx_srv_orig',
          direction: 'credit',
          amountMinor: 150000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
          note: 'Hoàn tiền một phần',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_fin01_adj`, {
        uid,
        data: {
          id: 'tx_fin01_adj',
          ownerId: uid,
          walletId: 'w_a',
          kind: 'adjustment',
          adjustmentOfTxId: 'tx_srv_orig',
          direction: 'credit',
          amountMinor: 50000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_fin01_rev`, {
        uid,
        data: {
          id: 'tx_fin01_rev',
          ownerId: uid,
          walletId: 'w_a',
          kind: 'reversal',
          reversalOfId: 'tx_srv_orig',
          direction: 'credit',
          amountMinor: 400000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      200,
    );

    // Original server-verified tx still blocks non-annotation mutation (`verificationStatus`, `amountMinor`) -> 403,
    // while allowing user annotation (`note`, `categoryName`, `updatedAt`) -> 200!
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_srv_orig`,
          exists: true,
          updateMask: ['verificationStatus', 'reversedById'],
          data: { verificationStatus: 'REVERSED', reversedById: 'tx_fin01_rev' },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/transactions/tx_srv_orig`,
          exists: true,
          updateMask: ['note', 'categoryName', 'updatedAt'],
          data: { note: 'Đã có giao dịch hoàn tiền bù trừ', categoryName: 'Mua sắm', updatedAt: new Date() },
        },
      ]),
      200,
    );
  });

  it('23. BANK-09 — Blocks client payment_orders verificationSource=verifiedByProvider while permitting none/matchedByDevice/userConfirmed', async () => {
    const uid = `bank09_u_${Date.now()}`;
    const createdAt = new Date();
    const baseOrder = {
      ownerId: uid,
      walletId: 'w_bank',
      bankBin: '970436',
      bankCode: 'VCB',
      accountNumber: '0071000886868',
      amountMinor: 250000,
      receivedAmountMinor: 0,
      paymentCode: 'LO999111',
      emvQrPayload: '000201',
      status: 'pending',
      createdAt,
    };

    // Client create with verificationSource: 'verifiedByProvider' -> DENIED (403)
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/payment_orders/ord_forged_prov`, {
        uid,
        data: { ...baseOrder, id: 'ord_forged_prov', verificationSource: 'verifiedByProvider' },
      }),
      403,
    );

    // Client create with allowed verificationSources -> ALLOWED (200)
    for (const allowedSrc of ['none', 'matchedByDevice', 'userConfirmed']) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/payment_orders/ord_${allowedSrc}`, {
          uid,
          data: { ...baseOrder, id: `ord_${allowedSrc}`, verificationSource: allowedSrc },
        }),
        200,
        `Expected 200 creating payment_order with verificationSource='${allowedSrc}'`,
      );
    }

    // Client update escalating to verificationSource: 'verifiedByProvider' -> DENIED (403)
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/payment_orders/ord_none`,
          exists: true,
          updateMask: ['verificationSource', 'status'],
          data: { verificationSource: 'verifiedByProvider', status: 'paid' },
        },
      ]),
      403,
    );

    // Client update transitioning 'none' -> 'matchedByDevice' -> 'userConfirmed' -> ALLOWED (200)
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/payment_orders/ord_none`,
          exists: true,
          updateMask: ['verificationSource', 'updatedAt'],
          data: { verificationSource: 'matchedByDevice', updatedAt: new Date() },
        },
      ]),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/payment_orders/ord_none`,
          exists: true,
          updateMask: ['verificationSource', 'updatedAt'],
          data: { verificationSource: 'userConfirmed', updatedAt: new Date() },
        },
      ]),
      200,
    );

    // Admin SDK sets verificationSource: 'verifiedByProvider' -> client CANNOT tamper/downgrade it (403)
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/payment_orders/ord_srv_ver`, {
        data: {
          ...baseOrder,
          id: 'ord_srv_ver',
          status: 'paid',
          verificationSource: 'verifiedByProvider',
          receivedAmountMinor: 250000,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/payment_orders/ord_srv_ver`,
          exists: true,
          updateMask: ['verificationSource'],
          data: { verificationSource: 'userConfirmed' },
        },
      ]),
      403,
    );
  });

  it('24. SEC-002, SEC-003 & SEC-004 — Hardens ledger_audits bounds/wallet/op/currency, payment_orders lifecycle & monthly_summaries schema', async () => {
    const uid = `sec_rem_${Date.now()}`;

    // --- SEC-002: ledger_audits ---
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/wallets/w_real`, {
        uid,
        data: { id: 'w_real', ownerId: uid, name: 'Ví VND', balanceMinor: 100000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_real`, {
        uid,
        data: {
          id: 'tx_real',
          ownerId: uid,
          walletId: 'w_real',
          kind: 'income',
          direction: 'credit',
          amountMinor: 50000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/transactions/tx_missing_w`, {
        uid,
        data: {
          id: 'tx_missing_w',
          ownerId: uid,
          walletId: 'w_ghost',
          kind: 'income',
          direction: 'credit',
          amountMinor: 50000,
          currencyCode: 'VND',
          verification: 'userConfirmed',
          sourceKind: 'manual',
        },
      }),
      200,
    );

    // Missing wallet doc -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_missing_wallet`, {
        uid,
        data: {
          id: 'la_missing_wallet',
          ownerId: uid,
          txId: 'tx_missing_w',
          walletId: 'w_ghost',
          previousBalanceMinor: 0,
          deltaMinor: 50000,
          newBalanceMinor: 50000,
        },
      }),
      403,
    );
    // Out-of-bounds balance (> 999999999999999) -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_overflow`, {
        uid,
        data: {
          id: 'la_overflow',
          ownerId: uid,
          txId: 'tx_real',
          walletId: 'w_real',
          previousBalanceMinor: 999999999999999,
          deltaMinor: 1,
          newBalanceMinor: 1000000000000000,
        },
      }),
      403,
    );
    // Empty operationId -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_empty_op`, {
        uid,
        data: {
          id: 'la_empty_op',
          ownerId: uid,
          txId: 'tx_real',
          walletId: 'w_real',
          operationId: '',
          previousBalanceMinor: 100000,
          deltaMinor: 50000,
          newBalanceMinor: 150000,
        },
      }),
      403,
    );
    // Non-VND currencyCode -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_usd`, {
        uid,
        data: {
          id: 'la_usd',
          ownerId: uid,
          txId: 'tx_real',
          walletId: 'w_real',
          operationId: 'op_1',
          currencyCode: 'USD',
          previousBalanceMinor: 100000,
          deltaMinor: 50000,
          newBalanceMinor: 150000,
        },
      }),
      403,
    );
    // Valid ledger_audit with operationId & currencyCode='VND' -> 200
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/ledger_audits/la_valid_full`, {
        uid,
        data: {
          id: 'la_valid_full',
          ownerId: uid,
          txId: 'tx_real',
          walletId: 'w_real',
          operationId: 'op_1',
          currencyCode: 'VND',
          previousBalanceMinor: 100000,
          deltaMinor: 50000,
          newBalanceMinor: 150000,
        },
      }),
      200,
    );

    // --- SEC-003: payment_orders ---
    const poBase = {
      ownerId: uid,
      walletId: 'w_real',
      bankBin: '970436',
      bankCode: 'VCB',
      accountNumber: '0071000886868',
      amountMinor: 200000,
      receivedAmountMinor: 0,
      currency: 'VND',
      currencyCode: 'VND',
      paymentCode: 'LO777888',
      emvQrPayload: '000201',
      status: 'pending',
      verificationSource: 'none',
      createdAt: new Date(),
    };
    // Disallowed status on create ('paid_verified', 'verified', 'garbage') -> 403
    for (const badStatus of ['verified', 'paid_verified', 'VERIFIED', 'PAID_VERIFIED', 'garbage']) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/payment_orders/po_bad_${badStatus}`, {
          uid,
          data: { ...poBase, id: `po_bad_${badStatus}`, status: badStatus },
        }),
        403,
      );
    }
    // Non-VND currencyCode on create -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/payment_orders/po_bad_ccy`, {
        uid,
        data: { ...poBase, id: 'po_bad_ccy', currencyCode: 'USD' },
      }),
      403,
    );
    // Create valid order -> 200; mutating currencyCode -> 403; transitioning to cancelled -> 200; reverting cancelled -> paid -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/payment_orders/po_1`, {
        uid,
        data: { ...poBase, id: 'po_1' },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/payment_orders/po_1`,
          exists: true,
          updateMask: ['currencyCode'],
          data: { currencyCode: 'USD' },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/payment_orders/po_1`,
          exists: true,
          updateMask: ['status'],
          data: { status: 'cancelled' },
        },
      ]),
      200,
    );
    for (const badTransition of ['paid', 'partial', 'user_marked_paid', 'partially_paid', 'pending']) {
      assert.equal(
        await firestoreCommitBatch(uid, [
          {
            path: `users/${uid}/payment_orders/po_1`,
            exists: true,
            updateMask: ['status'],
            data: { status: badTransition },
          },
        ]),
        403,
        `Expected 403 transitioning cancelled payment_order to '${badTransition}'`,
      );
    }
    // Unverified cancelled order CAN be deleted by owner -> 200
    assert.equal(await firestoreRequest('DELETE', `users/${uid}/payment_orders/po_1`, { uid }), 200);

    // Server-verified order (verificationSource='verifiedByProvider' or status='paid_verified') blocks BOTH update AND delete -> 403!
    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/payment_orders/po_srv_pv`, {
        data: { ...poBase, id: 'po_srv_pv', status: 'paid_verified', verificationSource: 'verifiedByProvider' },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(uid, [
        {
          path: `users/${uid}/payment_orders/po_srv_pv`,
          exists: true,
          updateMask: ['status'],
          data: { status: 'cancelled' },
        },
      ]),
      403,
    );
    assert.equal(await firestoreRequest('DELETE', `users/${uid}/payment_orders/po_srv_pv`, { uid }), 403);

    assert.equal(
      await firestoreAdminRequest('PATCH', `users/${uid}/payment_orders/po_srv_status`, {
        data: { ...poBase, id: 'po_srv_status', status: 'verified', verificationSource: 'none' },
      }),
      200,
    );
    assert.equal(await firestoreRequest('DELETE', `users/${uid}/payment_orders/po_srv_status`, { uid }), 403);

    // --- SEC-004: monthly_summaries ---
    const validSummary = {
      id: '2026-11',
      ownerId: uid,
      monthKey: '2026-11',
      incomeMinor: 12000000,
      grossExpenseMinor: 8500000,
      refundMinor: 500000,
      netExpenseMinor: 8000000,
      internalTransferMinor: 2000000,
      netCashFlowMinor: 4000000,
      unconfirmedCount: 1,
      provisionalAmountMinor: 100000,
      verifiedCount: 5,
      userConfirmedCount: 4,
      matchedPaymentOrderCount: 2,
      totalEvaluatedCount: 12,
      expenseByCategory: { 'Ăn uống': 4500000, 'Di chuyển': 4000000 },
      updatedAt: new Date(),
    };
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/monthly_summaries/2026-11`, {
        uid,
        data: validSummary,
      }),
      200,
    );
    // Negative netCashFlowMinor allowed when expenses > income -> 200
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/monthly_summaries/2026-10`, {
        uid,
        data: { ...validSummary, id: '2026-10', monthKey: '2026-10', netCashFlowMinor: -1500000 },
      }),
      200,
    );
    // Invalid monthKey format -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/monthly_summaries/2026-11-01`, {
        uid,
        data: { ...validSummary, id: '2026-11-01', monthKey: '2026-11-01' },
      }),
      403,
    );
    // Mismatched monthKey field -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/monthly_summaries/2026-09`, {
        uid,
        data: { ...validSummary, id: '2026-09', monthKey: '2026-11' },
      }),
      403,
    );
    // Server-forged / unknown extra keys -> 403
    for (const extraField of ['bankVerified', 'observedBalanceMinor', 'providerEventKey', 'unexpectedExtra']) {
      assert.equal(
        await firestoreRequest('PATCH', `users/${uid}/monthly_summaries/2026-08`, {
          uid,
          data: { ...validSummary, id: '2026-08', monthKey: '2026-08', [extraField]: true },
        }),
        403,
        `Expected 403 for monthly_summaries with extra field '${extraField}'`,
      );
    }
    // Non-int or negative incomeMinor -> 403
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/monthly_summaries/2026-07`, {
        uid,
        data: { ...validSummary, id: '2026-07', monthKey: '2026-07', incomeMinor: -10 },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('PATCH', `users/${uid}/monthly_summaries/2026-07`, {
        uid,
        data: { ...validSummary, id: '2026-07', monthKey: '2026-07', incomeMinor: 100.5 },
      }),
      403,
    );
    assert.equal(await firestoreRequest('DELETE', `users/${uid}/monthly_summaries/2026-11`, { uid }), 403);
  });

  it('25. FAM-001, FAM-004, FAM-005, FAM-006 & FAM-007 — Hardens family_invites get, deletion join freeze, vehicles/bills update, task consent & family invariants', async () => {
    const { famId, ownerId, adminId, memberId, outsiderId } = await seedFamilyWithRoles('fam_rem');
    const secondMemberId = `member2_rem_${Date.now()}`;
    const futureDate = new Date(Date.now() + 24 * 3600 * 1000);

    // Add secondMemberId and ban a specific banned user on famId
    const bannedId = `banned_rem_${Date.now()}`;
    const openInv = `FAM-REMOPEN-${Date.now()}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${openInv}`, {
        uid: ownerId,
        data: {
          inviteCode: openInv,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'oneTime',
          isTargeted: false,
          maxUses: 2,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(secondMemberId, [
        {
          path: `family_invites/${openInv}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: {
            usedCount: 1,
            consumedBy: secondMemberId,
            consumedAt: new Date(),
            status: 'active',
            updatedAt: new Date(),
          },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: [ownerId, adminId, memberId, secondMemberId],
            memberRoles: { [ownerId]: 'owner', [adminId]: 'admin', [memberId]: 'member', [secondMemberId]: 'member' },
            memberNames: { [ownerId]: 'Trưởng nhóm', [adminId]: 'Quản trị B', [memberId]: 'Thành viên C', [secondMemberId]: 'Thành viên D' },
            lastJoinedInviteCode: openInv,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['bannedUserIds', 'updatedAt'],
          data: { bannedUserIds: [bannedId], updatedAt: new Date() },
        },
      ]),
      200,
    );

    // --- FAM-001: family_invites allow get ---
    const targetedHashInv = `FAM-REMTGT-${Date.now()}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${targetedHashInv}`, {
        uid: ownerId,
        data: {
          inviteCode: targetedHashInv,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'targeted',
          isTargeted: true,
          intendedRecipientHash: sha256Hex('lan.target@lifeos.vn'),
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    const targetedUidInv = `FAM-REMUID-${Date.now()}`;
    const targetLanUid = `lan_uid_${Date.now()}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${targetedUidInv}`, {
        uid: ownerId,
        data: {
          inviteCode: targetedUidInv,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'targeted',
          isTargeted: true,
          inviteeUid: targetLanUid,
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );

    // Outsider GET on targeted invite -> 403; unverified matching email -> 403; verified recipient -> 200; manager -> 200
    assert.equal(await firestoreRequest('GET', `family_invites/${targetedHashInv}`, { uid: outsiderId }), 403);
    assert.equal(
      await firestoreRequest('GET', `family_invites/${targetedHashInv}`, {
        uid: { uid: outsiderId, claims: { email: 'lan.target@lifeos.vn', email_verified: false } },
      }),
      403,
    );
    assert.equal(
      await firestoreRequest('GET', `family_invites/${targetedHashInv}`, {
        uid: { uid: outsiderId, claims: { email: 'lan.target@lifeos.vn', email_verified: true } },
      }),
      200,
    );
    assert.equal(await firestoreRequest('GET', `family_invites/${targetedHashInv}`, { uid: adminId }), 200);
    assert.equal(await firestoreRequest('GET', `family_invites/${targetedUidInv}`, { uid: outsiderId }), 403);
    assert.equal(await firestoreRequest('GET', `family_invites/${targetedUidInv}`, { uid: targetLanUid }), 200);

    // Non-targeted open invite: active non-banned outsider -> 200; banned user -> 403; revoked/expired outsider -> 403 (manager -> 200)
    assert.equal(await firestoreRequest('GET', `family_invites/${openInv}`, { uid: outsiderId }), 200);
    assert.equal(await firestoreRequest('GET', `family_invites/${openInv}`, { uid: bannedId }), 403);

    const revOpenInv = `FAM-REMREV-${Date.now()}`;
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${revOpenInv}`, {
        uid: ownerId,
        data: {
          inviteCode: revOpenInv,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'oneTime',
          isTargeted: false,
          maxUses: 1,
          usedCount: 0,
          revoked: false,
          status: 'active',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `family_invites/${revOpenInv}`, {
        uid: ownerId,
        data: {
          inviteCode: revOpenInv,
          familyId: famId,
          createdBy: ownerId,
          inviteKind: 'oneTime',
          isTargeted: false,
          maxUses: 1,
          usedCount: 0,
          revoked: true,
          status: 'revoked',
          expiresAt: futureDate,
        },
      }),
      200,
    );
    assert.equal(await firestoreRequest('GET', `family_invites/${revOpenInv}`, { uid: outsiderId }), 403);
    assert.equal(await firestoreRequest('GET', `family_invites/${revOpenInv}`, { uid: ownerId }), 200);

    // --- FAM-004: Frozen outsider with deletion tombstone CANNOT join active open invite ---
    const frozenOutsider = `frozen_joiner_${Date.now()}`;
    assert.equal(
      await firestoreAdminRequest('PATCH', `account_deletion_tombstones/${frozenOutsider}`, {
        data: { uid: frozenOutsider, status: 'deleting', startedAtMs: Date.now(), expiresAtMs: Date.now() + 86400000 },
      }),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(frozenOutsider, [
        {
          path: `family_invites/${openInv}`,
          exists: true,
          updateMask: ['usedCount', 'consumedBy', 'consumedAt', 'status', 'updatedAt'],
          data: { usedCount: 2, consumedBy: frozenOutsider, consumedAt: new Date(), status: 'consumed', updatedAt: new Date() },
        },
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'lastJoinedInviteCode', 'updatedAt'],
          data: {
            memberIds: [ownerId, adminId, memberId, secondMemberId, frozenOutsider],
            memberRoles: { [ownerId]: 'owner', [adminId]: 'admin', [memberId]: 'member', [secondMemberId]: 'member', [frozenOutsider]: 'member' },
            memberNames: { [ownerId]: 'Trưởng nhóm', [adminId]: 'Quản trị B', [memberId]: 'Thành viên C', [secondMemberId]: 'Thành viên D', [frozenOutsider]: 'Frozen' },
            lastJoinedInviteCode: openInv,
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );

    // --- FAM-005: vehicles & bills update isolation ---
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/vehicles/veh_rem_1`, {
        uid: memberId,
        data: { id: 'veh_rem_1', ownerId: memberId, name: 'AirBlade', currentOdometerKm: 12000 },
      }),
      200,
    );
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/bills/bill_rem_1`, {
        uid: memberId,
        data: { id: 'bill_rem_1', ownerId: memberId, title: 'Tiền nước', estimatedAmountMinor: 150000 },
      }),
      200,
    );
    // Other plain member CANNOT overwrite memberId's vehicle or bill -> 403
    assert.equal(
      await firestoreCommitBatch(secondMemberId, [
        {
          path: `families/${famId}/vehicles/veh_rem_1`,
          exists: true,
          updateMask: ['name'],
          data: { name: 'Bị sửa trái phép' },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(secondMemberId, [
        {
          path: `families/${famId}/bills/bill_rem_1`,
          exists: true,
          updateMask: ['estimatedAmountMinor'],
          data: { estimatedAmountMinor: 9999999 },
        },
      ]),
      403,
    );
    // Owner of item AND active family manager CAN update while keeping ownerId immutable -> 200
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/vehicles/veh_rem_1`,
          exists: true,
          updateMask: ['currentOdometerKm'],
          data: { currentOdometerKm: 12500 },
        },
      ]),
      200,
    );
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}/bills/bill_rem_1`,
          exists: true,
          updateMask: ['estimatedAmountMinor'],
          data: { estimatedAmountMinor: 180000 },
        },
      ]),
      200,
    );
    // Even manager CANNOT reassign ownerId -> 403
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}/vehicles/veh_rem_1`,
          exists: true,
          updateMask: ['ownerId'],
          data: { ownerId: adminId },
        },
      ]),
      403,
    );

    // --- FAM-006: tasks consent anti-forgery & assignee completion fields ---
    assert.equal(
      await firestoreRequest('PATCH', `families/${famId}/tasks/task_consent_1`, {
        uid: ownerId,
        data: {
          id: 'task_consent_1',
          familyId: famId,
          createdBy: ownerId,
          assigneeId: memberId,
          title: 'Dọn phòng khách',
          status: 'proposed',
        },
      }),
      200,
    );
    // Creator and admin CANNOT forge assignee consent ('accepted' or 'declined') -> 403!
    for (const actor of [ownerId, adminId]) {
      for (const forgedStatus of ['accepted', 'declined']) {
        assert.equal(
          await firestoreCommitBatch(actor, [
            {
              path: `families/${famId}/tasks/task_consent_1`,
              exists: true,
              updateMask: ['status'],
              data: { status: forgedStatus },
            },
          ]),
          403,
          `Expected 403 when non-assignee '${actor}' forges task status '${forgedStatus}'`,
        );
      }
    }
    // Creator CAN still edit title without changing status -> 200
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}/tasks/task_consent_1`,
          exists: true,
          updateMask: ['title'],
          data: { title: 'Dọn phòng khách & ban công' },
        },
      ]),
      200,
    );
    // Assignee CAN accept with responseNote & updatedAtUtc -> 200, and complete with completedAtUtc/completedByUid -> 200!
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/tasks/task_consent_1`,
          exists: true,
          updateMask: ['status', 'responseNote', 'updatedAt', 'updatedAtUtc'],
          data: { status: 'accepted', responseNote: 'OK tối nay làm', updatedAt: new Date(), updatedAtUtc: new Date() },
        },
      ]),
      200,
    );
    // Assignee CANNOT spoof completedByUid as another user -> 403
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/tasks/task_consent_1`,
          exists: true,
          updateMask: ['status', 'completedAtUtc', 'completedByUid', 'updatedAt', 'updatedAtUtc'],
          data: {
            status: 'done',
            completedAtUtc: new Date(),
            completedByUid: ownerId,
            updatedAt: new Date(),
            updatedAtUtc: new Date(),
          },
        },
      ]),
      403,
    );
    assert.equal(
      await firestoreCommitBatch(memberId, [
        {
          path: `families/${famId}/tasks/task_consent_1`,
          exists: true,
          updateMask: ['status', 'completedAt', 'completedAtUtc', 'completedByUid', 'updatedAt', 'updatedAtUtc'],
          data: {
            status: 'done',
            completedAt: new Date(),
            completedAtUtc: new Date(),
            completedByUid: memberId,
            updatedAt: new Date(),
            updatedAtUtc: new Date(),
          },
        },
      ]),
      200,
    );

    // --- FAM-007: families/{familyId} membership invariants ---
    // Owner adding orphan role key not in memberIds -> 403
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberRoles', 'updatedAt'],
          data: {
            memberRoles: {
              [ownerId]: 'owner',
              [adminId]: 'admin',
              [memberId]: 'member',
              [secondMemberId]: 'member',
              orphan_uid: 'admin',
            },
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );
    // Owner removing member from memberIds without removing from memberRoles -> 403
    assert.equal(
      await firestoreCommitBatch(ownerId, [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'updatedAt'],
          data: {
            memberIds: [ownerId, adminId, memberId],
            updatedAt: new Date(),
          },
        },
      ]),
      403,
    );
    // Owner or admin placing an active member in bannedUserIds without removing from memberIds -> 403
    for (const mgr of [ownerId, adminId]) {
      assert.equal(
        await firestoreCommitBatch(mgr, [
          {
            path: `families/${famId}`,
            exists: true,
            updateMask: ['bannedUserIds', 'updatedAt'],
            data: {
              bannedUserIds: [bannedId, secondMemberId],
              updatedAt: new Date(),
            },
          },
        ]),
        403,
      );
    }
    // Admin removing plain secondMemberId cleanly from memberIds+memberRoles+adding to bannedUserIds -> 200!
    assert.equal(
      await firestoreCommitBatch(adminId, [
        {
          path: `families/${famId}`,
          exists: true,
          updateMask: ['memberIds', 'memberRoles', 'memberNames', 'bannedUserIds', 'lastRemovedMemberId', 'updatedAt'],
          data: {
            memberIds: [ownerId, adminId, memberId],
            memberRoles: { [ownerId]: 'owner', [adminId]: 'admin', [memberId]: 'member' },
            memberNames: { [ownerId]: 'Trưởng nhóm', [adminId]: 'Quản trị B', [memberId]: 'Thành viên C' },
            bannedUserIds: [bannedId, secondMemberId],
            lastRemovedMemberId: secondMemberId,
            updatedAt: new Date(),
          },
        },
      ]),
      200,
    );
  });
});
