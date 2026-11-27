import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/services/native_alarm_scheduler_bridge.dart';
import '../../domain/entities/task_entities.dart';
import '../../domain/repositories/task_repository.dart';
import '../../domain/services/task_domain_policies.dart';

sealed class TaskEvent extends Equatable {
  const TaskEvent();

  @override
  List<Object?> get props => [];
}

final class TasksWatchStarted extends TaskEvent {
  final String userId;
  final String? familyId;

  const TasksWatchStarted({required this.userId, this.familyId});

  @override
  List<Object?> get props => [userId, familyId];
}

final class TaskCreateSubmitted extends TaskEvent {
  final CreateTaskParams params;
  const TaskCreateSubmitted(this.params);

  @override
  List<Object?> get props => [params];
}

final class TaskResponseSubmitted extends TaskEvent {
  final RespondToTaskParams params;
  const TaskResponseSubmitted(this.params);

  @override
  List<Object?> get props => [params];
}

final class TaskStatusChanged extends TaskEvent {
  final String actorUserId;
  final TaskEntity task;
  final TaskWorkflowStatus nextStatus;

  const TaskStatusChanged({
    required this.actorUserId,
    required this.task,
    required this.nextStatus,
  });

  @override
  List<Object?> get props => [actorUserId, task, nextStatus];
}

final class TaskUpdated extends TaskEvent {
  final String actorUserId;
  final TaskEntity task;
  final String title;
  final String? description;
  final DateTime? dueAt;
  final bool clearDueAt;
  final TaskPriorityLevel priority;
  final TaskRecurrence recurrence;

  const TaskUpdated({
    required this.actorUserId,
    required this.task,
    required this.title,
    this.description,
    this.dueAt,
    this.clearDueAt = false,
    required this.priority,
    required this.recurrence,
  });

  @override
  List<Object?> get props => [
    actorUserId,
    task,
    title,
    description,
    dueAt,
    clearDueAt,
    priority,
    recurrence,
  ];
}

final class TaskDeleted extends TaskEvent {
  final String actorUserId;
  final TaskEntity task;

  const TaskDeleted({required this.actorUserId, required this.task});

  @override
  List<Object?> get props => [actorUserId, task];
}

final class TaskReordered extends TaskEvent {
  final String actorUserId;
  final List<TaskEntity> reorderedTasks;

  const TaskReordered({
    required this.actorUserId,
    required this.reorderedTasks,
  });

  @override
  List<Object?> get props => [actorUserId, reorderedTasks];
}

final class TaskDepartedMemberReassigned extends TaskEvent {
  final String actorUserId;
  final String familyId;
  final String departedUserId;
  final String? preferredFallbackAssigneeId;

  const TaskDepartedMemberReassigned({
    required this.actorUserId,
    required this.familyId,
    required this.departedUserId,
    this.preferredFallbackAssigneeId,
  });

  @override
  List<Object?> get props => [
    actorUserId,
    familyId,
    departedUserId,
    preferredFallbackAssigneeId,
  ];
}

final class TaskState extends Equatable {
  final bool isLoading;
  final List<TaskEntity> tasks;
  final Failure? failure;
  final String? message;

  const TaskState({
    this.isLoading = false,
    this.tasks = const [],
    this.failure,
    this.message,
  });

  TaskState copyWith({
    bool? isLoading,
    List<TaskEntity>? tasks,
    Failure? failure,
    bool clearFailure = false,
    String? message,
    bool clearMessage = false,
  }) {
    return TaskState(
      isLoading: isLoading ?? this.isLoading,
      tasks: tasks != null ? List.unmodifiable(tasks) : this.tasks,
      failure: clearFailure ? null : (failure ?? this.failure),
      message: clearMessage ? null : (message ?? this.message),
    );
  }

  @override
  List<Object?> get props => [isLoading, tasks, failure, message];
}

class TaskBloc extends Bloc<TaskEvent, TaskState> {
  final TaskRepository _repository;
  final CreateTaskUseCase _createTask;
  final RespondToTaskUseCase _respondToTask;
  final Set<String> _handledCreateOperationIds = <String>{};

