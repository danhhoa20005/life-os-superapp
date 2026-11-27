import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/error_mapper.dart';
import '../../../../core/services/native_alarm_scheduler_bridge.dart';
import '../../../../core/utils/stream_combiner.dart';
import '../../../calendar/domain/entities/calendar_entities.dart';
import '../../domain/entities/task_entities.dart';
import '../../domain/repositories/task_repository.dart';
import '../../domain/services/task_domain_policies.dart';

class TaskRemoteDataSource {
  final FirebaseFirestore _firestore;
  static const Uuid _uuid = Uuid();

  const TaskRemoteDataSource(this._firestore);

  TaskEntity _mapTask(
    DocumentSnapshot<Map<String, dynamic>> doc,
    String? familyId,
  ) {
    final d = doc.data() ?? const <String, dynamic>{};
    final dueRaw = d['dueAt'];
    final completedRaw = d['completedAtUtc'];
    final updatedRaw = d['updatedAtUtc'] ?? d['updatedAt'];
    final status = switch (d['status'] as String?) {
      'accepted' => TaskWorkflowStatus.accepted,
      'declined' => TaskWorkflowStatus.declined,
      'inProgress' => TaskWorkflowStatus.inProgress,
      'done' => TaskWorkflowStatus.done,
      _ => TaskWorkflowStatus.proposed,
    };
    final priority = switch (d['priority'] as String?) {
      'low' => TaskPriorityLevel.low,
      'high' => TaskPriorityLevel.high,
      _ => TaskPriorityLevel.medium,
    };
    final recurrence = switch (d['recurrence'] as String?) {
      'daily' => TaskRecurrence.daily,
      'weekly' => TaskRecurrence.weekly,
      'monthly' => TaskRecurrence.monthly,
      _ => TaskRecurrence.none,
    };
    final effectiveFamilyId = familyId ?? (d['familyId'] as String?);
    final rawScope = d['scope'] as String?;
    final scope = switch (rawScope) {
      'privateTask' => TaskScope.privateTask,
      'sharedTask' => TaskScope.sharedTask,
      _ =>
        (effectiveFamilyId == null || effectiveFamilyId.isEmpty)
            ? TaskScope.privateTask
            : TaskScope.sharedTask,
    };

    return TaskEntity(
      id: (d['id'] as String?) ?? doc.id,
      familyId: effectiveFamilyId,
      createdBy: (d['createdBy'] as String?) ?? '',
      creatorName: (d['creatorName'] as String?) ?? 'Cá nhân',
      assigneeId: (d['assigneeId'] as String?) ?? '',
      assigneeName: (d['assigneeName'] as String?) ?? 'Cá nhân',
      title: (d['title'] as String?) ?? '',
      description: d['description'] as String?,
      dueAt: dueRaw is Timestamp ? dueRaw.toDate() : null,
      priority: priority,
      status: status,
      recurrence: recurrence,
      responseNote: d['responseNote'] as String?,
      scope: scope,
      completedAtUtc: completedRaw is Timestamp
          ? completedRaw.toDate().toUtc()
          : null,
      completedByUid: d['completedByUid'] as String?,
      operationId: d['operationId'] as String?,
      reminderRecordId: d['reminderRecordId'] as String?,
      linkedCalendarEventId: d['linkedCalendarEventId'] as String?,
      displayOrder: (d['displayOrder'] as num?)?.toInt() ?? 0,
      updatedAtUtc: updatedRaw is Timestamp
          ? updatedRaw.toDate().toUtc()
          : null,
    );
  }

