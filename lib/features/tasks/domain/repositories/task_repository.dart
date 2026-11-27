import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/usecases/usecase.dart';
import '../entities/task_entities.dart';
import '../services/task_domain_policies.dart';

abstract interface class TaskRepository {
  Stream<Result<List<TaskEntity>>> watchTasks({
    required String userId,
    String? familyId,
  });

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
  });

  Future<Result<void>> respondToTask({
    required String actorUserId,
    required TaskEntity task,
    required bool accept,
    String? responseNote,
  });

  Future<Result<void>> updateTaskStatus({
    required String actorUserId,
    required TaskEntity task,
    required TaskWorkflowStatus nextStatus,
  });

  Future<Result<void>> updateTask({
    required String actorUserId,
    required TaskEntity task,
    required String title,
    String? description,
    DateTime? dueAt,
    bool clearDueAt = false,
    required TaskPriorityLevel priority,
    required TaskRecurrence recurrence,
  });

  Future<Result<void>> deleteTask({
    required String actorUserId,
    required TaskEntity task,
  });

  Future<Result<int>> reassignTasksForDepartedMember({
    required String actorUserId,
    required String familyId,
    required String departedUserId,
    String? preferredFallbackAssigneeId,
  });

  Future<Result<void>> reorderTasks({
    required String actorUserId,
    required List<TaskEntity> reorderedTasks,
  });
}

final class CreateTaskParams {
  final String createdBy;
  final String creatorName;
  final String? familyId;
  final String assigneeId;
  final String assigneeName;
  final String title;
  final String? description;
  final DateTime? dueAt;
  final TaskPriorityLevel priority;
  final TaskRecurrence recurrence;
  final TaskScope? scope;
  final String? operationId;
  final bool linkCalendarEvent;

  const CreateTaskParams({
    required this.createdBy,
    required this.creatorName,
    this.familyId,
    required this.assigneeId,
    required this.assigneeName,
    required this.title,
    this.description,
    this.dueAt,
    this.priority = TaskPriorityLevel.medium,
    this.recurrence = TaskRecurrence.none,
    this.scope,
    this.operationId,
    this.linkCalendarEvent = false,
  });
}

class CreateTaskUseCase implements UseCase<TaskEntity, CreateTaskParams> {
  final TaskRepository _repository;
  const CreateTaskUseCase(this._repository);

  @override
  Future<Result<TaskEntity>> call(CreateTaskParams params) async {
    final validatedRes = TaskCreationValidator.validate(
      createdBy: params.createdBy,
      assigneeId: params.assigneeId,
      title: params.title,
      description: params.description,
      familyId: params.familyId,
      explicitScope: params.scope,
      dueAt: params.dueAt,
      operationId: params.operationId,
    );
    switch (validatedRes) {
      case Err(:final failure):
        return Err(failure);
      case Success(:final value):
        return _repository.createTask(
          createdBy: value.createdBy,
          creatorName: params.creatorName.trim().isEmpty
              ? 'Thành viên'
              : params.creatorName.trim(),
          familyId: value.familyId,
          assigneeId: value.assigneeId,
          assigneeName: params.assigneeName.trim().isEmpty
              ? 'Thành viên'
              : params.assigneeName.trim(),
          title: value.title,
          description: value.description,
          dueAt: value.dueAt,
          priority: params.priority,
          recurrence: params.recurrence,
          scope: value.scope,
          operationId: value.operationId,
          linkCalendarEvent: params.linkCalendarEvent,
        );
    }
  }
}

final class RespondToTaskParams {
  final String actorUserId;
  final TaskEntity task;
  final bool accept;
  final String? responseNote;

  const RespondToTaskParams({
    required this.actorUserId,
    required this.task,
    required this.accept,
    this.responseNote,
  });
}

class RespondToTaskUseCase implements UseCase<void, RespondToTaskParams> {
  final TaskRepository _repository;
  const RespondToTaskUseCase(this._repository);

  @override
  Future<Result<void>> call(RespondToTaskParams params) async {
    // Domain invariant (Section 7.2): Only the assigned recipient can accept or decline a task!
    if (params.actorUserId != params.task.assigneeId) {
      return const Err(
        PermissionDeniedFailure(
          message:
              'Chỉ người được giao việc mới có quyền chấp nhận hoặc từ chối nhiệm vụ.',
        ),
      );
    }
    return _repository.respondToTask(
      actorUserId: params.actorUserId,
      task: params.task,
      accept: params.accept,
      responseNote: params.responseNote?.trim(),
    );
  }
}
