import 'dart:async';

Future<R> runBackupCryptoTask<R>(FutureOr<R> Function() task) =>
    Future<R>.sync(task);
