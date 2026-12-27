part of '../download.dart';

class ImagesDownloadTask extends DownloadTask with _TransferSpeedMixin {
  // 1x1 transparent PNG used to keep page order when an image is skipped.
  static const _skippedImagePlaceholderBase64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII=';

  final ComicSource source;

  final String comicId;

  /// comic details. If null, the comic details will be fetched from the source.
  ComicDetails? comic;

  /// chapters to download. If null, all chapters will be downloaded.
  List<String>? _chapters;

  List<String>? get chapters =>
      _chapters == null ? null : List.unmodifiable(_chapters!);

  @override
  String get sourceKey => source.key;

  @override
  String get id => comicId;

  @override
  ComicType get comicType => ComicType(source.key.hashCode);

  String? comicTitle;

  bool _createdDownloadDirectory = false;
  String? _ownerToken;
  bool _committing = false;
  bool get isCommitting => _committing;

  Future<void>? _pendingSafFlush;
  Object? _safFlushError;
  bool _safCopyCancelled = false;

  Stopwatch? _chapterWatch;
  DateTime? _chapterStartTime;
  int _chapterDownloadedPages = 0;
  int _chapterDownloadedBytes = 0;
  int _chapterRetryCount = 0;
  int _chapterSkippedCount = 0;
  double _chapterPeakBytesPerSec = 0;
  final List<double> _chapterPageWriteMs = [];
  final Map<
    String,
    ({
      DateTime startTime,
      int downloadMs,
      int pages,
      int bytes,
      double avgWriteMs,
      double p90WriteMs,
      double peakBps,
      int retries,
      int skipped,
    })
  >
  _pendingChapterMetrics = {};

  static const int _safBatchPageThreshold = 150;
  static const int _safBatchByteThreshold = 60 * 1024 * 1024;

  int _pendingBatchPages = 0;
  int _pendingBatchBytes = 0;
  int _pendingBatchDownloadMs = 0;
  int _pendingBatchRetries = 0;
  int _pendingBatchSkipped = 0;
  double _pendingBatchPeakBps = 0;
  final List<double> _pendingBatchWriteMs = [];
  final List<String> _pendingBatchChapterIds = [];
  DateTime? _pendingBatchStartTime;

  ImagesDownloadTask({
    required this.source,
    required this.comicId,
    this.comic,
    List<String>? chapters,
    this.comicTitle,
  }) : _chapters = chapters == null ? null : List<String>.from(chapters);

  final _createdFiles = <String>{};
  final _createdDirectories = <String>{};
  bool _cancelled = false;

  @override
  void cancel() {
    if (_cancelled || _committing) return;
    _cancelled = true;
    _safCopyCancelled = true;
    _manualPaused = false;
    _isError = false;
    _retryCleanupPending = false;
    _retryToken++;
    _prefetchGeneration++;
    _activeImageListRequest = null;
    _activeImageListChapterId = null;
    _requestBackgroundCancellation();
    _isRunning = false;
    _message = "Cancelling...";
    stopRecorder();
    notifyListeners();
    unawaited(_cancelAndClean());
  }

  @override
  String? get cover => _cover ?? comic?.cover;

  @override
  String get message => _message;

  @override
  void pause() {
    _resumeRequested = false;
    _safCopyCancelled = true;
    _retryCleanupPending = false;
    _retryToken++;
    _prefetchGeneration++;
    _activeImageListRequest = null;
    _activeImageListChapterId = null;
    if (isPaused) {
      return;
    }
    _isRunning = false;
    _message = "Paused";
    _currentSpeed = 0;
    for (var entry in tasks.entries) {
      if (!entry.value.isComplete) {
        entry.value.cancel();
      }
    }
    stopRecorder();
    notifyListeners();
  }

  @override
  double get progress => _totalCount == 0 ? 0 : _downloadedCount / _totalCount;

  @override
  int get completedUnits => _downloadedCount;
  @override
  int? get totalUnits => _totalCount > 0 ? _totalCount : null;

  bool _isRunning = false;

  bool _isError = false;

  String _message = "Fetching comic info...";

  String? _cover;

  /// All loaded chapter image lists, key is chapter id ('' for single-chapter comics).
  Map<String, List<String>>? _images;

  /// Ordered list of chapter IDs planned for this download task.
  List<String> _plannedChapterIds = [];

  /// Known page counts per chapter ID (persisted across restarts).
  Map<String, int> _chapterPageCounts = {};

