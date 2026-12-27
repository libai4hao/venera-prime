part of '../download.dart';

abstract class DownloadTask with ChangeNotifier {
  Future<void>? _activeRun;
  bool _resumeRequested = false;
  bool _manualPaused = false;

  /// Includes final library/queue persistence, even after the row disappears.
  Future<void> get settled => _activeRun ?? Future<void>.value();

  void _runSerialized(
    Future<void> Function() action,
    void Function(String) onError,
  ) {
    if (_activeRun != null) {
      if (isPaused) _resumeRequested = true;
      return;
    }
    _resumeRequested = false;
    _activeRun = Future<void>.sync(action)
        .catchError((Object error, StackTrace stack) {
          onError('Error: $error');
          Log.error('Download', error, stack);
        })
        .whenComplete(() {
          _activeRun = null;
          if (_resumeRequested) resume();
        });
  }

  BackgroundTask? _backgroundTask;

  String get backgroundTaskKey => 'download:${comicType.value}:$id';

  int get completedUnits => 0;
  int? get totalUnits => null;

  /// Queue restoration and direct resume calls share the same task record.
  void trackBackgroundTask({bool queued = false}) {
    if (_backgroundTask?.isRunning != true) {
      _backgroundTask = BackgroundTasks.instance.start(
        backgroundTaskKey,
        'Download: $title',
        cancellable: true,
      )..onCancel = cancel;
    }
    _updateBackgroundTask(queued: queued);
  }

  void _updateBackgroundTask({bool queued = false}) {
    final task = _backgroundTask;
    if (task == null || !task.isRunning) return;
    task.update(
      completed: completedUnits,
      total: totalUnits,
      message: task.cancelRequested
          ? 'Cancelling...'
          : queued
          ? 'Queued'
          : message,
    );
    if (isError && !task.cancelRequested) {
      task.onCancel = null;
      task.fail(message);
    }
  }

  void completeBackgroundTask() {
    _updateBackgroundTask();
    _backgroundTask?.onCancel = null;
    _backgroundTask?.finish(message: 'Download completed');
  }

  void failBackgroundTask(Object error) {
    _backgroundTask?.onCancel = null;
    _backgroundTask?.fail(error);
  }

  void _requestBackgroundCancellation() {
    _resumeRequested = false;
    final task = _backgroundTask;
    if (task == null || !task.isRunning) return;
    task.cancelRequested = true;
    task.update(message: 'Cancelling...');
  }

  void _finishBackgroundCancellation() {
    _backgroundTask?.onCancel = null;
    _backgroundTask?.finish(message: 'Cancelled');
  }

  @override
  void notifyListeners() {
    _updateBackgroundTask();
    super.notifyListeners();
  }

  /// 0-1
  double get progress;

  bool get isError;

  bool get isPaused;

  bool get isCancelling => false;

  bool get isRunning => !isPaused;

  bool get isManuallyPaused => _manualPaused;

  bool get isBlocked => isError || _manualPaused;

  void setManualPause(bool value) {
    if (_manualPaused == value) return;
    _manualPaused = value;
    notifyListeners();
  }

  void clearManualPause() => setManualPause(false);

  void pauseManually() {
    setManualPause(true);
    pause();
  }

  /// Optional chapter-level progress text for the download queue page.
  String? get currentChapterLabel => null;

  /// Persisted failure details for item-level retry.
  List<DownloadFailure> get failures => const [];

  void retryFailure(DownloadFailure failure) =>
      LocalManager().startTaskManually(this);

  void retryChapter(String chapterId) => LocalManager().startTaskManually(this);

  Future<void> retryAllFailures({bool startImmediately = true}) async {
    if (startImmediately) {
      LocalManager().startTaskManually(this);
    }
  }

  /// Source identifier used for per-source serialization in the queue.
  String get sourceKey;

  /// bytes per second
  int get speed;

  void cancel();

  void pause();

  void resume();

  String get title;

  String? get cover;

  String get message;

  /// root path for the comic. If null, the task is not scheduled.
  String? path;

  /// convert current state to json, which can be used to restore the task
  Map<String, dynamic> toJson();

  LocalComic toLocalComic();

  String get id;

  ComicType get comicType;

  static DownloadTask? fromJson(Map<String, dynamic> json) {
    switch (json["type"]) {
      case "ImagesDownloadTask":
        return ImagesDownloadTask.fromJson(json);
      case "ArchiveDownloadTask":
        return ArchiveDownloadTask.fromJson(json);
      default:
        return null;
    }
  }

  static String? restoreManagedPath(Object? value) {
    if (value == null) return null;
    if (value is! String ||
        value.isEmpty ||
        value.length > 4096 ||
        !LocalManager().isManagedPath(value)) {
      throw const FormatException(
        'Download task path is outside local storage',
      );
    }
    return value;
  }

  @override
  bool operator ==(Object other) {
    return other is DownloadTask &&
        other.id == id &&
        other.comicType == comicType;
  }

  @override
  int get hashCode => Object.hash(id, comicType);
}
