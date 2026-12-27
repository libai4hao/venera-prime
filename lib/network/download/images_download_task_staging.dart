part of '../download.dart';

extension _ImagesDownloadTaskStaging on ImagesDownloadTask {
  void _resetChapterMetrics() {
    _chapterStartTime = DateTime.now();
    _chapterWatch = Stopwatch()..start();
    _chapterDownloadedPages = 0;
    _chapterDownloadedBytes = 0;
    _chapterRetryCount = 0;
    _chapterSkippedCount = 0;
    _chapterPeakBytesPerSec = 0;
    _chapterPageWriteMs.clear();
  }

  void _recordPageMetric(int bytes, double writeMs) {
    _chapterDownloadedPages++;
    _chapterDownloadedBytes += bytes;
    _chapterPageWriteMs.add(writeMs);
    final spd = currentSpeed.toDouble();
    if (spd > _chapterPeakBytesPerSec) {
      _chapterPeakBytesPerSec = spd;
    }
  }

  void _finalizeChapterDownloadMetric(
    String chapterId, {
    required bool staged,
  }) {
    _chapterWatch?.stop();
    if (_chapterDownloadedPages <= 0) return;
    final downloadMs = _chapterWatch?.elapsedMilliseconds ?? 0;
    final avgWriteMs = _chapterPageWriteMs.isEmpty
        ? 0.0
        : _chapterPageWriteMs.reduce((a, b) => a + b) /
              _chapterPageWriteMs.length;
    final p90WriteMs = DownloadDebugStats.percentile(_chapterPageWriteMs, 0.9);
    final startTime = _chapterStartTime ?? DateTime.now();
    if (staged) {
      _pendingChapterMetrics[chapterId] = (
        startTime: startTime,
        downloadMs: downloadMs,
        pages: _chapterDownloadedPages,
        bytes: _chapterDownloadedBytes,
        avgWriteMs: avgWriteMs,
        p90WriteMs: p90WriteMs,
        peakBps: _chapterPeakBytesPerSec,
        retries: _chapterRetryCount,
        skipped: _chapterSkippedCount,
      );
      return;
    }
    final mode = _isSafPath
        ? (_useSafStaging ? 'SAF-Staging' : 'SAF-Direct')
        : 'NATIVE';
    DownloadDebugStats.record(
      ChapterDownloadMetric(
        timestamp: DateTime.now(),
        comicTitle: title,
        chapterId: chapterId,
        mode: mode,
        pageCount: _chapterDownloadedPages,
        totalBytes: _chapterDownloadedBytes,
        downloadDurationMs: downloadMs,
        avgPageWriteMs: avgWriteMs,
        p90PageWriteMs: p90WriteMs,
        endToEndDurationMs: downloadMs,
        peakBytesPerSec: _chapterPeakBytesPerSec,
        retryCount: _chapterRetryCount,
        skippedCount: _chapterSkippedCount,
      ),
    );
  }

  void _resetBatchCounters() {
    _pendingBatchPages = 0;
    _pendingBatchBytes = 0;
    _pendingBatchDownloadMs = 0;
    _pendingBatchRetries = 0;
    _pendingBatchSkipped = 0;
    _pendingBatchPeakBps = 0;
    _pendingBatchWriteMs.clear();
    _pendingBatchChapterIds.clear();
    _pendingBatchStartTime = null;
  }

  bool get _isSafPath =>
      (App.isAndroid || forceSafPathForTest) &&
      path != null &&
      path!.startsWith('android://');

  bool get _useSafStaging =>
      _isSafPath && appdata.settings['safDownloadMode'] == 'staging';

  int get _safCopyThreads {
    final value = appdata.settings['safCopyThreads'];
    if (value is! num || !value.isFinite) {
      return Settings.defaultHalfCpuThreads;
    }
    return value.toInt().clamp(1, 8);
  }

  int get _safDirectWriteThreads {
    final value = appdata.settings['safDirectWriteThreads'];
    if (value is! num || !value.isFinite) {
      return Settings.defaultHalfCpuThreads;
    }
    return value.toInt().clamp(1, 8);
  }

  String get _stagingRootPath => FilePath.join(
    App.cachePath,
    'saf_download_staging',
    '${source.key.hashCode}_${sanitizeFileName(comicId)}',
  );

  String get _stagingActivePath => FilePath.join(_stagingRootPath, 'active');

  String get _stagingFlushingPath =>
      FilePath.join(_stagingRootPath, 'flushing');

