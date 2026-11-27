import 'package:equatable/equatable.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/utils/vietnamese_search_matcher.dart';
import '../entities/task_entities.dart';

class ValidatedTaskCreation extends Equatable {
  final String title;
  final String? description;
  final TaskScope scope;
  final String? familyId;
  final String createdBy;
  final String assigneeId;
  final DateTime? dueAt;
  final String? operationId;

  const ValidatedTaskCreation({
    required this.title,
    this.description,
    required this.scope,
    this.familyId,
    required this.createdBy,
    required this.assigneeId,
    this.dueAt,
    this.operationId,
  });

  @override
  List<Object?> get props => [
    title,
    description,
    scope,
    familyId,
    createdBy,
    assigneeId,
    dueAt,
    operationId,
  ];
}

/// Fail-closed validation for task creation/update separating `private` vs `shared`.
abstract final class TaskCreationValidator {
  static Result<ValidatedTaskCreation> validate({
    required String createdBy,
    required String assigneeId,
    required String title,
    String? description,
    String? familyId,
    TaskScope? explicitScope,
    DateTime? dueAt,
    String? operationId,
  }) {
    final cleanCreator = createdBy.trim();
    final cleanAssignee = assigneeId.trim();
    final cleanTitle = title.trim();
    final cleanFamilyId = familyId?.trim();
    final hasFamily = cleanFamilyId != null && cleanFamilyId.isNotEmpty;

    if (cleanCreator.isEmpty || cleanAssignee.isEmpty) {
      return const Err(
        ValidationFailure(
          message: 'Thiếu thông tin người tạo hoặc người thực hiện công việc.',
        ),
      );
    }
    if (cleanTitle.length < 2) {
      return const Err(
        ValidationFailure(message: 'Tên công việc phải có ít nhất 2 ký tự.'),
      );
    }
    if (cleanTitle.length > 200) {
      return const Err(
        ValidationFailure(
          message: 'Tên công việc không được vượt quá 200 ký tự.',
        ),
      );
    }
    if (dueAt != null && (dueAt.year < 2000 || dueAt.year > 2100)) {
      return const Err(
        ValidationFailure(message: 'Thời hạn hoàn thành không hợp lệ.'),
      );
    }

    final resolvedScope =
        explicitScope ??
        (hasFamily ? TaskScope.sharedTask : TaskScope.privateTask);

    if (resolvedScope == TaskScope.privateTask) {
      if (hasFamily) {
        return const Err(
          ValidationFailure(
            message:
                'Công việc riêng tư không thể gán vào phạm vi hộ gia đình.',
          ),
        );
      }
      if (cleanAssignee != cleanCreator) {
        return const Err(
          ValidationFailure(
            message: 'Công việc riêng tư chỉ có thể giao cho chính bạn.',
          ),
        );
      }
    } else if (!hasFamily) {
      return const Err(
        ValidationFailure(
          message: 'Công việc chia sẻ cần thuộc một hộ gia đình hợp lệ.',
        ),
      );
    }

    return Success(
      ValidatedTaskCreation(
        title: cleanTitle,
        description: description?.trim(),
        scope: resolvedScope,
        familyId: resolvedScope == TaskScope.sharedTask ? cleanFamilyId : null,
        createdBy: cleanCreator,
        assigneeId: cleanAssignee,
        dueAt: dueAt,
        operationId: (operationId != null && operationId.trim().isNotEmpty)
            ? operationId.trim()
            : null,
      ),
    );
  }
}

class TaskTransitionOutcome extends Equatable {
  final TaskWorkflowStatus previousStatus;
  final TaskWorkflowStatus nextStatus;
  final DateTime? completedAtUtc;
  final String? completedByUid;
  final bool shouldCancelRemindersAndCalendar;
  final bool isReopen;

  const TaskTransitionOutcome({
    required this.previousStatus,
    required this.nextStatus,
    this.completedAtUtc,
    this.completedByUid,
    required this.shouldCancelRemindersAndCalendar,
    required this.isReopen,
  });

  @override
  List<Object?> get props => [
    previousStatus,
    nextStatus,
    completedAtUtc,
    completedByUid,
    shouldCancelRemindersAndCalendar,
    isReopen,
  ];
}