  /// Persisted failure items without image URLs.
  final List<DownloadFailure> _failures = [];

  int _prefetchGeneration = 0;

  int _retryToken = 0;

  bool _retryCleanupPending = false;

  @override
  bool get isBlocked => super.isBlocked || _retryCleanupPending;
  Future<Res<List<String>>>? _activeImageListRequest;
  String? _activeImageListChapterId;

  String? _currentChapterId;
  int _currentChapterOrder = 0;
  int _currentChapterDownloaded = 0;
  int _currentChapterTotal = 0;

  List<String> get plannedChapterIds => List.unmodifiable(_plannedChapterIds);

  Map<String, int> get chapterPageCounts =>
      Map.unmodifiable(_chapterPageCounts);

  @override
  List<DownloadFailure> get failures => List.unmodifiable(_failures);

  @override
  String? get currentChapterLabel {
    if (_plannedChapterIds.isEmpty || _currentChapterOrder <= 0) return null;
    final chapterTitle = _currentChapterId == null
        ? null
        : _chapterTitleFor(_currentChapterId!);
    final prefix = 'Ch $_currentChapterOrder/${_plannedChapterIds.length}';
    final label = chapterTitle != null && chapterTitle.isNotEmpty
        ? '$prefix · $chapterTitle'
        : prefix;
    return _currentChapterTotal > 0
        ? '$label ($_currentChapterDownloaded/$_currentChapterTotal)'
        : label;
  }

  @override
  void retryFailure(DownloadFailure failure) {
    if (failure.kind == DownloadFailureKind.page &&
        failure.chapterId != null &&
        failure.pageIndex != null) {
      retryPage(failure.chapterId!, failure.pageIndex!);
      return;
    }
    if (failure.kind == DownloadFailureKind.imageList &&
        failure.chapterId != null) {
      retryChapter(failure.chapterId!);
      return;
    }
    _removeFailureWhere((item) => item.matches(failure));
    _isError = false;
    _manualPaused = false;
    _scheduleRetryCleanup(() async {});
  }

  void retryPage(String chapterId, int pageIndex) {
    _removeFailureWhere(
      (item) =>
          item.kind == DownloadFailureKind.page &&
          item.chapterId == chapterId &&
          item.pageIndex == pageIndex,
    );
    _isError = false;
    _manualPaused = false;
    _scheduleRetryCleanup(
      () => _deleteErrorMarkersForPages(chapterId, [pageIndex]),
    );
  }

  @override
  void retryChapter(String chapterId) {
    final failedPages = _failures
        .where(
          (item) =>
              item.kind == DownloadFailureKind.page &&
              item.chapterId == chapterId &&
              item.pageIndex != null,
        )
        .map((item) => item.pageIndex!)
        .toList();
    final needsImageListReload = _failures.any(
      (item) =>
          item.kind == DownloadFailureKind.imageList &&
          item.chapterId == chapterId,
    );
    _removeFailureWhere((item) => item.chapterId == chapterId);
    if (needsImageListReload) {
      _images?.remove(chapterId);
      _chapterPageCounts.remove(chapterId);
      _refreshTotalCount();
    }
    _isError = false;
    _manualPaused = false;
    _scheduleRetryCleanup(
      () => _deleteErrorMarkersForPages(chapterId, failedPages),
    );
  }

  @override
  Future<void> retryAllFailures({bool startImmediately = true}) {
    final byChapter = <String, List<int>>{};
    for (final failure in _failures) {
      if (failure.kind == DownloadFailureKind.page &&
          failure.chapterId != null &&
          failure.pageIndex != null) {
        (byChapter[failure.chapterId!] ??= []).add(failure.pageIndex!);
      }
      if (failure.kind == DownloadFailureKind.imageList &&
          failure.chapterId != null) {
        _images?.remove(failure.chapterId!);
        _chapterPageCounts.remove(failure.chapterId!);
      }
    }
    _failures.clear();
    _refreshTotalCount();
    _isError = false;
    _manualPaused = false;
    if (!startImmediately && !_isRunning && byChapter.isEmpty) {
      _retryToken++;
      _retryCleanupPending = false;
      notifyListeners();
      return Future<void>.value();
    }
    return _scheduleRetryCleanup(() async {
      for (final entry in byChapter.entries) {
        await _deleteErrorMarkersForPages(entry.key, entry.value);
      }
    }, startImmediately: startImmediately);
  }