  TaskBloc({
    required TaskRepository repository,
    required CreateTaskUseCase createTask,
    required RespondToTaskUseCase respondToTask,
  }) : _repository = repository,
       _createTask = createTask,
       _respondToTask = respondToTask,
       super(const TaskState()) {
    on<TasksWatchStarted>(_onWatchStarted, transformer: restartable());
    on<TaskCreateSubmitted>(_onCreateTask, transformer: sequential());
    on<TaskResponseSubmitted>(_onRespondTask, transformer: sequential());
    on<TaskStatusChanged>(_onStatusChanged, transformer: sequential());
    on<TaskUpdated>(_onTaskUpdated, transformer: sequential());
    on<TaskDeleted>(_onTaskDeleted, transformer: sequential());
    on<TaskReordered>(_onTaskReordered, transformer: sequential());
    on<TaskDepartedMemberReassigned>(
      _onDepartedMemberReassigned,
      transformer: sequential(),
    );
  }

  Future<void> _onWatchStarted(
    TasksWatchStarted event,
    Emitter<TaskState> emit,
  ) async {
    emit(
      state.copyWith(isLoading: true, clearFailure: true, clearMessage: true),
    );
    await emit.forEach<Result<List<TaskEntity>>>(
      _repository.watchTasks(userId: event.userId, familyId: event.familyId),
      onData: (res) => res.fold(
        (f) => state.copyWith(isLoading: false, failure: f, clearMessage: true),
        (items) => state.copyWith(
          isLoading: false,
          tasks: items,
          clearFailure: true,
          clearMessage: true,
        ),
      ),
    );
  }

  Future<void> _syncTaskReminderAlarm(
    TaskEntity task, {
    DateTime? previousDueAt,
  }) async {
    try {
      final ownerUid = task.assigneeId.trim().isNotEmpty
          ? task.assigneeId.trim()
          : task.createdBy.trim();
      if (ownerUid.isEmpty) return;

      if (previousDueAt != null && previousDueAt != task.dueAt) {
        await NativeAlarmSchedulerBridge.instance.cancelEventAlarm(
          TaskReminderSyncPolicy.osAlarmId(
            ownerUid: ownerUid,
            taskId: task.id,
            dueAt: previousDueAt,
          ),
        );
      }

      final currentAlarmId = TaskReminderSyncPolicy.osAlarmId(
        ownerUid: ownerUid,
        taskId: task.id,
        dueAt: task.dueAt,
      );
      if (task.isClosed || task.dueAt == null) {
        await NativeAlarmSchedulerBridge.instance.cancelEventAlarm(
          currentAlarmId,
        );
        await NativeAlarmSchedulerBridge.instance.cancelEventAlarm(task.id);
        return;
      }

      final now = DateTime.now();
      if (task.dueAt!.isAfter(now.add(const Duration(seconds: 30)))) {
        await NativeAlarmSchedulerBridge.instance.scheduleEventAlarm(
          eventId: currentAlarmId,
          title: task.title,
          subtitle: 'Nhắc hạn công việc',
          eventStartsAt: task.dueAt!,
          minutesBefore: 15,
          fullScreen: false,
        );
      }
    } catch (_) {}
  }

  Future<void> _onCreateTask(
    TaskCreateSubmitted event,
    Emitter<TaskState> emit,
  ) async {
    final opId = event.params.operationId?.trim();
    if (opId != null &&
        opId.isNotEmpty &&
        !_handledCreateOperationIds.add(opId)) {
      return;
    }
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _createTask(event.params);
    TaskEntity? created;
    res.fold(
      (f) {
        if (opId != null && opId.isNotEmpty) {
          _handledCreateOperationIds.remove(opId);
        }
        emit(state.copyWith(failure: f, clearMessage: true));
      },
      (task) {
        created = task;
        emit(state.copyWith(message: 'Đã tạo công việc mới.'));
      },
    );
    if (created != null) {
      await _syncTaskReminderAlarm(created!);
    }
  }