/// Pure-Dart workflow state machine enforcing valid transitions and consistent
/// `completedAtUtc` / `completedByUid` handling (set on `done`, cleared on reopen).
abstract final class TaskStateMachine {
  static const Map<TaskWorkflowStatus, Set<TaskWorkflowStatus>> _allowedMap =
      <TaskWorkflowStatus, Set<TaskWorkflowStatus>>{
        TaskWorkflowStatus.proposed: <TaskWorkflowStatus>{
          TaskWorkflowStatus.accepted,
          TaskWorkflowStatus.declined,
          TaskWorkflowStatus.inProgress,
        },
        TaskWorkflowStatus.accepted: <TaskWorkflowStatus>{
          TaskWorkflowStatus.inProgress,
          TaskWorkflowStatus.done,
          TaskWorkflowStatus.declined,
        },
        TaskWorkflowStatus.inProgress: <TaskWorkflowStatus>{
          TaskWorkflowStatus.accepted,
          TaskWorkflowStatus.done,
          TaskWorkflowStatus.declined,
        },
        TaskWorkflowStatus.done: <TaskWorkflowStatus>{
          TaskWorkflowStatus.accepted,
          TaskWorkflowStatus.inProgress,
        },
        TaskWorkflowStatus.declined: <TaskWorkflowStatus>{},
      };

  static bool canTransition(TaskWorkflowStatus from, TaskWorkflowStatus to) {
    if (from == to) return false;
    return _allowedMap[from]?.contains(to) ?? false;
  }

  static Result<TaskTransitionOutcome> transition({
    required TaskEntity task,
    required TaskWorkflowStatus nextStatus,
    required String actorUserId,
    DateTime? nowUtc,
  }) {
    if (task.status == nextStatus) {
      return const Err(
        ValidationFailure(
          message:
              'Công việc đã ở trạng thái hiện tại, không cần cập nhật lại.',
        ),
      );
    }
    if (!canTransition(task.status, nextStatus)) {
      final msg = switch (task.status) {
        TaskWorkflowStatus.declined =>
          'Nhiệm vụ đã từ chối/hủy không thể chuyển trực tiếp sang trạng thái khác.',
        TaskWorkflowStatus.done =>
          'Công việc đã xong chỉ có thể mở lại sang Đang làm hoặc Đã nhận.',
        TaskWorkflowStatus.proposed
            when nextStatus == TaskWorkflowStatus.done =>
          'Cần nhận nhiệm vụ trước khi đánh dấu hoàn thành.',
        _ =>
          'Chuyển trạng thái từ ${task.status.name} sang ${nextStatus.name} không hợp lệ.',
      };
      return Err(ValidationFailure(message: msg));
    }

    final cleanActor = actorUserId.trim();
    if (cleanActor.isEmpty) {
      return const Err(
        PermissionDeniedFailure(
          message: 'Không xác định được người thực hiện thao tác.',
        ),
      );
    }

    final tsUtc = (nowUtc ?? DateTime.now()).toUtc();
    final isCompleting = nextStatus == TaskWorkflowStatus.done;
    final isDeclining = nextStatus == TaskWorkflowStatus.declined;
    final isReopening =
        task.status == TaskWorkflowStatus.done &&
        (nextStatus == TaskWorkflowStatus.accepted ||
            nextStatus == TaskWorkflowStatus.inProgress);

    return Success(
      TaskTransitionOutcome(
        previousStatus: task.status,
        nextStatus: nextStatus,
        completedAtUtc: isCompleting ? tsUtc : null,
        completedByUid: isCompleting ? cleanActor : null,
        shouldCancelRemindersAndCalendar: isCompleting || isDeclining,
        isReopen: isReopening,
      ),
    );
  }
}

class FamilyMembershipSnapshot extends Equatable {
  final Set<String> activeMemberIds;
  final Set<String> managerIds;
  final Set<String> bannedUserIds;
  final Map<String, String> memberNamesById;

  const FamilyMembershipSnapshot({
    this.activeMemberIds = const <String>{},
    this.managerIds = const <String>{},
    this.bannedUserIds = const <String>{},
    this.memberNamesById = const <String, String>{},
  });

