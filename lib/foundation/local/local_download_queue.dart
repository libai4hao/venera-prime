part of '../local.dart';

extension LocalManagerDownloadQueue on LocalManager {
  int get maxConcurrentDownloads {
    final value = appdata.settings['maxConcurrentDownloads'];
    if (value is! num || !value.isFinite) return 5;
    return value.toInt().clamp(1, 6);
  }

  bool isDownloading(String id, ComicType type) {
    return findDownloadingTask(id, type) != null;
  }

  DownloadTask? findDownloadingTask(String id, ComicType type) {
    for (final task in downloadingTasks) {
      if (task.id == id && task.comicType == type) return task;
    }
    return null;
  }

  void scheduleDownloads() {
    if (downloadingTasks.isEmpty) {
      _notifyChanged();
      return;
    }
    if (_changingPath) {
      _notifyChanged();
      return;
    }
    final entries = [
      for (final task in downloadingTasks)
        DownloadQueueEntry(
          sourceKey: task.sourceKey,
          isRunning: task.isRunning,
          isBlocked: task.isBlocked,
        ),
    ];
    final toStart = selectDownloadsToStart(
      entries,
      maxConcurrent: maxConcurrentDownloads,
      globalPaused: isDownloadQueuePaused,
    );
    for (final index in toStart) {
      downloadingTasks[index].resume();
    }
    _notifyChanged();
  }

  void _persistDownloadQueuePaused() {
    appdata.implicitData['downloadQueuePaused'] = isDownloadQueuePaused;
    appdata.writeImplicitData();
  }

  void pauseAllDownloads() {
    isDownloadQueuePaused = true;
    _persistDownloadQueuePaused();
    for (final task in downloadingTasks) {
      if (task.isRunning) {
        task.pause();
      }
    }
    saveCurrentDownloadingTasks();
    _notifyChanged();
  }

  /// Ensures comic sources (and persisted download tasks restored after them)
  /// have finished initializing before inspecting [downloadingTasks].
  Future<bool> ensureDownloadQueueReady() async {
    final sources = ComicSourceManager();
    if (!sources.isReady) {
      try {
        await ensureComicSourcesInitialized();
      } catch (e, s) {
        Log.error('Download', 'Failed to initialize comic sources: $e', s);
        return false;
      }
    }
    return sources.isReady;
  }

  Future<void> retryAllErroredDownloads() async {
    if (_changingPath) return;
    isDownloadQueuePaused = false;
    _persistDownloadQueuePaused();
    final cleanups = <Future<void>>[];
    for (final task in downloadingTasks.toList()) {
      if (task.isError) {
        cleanups.add(task.retryAllFailures(startImmediately: false));
      }
    }
    if (cleanups.isNotEmpty) {
      await Future.wait(cleanups);
    }
    if (_changingPath) return;
    await saveCurrentDownloadingTasks();
    scheduleDownloads();
  }

  void resumeAllDownloads() {
    if (_changingPath) return;
    isDownloadQueuePaused = false;
    _persistDownloadQueuePaused();
    var hasRunnableNonError = false;
    for (final task in downloadingTasks) {
      task.clearManualPause();
      if (!task.isError) {
        hasRunnableNonError = true;
      }
    }
    if (!hasRunnableNonError && downloadingTasks.any((t) => t.isError)) {
      unawaited(retryAllErroredDownloads());
      return;
    }
    saveCurrentDownloadingTasks();
    scheduleDownloads();
  }

  void pauseTaskManually(DownloadTask task) {
    if (!downloadingTasks.contains(task)) return;
    task.pauseManually();
    saveCurrentDownloadingTasks();
    scheduleDownloads();
  }

  /// Starts a single task regardless of [maxConcurrentDownloads] and global
  /// pause. Any other running task from the same source yields (paused, not
  /// removed from the queue).
  void startTaskManually(DownloadTask task) {
    if (_changingPath || !downloadingTasks.contains(task)) return;
    task.clearManualPause();
    for (final other in downloadingTasks) {
      if (!identical(other, task) &&
          other.sourceKey == task.sourceKey &&
          other.isRunning) {
        other.pause();
      }
    }
    task.resume();
    saveCurrentDownloadingTasks();
    _notifyChanged();
  }

  Future<Directory> findValidDirectory(
    String id,
    ComicType type,
    String name,
  ) async {
    var comic = find(id, type);
    if (comic != null) {
      return Directory(FilePath.join(path, comic.directory));
    }
    const comicDirectoryMaxLength = 80;
    if (name.length > comicDirectoryMaxLength) {
      name = name.substring(0, comicDirectoryMaxLength);
    }
    var dir = findValidDirectoryName(path, name);
    return Directory(FilePath.join(path, dir));
  }

