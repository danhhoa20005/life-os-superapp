import 'package:equatable/equatable.dart';

enum TaskWorkflowStatus { proposed, accepted, declined, inProgress, done }

enum TaskRecurrence { none, daily, weekly, monthly }

enum TaskPriorityLevel { low, medium, high }

enum TaskScope { privateTask, sharedTask }

class TaskEntity extends Equatable {
  final String id;
  final String? familyId;
  final String createdBy;
  final String creatorName;
  final String assigneeId;
  final String assigneeName;
  final String title;
  final String? description;
  final DateTime? dueAt;
  final TaskPriorityLevel priority;
  final TaskWorkflowStatus status;
  final TaskRecurrence recurrence;
  final String? responseNote;
  final TaskScope? scope;
  final DateTime? completedAtUtc;
  final String? completedByUid;
  final String? operationId;
  final String? reminderRecordId;
  final String? linkedCalendarEventId;
  final int displayOrder;
  final DateTime? updatedAtUtc;

  const TaskEntity({
    required this.id,
    this.familyId,
    required this.createdBy,
    required this.creatorName,
    required this.assigneeId,
    required this.assigneeName,
    required this.title,
    this.description,
    this.dueAt,
    this.priority = TaskPriorityLevel.medium,
    required this.status,
    this.recurrence = TaskRecurrence.none,
    this.responseNote,
    this.scope,
    this.completedAtUtc,
    this.completedByUid,
    this.operationId,
    this.reminderRecordId,
    this.linkedCalendarEventId,
    this.displayOrder = 0,
    this.updatedAtUtc,
  });

  TaskScope get effectiveScope =>
      scope ??
      ((familyId == null || familyId!.isEmpty)
          ? TaskScope.privateTask
          : TaskScope.sharedTask);

  bool get isPersonal =>
      effectiveScope == TaskScope.privateTask ||
      familyId == null ||
      familyId!.isEmpty;

  bool get isCompleted => status == TaskWorkflowStatus.done;

  bool get isClosed =>
      status == TaskWorkflowStatus.done ||
      status == TaskWorkflowStatus.declined;

  TaskEntity copyWith({
    String? familyId,
    String? assigneeId,
    String? assigneeName,
    String? title,
    String? description,
    DateTime? dueAt,
    bool clearDueAt = false,
    TaskPriorityLevel? priority,
    TaskWorkflowStatus? status,
    TaskRecurrence? recurrence,
    String? responseNote,
    TaskScope? scope,
    DateTime? completedAtUtc,
    String? completedByUid,
    bool clearCompletion = false,
    String? operationId,
    String? reminderRecordId,
    String? linkedCalendarEventId,
    bool clearLinkedCalendarEvent = false,
    int? displayOrder,
    DateTime? updatedAtUtc,
  }) {
    return TaskEntity(
      id: id,
      familyId: familyId ?? this.familyId,
      createdBy: createdBy,
      creatorName: creatorName,
      assigneeId: assigneeId ?? this.assigneeId,
      assigneeName: assigneeName ?? this.assigneeName,
      title: title ?? this.title,
      description: description ?? this.description,
      dueAt: clearDueAt ? null : (dueAt ?? this.dueAt),
      priority: priority ?? this.priority,
      status: status ?? this.status,
      recurrence: recurrence ?? this.recurrence,
      responseNote: responseNote ?? this.responseNote,
      scope: scope ?? this.scope,
      completedAtUtc: clearCompletion
          ? null
          : (completedAtUtc ?? this.completedAtUtc),
      completedByUid: clearCompletion
          ? null
          : (completedByUid ?? this.completedByUid),
      operationId: operationId ?? this.operationId,
      reminderRecordId: reminderRecordId ?? this.reminderRecordId,
      linkedCalendarEventId: clearLinkedCalendarEvent
          ? null
          : (linkedCalendarEventId ?? this.linkedCalendarEventId),
      displayOrder: displayOrder ?? this.displayOrder,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }

  static int _daysInMonth(int year, int month) {
    return switch (month) {
      1 || 3 || 5 || 7 || 8 || 10 || 12 => 31,
      4 || 6 || 9 || 11 => 30,
      2 => (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0) ? 29 : 28,
      _ => 30,
    };
  }

  /// Computes next due date for recurring tasks cleanly in pure Dart,
  /// preserving UTC/local mode and clamping month-end dates (`Jan 31 -> Feb 28/29`).
  static DateTime? computeNextOccurrence(
    DateTime? currentDue,
    TaskRecurrence recurrence,
  ) {
    if (recurrence == TaskRecurrence.none) return null;
    final base = currentDue ?? DateTime.now();
    switch (recurrence) {
      case TaskRecurrence.daily:
        return base.isUtc
            ? DateTime.utc(
                base.year,
                base.month,
                base.day + 1,
                base.hour,
                base.minute,
                base.second,
                base.millisecond,
                base.microsecond,
              )
            : DateTime(
                base.year,
                base.month,
                base.day + 1,
                base.hour,
                base.minute,
                base.second,
                base.millisecond,
                base.microsecond,
              );
      case TaskRecurrence.weekly:
        return base.isUtc
            ? DateTime.utc(
                base.year,
                base.month,
                base.day + 7,
                base.hour,
                base.minute,
                base.second,
                base.millisecond,
                base.microsecond,
              )
            : DateTime(
                base.year,
                base.month,
                base.day + 7,
                base.hour,
                base.minute,
                base.second,
                base.millisecond,
                base.microsecond,
              );
      case TaskRecurrence.monthly:
        final nextMonthZero = base.month;
        final targetYear = base.year + (nextMonthZero ~/ 12);
        final targetMonth = (nextMonthZero % 12) + 1;
        final maxDay = _daysInMonth(targetYear, targetMonth);
        final targetDay = base.day > maxDay ? maxDay : base.day;
        return base.isUtc
            ? DateTime.utc(
                targetYear,
                targetMonth,
                targetDay,
                base.hour,
                base.minute,
                base.second,
                base.millisecond,
                base.microsecond,
              )
            : DateTime(
                targetYear,
                targetMonth,
                targetDay,
                base.hour,
                base.minute,
                base.second,
                base.millisecond,
                base.microsecond,
              );
      case TaskRecurrence.none:
        return null;
    }
  }

  @override
  List<Object?> get props => [
    id,
    familyId,
    createdBy,
    creatorName,
    assigneeId,
    assigneeName,
    title,
    description,
    dueAt,
    priority,
    status,
    recurrence,
    responseNote,
    scope,
    completedAtUtc,
    completedByUid,
    operationId,
    reminderRecordId,
    linkedCalendarEventId,
    displayOrder,
    updatedAtUtc,
  ];
}
