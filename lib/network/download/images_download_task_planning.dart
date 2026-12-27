part of '../download.dart';

extension _ImagesDownloadTaskPlanning on ImagesDownloadTask {
  Future<void> _writeDownloadInfo() async {
    if (path == null || comic == null) {
      return;
    }
    try {
      var file = Directory(path!).joinFile(ImagesDownloadTask._downloadInfoFileName);
      await file.writeAsBytes(
        utf8.encode(
          jsonEncode({
            "id": comicId,
            if (_ownerToken != null) "owner": _ownerToken,
            "type": comicType.value,
            "source": source.key,
            "title": comic!.title,
          }),
        ),
      );
    } catch (e, s) {
      Log.error("Download", "Failed to write download info: $e", s);
      rethrow;
    }
  }

  Future<void> _deleteDownloadInfo() async {
    if (path == null) {
      return;
    }
    await Directory(path!).joinFile(ImagesDownloadTask._downloadInfoFileName).deleteIgnoreError();
  }

  String _chapterDirectoryPath(String chapterId) {
    return FilePath.join(
      path!,
      LocalManager.getChapterDirectoryName(chapterId),
    );
  }

  String _currentSaveDirectoryPath() {
    if (comic!.chapters != null) {
      final id = _currentChapterId ?? _images!.keys.elementAt(_chapter);
      return _chapterDirectoryPath(id);
    }
    return path!;
  }

  Iterable<String> _requestedChapterIds() sync* {
    var comicChapters = comic?.chapters;
    if (comicChapters == null) {
      return;
    }
    var selectedChapters = _chapters?.toSet();
    for (var chapterId in comicChapters.ids) {
      if (selectedChapters == null || selectedChapters.contains(chapterId)) {
        yield chapterId;
      }
    }
  }

  int get _prefetchWindow {
    final value = appdata.settings['chapterPrefetchWindow'];
    if (value is! num || !value.isFinite) return 1;
    return value.toInt().clamp(1, 2);
  }

  void _syncPlannedChapterIds() {
    if (comic?.chapters == null) {
      _plannedChapterIds = const [''];
      return;
    }
    final requested = _requestedChapterIds().toList();
    if (_plannedChapterIds.isEmpty) {
      _plannedChapterIds = requested;
    } else {
      final known = _plannedChapterIds.toSet();
      for (final id in requested) {
        if (known.add(id)) {
          _plannedChapterIds.add(id);
        }
      }
    }
  }

  List<String> _chapterIdsNeedingImageList() {
    if (comic?.chapters == null) {
      return const [];
    }
    var images = _images;
    final list = _plannedChapterIds.isNotEmpty
        ? _plannedChapterIds
        : _requestedChapterIds().toList();
    return list.where((id) => images?[id]?.isNotEmpty != true).toList();
  }

  void _refreshTotalCount() {
    final keys = <String>{...?_images?.keys, ..._chapterPageCounts.keys};
    var total = 0;
    for (final key in keys) {
      total += _images?[key]?.length ?? _chapterPageCounts[key] ?? 0;
    }
    _totalCount = total;
  }

  Future<Res<List<String>>> _loadChapterImages(
    String chapterId,
    int generation,
  ) async {
    final existing = _images?[chapterId];
    if (existing != null && existing.isNotEmpty) {
      _chapterPageCounts[chapterId] = existing.length;
      return Res(existing);
    }
    while (_activeImageListRequest != null) {
      final active = _activeImageListRequest!;
      final sameChapter = _activeImageListChapterId == chapterId;
      final res = await active;
      if (generation != _prefetchGeneration || !_isRunning) {
        return const Res.error('Canceled');
      }
      if (sameChapter) {
        return res;
      }
      final loaded = _images?[chapterId];
      if (loaded != null && loaded.isNotEmpty) {
        return Res(loaded);
      }
    }
    if (generation != _prefetchGeneration || !_isRunning) {
      return const Res.error('Canceled');
    }
    final completer = Completer<Res<List<String>>>();
    _activeImageListRequest = completer.future;
    _activeImageListChapterId = chapterId;
    try {
      final res = await _runWithRetry(() async {
        final r = await source.loadComicPages!(
          comicId,
          chapterId.isEmpty ? null : chapterId,
        );
        if (r.error) {
          throw r.errorMessage!;
        } else {
          return r.data;
        }
      }, shouldContinue: () => _isRunning && generation == _prefetchGeneration);
      if (generation != _prefetchGeneration || !_isRunning) {
        const canceled = Res<List<String>>.error('Canceled');
        completer.complete(canceled);
        return canceled;
      }
      if (!res.error) {
        _images ??= {};
        _images![chapterId] = res.data;
        _chapterPageCounts[chapterId] = res.data.length;
        _refreshTotalCount();
        _removeFailureWhere(
          (item) =>
              item.kind == DownloadFailureKind.imageList &&
              item.chapterId == chapterId,
        );
        await LocalManager().saveCurrentDownloadingTasks();
      } else {
        _recordFailure(
          DownloadFailure(
            kind: DownloadFailureKind.imageList,
            chapterId: chapterId,
            chapterTitle: _chapterTitleFor(chapterId),
            message: res.errorMessage ?? 'Failed to load image list',
          ),
        );
      }
      completer.complete(res);
      return res;
    } catch (e) {
      final failed = Res<List<String>>.error(e.toString());
      if (!completer.isCompleted) {
        completer.complete(failed);
      }
      return failed;
    } finally {
      if (identical(_activeImageListRequest, completer.future)) {
        _activeImageListRequest = null;
        _activeImageListChapterId = null;
      }
    }
  }

