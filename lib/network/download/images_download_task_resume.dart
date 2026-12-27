part of '../download.dart';

extension _ImagesDownloadTaskResume on ImagesDownloadTask {
  void _rememberPagesOnDisk(Map<String, Set<int>> pages) {
    _pagesOnDiskCount = pages.values.fold<int>(
      0,
      (total, indexes) => total + indexes.length,
    );
  }

  String? _downloadCompletionError(Map<String, Set<int>> pagesOnDisk) {
    var images = _images;
    if (images == null || images.isEmpty) {
      return "Error: No image list found";
    }
    if (_totalCount == 0) {
      return "Error: Image list is empty";
    }
    if (comic?.chapters == null) {
      var pages = images[''];
      if (pages == null || pages.isEmpty) {
        return "Error: Image list is empty";
      }
      if (pagesOnDisk['']?.length != pages.length) {
        return "Error: Downloaded images are incomplete";
      }
      return null;
    }
    var requestedChapters = _plannedChapterIds.isNotEmpty
        ? _plannedChapterIds
        : _requestedChapterIds().toList();
    if (requestedChapters.isEmpty) {
      return "Error: No chapters to download";
    }
    if (_chapterIdsNeedingImageList().isNotEmpty) {
      return "Error: Image list is incomplete";
    }
    _verifiedChapters = requestedChapters
        .where((id) => pagesOnDisk[id]?.length == images[id]!.length)
        .toList();
    if (_verifiedChapters.length != requestedChapters.length) {
      return "Error: Downloaded chapters are incomplete";
    }
    return null;
  }

  int get _maxConcurrentTasks {
    final value = appdata.settings["downloadThreads"];
    if (value is! num || !value.isFinite) {
      return 1;
    }
    return value.toInt().clamp(1, 32);
  }

  void _scheduleTasks(
    String chapterId,
    Set<int> downloadedPages,
    Directory saveTo,
  ) {
    if (!_isRunning) {
      return;
    }
    var images = _images?[chapterId];
    if (images == null) {
      return;
    }
    var downloading = 0;
    for (var i = _index; i < images.length; i++) {
      if (downloadedPages.contains(i)) {
        continue;
      }
      if (downloading >= _maxConcurrentTasks) {
        return;
      }
      if (tasks[i] != null) {
        if (!tasks[i]!.isComplete) {
          downloading++;
        }
        if (tasks[i]!.error == null) {
          continue;
        }
      }
      var task = _ImageDownloadWrapper(this, chapterId, images[i], saveTo, i);
      tasks[i] = task;
      final scheduledChapter = _chapter;
      task
          .wait()
          .then((task) {
            if (_isRunning &&
                task.isComplete &&
                scheduledChapter == _chapter &&
                identical(tasks[i], task)) {
              _scheduleTasks(chapterId, downloadedPages, saveTo);
            }
          })
          .catchError((Object error, StackTrace stack) {
            _setError('Error: $error');
            Log.error('Download', error, stack);
          });
      downloading++;
    }
  }

  void _failWithKind(
    DownloadFailureKind kind,
    String failureMessage, {
    String? statusMessage,
  }) {
    _recordFailure(DownloadFailure(kind: kind, message: failureMessage));
    _setError(statusMessage ?? 'Error: $failureMessage');
  }

