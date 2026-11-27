import 'dart:async';
import 'dart:isolate';

Future<R> runBackupCryptoTask<R>(FutureOr<R> Function() task) =>
    Isolate.run(task);
