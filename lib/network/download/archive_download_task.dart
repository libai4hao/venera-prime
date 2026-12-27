part of '../download.dart';

class ArchiveDownloadTask extends DownloadTask {
  final String archiveUrl;

  final ComicDetails comic;

  late ComicSource source;

  /// Download comic by archive url
  ///
  /// Currently only support zip file and comics without chapters
  ArchiveDownloadTask(this.archiveUrl, this.comic) {
    source = ComicSource.find(comic.sourceKey)!;
  }

  FileDownloader? _downloader;
  Future<void>? _extracting;

  bool _createdDownloadDirectory = false;

  String get _taskKey {
    var hash = 0x811c9dc5;
    for (final codeUnit in '$id:${comicType.value}:$archiveUrl'.codeUnits) {
      hash ^= codeUnit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash.toRadixString(16);
  }

  File get _archiveFile =>
      File(FilePath.join(App.dataPath, 'archive_downloading_$_taskKey.zip'));

  File get _archiveStatusFile => File('${_archiveFile.path}.download');

  String _message = "Fetching comic info...";

  bool _isRunning = false;

  bool _isError = false;

  void _setError(String message) {
    _isRunning = false;
    _isError = true;
    _message = message;
    notifyListeners();
    Log.error("Download", message);
    LocalManager().scheduleDownloads();
  }

  Future<void> _cleanupCreatedDirectory() async {
    final downloadPath = path;
    if (!_createdDownloadDirectory || downloadPath == null) return;
    if (LocalManager().isManagedPath(downloadPath)) {
      await Directory(downloadPath).deleteIgnoreError(recursive: true);
    }
    path = null;
    _createdDownloadDirectory = false;
  }

  @override
  void cancel() async {
    _requestBackgroundCancellation();
    _isRunning = false;
    try {
      await _downloader?.stop();
      try {
        await _extracting;
      } catch (_) {
        // The extraction task reports its own error; cancellation still owns
        // the cleanup that follows.
      }
      if (_createdDownloadDirectory &&
          path != null &&
          LocalManager().isManagedPath(path!)) {
        await Directory(path!).deleteIgnoreError(recursive: true);
      }
      await _archiveFile.deleteIgnoreError();
      await _archiveStatusFile.deleteIgnoreError();
      await Directory(
        FilePath.join(App.cachePath, 'archive_staging_$_taskKey'),
      ).deleteIgnoreError(recursive: true);
      path = null;
      LocalManager().removeTask(this);
    } catch (error) {
      _backgroundTask?.addError(error.toString());
      rethrow;
    } finally {
      _finishBackgroundCancellation();
    }
  }

  @override
  String get sourceKey => source.key;

  @override
  ComicType get comicType => ComicType(source.key.hashCode);

  @override
  String? get cover => comic.cover;

  @override
  String get id => comic.id;

  @override
  bool get isError => _isError;

  @override
  Future<void> retryAllFailures({bool startImmediately = true}) async {
    _isError = false;
    _manualPaused = false;
    notifyListeners();
    if (startImmediately) {
      LocalManager().startTaskManually(this);
    }
  }

  @override
  bool get isPaused => !_isRunning;

  @override
  String get message => _message;

  int _currentBytes = 0;

  int _expectedBytes = 0;

  int _speed = 0;

  @override
  void pause() {
    _resumeRequested = false;
    _isRunning = false;
    _message = "Paused";
    _downloader?.stop();
    notifyListeners();
  }

  @override
  double get progress =>
      _expectedBytes == 0 ? 0 : _currentBytes / _expectedBytes;

  @override
  int get completedUnits => _currentBytes;
  @override
  int? get totalUnits => _expectedBytes > 0 ? _expectedBytes : null;

  @override
  void resume() {
    _runSerialized(_resume, _setError);
  }

  Future<void> _resume() async {
    if (_isRunning) {
      return;
    }
    _isError = false;
    _manualPaused = false;
    _isRunning = true;
    _message = "Downloading...";
    trackBackgroundTask();
    notifyListeners();

    if (path == null) {
      var dir = await LocalManager().findValidDirectory(
        comic.id,
        comicType,
        comic.title,
      );
      final existed = await dir.exists();
      if (!existed) {
        try {
          await dir.create();
        } catch (e) {
          _setError("Error: $e");
          return;
        }
      }
      path = dir.path;
      _createdDownloadDirectory = !existed;
    }

    if (path == null || !LocalManager().isManagedPath(path!)) {
      _setError("Error: Download path is outside local storage");
      return;
    }

    final archiveFile = _archiveFile;

    Log.info("Download", "Downloading ${MyLogInterceptor.safeUrl(archiveUrl)}");

    _downloader = FileDownloader(archiveUrl, archiveFile.path);

    bool isDownloaded = false;

    try {
      await for (var status in _downloader!.start()) {
        _currentBytes = status.downloadedBytes;
        _expectedBytes = status.totalBytes;
        _message =
            "${bytesToReadableString(_currentBytes)}/${bytesToReadableString(_expectedBytes)}";
        _speed = status.bytesPerSecond;
        isDownloaded = status.isFinished;
        notifyListeners();
      }
    } catch (e) {
      await _cleanupCreatedDirectory();
      _setError("Error: $e");
      return;
    }

    if (!_isRunning) {
      return;
    }

    if (!isDownloaded) {
      await _cleanupCreatedDirectory();
      _setError("Error: Download failed");
      return;
    }

    try {
      _message = 'Extracting archive...';
      notifyListeners();
      final extracting = _extractArchive(archiveFile.path, path!, _taskKey);
      _extracting = extracting;
      await extracting;
    } catch (e) {
      await _cleanupCreatedDirectory();
      _setError("Failed to extract archive: $e");
      return;
    } finally {
      _extracting = null;
    }

    if (!_isRunning) return;
    await archiveFile.deleteIgnoreError();

    await LocalManager().completeTask(this);
    _isRunning = false;
  }

  static Future<void> _extractArchive(
    String archive,
    String outDir,
    String taskKey,
  ) async {
    if (!LocalManager().isManagedPath(outDir)) {
      throw const FileSystemException(
        'Refusing to publish archive outside local storage',
      );
    }
    final staging = Directory(
      FilePath.join(App.cachePath, 'archive_staging_$taskKey'),
    );
    try {
      await ArchiveSecurity.extract(File(archive), staging);
      await copyDirectoryIsolate(staging, Directory(outDir));
    } finally {
      await staging.deleteIgnoreError(recursive: true);
    }
  }

  @override
  int get speed => _speed;

  @override
  String get title => comic.title;

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": "ArchiveDownloadTask",
      "archiveUrl": archiveUrl,
      "comic": comic.toJson(),
      "path": path,
      "manualPaused": _manualPaused,
    };
  }

  static ArchiveDownloadTask? fromJson(Map<String, dynamic> json) {
    if (json["type"] != "ArchiveDownloadTask") {
      return null;
    }
    final comic = ComicDetails.fromJson(json["comic"]);
    if (ComicSource.find(comic.sourceKey) == null) return null;
    return ArchiveDownloadTask(json["archiveUrl"], comic)
      ..path = DownloadTask.restoreManagedPath(json["path"])
      .._manualPaused = json["manualPaused"] == true;
  }

  String _findCover() {
    var files = Directory(path!).listSync();
    for (var f in files) {
      if (f.name.startsWith('cover')) {
        return f.name;
      }
    }
    files.sort((a, b) {
      return a.name.compareTo(b.name);
    });
    return files.first.name;
  }

  int _countPages() {
    try {
      const imageExtensions = {
        'jpg',
        'jpeg',
        'png',
        'webp',
        'gif',
        'jpe',
        'avif',
        'bmp',
      };
      return Directory(path!).listSync(recursive: true).whereType<File>().where(
        (file) {
          final name = file.name.toLowerCase();
          return !name.startsWith('cover.') &&
              imageExtensions.contains(file.extension.toLowerCase());
        },
      ).length;
    } catch (_) {
      return 0;
    }
  }

  @override
  LocalComic toLocalComic() {
    final pageCount = _countPages();
    return LocalComic(
      id: comic.id,
      title: title,
      subtitle: comic.subTitle ?? '',
      tags: comic.tags.entries.expand((e) {
        return e.value.map((v) => "${e.key}:$v");
      }).toList(),
      directory: Directory(path!).name,
      chapters: null,
      cover: _findCover(),
      comicType: ComicType(source.key.hashCode),
      downloadedChapters: [],
      createdAt: DateTime.now(),
      language: comic.language,
      pageCount: pageCount > 0 ? pageCount : null,
    );
  }
}