  Future<void> _resume() async {
    if (_isRunning) return;
    _isError = false;
    _manualPaused = false;
    _safCopyCancelled = false;
    _safFlushError = null;
    _resetBatchCounters();
    _pendingChapterMetrics.clear();
    _message = "Resuming...";
    _isRunning = true;
    final generation = ++_prefetchGeneration;
    _activeImageListRequest = null;
    _activeImageListChapterId = null;
    trackBackgroundTask();
    await _cancelPendingDownloads();
    final previousFlush = _pendingSafFlush;
    if (previousFlush != null) {
      await previousFlush;
      _pendingSafFlush = null;
    }
    _safFlushError = null;
    if (!_isRunning || generation != _prefetchGeneration) return;
    tasks.clear();
    // Serialized cursors may already be past failed pages (or the last
    // chapter). Re-scan disk and reuse successful pages on every resume.
    _chapter = 0;
    _index = 0;
    _skippedImageCount = 0;
    notifyListeners();
    runRecorder();

    if (comic == null) {
      _message = "Fetching comic info...";
      notifyListeners();
      var res = await _runWithRetry(() async {
        var r = await source.loadComicInfo!(comicId);
        if (r.error) {
          throw r.errorMessage!;
        } else {
          return r.data;
        }
      }, shouldContinue: () => _isRunning);
      if (!_isRunning) {
        return;
      }
      if (res.error) {
        _failWithKind(
          DownloadFailureKind.comicInfo,
          res.errorMessage ?? 'Failed to fetch comic info',
          statusMessage: "Error: ${res.errorMessage}",
        );
        return;
      } else {
        comic = res.data;
        _removeFailureWhere(
          (item) => item.kind == DownloadFailureKind.comicInfo,
        );
      }
    } else {
      _removeFailureWhere((item) => item.kind == DownloadFailureKind.comicInfo);
    }

    final restoringOwnedDirectory = path != null && _createdDownloadDirectory;
    if (path == null) {
      try {
        var dir = await LocalManager().findValidDirectory(
          comicId,
          comicType,
          comic!.title,
        );
        final existed = await dir.exists();
        if (!existed) {
          await dir.create();
        }
        path = dir.path;
        _createdDownloadDirectory = !existed;
        if (!existed) {
          _ownerToken = DateTime.now().microsecondsSinceEpoch.toString();
        }
      } catch (e, s) {
        Log.error("Download", e.toString(), s);
        _failWithKind(DownloadFailureKind.finalize, e.toString());
        return;
      }
    }

    if (path == null || !LocalManager().isManagedPath(path!)) {
      _failWithKind(
        DownloadFailureKind.finalize,
        "Download path is outside local storage",
      );
      return;
    }

    if (restoringOwnedDirectory &&
        !await _matchesDirectoryOwner(await openDirectoryAsync(path!))) {
      _failWithKind(
        DownloadFailureKind.finalize,
        'Download folder has changed since the task was saved',
      );
      return;
    }
    await _writeDownloadInfo();
    await LocalManager().saveCurrentDownloadingTasks();

    if (_cover == null) {
      _message = "Downloading cover...";
      notifyListeners();
      var res = await _runWithRetry(() async {
        Uint8List? data;
        await for (var progress in ImageDownloader.loadThumbnail(
          comic!.cover,
          source.key,
        )) {
          if (progress.imageBytes != null) {
            data = progress.imageBytes;
          }
        }
        if (data == null) {
          throw "Failed to download cover";
        }
        var fileType = detectFileType(data);
        var file = await openFileAsync(
          FilePath.join(path!, "cover${fileType.ext}"),
        );
        if (!_isRunning) throw StateError("Download stopped");
        if (!await file.exists()) {
          await _recordNewFile(file);
          await file.writeAsBytes(data);
        }
        return "file://${file.path}";
      }, shouldContinue: () => _isRunning);
      if (!_isRunning) {
        return;
      }
      if (res.error) {
        Log.error("Download", res.errorMessage!);
        _failWithKind(
          DownloadFailureKind.cover,
          res.errorMessage ?? 'Failed to download cover',
          statusMessage: "Error: ${res.errorMessage}",
        );
        return;
      } else {
        _cover = res.data;
        _removeFailureWhere((item) => item.kind == DownloadFailureKind.cover);
        notifyListeners();
      }
      await LocalManager().saveCurrentDownloadingTasks();
    } else {
      _removeFailureWhere((item) => item.kind == DownloadFailureKind.cover);
    }

    _images ??= {};
    _syncPlannedChapterIds();
    for (final entry in _images!.entries) {
      if (entry.value.isNotEmpty) {
        _chapterPageCounts[entry.key] = entry.value.length;
      }
    }
    _refreshTotalCount();

    final scanned = await _scanChapters();
    if (!_isRunning || generation != _prefetchGeneration) return;
    _rememberPagesOnDisk(scanned);
    _downloadedCount = scanned.values.fold(
      0,
      (total, pages) => total + pages.length,
    );
    _message = _formatDownloadProgressMessage();
    notifyListeners();

    while (true) {
      while (_chapter < _plannedChapterIds.length) {
        final chapterId = _plannedChapterIds[_chapter];
        _currentChapterId = chapterId;
        _currentChapterOrder = _chapter + 1;

        if (_images![chapterId]?.isNotEmpty != true) {
          _message = comic!.chapters == null
              ? "Fetching image list..."
              : "Fetching image list ($_currentChapterOrder/${_plannedChapterIds.length})...";
          notifyListeners();
          final res = await _loadChapterImages(chapterId, generation);
          if (!_isRunning || generation != _prefetchGeneration) return;
          if (res.error) {
            Log.error(
              "Download",
              res.errorMessage ?? 'Failed to load image list',
            );
            _setError("Error: ${res.errorMessage}");
            return;
          }
        }

        // Prefetch upcoming chapter(s) within the configured window using a
        // single in-flight loadComicPages request per task.
        _maybePrefetchNextChapter(_chapter, generation);

        var images = _images![chapterId]!;
        final safDirPath = _currentSaveDirectoryPath();
        final chapterStaged = _useSafStaging;
        final saveTo = chapterStaged
            ? Directory(_stagingChapterDirPath(chapterId))
            : await openDirectoryAsync(safDirPath);
        if (!await saveTo.exists()) {
          if (!chapterStaged &&
              comic!.chapters != null &&
              !_createdDownloadDirectory) {
            await _recordNewDirectoryPaths([saveTo.path]);
          }
          await saveTo.create(recursive: true);
        }
        var downloadedPages =
            scanned[chapterId] ??
            await _downloadedPageIndexes(
              safDirPath,
              images.length,
              chapterId: chapterId,
            );
        if (!scanned.containsKey(chapterId)) {
          scanned[chapterId] = downloadedPages;
          _downloadedCount += downloadedPages.length;
        }
        _currentChapterTotal = images.length;
        _currentChapterDownloaded = downloadedPages.length;
        _message = _formatDownloadProgressMessage();
        notifyListeners();

        tasks.clear();
        _resetChapterMetrics();
        var skippedExisting = false;
        while (_index < images.length) {
          if (downloadedPages.contains(_index)) {
            _removeFailureWhere(
              (item) =>
                  item.kind == DownloadFailureKind.page &&
                  item.chapterId == chapterId &&
                  item.pageIndex == _index,
            );
            _index++;
            skippedExisting = true;
            continue;
          }
          if (skippedExisting) {
            skippedExisting = false;
            _message = _formatDownloadProgressMessage();
            LocalManager().scheduleCurrentDownloadingTasksSave();
          }
          if (!_isRunning || generation != _prefetchGeneration) {
            return;
          }
          _scheduleTasks(chapterId, downloadedPages, saveTo);
          var task = tasks[_index];
          if (task == null) {
            if (!_isRunning || generation != _prefetchGeneration) return;
            continue;
          }
          await task.wait();
          if (isPaused || generation != _prefetchGeneration) {
            return;
          }
          if (task.error != null) {
            Log.error("Download", task.error.toString());
            _recordFailure(
              DownloadFailure(
                kind: DownloadFailureKind.page,
                chapterId: chapterId,
                chapterTitle: _chapterTitleFor(chapterId),
                pageIndex: task.index,
                message: task.error!,
              ),
            );
            _setError("Error: ${task.error}");
            return;
          }
          if (task.skippedError != null) {
            _chapterSkippedCount++;
            _backgroundTask?.addError(
              'Page ${task.index + 1}: ${task.skippedError}',
            );
            Log.error("Download", "Skipped image: ${task.skippedError}");
            _recordFailure(
              DownloadFailure(
                kind: DownloadFailureKind.page,
                chapterId: chapterId,
                chapterTitle: _chapterTitleFor(chapterId),
                pageIndex: task.index,
                message: task.skippedError!,
              ),
            );
          } else {
            _removeFailureWhere(
              (item) =>
                  item.kind == DownloadFailureKind.page &&
                  item.chapterId == chapterId &&
                  item.pageIndex == task.index,
            );
          }
          _index++;
          _downloadedCount++;
          downloadedPages.add(task.index);
          _currentChapterDownloaded = downloadedPages.length;
          _message = _formatDownloadProgressMessage();
          _updateBackgroundTask();
          LocalManager().scheduleCurrentDownloadingTasksSave();
        }
        if (skippedExisting) {
          _message = _formatDownloadProgressMessage();
          LocalManager().scheduleCurrentDownloadingTasksSave();
        }
        final hasStaged =
            chapterStaged &&
            await _hasStagingFiles(_stagingChapterDirPath(chapterId));
        _finalizeChapterDownloadMetric(chapterId, staged: hasStaged);
        if (hasStaged) {
          final meta = _pendingChapterMetrics.remove(chapterId);
          if (meta != null) {
            _pendingBatchStartTime ??= meta.startTime;
            _pendingBatchDownloadMs += meta.downloadMs;
            _pendingBatchPages += meta.pages;
            _pendingBatchBytes += meta.bytes;
            _pendingBatchRetries += meta.retries;
            _pendingBatchSkipped += meta.skipped;
            if (meta.peakBps > _pendingBatchPeakBps) {
              _pendingBatchPeakBps = meta.peakBps;
            }
            _pendingBatchWriteMs.add(meta.avgWriteMs);
            _pendingBatchChapterIds.add(chapterId);
          }
          if (_pendingBatchPages >= ImagesDownloadTask._safBatchPageThreshold ||
              _pendingBatchBytes >= ImagesDownloadTask._safBatchByteThreshold) {
            try {
              await _rotateAndStartSafBatchFlush(generation);
            } catch (e) {
              _failWithKind(DownloadFailureKind.finalize, e.toString());
              return;
            }
            if (!_isRunning || generation != _prefetchGeneration) return;
          }
        }
        _index = 0;
        _chapter++;
      }

      if (_isSafPath &&
          (_pendingSafFlush != null ||
              await _hasStagingFiles(_stagingFlushingPath) ||
              await _hasStagingFiles(_stagingActivePath))) {
        _message = "Syncing to storage...";
        notifyListeners();
        try {
          await _awaitPendingSafFlush();
          if (!_isRunning || generation != _prefetchGeneration) return;
          if (await _hasStagingFiles(_stagingFlushingPath)) {
            await _flushBatchDirToSaf(
              _stagingFlushingPath,
              generation,
              label: 'resume-flushing',
              startTime: DateTime.now(),
              downloadMs: 0,
              pages: 0,
              bytes: 0,
              avgWriteMs: 0,
              p90WriteMs: 0,
              peakBps: 0,
              retries: 0,
              skipped: 0,
            );
            final error = _safFlushError;
            if (error != null) {
              _safFlushError = null;
              throw error;
            }
          }
          if (!_isRunning || generation != _prefetchGeneration) return;
          if (await _hasStagingFiles(_stagingActivePath)) {
            await _rotateAndStartSafBatchFlush(generation);
            await _awaitPendingSafFlush();
          }
        } catch (e) {
          _failWithKind(DownloadFailureKind.finalize, e.toString());
          return;
        }
      }

      final verified = await _scanChapters(includeStaging: false);
      if (!_isRunning || generation != _prefetchGeneration) return;
      _rememberPagesOnDisk(verified);
      if (_chapter < _plannedChapterIds.length) {
        // Chapters were appended while verifying on disk; download them before committing.
        continue;
      }
      var completionError = _downloadCompletionError(verified);
      if (completionError != null) {
        _failWithKind(
          DownloadFailureKind.finalize,
          completionError,
          statusMessage: completionError,
        );
        return;
      }
      _removeFailureWhere((item) => item.kind == DownloadFailureKind.finalize);
      _committing = true;
      break;
    }

    try {
      await LocalManager().completeTask(this);
      await _deleteDownloadInfo();
      if (_isSafPath) {
        await Directory(_stagingRootPath).deleteIgnoreError(recursive: true);
      }
    } catch (e, s) {
      Log.error("Download", e.toString(), s);
      _failWithKind(DownloadFailureKind.finalize, e.toString());
      return;
    } finally {
      _committing = false;
    }
    _isRunning = false;
    stopRecorder();
  }
}