  Future<void> _onRespondTask(
    TaskResponseSubmitted event,
    Emitter<TaskState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _respondToTask(event.params);
    var ok = false;
    res.fold((f) => emit(state.copyWith(failure: f, clearMessage: true)), (_) {
      ok = true;
      emit(
        state.copyWith(
          message: event.params.accept
              ? 'Đã nhận nhiệm vụ.'
              : 'Đã từ chối nhiệm vụ.',
        ),
      );
    });
    if (ok && !event.params.accept) {
      await _syncTaskReminderAlarm(
        event.params.task.copyWith(status: TaskWorkflowStatus.declined),
      );
    }
  }

  Future<void> _onStatusChanged(
    TaskStatusChanged event,
    Emitter<TaskState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.updateTaskStatus(
      actorUserId: event.actorUserId,
      task: event.task,
      nextStatus: event.nextStatus,
    );
    var ok = false;
    res.fold((f) => emit(state.copyWith(failure: f, clearMessage: true)), (_) {
      ok = true;
      emit(
        state.copyWith(
          message:
              event.nextStatus == TaskWorkflowStatus.done &&
                  event.task.recurrence != TaskRecurrence.none
              ? 'Đã hoàn thành và tự động tạo kỳ lặp tiếp theo.'
              : 'Đã cập nhật tiến độ công việc.',
        ),
      );
    });
    if (ok) {
      await _syncTaskReminderAlarm(
        event.task.copyWith(status: event.nextStatus),
      );
    }
  }

  Future<void> _onTaskUpdated(
    TaskUpdated event,
    Emitter<TaskState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.updateTask(
      actorUserId: event.actorUserId,
      task: event.task,
      title: event.title,
      description: event.description,
      dueAt: event.dueAt,
      clearDueAt: event.clearDueAt,
      priority: event.priority,
      recurrence: event.recurrence,
    );
    var ok = false;
    res.fold((f) => emit(state.copyWith(failure: f, clearMessage: true)), (_) {
      ok = true;
      emit(state.copyWith(message: 'Đã cập nhật công việc.'));
    });
    if (ok) {
      await _syncTaskReminderAlarm(
        event.task.copyWith(
          title: event.title,
          dueAt: event.dueAt,
          clearDueAt: event.clearDueAt,
          priority: event.priority,
          recurrence: event.recurrence,
        ),
        previousDueAt: event.task.dueAt,
      );
    }
  }

  Future<void> _onTaskDeleted(
    TaskDeleted event,
    Emitter<TaskState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.deleteTask(
      actorUserId: event.actorUserId,
      task: event.task,
    );
    var ok = false;
    res.fold((f) => emit(state.copyWith(failure: f, clearMessage: true)), (_) {
      ok = true;
      emit(state.copyWith(message: 'Đã xóa công việc "${event.task.title}".'));
    });
    if (ok) {
      await _syncTaskReminderAlarm(
        event.task.copyWith(status: TaskWorkflowStatus.declined),
      );
    }
  }

  Future<void> _onTaskReordered(
    TaskReordered event,
    Emitter<TaskState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.reorderTasks(
      actorUserId: event.actorUserId,
      reorderedTasks: event.reorderedTasks,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f, clearMessage: true)),
      (_) => emit(state.copyWith(message: 'Đã lưu thứ tự công việc.')),
    );
  }

  Future<void> _onDepartedMemberReassigned(
    TaskDepartedMemberReassigned event,
    Emitter<TaskState> emit,
  ) async {
    emit(state.copyWith(clearFailure: true, clearMessage: true));
    final res = await _repository.reassignTasksForDepartedMember(
      actorUserId: event.actorUserId,
      familyId: event.familyId,
      departedUserId: event.departedUserId,
      preferredFallbackAssigneeId: event.preferredFallbackAssigneeId,
    );
    res.fold(
      (f) => emit(state.copyWith(failure: f, clearMessage: true)),
      (count) => emit(
        state.copyWith(
          message: count > 0
              ? 'Đã chuyển giao $count công việc sang thành viên còn lại.'
              : 'Không có công việc mở cần chuyển giao.',
        ),
      ),
    );
  }
}