  Future<FamilyMembershipSnapshot?> _loadFamilyMembershipSnapshot(
    String? familyId,
  ) async {
    final cleanFamId = familyId?.trim();
    if (cleanFamId == null || cleanFamId.isEmpty) return null;

    final famRef = _firestore.collection('families').doc(cleanFamId);
    final famSnap = await famRef.get();
    if (!famSnap.exists) return null;

    final d = famSnap.data() ?? const <String, dynamic>{};
    final activeIds = <String>{
      for (final id in (d['memberIds'] as List<dynamic>?) ?? const <dynamic>[])
        id.toString(),
    };
    final bannedIds = <String>{
      for (final id
          in (d['bannedUserIds'] as List<dynamic>?) ?? const <dynamic>[])
        id.toString(),
    };
    final managerIds = <String>{};
    final ownerId = (d['ownerId'] as String?)?.trim();
    if (ownerId != null && ownerId.isNotEmpty) {
      managerIds.add(ownerId);
    }
    for (final admin
        in (d['adminIds'] as List<dynamic>?) ?? const <dynamic>[]) {
      final clean = admin.toString().trim();
      if (clean.isNotEmpty) managerIds.add(clean);
    }

    final namesById = <String, String>{};
    final membersSnap = await famRef.collection('members').get();
    for (final mDoc in membersSnap.docs) {
      final md = mDoc.data();
      final uid = ((md['userId'] as String?) ?? mDoc.id).trim();
      final fullName = ((md['fullName'] as String?) ?? '').trim();
      final role = ((md['role'] as String?) ?? '').trim().toLowerCase();
      final mStatus = ((md['status'] as String?) ?? 'active')
          .trim()
          .toLowerCase();
      if (mStatus == 'removed' || mStatus == 'revoked' || mStatus == 'banned') {
        bannedIds.add(uid);
        activeIds.remove(uid);
        continue;
      }
      if (uid.isNotEmpty) {
        if (!bannedIds.contains(uid)) {
          activeIds.add(uid);
        }
        if (fullName.isNotEmpty) {
          namesById[uid] = fullName;
        }
        if (role == 'owner' || role == 'admin' || role == 'parent') {
          managerIds.add(uid);
        }
      }
    }

    for (final banned in bannedIds) {
      activeIds.remove(banned);
    }

    return FamilyMembershipSnapshot(
      activeMemberIds: activeIds,
      managerIds: managerIds,
      bannedUserIds: bannedIds,
      memberNamesById: namesById,
    );
  }