  void _maybePrefetchNextChapter(int currentIndex, int generation) {
    if (comic?.chapters == null ||
        !_isRunning ||
        generation != _prefetchGeneration ||
        _activeImageListRequest != null) {
      return;
    }
    final upper = (currentIndex + _prefetchWindow).clamp(
      0,
      _plannedChapterIds.length - 1,
    );
    for (var i = currentIndex + 1; i <= upper; i++) {
      final nextId = _plannedChapterIds[i];
      if (_images?[nextId]?.isNotEmpty == true) continue;
      unawaited(
        _loadChapterImages(nextId, generation).then((res) {
          if (!res.error &&
              _isRunning &&
              generation == _prefetchGeneration &&
              _activeImageListRequest == null) {
            _maybePrefetchNextChapter(currentIndex, generation);
          }
        }),
      );
      return;
    }
  }

  Future<Map<String, Set<int>>> _scanChapters({
    bool includeStaging = true,
  }) async {
    final result = <String, Set<int>>{};
    for (final entry in _images!.entries) {
      if (!_isRunning) break;
      final dirPath = comic!.chapters == null
          ? path!
          : _chapterDirectoryPath(entry.key);
      result[entry.key] = await _downloadedPageIndexes(
        dirPath,
        entry.value.length,
        chapterId: entry.key,
        includeStaging: includeStaging,
      );
    }
    return result;
  }

  String _formatDownloadProgressMessage() {
    var message = "$_downloadedCount/$_totalCount";
    if (_skippedImageCount > 0) {
      message += " ($_skippedImageCount skipped)";
    }
    return message;
  }

  Future<void> _writeSkippedImagePlaceholder(
    Directory saveTo,
    int index,
    Object error,
  ) async {
    if (!await saveTo.exists()) {
      await saveTo.create(recursive: true);
    }
    final isStagedDir = !saveTo.path.startsWith('android://') && _isSafPath;
    var file = await openFileAsync(FilePath.join(saveTo.path, "$index.png"));
    if (!isStagedDir) {
      await _recordNewFile(file);
    }
    await file.writeAsBytes(base64Decode(ImagesDownloadTask._skippedImagePlaceholderBase64));
    var errorFile = await openFileAsync(
      FilePath.join(saveTo.path, ".$index.error.txt"),
    );
    if (!isStagedDir) {
      await _recordNewFile(errorFile);
    }
    await errorFile.writeAsBytes(utf8.encode(error.toString()));
    (_failedPageIndexes[saveTo.path] ??= {}).add(index);
    _skippedImageCount++;
  }

  Future<(Set<int>, Set<int>)> _scanDirectoryPageStats(
    String directoryPath,
    int count,
  ) async {
    final indexes = <int>{};
    final failed = <int>{};
    void inspect(String name, int size) {
      final marker = RegExp(r'^\.(\d+)\.error\.txt$').firstMatch(name);
      if (marker != null) {
        final index = int.tryParse(marker[1]!);
        if (index != null) failed.add(index);
        return;
      }
      final dot = name.lastIndexOf('.');
      final index = int.tryParse(dot < 0 ? name : name.substring(0, dot));
      if (index != null && index >= 0 && index < count && size > 0) {
        indexes.add(index);
      }
    }

    if (directoryPath.startsWith('android://')) {
      final sizes = await const MethodChannel(
        'flutter_saf/metadata',
      ).invokeMapMethod<String, int>('fileSizes', directoryPath);
      if (sizes == null) throw StateError('Missing SAF directory listing');
      sizes.forEach(inspect);
      _existingSafPages[directoryPath] = sizes.keys.toSet();
    } else {
      final directory = Directory(directoryPath);
      if (await directory.exists()) {
        await for (final entity in directory.list(followLinks: false)) {
          if (entity is File) {
            inspect(entity.name, await File(entity.path).length());
          }
        }
      }
    }
    _failedPageIndexes[directoryPath] = failed;
    return (indexes, failed);
  }
}