  String _stagingChapterDirPath(String chapterId, {String? basePath}) {
    final base = basePath ?? _stagingActivePath;
    if (comic?.chapters == null || chapterId.isEmpty) {
      return base;
    }
    return FilePath.join(base, LocalManager.getChapterDirectoryName(chapterId));
  }

  Future<bool> _matchesDirectoryOwner(Directory dir) async {
    final file = dir.joinFile(ImagesDownloadTask._downloadInfoFileName);
    if (_ownerToken == null || !await file.exists()) return false;
    final info = jsonDecode(utf8.decode(await file.readAsBytes()));
    return info is Map &&
        info['owner'] == _ownerToken &&
        info['id'] == id &&
        info['type'] == comicType.value;
  }

  Future<void> _recordNewFile(File file) async {
    if (_createdDownloadDirectory) return;
    if (_createdDirectories.contains(paths.dirname(file.path))) return;
    if (!await file.exists()) {
      if (_createdFiles.add(file.path)) {
        await LocalManager().saveCurrentDownloadingTasks();
      }
    }
  }

  Future<void> _recordNewDirectoryPaths(Iterable<String> dirPaths) async {
    if (_createdDownloadDirectory) return;
    var changed = false;
    for (final dirPath in dirPaths) {
      if (_createdDirectories.add(dirPath)) {
        changed = true;
      }
    }
    if (changed) {
      await LocalManager().saveCurrentDownloadingTasks();
    }
  }

  Future<void> _recordNewFilePaths(Iterable<String> filePaths) async {
    if (_createdDownloadDirectory) return;
    var changed = false;
    for (final filePath in filePaths) {
      if (_createdDirectories.contains(paths.dirname(filePath))) continue;
      if (_createdFiles.add(filePath)) {
        changed = true;
      }
    }
    if (changed) {
      await LocalManager().saveCurrentDownloadingTasks();
    }
  }

  Future<Set<int>> _downloadedPageIndexes(
    String directoryPath,
    int count, {
    String chapterId = '',
    bool includeStaging = true,
  }) async {
    final (safIndexes, safFailed) = await _scanDirectoryPageStats(
      directoryPath,
      count,
    );
    if (!includeStaging ||
        !_isSafPath ||
        !directoryPath.startsWith('android://')) {
      return safIndexes..removeAll(safFailed);
    }
    final mergedIndexes = <int>{...safIndexes};
    final mergedFailed = <int>{...safFailed};
    for (final base in [_stagingFlushingPath, _stagingActivePath]) {
      final stagingDirPath = _stagingChapterDirPath(chapterId, basePath: base);
      if (!await Directory(stagingDirPath).exists()) continue;
      final (stgIndexes, stgFailed) = await _scanDirectoryPageStats(
        stagingDirPath,
        count,
      );
      mergedIndexes.addAll(stgIndexes);
      mergedFailed.removeAll(stgIndexes);
      mergedFailed.addAll(stgFailed);
    }
    return mergedIndexes..removeAll(mergedFailed);
  }