  static bool _isActorAllowedFamilyRead(
    DocumentSnapshot<Map<String, dynamic>> famSnap,
    String userId,
  ) {
    if (!famSnap.exists) return true;
    final d = famSnap.data() ?? const <String, dynamic>{};
    final banned =
        (d['bannedUserIds'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toSet() ??
        const <String>{};
    if (banned.contains(userId)) return false;
    final members = (d['memberIds'] as List<dynamic>?)
        ?.map((e) => e.toString())
        .toSet();
    if (members != null && members.isNotEmpty && !members.contains(userId)) {
      return false;
    }
    return true;
  }

  Stream<List<TaskEntity>> watchTasks({
    required String userId,
    String? familyId,
  }) {
    final personalStream = _firestore
        .collection('users')
        .doc(userId)
        .collection('personal_tasks')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map(
          (s) => s.docs
              .map((d) => _mapTask(d, null))
              .where((t) => t.createdBy.isEmpty || t.createdBy == userId)
              .toList(),
        );

    if (familyId == null || familyId.isEmpty) {
      return personalStream;
    }

    final familyDocStream = _firestore
        .collection('families')
        .doc(familyId)
        .snapshots();
    final familyTasksRawStream = _firestore
        .collection('families')
        .doc(familyId)
        .collection('tasks')
        .orderBy('createdAt', descending: true)
        .snapshots();

    final familyStream = StreamCombiner.combine2(
      familyDocStream,
      familyTasksRawStream,
      (famSnap, taskSnap) {
        if (!_isActorAllowedFamilyRead(famSnap, userId)) {
          return const <TaskEntity>[];
        }
        return taskSnap.docs
            .map((d) => _mapTask(d, familyId))
            .where(
              (t) =>
                  t.effectiveScope == TaskScope.sharedTask ||
                  t.createdBy == userId,
            )
            .toList();
      },
    );

    return StreamCombiner.combine2(
      familyStream,
      personalStream,
      (fam, pers) => <TaskEntity>[...fam, ...pers],
    );
  }

  DocumentReference<Map<String, dynamic>> _taskRef(
    String userId,
    String? familyId,
    String taskId,
  ) {
    if (familyId == null || familyId.isEmpty) {
      return _firestore
          .collection('users')
          .doc(userId)
          .collection('personal_tasks')
          .doc(taskId);
    }
    return _firestore
        .collection('families')
        .doc(familyId)
        .collection('tasks')
        .doc(taskId);
  }

  CollectionReference<Map<String, dynamic>> _reminderCol(String ownerUid) =>
      _firestore.collection('users').doc(ownerUid).collection('task_reminders');

  DocumentReference<Map<String, dynamic>> _linkedCalendarEventRef({
    required String ownerUid,
    String? familyId,
    required String calendarEventId,
  }) {
    if (familyId != null && familyId.isNotEmpty) {
      return _firestore
          .collection('families')
          .doc(familyId)
          .collection('shared_events')
          .doc(calendarEventId);
    }
    return _firestore
        .collection('users')
        .doc(ownerUid)
        .collection('private_events')
        .doc(calendarEventId);
  }

  Future<void> _cancelTaskReminderArtifacts({
    required TaskEntity task,
    WriteBatch? batch,
  }) async {
    final ownerUid = task.assigneeId.isNotEmpty
        ? task.assigneeId
        : task.createdBy;
    final remCol = _reminderCol(ownerUid);
    final remId =
        task.reminderRecordId ??
        TaskReminderSyncPolicy.reminderRecordId(
          ownerUid: ownerUid,
          taskId: task.id,
          dueAt: task.dueAt,
        );
    if (batch != null) {
      batch.delete(remCol.doc(remId));
      if (task.linkedCalendarEventId != null &&
          task.linkedCalendarEventId!.isNotEmpty) {
        batch.delete(
          _linkedCalendarEventRef(
            ownerUid: ownerUid,
            familyId: task.familyId,
            calendarEventId: task.linkedCalendarEventId!,
          ),
        );
      }
    } else {
      final existingRems = await remCol
          .where('taskId', isEqualTo: task.id)
          .get();
      final b = _firestore.batch();
      b.delete(remCol.doc(remId));
      for (final r in existingRems.docs) {
        b.delete(r.reference);
      }
      if (task.linkedCalendarEventId != null &&
          task.linkedCalendarEventId!.isNotEmpty) {
        b.delete(
          _linkedCalendarEventRef(
            ownerUid: ownerUid,
            familyId: task.familyId,
            calendarEventId: task.linkedCalendarEventId!,
          ),
        );
      }
      await b.commit();
    }

    try {
      await NativeAlarmSchedulerBridge.instance.cancelEventAlarm(
        TaskReminderSyncPolicy.osAlarmId(
          ownerUid: ownerUid,
          taskId: task.id,
          dueAt: task.dueAt,
        ),
      );
      await NativeAlarmSchedulerBridge.instance.cancelEventAlarm(task.id);
    } catch (_) {}
  }

  Future<TaskEntity> createTask({
    required String createdBy,
    required String creatorName,
    String? familyId,
    required String assigneeId,
    required String assigneeName,
    required String title,
    String? description,
    DateTime? dueAt,
    required TaskPriorityLevel priority,
    required TaskRecurrence recurrence,
    TaskScope? scope,
    String? operationId,
    bool linkCalendarEvent = false,
  }) async {
    final validatedRes = TaskCreationValidator.validate(
      createdBy: createdBy,
      assigneeId: assigneeId,
      title: title,
      description: description,
      familyId: familyId,
      explicitScope: scope,
      dueAt: dueAt,
      operationId: operationId,
    );
    final ValidatedTaskCreation val;
    switch (validatedRes) {
      case Err(:final failure):
        throw AppException(
          code: 'VALIDATION_FAILURE',
          message: failure.message,
        );
      case Success(:final value):
        val = value;
    }

    final famSnapshot = await _loadFamilyMembershipSnapshot(val.familyId);
    if (famSnapshot != null) {
      if (!famSnapshot.isActiveMember(val.createdBy)) {
        throw const AppException(
          code: 'PERMISSION_DENIED',
          message: 'Bạn không còn quyền tạo công việc trong hộ gia đình này.',
        );
      }
      if (!famSnapshot.isActiveMember(val.assigneeId)) {
        throw const AppException(
          code: 'VALIDATION_FAILURE',
          message: 'Người được giao việc không còn là thành viên hoạt động.',
        );
      }
    }

    final collectionRef = (val.familyId == null || val.familyId!.isEmpty)
        ? _firestore
              .collection('users')
              .doc(val.createdBy)
              .collection('personal_tasks')
        : _firestore
              .collection('families')
              .doc(val.familyId!)
              .collection('tasks');

    // Anti-double-submit idempotency by `operationId`
    if (val.operationId != null) {
      final dup = await collectionRef
          .where('operationId', isEqualTo: val.operationId)
          .limit(1)
          .get();
      if (dup.docs.isNotEmpty) {
        return _mapTask(dup.docs.first, val.familyId);
      }
    }

    final id = _uuid.v4();
    final now = DateTime.now().toUtc();
    // Self-assigned task auto-accepts; task assigned to another family member starts as `proposed`!
    final initialStatus = val.createdBy == val.assigneeId
        ? TaskWorkflowStatus.accepted
        : TaskWorkflowStatus.proposed;

    final reminderRecordId = val.dueAt != null
        ? TaskReminderSyncPolicy.reminderRecordId(
            ownerUid: val.assigneeId,
            taskId: id,
            dueAt: val.dueAt,
          )
        : null;
    final linkedCalEventId = (linkCalendarEvent && val.dueAt != null)
        ? 'cal_task_${id}_${TaskReminderSyncPolicy.occurrenceKey(val.dueAt)}'
        : null;

    final batch = _firestore.batch();
    final docRef = collectionRef.doc(id);
    batch.set(docRef, {
      'id': id,
      'familyId': val.familyId,
      'scope': val.scope.name,
      'createdBy': val.createdBy,
      'creatorName': creatorName.trim().isEmpty
          ? 'Thành viên'
          : creatorName.trim(),
      'assigneeId': val.assigneeId,
      'assigneeName': assigneeName.trim().isEmpty
          ? 'Thành viên'
          : assigneeName.trim(),
      'title': val.title,
      'description': val.description,
      'dueAt': val.dueAt != null ? Timestamp.fromDate(val.dueAt!) : null,
      'priority': priority.name,
      'status': initialStatus.name,
      'recurrence': recurrence.name,
      if (val.operationId != null) 'operationId': val.operationId,
      if (reminderRecordId != null) 'reminderRecordId': reminderRecordId,
      if (linkedCalEventId != null) 'linkedCalendarEventId': linkedCalEventId,
      'displayOrder': 0,
      'createdAt': Timestamp.fromDate(now),
      'updatedAt': Timestamp.fromDate(now),
      'updatedAtUtc': Timestamp.fromDate(now),
    });

    if (reminderRecordId != null && val.dueAt != null) {
      batch.set(_reminderCol(val.assigneeId).doc(reminderRecordId), {
        'id': reminderRecordId,
        'taskId': id,
        'ownerUid': val.assigneeId,
        'familyId': val.familyId,
        'dueAt': Timestamp.fromDate(val.dueAt!),
        'occurrenceKey': TaskReminderSyncPolicy.occurrenceKey(val.dueAt),
        'status': 'active',
        if (linkedCalEventId != null) 'linkedCalendarEventId': linkedCalEventId,
        'updatedAt': Timestamp.fromDate(now),
      });
    }

    if (linkedCalEventId != null && val.dueAt != null) {
      final calRef = _linkedCalendarEventRef(
        ownerUid: val.assigneeId,
        familyId: val.familyId,
        calendarEventId: linkedCalEventId,
      );
      batch.set(calRef, {
        'id': linkedCalEventId,
        'calendarId': 'primary',
        'ownerId': val.assigneeId,
        'ownerName': assigneeName.trim(),
        'familyId': val.familyId,
        'visibility': (val.familyId != null && val.familyId!.isNotEmpty)
            ? CalendarEventVisibility.sharedEvent.name
            : CalendarEventVisibility.privateEvent.name,
        'title': val.title,
        'description': val.description,
        'startsAt': Timestamp.fromDate(val.dueAt!),
        'endsAt': Timestamp.fromDate(
          val.dueAt!.add(const Duration(minutes: 45)),
        ),
        'isAllDay': false,
        'timeZone': 'Asia/Ho_Chi_Minh',
        'reminderMinutesBefore': 15,
        'syncStatus': CalendarSyncStatus.localOnly.name,
        'linkedTaskId': id,
        'createdAt': Timestamp.fromDate(now),
        'updatedAt': Timestamp.fromDate(now),
      });
    }

    await batch.commit();
    final snap = await docRef.get();
    return _mapTask(snap, val.familyId);
  }

  Future<TaskEntity> _loadAuthoritativeTask(
    String actorUserId,
    TaskEntity fallback,
  ) async {
    final ownerForRef = fallback.createdBy.isNotEmpty
        ? fallback.createdBy
        : actorUserId;
    final ref = _taskRef(ownerForRef, fallback.familyId, fallback.id);
    final snap = await ref.get();
    if (snap.exists) {
      return _mapTask(snap, fallback.familyId);
    }
    if (fallback.isPersonal && fallback.createdBy != actorUserId) {
      final actorRef = _taskRef(actorUserId, null, fallback.id);
      final actorSnap = await actorRef.get();
      if (actorSnap.exists) {
        return _mapTask(actorSnap, null);
      }
    }
    return fallback;
  }

  Future<void> respondToTask({
    required String actorUserId,
    required TaskEntity task,
    required bool accept,
    String? responseNote,
  }) async {
    final authTask = await _loadAuthoritativeTask(actorUserId, task);
    final famSnapshot = await _loadFamilyMembershipSnapshot(authTask.familyId);
    final authRes = TaskAccessPolicy.authorizeStatusChange(
      actorUserId: actorUserId,
      task: authTask,
      family: famSnapshot,
    );
    if (authRes case Err(:final failure)) {
      throw AppException(code: 'PERMISSION_DENIED', message: failure.message);
    }
    if (actorUserId != authTask.assigneeId) {
      throw const AppException(
        code: 'PERMISSION_DENIED',
        message: 'Chỉ người được giao việc mới có thể phản hồi nhiệm vụ.',
      );
    }

    final nextStatus = accept
        ? TaskWorkflowStatus.accepted
        : TaskWorkflowStatus.declined;
    final transitionRes = TaskStateMachine.transition(
      task: authTask,
      nextStatus: nextStatus,
      actorUserId: actorUserId,
    );
    switch (transitionRes) {
      case Err(:final failure):
        throw AppException(
          code: 'VALIDATION_FAILURE',
          message: failure.message,
        );
      case Success(:final value):
        final now = DateTime.now().toUtc();
        final ownerForRef = authTask.createdBy.isNotEmpty
            ? authTask.createdBy
            : actorUserId;
        final ref = _taskRef(ownerForRef, authTask.familyId, authTask.id);
        final batch = _firestore.batch();
        batch.update(ref, {
          'status': nextStatus.name,
          if (responseNote != null) 'responseNote': responseNote,
          'updatedAt': Timestamp.fromDate(now),
          'updatedAtUtc': Timestamp.fromDate(now),
        });
        if (value.shouldCancelRemindersAndCalendar) {
          await _cancelTaskReminderArtifacts(task: authTask, batch: batch);
        }
        await batch.commit();
    }
  }

  Future<void> updateTaskStatus({
    required String actorUserId,
    required TaskEntity task,
    required TaskWorkflowStatus nextStatus,
  }) async {
    final authTask = await _loadAuthoritativeTask(actorUserId, task);
    final famSnapshot = await _loadFamilyMembershipSnapshot(authTask.familyId);
    final authRes = TaskAccessPolicy.authorizeStatusChange(
      actorUserId: actorUserId,
      task: authTask,
      family: famSnapshot,
    );
    if (authRes case Err(:final failure)) {
      throw AppException(code: 'PERMISSION_DENIED', message: failure.message);
    }

    final nowUtc = DateTime.now().toUtc();
    final transitionRes = TaskStateMachine.transition(
      task: authTask,
      nextStatus: nextStatus,
      actorUserId: actorUserId,
      nowUtc: nowUtc,
    );
    final TaskTransitionOutcome outcome;
    switch (transitionRes) {
      case Err(:final failure):
        throw AppException(
          code: 'VALIDATION_FAILURE',
          message: failure.message,
        );
      case Success(:final value):
        outcome = value;
    }

    final batch = _firestore.batch();
    final ownerForRef = authTask.createdBy.isNotEmpty
        ? authTask.createdBy
        : actorUserId;
    final ref = _taskRef(ownerForRef, authTask.familyId, authTask.id);

    final updateData = <String, dynamic>{
      'status': nextStatus.name,
      'updatedAt': Timestamp.fromDate(nowUtc),
      'updatedAtUtc': Timestamp.fromDate(nowUtc),
    };
    if (nextStatus == TaskWorkflowStatus.done) {
      updateData['completedAtUtc'] = Timestamp.fromDate(
        outcome.completedAtUtc!,
      );
      updateData['completedByUid'] = outcome.completedByUid;
    } else if (outcome.isReopen) {
      updateData['completedAtUtc'] = FieldValue.delete();
      updateData['completedByUid'] = FieldValue.delete();
    }
    batch.update(ref, updateData);

    if (outcome.shouldCancelRemindersAndCalendar) {
      await _cancelTaskReminderArtifacts(task: authTask, batch: batch);
    } else if (outcome.isReopen && authTask.dueAt != null) {
      final remOwner = authTask.assigneeId.isNotEmpty
          ? authTask.assigneeId
          : actorUserId;
      final remId = TaskReminderSyncPolicy.reminderRecordId(
        ownerUid: remOwner,
        taskId: authTask.id,
        dueAt: authTask.dueAt,
      );
      batch.set(_reminderCol(remOwner).doc(remId), {
        'id': remId,
        'taskId': authTask.id,
        'ownerUid': remOwner,
        'familyId': authTask.familyId,
        'dueAt': Timestamp.fromDate(authTask.dueAt!),
        'occurrenceKey': TaskReminderSyncPolicy.occurrenceKey(authTask.dueAt),
        'status': 'active',
        'updatedAt': Timestamp.fromDate(nowUtc),
      });
    }

    if (nextStatus == TaskWorkflowStatus.done &&
        authTask.recurrence != TaskRecurrence.none) {
      final nextDue = TaskEntity.computeNextOccurrence(
        authTask.dueAt,
        authTask.recurrence,
      );
      final nextId = _uuid.v4();
      final nextRef = _taskRef(actorUserId, authTask.familyId, nextId);
      final nextRemOwner = authTask.assigneeId.isNotEmpty
          ? authTask.assigneeId
          : actorUserId;
      final nextRemId = nextDue != null
          ? TaskReminderSyncPolicy.reminderRecordId(
              ownerUid: nextRemOwner,
              taskId: nextId,
              dueAt: nextDue,
            )
          : null;
      batch.set(nextRef, {
        'id': nextId,
        'familyId': authTask.familyId,
        'scope': authTask.effectiveScope.name,
        'createdBy': actorUserId,
        'originalCreatorId': authTask.createdBy,
        'creatorName': authTask.creatorName,
        'assigneeId': authTask.assigneeId,
        'assigneeName': authTask.assigneeName,
        'title': authTask.title,
        'description': authTask.description,
        'dueAt': nextDue != null ? Timestamp.fromDate(nextDue) : null,
        'priority': authTask.priority.name,
        'status': TaskWorkflowStatus.accepted.name,
        'recurrence': authTask.recurrence.name,
        if (nextRemId != null) 'reminderRecordId': nextRemId,
        'displayOrder': authTask.displayOrder,
        'createdAt': Timestamp.fromDate(nowUtc),
        'updatedAt': Timestamp.fromDate(nowUtc),
        'updatedAtUtc': Timestamp.fromDate(nowUtc),
      });
      if (nextRemId != null && nextDue != null) {
        batch.set(_reminderCol(nextRemOwner).doc(nextRemId), {
          'id': nextRemId,
          'taskId': nextId,
          'ownerUid': nextRemOwner,
          'familyId': authTask.familyId,
          'dueAt': Timestamp.fromDate(nextDue),
          'occurrenceKey': TaskReminderSyncPolicy.occurrenceKey(nextDue),
          'status': 'active',
          'updatedAt': Timestamp.fromDate(nowUtc),
        });
      }
    }

    await batch.commit();
  }

  Future<void> updateTask({
    required String actorUserId,
    required TaskEntity task,
    required String title,
    String? description,
    DateTime? dueAt,
    bool clearDueAt = false,
    required TaskPriorityLevel priority,
    required TaskRecurrence recurrence,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.length < 2) {
      throw const AppException(
        code: 'VALIDATION',
        message: 'Tên công việc cần ít nhất 2 ký tự.',
      );
    }
    final authTask = await _loadAuthoritativeTask(actorUserId, task);
    final famSnapshot = await _loadFamilyMembershipSnapshot(authTask.familyId);
    final authRes = TaskAccessPolicy.authorizeEditOrDelete(
      actorUserId: actorUserId,
      task: authTask,
      family: famSnapshot,
    );
    if (authRes case Err(:final failure)) {
      throw AppException(code: 'PERMISSION_DENIED', message: failure.message);
    }

    final ownerId = authTask.createdBy.isNotEmpty
        ? authTask.createdBy
        : actorUserId;
    final ref = _taskRef(ownerId, authTask.familyId, authTask.id);
    final nextDue = clearDueAt ? null : (dueAt ?? authTask.dueAt);
    final remOwner = authTask.assigneeId.isNotEmpty
        ? authTask.assigneeId
        : ownerId;
    final nextRemId = (!authTask.isClosed && nextDue != null)
        ? TaskReminderSyncPolicy.reminderRecordId(
            ownerUid: remOwner,
            taskId: authTask.id,
            dueAt: nextDue,
          )
        : null;
    final oldRemId =
        authTask.reminderRecordId ??
        TaskReminderSyncPolicy.reminderRecordId(
          ownerUid: remOwner,
          taskId: authTask.id,
          dueAt: authTask.dueAt,
        );

    final now = DateTime.now().toUtc();
    final batch = _firestore.batch();
    batch.update(ref, {
      'title': cleanTitle,
      'description': description?.trim(),
      'dueAt': nextDue != null ? Timestamp.fromDate(nextDue) : null,
      'priority': priority.name,
      'recurrence': recurrence.name,
      'reminderRecordId': nextRemId,
      'updatedAt': Timestamp.fromDate(now),
      'updatedAtUtc': Timestamp.fromDate(now),
    });

    if (oldRemId != nextRemId) {
      batch.delete(_reminderCol(remOwner).doc(oldRemId));
      try {
        await NativeAlarmSchedulerBridge.instance.cancelEventAlarm(
          TaskReminderSyncPolicy.osAlarmId(
            ownerUid: remOwner,
            taskId: authTask.id,
            dueAt: authTask.dueAt,
          ),
        );
      } catch (_) {}
    }
    if (nextRemId != null && nextDue != null) {
      batch.set(_reminderCol(remOwner).doc(nextRemId), {
        'id': nextRemId,
        'taskId': authTask.id,
        'ownerUid': remOwner,
        'familyId': authTask.familyId,
        'dueAt': Timestamp.fromDate(nextDue),
        'occurrenceKey': TaskReminderSyncPolicy.occurrenceKey(nextDue),
        'status': 'active',
        'updatedAt': Timestamp.fromDate(now),
      });
    }
    await batch.commit();
  }

  Future<void> deleteTask({
    required String actorUserId,
    required TaskEntity task,
  }) async {
    final authTask = await _loadAuthoritativeTask(actorUserId, task);
    final famSnapshot = await _loadFamilyMembershipSnapshot(authTask.familyId);
    final authRes = TaskAccessPolicy.authorizeEditOrDelete(
      actorUserId: actorUserId,
      task: authTask,
      family: famSnapshot,
    );
    if (authRes case Err(:final failure)) {
      throw AppException(code: 'PERMISSION_DENIED', message: failure.message);
    }

    final ownerId = authTask.createdBy.isNotEmpty
        ? authTask.createdBy
        : actorUserId;
    final ref = _taskRef(ownerId, authTask.familyId, authTask.id);
    await _cancelTaskReminderArtifacts(task: authTask);
    await ref.delete();
  }

  Future<int> reassignTasksForDepartedMember({
    required String actorUserId,
    required String familyId,
    required String departedUserId,
    String? preferredFallbackAssigneeId,
  }) async {
    final famSnapshot = await _loadFamilyMembershipSnapshot(familyId);
    if (famSnapshot == null || !famSnapshot.isActiveMember(actorUserId)) {
      throw const AppException(
        code: 'PERMISSION_DENIED',
        message: 'Chỉ thành viên đang hoạt động mới có quyền chuyển giao việc.',
      );
    }

    final tasksCol = _firestore
        .collection('families')
        .doc(familyId)
        .collection('tasks');
    final snap = await tasksCol.get();
    final familyTasks = snap.docs.map((d) => _mapTask(d, familyId)).toList();

    final plans = TaskAccessPolicy.planDepartureReassignment(
      familyTasks: familyTasks,
      departedUserId: departedUserId,
      remainingFamily: famSnapshot,
      preferredFallbackAssigneeId: preferredFallbackAssigneeId,
    );
    if (plans.isEmpty) return 0;

    final now = DateTime.now().toUtc();
    final batch = _firestore.batch();
    for (final plan in plans) {
      batch.update(tasksCol.doc(plan.task.id), {
        'assigneeId': plan.newAssigneeId,
        'assigneeName': plan.newAssigneeName,
        'updatedAt': Timestamp.fromDate(now),
        'updatedAtUtc': Timestamp.fromDate(now),
      });
    }
    await batch.commit();
    return plans.length;
  }

  Future<void> reorderTasks({
    required String actorUserId,
    required List<TaskEntity> reorderedTasks,
  }) async {
    if (reorderedTasks.isEmpty) return;
    final now = DateTime.now().toUtc();
    final famCache = <String, FamilyMembershipSnapshot?>{};
    final batch = _firestore.batch();
    for (final t in reorderedTasks) {
      FamilyMembershipSnapshot? fam;
      if (t.familyId != null && t.familyId!.isNotEmpty) {
        fam = famCache.putIfAbsent(t.familyId!, () => null);
        fam ??= await _loadFamilyMembershipSnapshot(t.familyId);
        famCache[t.familyId!] = fam;
      }
      final authRes = TaskAccessPolicy.authorizeStatusChange(
        actorUserId: actorUserId,
        task: t,
        family: fam,
      );
      if (authRes case Err(:final failure)) {
        throw AppException(code: 'PERMISSION_DENIED', message: failure.message);
      }
      final ownerId = t.createdBy.isNotEmpty ? t.createdBy : actorUserId;
      batch.update(_taskRef(ownerId, t.familyId, t.id), {
        'displayOrder': t.displayOrder,
        'updatedAt': Timestamp.fromDate(now),
        'updatedAtUtc': Timestamp.fromDate(now),
      });
    }
    await batch.commit();
  }
}

class TaskRepositoryImpl implements TaskRepository {
  final TaskRemoteDataSource _remoteDataSource;
  const TaskRepositoryImpl(this._remoteDataSource);

  @override
  Stream<Result<List<TaskEntity>>> watchTasks({
    required String userId,
    String? familyId,
  }) {
    return _remoteDataSource
        .watchTasks(userId: userId, familyId: familyId)
        .map<Result<List<TaskEntity>>>((items) => Success(items))
        .transform(
          StreamTransformer.fromHandlers(
            handleError:
                (
                  Object e,
                  StackTrace _,
                  EventSink<Result<List<TaskEntity>>> sink,
                ) {
                  sink.add(Err(ErrorMapper.map(e)));
                },
          ),
        );
  }

  @override
  Future<Result<TaskEntity>> createTask({
    required String createdBy,
    required String creatorName,
    String? familyId,
    required String assigneeId,
    required String assigneeName,
    required String title,
    String? description,
    DateTime? dueAt,
    required TaskPriorityLevel priority,
    required TaskRecurrence recurrence,
    TaskScope? scope,
    String? operationId,
    bool linkCalendarEvent = false,
  }) async {
    try {
      final t = await _remoteDataSource.createTask(
        createdBy: createdBy,
        creatorName: creatorName,
        familyId: familyId,
        assigneeId: assigneeId,
        assigneeName: assigneeName,
        title: title,
        description: description,
        dueAt: dueAt,
        priority: priority,
        recurrence: recurrence,
        scope: scope,
        operationId: operationId,
        linkCalendarEvent: linkCalendarEvent,
      );
      return Success(t);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> respondToTask({
    required String actorUserId,
    required TaskEntity task,
    required bool accept,
    String? responseNote,
  }) async {
    try {
      await _remoteDataSource.respondToTask(
        actorUserId: actorUserId,
        task: task,
        accept: accept,
        responseNote: responseNote,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> updateTaskStatus({
    required String actorUserId,
    required TaskEntity task,
    required TaskWorkflowStatus nextStatus,
  }) async {
    try {
      await _remoteDataSource.updateTaskStatus(
        actorUserId: actorUserId,
        task: task,
        nextStatus: nextStatus,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> updateTask({
    required String actorUserId,
    required TaskEntity task,
    required String title,
    String? description,
    DateTime? dueAt,
    bool clearDueAt = false,
    required TaskPriorityLevel priority,
    required TaskRecurrence recurrence,
  }) async {
    try {
      await _remoteDataSource.updateTask(
        actorUserId: actorUserId,
        task: task,
        title: title,
        description: description,
        dueAt: dueAt,
        clearDueAt: clearDueAt,
        priority: priority,
        recurrence: recurrence,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> deleteTask({
    required String actorUserId,
    required TaskEntity task,
  }) async {
    try {
      await _remoteDataSource.deleteTask(actorUserId: actorUserId, task: task);
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<int>> reassignTasksForDepartedMember({
    required String actorUserId,
    required String familyId,
    required String departedUserId,
    String? preferredFallbackAssigneeId,
  }) async {
    try {
      final count = await _remoteDataSource.reassignTasksForDepartedMember(
        actorUserId: actorUserId,
        familyId: familyId,
        departedUserId: departedUserId,
        preferredFallbackAssigneeId: preferredFallbackAssigneeId,
      );
      return Success(count);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }

  @override
  Future<Result<void>> reorderTasks({
    required String actorUserId,
    required List<TaskEntity> reorderedTasks,
  }) async {
    try {
      await _remoteDataSource.reorderTasks(
        actorUserId: actorUserId,
        reorderedTasks: reorderedTasks,
      );
      return const Success(null);
    } catch (e) {
      return Err(ErrorMapper.map(e));
    }
  }
}