  /// Appends additional chapter IDs to an existing task without interrupting
  /// the chapter currently being downloaded. Returns the number of newly added
  /// chapters.
  int appendChapters(List<String> newChapterIds, {ComicDetails? comicDetails}) {
    if (_cancelled || _committing || _chapters == null) return 0;
    if (comic == null && comicDetails != null) {
      comic = comicDetails;
    }
    final existing = <String>{..._chapters!, ..._plannedChapterIds};
    final additions = newChapterIds.where((id) => existing.add(id)).toList();
    if (additions.isEmpty) return 0;

    final orderedSourceIds = comic?.chapters?.ids.toList();
    final merged = <String>[..._chapters!, ...additions];
    if (orderedSourceIds != null && orderedSourceIds.isNotEmpty) {
      final selectedSet = merged.toSet();
      _chapters = [
        for (final id in orderedSourceIds)
          if (selectedSet.remove(id)) id,
        ...selectedSet,
      ];
    } else {
      _chapters = merged;
    }

    if (_isRunning) {
      // Keep the active cursor (_chapter) intact by appending newly added
      // chapters after existing planned chapters instead of reordering before it.
      final orderedAdditions =
          orderedSourceIds != null && orderedSourceIds.isNotEmpty
          ? [
              for (final id in orderedSourceIds)
                if (additions.contains(id)) id,
              for (final id in additions)
                if (!orderedSourceIds.contains(id)) id,
            ]
          : additions;
      final plannedExisting = _plannedChapterIds.toSet();
      _plannedChapterIds = [
        ..._plannedChapterIds,
        for (final id in orderedAdditions)
          if (plannedExisting.add(id)) id,
      ];
    } else {
      final plannedSet = <String>{
        ..._chapters!,
        ..._plannedChapterIds,
        ...additions,
      };
      if (orderedSourceIds != null && orderedSourceIds.isNotEmpty) {
        final remaining = Set<String>.from(plannedSet);
        _plannedChapterIds = [
          for (final id in orderedSourceIds)
            if (remaining.remove(id)) id,
          ...remaining,
        ];
      } else {
        _plannedChapterIds = [..._plannedChapterIds, ...additions];
      }
    }

    _refreshTotalCount();
    LocalManager().saveCurrentDownloadingTasks();
    notifyListeners();
    return additions.length;
  }

  /// Downloaded image count
  int _downloadedCount = 0;

  /// Total image count
  int _totalCount = 0;

  /// Current downloading image index
  int _index = 0;

  /// Current downloading chapter index inside [_images] / [_plannedChapterIds]
  int _chapter = 0;

  int _skippedImageCount = 0;

  var tasks = <int, _ImageDownloadWrapper>{};

  static const _downloadInfoFileName = ".venera_download.json";

  final _existingSafPages = <String, Set<String>>{};
  final _failedPageIndexes = <String, Set<int>>{};