  Future<bool> _hasStagingFiles(String stagingDirPath) async {
    final dir = Directory(stagingDirPath);
    if (!await dir.exists()) return false;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) return true;
      if (entity is Directory && await _hasStagingFiles(entity.path)) {
        return true;
      }
    }
    return false;
  }

  int? _pageIndexFromName(String name) {
    final marker = RegExp(r'^\.(\d+)\.error\.txt$').firstMatch(name);
    if (marker != null) return int.tryParse(marker[1]!);
    final dot = name.lastIndexOf('.');
    return int.tryParse(dot < 0 ? name : name.substring(0, dot));
  }

  Future<void> _prepareStagingForSafCopy(
    String stagingDirPath,
    String safDirPath,
  ) async {
    final sizes = await const MethodChannel(
      'flutter_saf/metadata',
    ).invokeMapMethod<String, int>('fileSizes', safDirPath);
    if (sizes == null) {
      throw StateError('Missing SAF directory listing');
    }
    final existingNames = sizes.keys.toSet();
    final safFailed = <int>{};
    for (final name in existingNames) {
      final marker = RegExp(r'^\.(\d+)\.error\.txt$').firstMatch(name);
      if (marker != null) {
        final idx = int.tryParse(marker[1]!);
        if (idx != null) safFailed.add(idx);
      }
    }
    final stagingDir = Directory(stagingDirPath);
    if (!await stagingDir.exists()) return;
    await for (final entity in stagingDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.name;
      final isMarker = RegExp(r'^\.(\d+)\.error\.txt$').hasMatch(name);
      final pageIndex = _pageIndexFromName(name);
      if (!isMarker && pageIndex != null && safFailed.contains(pageIndex)) {
        await (await openFileAsync(
          FilePath.join(safDirPath, '.$pageIndex.error.txt'),
        )).deleteIgnoreError();
        await (await openFileAsync(
          FilePath.join(safDirPath, '$pageIndex.png'),
        )).deleteIgnoreError();
        existingNames.remove('.$pageIndex.error.txt');
        existingNames.remove('$pageIndex.png');
        continue;
      }
      if (existingNames.contains(name)) {
        final existingSize = sizes[name] ?? 0;
        if (existingSize > 0 || isMarker) {
          await entity.deleteIgnoreError();
        } else {
          await (await openFileAsync(
            FilePath.join(safDirPath, name),
          )).deleteIgnoreError();
          existingNames.remove(name);
        }
      }
    }
  }

  Future<void> _awaitPendingSafFlush() async {
    final pending = _pendingSafFlush;
    if (pending != null) {
      await pending;
      _pendingSafFlush = null;
    }
    final error = _safFlushError;
    if (error != null) {
      _safFlushError = null;
      throw error;
    }
  }

  Future<Set<String>> _prepareBatchStagingForSafCopy(
    String batchDirPath,
    String safRootPath,
  ) async {
    if (comic?.chapters == null) {
      await _prepareStagingForSafCopy(batchDirPath, safRootPath);
      return const {};
    }
    final safRoot = await openDirectoryAsync(safRootPath);
    final existingSafDirs = <String>{};
    if (await safRoot.exists()) {
      await for (final entity in safRoot.list(followLinks: false)) {
        if (entity is Directory) {
          existingSafDirs.add(entity.name);
        }
      }
    }
    final newChapterDirs = <String>{};
    final batchDir = Directory(batchDirPath);
    if (!await batchDir.exists()) return newChapterDirs;
    await for (final entity in batchDir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final chapterDirName = entity.name;
      if (existingSafDirs.contains(chapterDirName)) {
        final safChapterPath = FilePath.join(safRootPath, chapterDirName);
        await _prepareStagingForSafCopy(entity.path, safChapterPath);
        _existingSafPages.remove(safChapterPath);
      } else if (await _hasStagingFiles(entity.path)) {
        newChapterDirs.add(FilePath.join(safRootPath, chapterDirName));
      }
      if (!await _hasStagingFiles(entity.path)) {
        await entity.deleteIgnoreError(recursive: true);
      }
    }
    return newChapterDirs;
  }

  Future<List<String>> _collectStagedSafTargetPaths(
    String batchDirPath,
    String safRootPath, {
    Set<String> skipChapterDirs = const {},
  }) async {
    final batchDir = Directory(batchDirPath);
    if (!await batchDir.exists()) return const [];
    final targets = <String>[];
    await for (final entity in batchDir.list(followLinks: false)) {
      if (entity is File) {
        targets.add(FilePath.join(safRootPath, entity.name));
      } else if (entity is Directory) {
        final safChapterDir = FilePath.join(safRootPath, entity.name);
        if (skipChapterDirs.contains(safChapterDir) ||
            _createdDirectories.contains(safChapterDir)) {
          continue;
        }
        await for (final child in entity.list(followLinks: false)) {
          if (child is File) {
            targets.add(FilePath.join(safChapterDir, child.name));
          }
        }
      }
    }
    return targets;
  }

  Future<void> _flushBatchDirToSaf(
    String batchDirPath,
    int generation, {
    required String label,
    required DateTime? startTime,
    required int downloadMs,
    required int pages,
    required int bytes,
    required double avgWriteMs,
    required double p90WriteMs,
    required double peakBps,
    required int retries,
    required int skipped,
  }) async {
    if (!_isSafPath) return;
    if (!await _hasStagingFiles(batchDirPath)) {
      await Directory(batchDirPath).deleteIgnoreError(recursive: true);
      return;
    }
    if (_safCopyCancelled || !_isRunning || generation != _prefetchGeneration) {
      return;
    }
    final safRootPath = path!;
    final copyThreads = _safCopyThreads;
    try {
      final safRoot = await openDirectoryAsync(safRootPath);
      if (!await safRoot.exists()) {
        await safRoot.create(recursive: true);
      }
      final newChapterDirs = await _prepareBatchStagingForSafCopy(
        batchDirPath,
        safRootPath,
      );
      if (!await _hasStagingFiles(batchDirPath)) {
        await Directory(batchDirPath).deleteIgnoreError(recursive: true);
        return;
      }
      if (_safCopyCancelled ||
          !_isRunning ||
          generation != _prefetchGeneration) {
        return;
      }
      if (!_createdDownloadDirectory) {
        // Record brand-new chapter dirs for O(1) recursive delete on cancel,
        // and only record individual files for pre-existing directories.
        await _recordNewDirectoryPaths(newChapterDirs);
        final stagedTargets = await _collectStagedSafTargetPaths(
          batchDirPath,
          safRootPath,
          skipChapterDirs: newChapterDirs,
        );
        await _recordNewFilePaths(stagedTargets);
      }
      var flushedBytes = 0;
      final flushWatch = Stopwatch()..start();
      await copyDirectoryToSafNative(
        batchDirPath,
        safRootPath,
        concurrency: copyThreads,
        onProgress: (completedFiles, totalFiles, completedBytes, totalBytes) {
          if (totalBytes > flushedBytes) {
            flushedBytes = totalBytes;
          }
        },
        isCancelled: () =>
            _safCopyCancelled ||
            !_isRunning ||
            generation != _prefetchGeneration,
      );
      flushWatch.stop();
      if (pages > 0 || flushedBytes > 0) {
        final effectiveBytes = flushedBytes > 0 ? flushedBytes : bytes;
        final e2eMs = startTime != null
            ? DateTime.now().difference(startTime).inMilliseconds
            : (downloadMs + flushWatch.elapsedMilliseconds);
        DownloadDebugStats.record(
          ChapterDownloadMetric(
            timestamp: DateTime.now(),
            comicTitle: title,
            chapterId: label,
            mode: 'SAF-Batch',
            pageCount: pages,
            totalBytes: effectiveBytes,
            downloadDurationMs: downloadMs,
            avgPageWriteMs: avgWriteMs,
            p90PageWriteMs: p90WriteMs,
            safFlushDurationMs: flushWatch.elapsedMilliseconds,
            safFlushBytes: effectiveBytes,
            safConcurrency: copyThreads,
            endToEndDurationMs: e2eMs,
            peakBytesPerSec: peakBps,
            retryCount: retries,
            skippedCount: skipped,
          ),
        );
      }
      await Directory(batchDirPath).deleteIgnoreError(recursive: true);
    } on CopyCancelledException {
      // Keep staging batch directory so the next resume finishes copying it.
    } catch (e, s) {
      if (_safCopyCancelled || generation != _prefetchGeneration) return;
      Log.error('Download', 'SAF batch flush failed for $label: $e', s);
      _safFlushError = e;
    }
  }

  Future<void> _rotateAndStartSafBatchFlush(int generation) async {
    await _awaitPendingSafFlush();
    if (!_isRunning || generation != _prefetchGeneration) return;
    final activeDir = Directory(_stagingActivePath);
    if (!await _hasStagingFiles(activeDir.path)) {
      _resetBatchCounters();
      return;
    }
    final flushingDir = Directory(_stagingFlushingPath);
    if (await flushingDir.exists()) {
      await _flushBatchDirToSaf(
        flushingDir.path,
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
      if (!_isRunning || generation != _prefetchGeneration) return;
    }
    await activeDir.rename(_stagingFlushingPath);
    final label = _pendingBatchChapterIds.length > 1
        ? 'batch ${_pendingBatchChapterIds.length}ch (${_pendingBatchChapterIds.first}..${_pendingBatchChapterIds.last})'
        : (_pendingBatchChapterIds.firstOrNull ?? 'batch');
    final avgWriteMs = _pendingBatchWriteMs.isEmpty
        ? 0.0
        : _pendingBatchWriteMs.reduce((a, b) => a + b) /
              _pendingBatchWriteMs.length;
    final p90WriteMs = DownloadDebugStats.percentile(_pendingBatchWriteMs, 0.9);
    final startTime = _pendingBatchStartTime;
    final downloadMs = _pendingBatchDownloadMs;
    final pages = _pendingBatchPages;
    final bytes = _pendingBatchBytes;
    final peakBps = _pendingBatchPeakBps;
    final retries = _pendingBatchRetries;
    final skipped = _pendingBatchSkipped;
    _resetBatchCounters();
    _pendingSafFlush = _flushBatchDirToSaf(
      _stagingFlushingPath,
      generation,
      label: label,
      startTime: startTime,
      downloadMs: downloadMs,
      pages: pages,
      bytes: bytes,
      avgWriteMs: avgWriteMs,
      p90WriteMs: p90WriteMs,
      peakBps: peakBps,
      retries: retries,
      skipped: skipped,
    );
  }
}
