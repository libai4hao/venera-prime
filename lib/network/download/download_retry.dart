part of '../download.dart';

@visibleForTesting
bool forceSafPathForTest = false;

@visibleForTesting
int downloadRetryAttemptsForTest = 6;

@visibleForTesting
Duration Function(int attempt)? downloadRetryDelayForTest;

Future<Res<T>> _runWithRetry<T>(
  Future<T> Function() task, {
  int? retry,
  bool Function()? shouldContinue,
}) async {
  final attempts = retry ?? downloadRetryAttemptsForTest;
  for (var i = 0; i < attempts; i++) {
    if (shouldContinue != null && !shouldContinue()) {
      return const Res.error("Canceled");
    }
    try {
      return Res(await task());
    } catch (e) {
      if (i == attempts - 1) {
        return Res.error(formatUserError(e));
      }
      final delay =
          downloadRetryDelayForTest?.call(i) ??
          Duration(seconds: (i + 1).clamp(1, 30));
      await Future.delayed(delay);
    }
  }
  throw UnimplementedError();
}