  bool isActiveMember(String uid) =>
      uid.isNotEmpty &&
      activeMemberIds.contains(uid) &&
      !bannedUserIds.contains(uid);

  bool isManager(String uid) => isActiveMember(uid) && managerIds.contains(uid);

  @override
  List<Object?> get props => [
    activeMemberIds,
    managerIds,
    bannedUserIds,
    memberNamesById,
  ];
}

class TaskReassignmentPlan extends Equatable {
  final TaskEntity task;
  final String newAssigneeId;
  final String newAssigneeName;

  const TaskReassignmentPlan({
    required this.task,
    required this.newAssigneeId,
    required this.newAssigneeName,
  });

  @override
  List<Object?> get props => [task, newAssigneeId, newAssigneeName];
}

/// Pure-Dart RBAC & privacy isolation policy for private vs shared family tasks.
abstract final class TaskAccessPolicy {
  static Result<void> authorizeRead({
    required String actorUserId,
    required TaskEntity task,
    FamilyMembershipSnapshot? family,
  }) {
    if (task.isPersonal || task.effectiveScope == TaskScope.privateTask) {
      if (actorUserId != task.createdBy) {
        return const Err(
          PermissionDeniedFailure(
            message:
                'Bạn không có quyền xem công việc riêng tư của người khác.',
          ),
        );
      }
      return const Success(null);
    }

    if (family != null && !family.isActiveMember(actorUserId)) {
      return const Err(
        PermissionDeniedFailure(
          message:
              'Quyền truy cập công việc nhóm đã bị thu hồi hoặc bạn không còn là thành viên.',
        ),
      );
    }
    return const Success(null);
  }

  static Result<void> authorizeStatusChange({
    required String actorUserId,
    required TaskEntity task,
    FamilyMembershipSnapshot? family,
  }) {
    if (task.isPersonal || task.effectiveScope == TaskScope.privateTask) {
      if (actorUserId != task.createdBy) {
        return const Err(
          PermissionDeniedFailure(
            message: 'Không thể cập nhật công việc riêng tư của người khác.',
          ),
        );
      }
      return const Success(null);
    }

    if (family != null) {
      if (!family.isActiveMember(actorUserId)) {
        return const Err(
          PermissionDeniedFailure(
            message:
                'Thành viên đã bị thu hồi quyền không thể cập nhật công việc nhóm.',
          ),
        );
      }
      if (actorUserId != task.createdBy &&
          actorUserId != task.assigneeId &&
          !family.isManager(actorUserId)) {
        return const Err(
          PermissionDeniedFailure(
            message:
                'Chỉ người tạo, người thực hiện hoặc quản lý nhóm mới được đổi trạng thái.',
          ),
        );
      }
      return const Success(null);
    }

    if (actorUserId != task.createdBy && actorUserId != task.assigneeId) {
      return const Err(
        PermissionDeniedFailure(
          message: 'Bạn không có quyền cập nhật trạng thái công việc này.',
        ),
      );
    }
    return const Success(null);
  }

  static Result<void> authorizeEditOrDelete({
    required String actorUserId,
    required TaskEntity task,
    FamilyMembershipSnapshot? family,
  }) {
    if (task.isPersonal || task.effectiveScope == TaskScope.privateTask) {
      if (actorUserId != task.createdBy) {
        return const Err(
          PermissionDeniedFailure(
            message:
                'Không thể sửa hoặc xóa công việc riêng tư của người khác.',
          ),
        );
      }
      return const Success(null);
    }

    if (family != null && !family.isActiveMember(actorUserId)) {
      return const Err(
        PermissionDeniedFailure(
          message:
              'Thành viên đã bị thu hồi quyền không thể sửa hoặc xóa công việc nhóm.',
        ),
      );
    }

    final creatorStillInFamily =
        family == null || family.isActiveMember(task.createdBy);
    final isManager = family != null && family.isManager(actorUserId);
    final allowed =
        actorUserId == task.createdBy ||
        isManager ||
        (actorUserId == task.assigneeId && !creatorStillInFamily);
    if (!allowed) {
      return const Err(
        PermissionDeniedFailure(
          message:
              'Chỉ người tạo công việc hoặc quản lý nhóm mới có quyền chỉnh sửa hoặc xóa.',
        ),
      );
    }
    return const Success(null);
  }

