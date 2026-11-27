import 'failure.dart';

class AppException implements Exception {
  final String code;
  final String message;
  final String? correlationId;
  final bool? retryable;

  const AppException({
    required this.code,
    required this.message,
    this.correlationId,
    this.retryable,
  });

  @override
  String toString() => 'AppException($code): $message';
}

sealed class Result<T> {
  const Result();

  bool get isSuccess => this is Success<T>;
  bool get isFailure => this is Err<T>;

  T? get valueOrNull => switch (this) {
    Success<T>(:final value) => value,
    Err<T>() => null,
  };

  Failure? get failureOrNull => switch (this) {
    Success<T>() => null,
    Err<T>(:final failure) => failure,
  };

  Result<R> map<R>(R Function(T value) transform) => switch (this) {
    Success<T>(:final value) => Success<R>(transform(value)),
    Err<T>(:final failure) => Err<R>(failure),
  };

  Result<T> mapFailure(Failure Function(Failure failure) transform) =>
      switch (this) {
        Success<T>() => this,
        Err<T>(:final failure) => Err<T>(transform(failure)),
      };

  R fold<R>(
    R Function(Failure failure) onFailure,
    R Function(T value) onSuccess,
  ) {
    final self = this;
    if (self is Success<T>) {
      return onSuccess(self.value);
    }
    return onFailure((self as Err<T>).failure);
  }
}

final class Success<T> extends Result<T> {
  final T value;
  const Success(this.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Success<T> &&
          other.runtimeType == runtimeType &&
          other.value == value);

  @override
  int get hashCode => value.hashCode;
}

final class Err<T> extends Result<T> {
  final Failure failure;
  const Err(this.failure);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Err<T> &&
          other.runtimeType == runtimeType &&
          other.failure == failure);

  @override
  int get hashCode => failure.hashCode;
}