  Future<void> completeTask(DownloadTask task) async {
    // Keep failed finalization in the queue so Continue can retry it safely.
    await add(task.toLocalComic());
    final position = downloadingTasks.indexOf(task);
    downloadingTasks.remove(task);
    try {
      await saveCurrentDownloadingTasks();
    } catch (_) {
      if (position >= 0 && !downloadingTasks.contains(task)) {
        downloadingTasks.insert(
          position.clamp(0, downloadingTasks.length),
          task,
        );
      }
      _notifyChanged();
      rethrow;
    }
    task.completeBackgroundTask();
    _notifyChanged();
    scheduleDownloads();
  }

  void removeTask(DownloadTask task) {
    downloadingTasks.remove(task);
    _notifyChanged();
    saveCurrentDownloadingTasks();
    scheduleDownloads();
  }

  void moveToFirst(DownloadTask task) {
    if (downloadingTasks.isEmpty || downloadingTasks.first == task) return;
    final index = downloadingTasks.indexOf(task);
    if (index < 0) return;
    if (!isDownloadQueuePaused && !task.isBlocked && !_changingPath) {
      final otherSameSourceRunning = downloadingTasks
          .where(
            (other) =>
                !identical(other, task) &&
                other.sourceKey == task.sourceKey &&
                other.isRunning,
          )
          .toList();
      for (final other in otherSameSourceRunning) {
        other.pause();
      }
    }
    downloadingTasks.removeAt(index);
    downloadingTasks.insert(0, task);
    _notifyChanged();
    saveCurrentDownloadingTasks();
    scheduleDownloads();
  }

  void retryTask(DownloadTask task) {
    if (!downloadingTasks.contains(task)) return;
    if (!task.isError && task.failures.isEmpty) return;
    task.retryAllFailures();
  }

  void scheduleCurrentDownloadingTasksSave() {
    _scheduledTaskSave ??= Timer(const Duration(seconds: 1), () {
      _scheduledTaskSave = null;
      unawaited(saveCurrentDownloadingTasks());
    });
  }

  Future<void> saveCurrentDownloadingTasks() {
    _scheduledTaskSave?.cancel();
    _scheduledTaskSave = null;
    // Progress and queue changes can save concurrently. Atomic replacement
    // still needs a single writer for the same target file.
    final write = _taskSaveTail.then((_) async {
      final tasks = downloadingTasks.map((e) => e.toJson()).toList();
      await atomicWriteString(
        File(FilePath.join(App.dataPath, 'downloading_tasks.json')),
        jsonEncode(tasks),
      );
    });
    _taskSaveTail = write.catchError((Object error, StackTrace stack) {
      Log.error('Download', 'Failed to save download queue: $error', stack);
    });
    return write;
  }

  void restoreDownloadingTasks() {
    isDownloadQueuePaused = appdata.implicitData['downloadQueuePaused'] == true;
    var file = File(FilePath.join(App.dataPath, 'downloading_tasks.json'));
    if (file.existsSync()) {
      try {
        var tasks = jsonDecode(file.readAsStringSync());
        if (tasks is! Iterable) {
          throw const FormatException('Invalid task list');
        }
        for (var e in tasks) {
          if (e is! Map<String, dynamic>) continue;
          try {
            var task = DownloadTask.fromJson(e);
            if (task != null) {
              downloadingTasks.add(task);
              task.trackBackgroundTask(queued: true);
            }
          } catch (taskError, taskStack) {
            Log.error(
              "LocalManager",
              "Failed to restore one download task: $taskError",
              taskStack,
            );
          }
        }
      } catch (e) {
        Log.error("LocalManager", "Failed to restore downloading tasks: $e");
      }
    }
    if (appdata.settings['autoResumeDownloadsOnStartup'] == true &&
        downloadingTasks.isNotEmpty) {
      // Respect explicit global Pause All (isDownloadQueuePaused) and per-task
      // manualPaused/isError states inside scheduleDownloads().
      scheduleDownloads();
    }
  }

  void addTask(DownloadTask task) => addTasks([task]);

  int queueComics(Iterable<Comic> comics) {
    return addTasks(
      comics.expand((comic) {
        final source = ComicSource.find(comic.sourceKey);
        if (source?.loadComicPages == null ||
            isDownloaded(comic.id, ComicType.fromKey(comic.sourceKey))) {
          return const <DownloadTask>[];
        }
        return [
          ImagesDownloadTask(
            source: source!,
            comicId: comic.id,
            comicTitle: comic.title,
          ),
        ];
      }),
    );
  }

  int addTasks(Iterable<DownloadTask> tasks) {
    if (_changingPath) {
      Log.warning(
        "LocalManager",
        "Ignored adding download tasks while storage path change is in progress.",
      );
      return 0;
    }
    final additions = tasks.toSet()..removeAll(downloadingTasks);
    if (additions.isEmpty) return 0;
    downloadingTasks.addAll(additions);
    for (final task in additions) {
      task.trackBackgroundTask(queued: true);
    }
    isDownloadQueuePaused = false;
    _persistDownloadQueuePaused();
    _notifyChanged();
    saveCurrentDownloadingTasks();
    scheduleDownloads();
    return additions.length;
  }
}