  static List<TaskReassignmentPlan> planDepartureReassignment({
    required List<TaskEntity> familyTasks,
    required String departedUserId,
    required FamilyMembershipSnapshot remainingFamily,
    String? preferredFallbackAssigneeId,
  }) {
    final activeCandidates =
        remainingFamily.activeMemberIds
            .where(
              (id) =>
                  id != departedUserId &&
                  !remainingFamily.bannedUserIds.contains(id),
            )
            .toList()
          ..sort();
    if (activeCandidates.isEmpty) return const <TaskReassignmentPlan>[];

    String? pickFallbackFor(TaskEntity task) {
      if (preferredFallbackAssigneeId != null &&
          preferredFallbackAssigneeId != departedUserId &&
          remainingFamily.isActiveMember(preferredFallbackAssigneeId)) {
        return preferredFallbackAssigneeId;
      }
      if (task.createdBy != departedUserId &&
          remainingFamily.isActiveMember(task.createdBy)) {
        return task.createdBy;
      }
      for (final mgr in remainingFamily.managerIds) {
        if (mgr != departedUserId && remainingFamily.isActiveMember(mgr)) {
          return mgr;
        }
      }
      return activeCandidates.first;
    }

    final plans = <TaskReassignmentPlan>[];
    for (final t in familyTasks) {
      if (t.isPersonal || t.isClosed) continue;
      if (t.assigneeId != departedUserId) continue;
      final nextId = pickFallbackFor(t);
      if (nextId == null) continue;
      final nextName =
          remainingFamily.memberNamesById[nextId] ?? 'Thành viên nhóm';
      plans.add(
        TaskReassignmentPlan(
          task: t,
          newAssigneeId: nextId,
          newAssigneeName: nextName,
        ),
      );
    }
    return plans;
  }
}

/// Deterministic 1-record-per-occurrence reminder/calendar key helper (`M08.04`).
abstract final class TaskReminderSyncPolicy {
  static String occurrenceKey(DateTime? dueAt) {
    if (dueAt == null) return 'none';
    final u = dueAt.toUtc();
    final y = u.year.toString().padLeft(4, '0');
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    final h = u.hour.toString().padLeft(2, '0');
    final min = u.minute.toString().padLeft(2, '0');
    return '$y$m${d}T$h${min}Z';
  }

  static String reminderRecordId({
    required String ownerUid,
    required String taskId,
    DateTime? dueAt,
  }) {
    final safeUid = ownerUid.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final safeTask = taskId.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return 'taskrem_${safeUid}_${safeTask}_${occurrenceKey(dueAt)}';
  }

  static String osAlarmId({
    required String ownerUid,
    required String taskId,
    DateTime? dueAt,
  }) {
    final safeUid = ownerUid.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final safeTask = taskId.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final raw = 'tskalm_${safeUid}_${safeTask}_${occurrenceKey(dueAt)}';
    return raw.length <= 128 ? raw : raw.substring(0, 128);
  }
}

enum TaskTemporalBucket {
  overdue(0, 'Quá hạn'),
  today(1, 'Hôm nay'),
  upcoming(2, 'Sắp tới'),
  noDue(3, 'Không đặt hạn'),
  closed(4, 'Đã hoàn thành / Hủy');

  final int rank;
  final String labelVi;
  const TaskTemporalBucket(this.rank, this.labelVi);
}

/// Stable urgency sorting, assignee filtering, reorder planning, and
/// Vietnamese accent-insensitive search for Tasks Board (`M08.05`).
abstract final class TaskBoardEngine {
  static bool isSameLocalDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static TaskTemporalBucket classifyBucket(
    TaskEntity task,
    DateTime referenceNow,
  ) {
    if (task.isClosed) return TaskTemporalBucket.closed;
    final due = task.dueAt;
    if (due == null) return TaskTemporalBucket.noDue;
    if (due.isBefore(referenceNow)) return TaskTemporalBucket.overdue;
    if (isSameLocalDay(due, referenceNow)) return TaskTemporalBucket.today;
    return TaskTemporalBucket.upcoming;
  }

