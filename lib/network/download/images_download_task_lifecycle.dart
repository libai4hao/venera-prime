part of '../download.dart';

extension _ImagesDownloadTaskLifecycle on ImagesDownloadTask {
  Future<void> _cancelAndClean() async {
    try {
      await _cancelPendingDownloads();
      final pendingFlush = _pendingSafFlush;
      if (pendingFlush != null) {
        await pendingFlush;
        _pendingSafFlush = null;
      }
      await settled;
      if (_isSafPath) {
        await Directory(_stagingRootPath).deleteIgnoreError(recursive: true);
      }
      final root = path;
      final manager = LocalManager();
      if (root == null || !manager.isManagedPath(root)) return;
      final dir = await openDirectoryAsync(root);
      if (_createdDownloadDirectory && manager.find(id, comicType) == null) {
        if (await _matchesDirectoryOwner(dir)) {
          await dir.delete(recursive: true);
        }
      } else {
        // 1. Delete newly created chapter directories in a single recursive
        // SAF/FS call each, instead of deleting thousands of pages one by one.
        final createdDirNames = <String>{};
        for (final dirPath in _createdDirectories) {
          if (manager.isManagedPath(dirPath) &&
              paths.equals(paths.dirname(dirPath), root)) {
            createdDirNames.add(paths.basename(dirPath));
          }
        }
        if (createdDirNames.isNotEmpty && await dir.exists()) {
          final totalDirs = createdDirNames.length;
          var deletedDirs = 0;
          await for (final entity in dir.list(followLinks: false)) {
            if (entity is Directory && createdDirNames.contains(entity.name)) {
              await entity.delete(recursive: true);
              deletedDirs++;
              _message = "Cancelling... ($deletedDirs/$totalDirs)";
              notifyListeners();
            }
          }
        }

        // 2. Group remaining individual files by parent directory and list each
        // parent once to reuse resolved SAF handles without repeated tree walks.
        final filesByParent = <String, Set<String>>{};
        for (final name in _createdFiles) {
          final parentPath = paths.dirname(name);
          final grandParentPath = paths.dirname(parentPath);
          final inRoot = paths.equals(parentPath, root);
          final inChapterDir = paths.equals(grandParentPath, root);
          if (!manager.isManagedPath(name) || (!inRoot && !inChapterDir)) {
            continue;
          }
          if (inChapterDir &&
              createdDirNames.contains(paths.basename(parentPath))) {
            continue;
          }
          (filesByParent[parentPath] ??= <String>{}).add(paths.basename(name));
        }

        for (final entry in filesByParent.entries) {
          final parentPath = entry.key;
          final targetNames = entry.value;
          final inRoot = paths.equals(parentPath, root);
          final parentDir = inRoot ? dir : await openDirectoryAsync(parentPath);
          if (!await parentDir.exists()) continue;
          var remainingEntries = 0;
          await for (final entity in parentDir.list(followLinks: false)) {
            if (entity is File && targetNames.contains(entity.name)) {
              await entity.delete();
            } else {
              remainingEntries++;
            }
          }
          if (!inRoot && remainingEntries == 0) {
            await parentDir.delete();
          }
        }
        // Leave an old, unowned partial download marked so refresh skips it.
        if (manager.find(id, comicType) != null) await _deleteDownloadInfo();
      }
    } catch (e, s) {
      _backgroundTask?.addError('Download cleanup: $e');
      Log.error('Download', e, s);
    } finally {
      LocalManager().removeTask(this);
      _finishBackgroundCancellation();
    }
  }

  Future<void> _cancelPendingDownloads() async {
    var pendingTasks = tasks.values.toList();
    for (var i = 0; i < pendingTasks.length; i++) {
      if (!pendingTasks[i].isComplete) {
        pendingTasks[i].cancel();
        await pendingTasks[i].wait();
      }
    }
  }

  String? _chapterTitleFor(String chapterId) {
    final chapters = comic?.chapters;
    if (chapters == null) return null;
    final idx = chapters.ids.toList().indexOf(chapterId);
    if (idx < 0) return null;
    return chapters.titles.elementAtOrNull(idx);
  }

  void _recordFailure(DownloadFailure failure) {
    final index = _failures.indexWhere((item) => item.matches(failure));
    if (index >= 0) {
      _failures[index] = failure;
    } else {
      _failures.add(failure);
    }
    LocalManager().scheduleCurrentDownloadingTasksSave();
    notifyListeners();
  }

  void _removeFailureWhere(bool Function(DownloadFailure) test) {
    final before = _failures.length;
    _failures.removeWhere(test);
    if (_failures.length != before) {
      LocalManager().scheduleCurrentDownloadingTasksSave();
      notifyListeners();
    }
  }

  Future<void> _deleteErrorMarkersForPages(
    String chapterId,
    Iterable<int> pageIndexes,
  ) async {
    final root = path;
    if (root == null || !LocalManager().isManagedPath(root)) return;
    final dirPath = comic?.chapters == null || chapterId.isEmpty
        ? root
        : _chapterDirectoryPath(chapterId);
    for (final pageIndex in pageIndexes) {
      try {
        await (await openFileAsync(
          FilePath.join(dirPath, '.$pageIndex.error.txt'),
        )).deleteIgnoreError();
        await (await openFileAsync(
          FilePath.join(dirPath, '$pageIndex.png'),
        )).deleteIgnoreError();
        if (_isSafPath) {
          final stgDirPath = _stagingChapterDirPath(chapterId);
          await File(
            FilePath.join(stgDirPath, '.$pageIndex.error.txt'),
          ).deleteIgnoreError();
          await File(
            FilePath.join(stgDirPath, '$pageIndex.png'),
          ).deleteIgnoreError();
        }
      } catch (_) {}
      _failedPageIndexes[dirPath]?.remove(pageIndex);
    }
  }

  Future<void> _scheduleRetryCleanup(
    Future<void> Function() cleanup, {
    bool startImmediately = true,
  }) {
    final wasRunning = _isRunning;
    if (wasRunning) {
      pause();
    }
    final token = ++_retryToken;
    _retryCleanupPending = true;
    notifyListeners();
    final future = () async {
      try {
        if (wasRunning) {
          await settled;
        }
        if (_cancelled || token != _retryToken || _manualPaused) return;
        await cleanup();
        if (_cancelled || token != _retryToken || _manualPaused) return;
        _isError = false;
        _manualPaused = false;
        if (startImmediately) {
          await LocalManager().saveCurrentDownloadingTasks();
          if (_cancelled || token != _retryToken || _manualPaused) return;
        }
        if (token == _retryToken) {
          _retryCleanupPending = false;
        }
        if (startImmediately) {
          LocalManager().startTaskManually(this);
        }
      } finally {
        if (token == _retryToken && _retryCleanupPending) {
          _retryCleanupPending = false;
          notifyListeners();
        }
      }
    }();
    unawaited(future);
    return future;
  }

  void _setError(String message) {
    _safCopyCancelled = true;
    _prefetchGeneration++;
    _activeImageListRequest = null;
    _activeImageListChapterId = null;
    _isRunning = false;
    _isError = true;
    _message = message;
    notifyListeners();
    stopRecorder();
    LocalManager().saveCurrentDownloadingTasks();
    LocalManager().scheduleDownloads();
  }
}