  @visibleForTesting
  Future<void> flushBatchDirToSafForTest(String batchDirPath) async {
    final wasRunning = _isRunning;
    _isRunning = true;
    _safCopyCancelled = false;
    try {
      await _flushBatchDirToSaf(
        batchDirPath,
        _prefetchGeneration,
        label: 'test-batch',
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
    } finally {
      _isRunning = wasRunning;
    }
  }

  List<String> _verifiedChapters = [];

  /// Pages confirmed on disk by the last scan, when one has run.
  int? _pagesOnDiskCount;

  @override
  void resume() {
    if (!_cancelled) {
      _runSerialized(
        _resume,
        (message) => _failWithKind(
          DownloadFailureKind.finalize,
          message,
          statusMessage: message,
        ),
      );
    }
  }

  @override
  void onNextSecond(Timer t) {
    notifyListeners();
    super.onNextSecond(t);
  }

  @override
  int get speed => currentSpeed;

  @override
  String get title => comic?.title ?? comicTitle ?? "Loading...";

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": "ImagesDownloadTask",
      "source": source.key,
      "comicId": comicId,
      "comic": comic?.toJson(),
      "chapters": _chapters,
      "plannedChapterIds": _plannedChapterIds,
      "chapterPageCounts": _chapterPageCounts,
      "failures": _failures.map((e) => e.toJson()).toList(),
      "manualPaused": _manualPaused,
      "isError": _isError,
      "message": _message,
      "path": path,
      "createdDirectory": _createdDownloadDirectory,
      "owner": _ownerToken,
      "createdFiles": _createdFiles.toList(),
      "createdDirectories": _createdDirectories.toList(),
      "cover": _cover,
      "images": _images,
      "downloadedCount": _downloadedCount,
      "skippedImageCount": _skippedImageCount,
      "totalCount": _totalCount,
      "index": _index,
      "chapter": _chapter,
    };
  }

  static ImagesDownloadTask? fromJson(Map<String, dynamic> json) {
    if (json["type"] != "ImagesDownloadTask") {
      return null;
    }

    Map<String, List<String>>? images;
    if (json["images"] != null) {
      images = {};
      for (var entry in json["images"].entries) {
        images[entry.key] = List<String>.from(entry.value);
      }
    }

    final pageCounts = <String, int>{};
    final rawCounts = json["chapterPageCounts"];
    if (rawCounts is Map) {
      for (final entry in rawCounts.entries) {
        if (entry.key is String && entry.value is num) {
          pageCounts[entry.key as String] = (entry.value as num).toInt();
        }
      }
    }
    if (images != null) {
      for (final entry in images.entries) {
        pageCounts.putIfAbsent(entry.key, () => entry.value.length);
      }
    }

    final planned = <String>[];
    final rawPlanned = json["plannedChapterIds"];
    if (rawPlanned is List) {
      planned.addAll(rawPlanned.whereType<String>());
    } else if (images != null && images.isNotEmpty) {
      planned.addAll(images.keys);
    }

    final restoredFailures = <DownloadFailure>[];
    final rawFailures = json["failures"];
    if (rawFailures is List) {
      for (final item in rawFailures) {
        final parsed = DownloadFailure.fromJson(item);
        if (parsed != null) restoredFailures.add(parsed);
      }
    }

    final source = ComicSource.find(json["source"]);
    if (source == null) return null;
    final task =
        ImagesDownloadTask(
            source: source,
            comicId: json["comicId"],
            comic: json["comic"] == null
                ? null
                : ComicDetails.fromJson(json["comic"]),
            chapters: ListOrNull.from(json["chapters"]),
          )
          ..path = DownloadTask.restoreManagedPath(json["path"])
          .._ownerToken = json["owner"] as String?
          .._createdDownloadDirectory =
              json["createdDirectory"] == true && json["owner"] != null
          .._createdFiles.addAll(
            List<String>.from(json["createdFiles"] ?? const []),
          )
          .._createdDirectories.addAll(
            List<String>.from(json["createdDirectories"] ?? const []),
          )
          .._cover = json["cover"]
          .._images = images
          .._plannedChapterIds = planned
          .._chapterPageCounts = pageCounts
          .._downloadedCount = json["downloadedCount"] ?? 0
          .._skippedImageCount = json["skippedImageCount"] ?? 0
          .._totalCount = json["totalCount"] ?? 0
          .._index = json["index"] ?? 0
          .._chapter = json["chapter"] ?? 0
          .._manualPaused = json["manualPaused"] == true
          .._isError = json["isError"] == true;
    if (task._isError && json["message"] is String) {
      task._message = json["message"] as String;
    }
    task._failures.addAll(restoredFailures);
    return task;
  }

  @override
  bool get isError => _isError;

  @override
  bool get isCancelling => _cancelled;

  @override
  bool get isPaused => !_isRunning;

  @override
  LocalComic toLocalComic() {
    return LocalComic(
      id: comic!.id,
      title: title,
      subtitle: comic!.subTitle ?? '',
      tags: comic!.tags.entries.expand((e) {
        return e.value.map((v) => "${e.key}:$v");
      }).toList(),
      directory: Directory(path!).name,
      chapters: comic!.chapters,
      cover: File(_cover!.split("file://").last).name,
      comicType: ComicType(source.key.hashCode),
      downloadedChapters: _verifiedChapters,
      createdAt: DateTime.now(),
      language: comic?.language,
      pageCount: _storedPageCount(),
    );
  }

  /// Pages actually present on disk, falling back to the planned total when
  /// the page manifest is no longer available.
  int? _storedPageCount() {
    final stored = _pagesOnDiskCount ?? 0;
    if (stored > 0) return stored;
    return _totalCount > 0 ? _totalCount : null;
  }

  @override
  bool operator ==(Object other) {
    if (other is ImagesDownloadTask) {
      return other.comicId == comicId && other.source.key == source.key;
    }
    return false;
  }

  @override
  int get hashCode => Object.hash(comicId, source.key);
}