  static int _priorityRank(TaskPriorityLevel p) => switch (p) {
    TaskPriorityLevel.high => 0,
    TaskPriorityLevel.medium => 1,
    TaskPriorityLevel.low => 2,
  };

  static int _workflowRank(TaskWorkflowStatus s) => switch (s) {
    TaskWorkflowStatus.proposed => 0,
    TaskWorkflowStatus.inProgress => 1,
    TaskWorkflowStatus.accepted => 2,
    TaskWorkflowStatus.done => 3,
    TaskWorkflowStatus.declined => 4,
  };

  static List<TaskEntity> sortStable(
    List<TaskEntity> input, {
    required DateTime referenceNow,
  }) {
    final out = List<TaskEntity>.of(input);
    out.sort((a, b) {
      final ba = classifyBucket(a, referenceNow).rank;
      final bb = classifyBucket(b, referenceNow).rank;
      if (ba != bb) return ba.compareTo(bb);

      if (a.displayOrder != b.displayOrder &&
          (a.displayOrder > 0 || b.displayOrder > 0)) {
        if (a.displayOrder > 0 && b.displayOrder > 0) {
          return a.displayOrder.compareTo(b.displayOrder);
        }
        return a.displayOrder > 0 ? -1 : 1;
      }

      final sr = _workflowRank(a.status).compareTo(_workflowRank(b.status));
      if (sr != 0) return sr;

      final pr = _priorityRank(a.priority).compareTo(_priorityRank(b.priority));
      if (pr != 0) return pr;

      final aDue = a.dueAt ?? DateTime(2099);
      final bDue = b.dueAt ?? DateTime(2099);
      final dueCmp = aDue.compareTo(bDue);
      if (dueCmp != 0) return dueCmp;

      return a.id.compareTo(b.id);
    });
    return out;
  }

  static List<TaskEntity> filterSearchAndSort(
    List<TaskEntity> allTasks, {
    String assigneeFilter = 'all',
    String statusFilter = 'all',
    String searchQuery = '',
    required DateTime referenceNow,
  }) {
    final q = searchQuery.trim();
    final filtered = allTasks.where((t) {
      if (assigneeFilter != 'all' && t.assigneeId != assigneeFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final matches = VietnameseSearchMatcher.matchesAny(q, [
          t.title,
          t.description,
          t.assigneeName,
          t.creatorName,
        ]);
        if (!matches) return false;
      }
      return switch (statusFilter) {
        'open' =>
          t.status == TaskWorkflowStatus.proposed ||
              t.status == TaskWorkflowStatus.accepted ||
              t.status == TaskWorkflowStatus.inProgress,
        'today' =>
          !t.isClosed &&
              t.dueAt != null &&
              isSameLocalDay(t.dueAt!, referenceNow),
        'overdue' =>
          !t.isClosed && t.dueAt != null && t.dueAt!.isBefore(referenceNow),
        'done' => t.status == TaskWorkflowStatus.done,
        _ => true,
      };
    }).toList();

    return sortStable(filtered, referenceNow: referenceNow);
  }

  /// Reorders an ordered slice cleanly, returning updated sequential `displayOrder` values (`1..N`).
  static List<TaskEntity> reorderWithinList({
    required List<TaskEntity> orderedTasks,
    required int oldIndex,
    required int newIndex,
  }) {
    if (oldIndex < 0 ||
        oldIndex >= orderedTasks.length ||
        newIndex < 0 ||
        newIndex > orderedTasks.length) {
      return orderedTasks;
    }
    final mutable = List<TaskEntity>.of(orderedTasks);
    var targetIndex = newIndex;
    if (targetIndex > oldIndex) {
      targetIndex -= 1;
    }
    targetIndex = targetIndex.clamp(0, mutable.length - 1);
    final moved = mutable.removeAt(oldIndex);
    mutable.insert(targetIndex, moved);
    return [
      for (var i = 0; i < mutable.length; i++)
        mutable[i].copyWith(displayOrder: i + 1),
    ];
  }
}
