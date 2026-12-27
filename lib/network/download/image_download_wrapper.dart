part of '../download.dart';

class _ImageDownloadWrapper {
  final ImagesDownloadTask task;

  final String chapter;

  final int index;

  final String image;

  final Directory saveTo;

  _ImageDownloadWrapper(
    this.task,
    this.chapter,
    this.image,
    this.saveTo,
    this.index,
  ) {
    start();
  }

  bool isComplete = false;

  String? error;

  String? skippedError;

  bool isCancelled = false;

  void cancel() {
    isCancelled = true;
    var pendingWrite = _pendingWrite;
    if (pendingWrite == null) {
      _completeWaiters();
    } else {
      unawaited(pendingWrite.catchError((_) {}).whenComplete(_completeWaiters));
    }
  }

  var completers = <Completer<_ImageDownloadWrapper>>[];

  var retry = 6;

  Future<void>? _pendingWrite;

  void _completeWaiters() {
    for (var c in completers) {
      if (!c.isCompleted) {
        c.complete(this);
      }
    }
    completers.clear();
  }

  void start() async {
    int lastBytes = 0;
    try {
      await for (var p in ImageDownloader.loadComicImageUnwrapped(
        image,
        task.source.key,
        task.comicId,
        chapter,
        cacheResult: false,
      )) {
        if (isCancelled) {
          return;
        }
        task.onData(p.currentBytes - lastBytes);
        lastBytes = p.currentBytes;
        if (p.imageBytes != null) {
          var fileType = detectFileType(p.imageBytes!);
          final name = '$index${fileType.ext}';
          final bytes = p.imageBytes!;
          final parent = saveTo;
          final known = task._existingSafPages[parent.path];
          final checkMarker =
              task._failedPageIndexes[parent.path]?.contains(index) ?? true;
          Future<void> writePage() async {
            if (fileType.ext.length > 1 &&
                parent is AndroidDirectory &&
                task._createdDownloadDirectory &&
                !checkMarker &&
                known != null &&
                !known.contains(name)) {
              await parent.writeNewPage(
                name,
                bytes,
                concurrency: task._safDirectWriteThreads,
              );
              known.add(name);
              return;
            }
            final isStagedDir =
                !parent.path.startsWith('android://') && task._isSafPath;
            final file = await openFileAsync(FilePath.join(parent.path, name));
            if (!isStagedDir) {
              await task._recordNewFile(file);
            }
            await writeDownloadedPage(
              file,
              index,
              bytes,
              checkMarker: checkMarker,
            );
          }

          final writeSw = Stopwatch()..start();
          final pendingWrite = writePage();
          _pendingWrite = pendingWrite;
          try {
            await pendingWrite;
          } finally {
            writeSw.stop();
            _pendingWrite = null;
          }
          task._recordPageMetric(
            bytes.length,
            writeSw.elapsedMicroseconds / 1000.0,
          );
          if (isCancelled) {
            _completeWaiters();
            return;
          }
          isComplete = true;
          _completeWaiters();
        }
      }
    } catch (e, s) {
      if (isCancelled) {
        _completeWaiters();
        return;
      }
      Log.error("Download", e.toString(), s);
      task._chapterRetryCount++;
      retry--;
      if (retry > 0) {
        unawaited(
          Future.delayed(Duration(seconds: _retryDelaySeconds())).then((_) {
            if (!isCancelled) {
              start();
            }
          }),
        );
        return;
      }
      try {
        _pendingWrite = task._writeSkippedImagePlaceholder(saveTo, index, e);
        await _pendingWrite;
        _pendingWrite = null;
        skippedError = e.toString();
        isComplete = true;
      } catch (writeError, stackTrace) {
        Log.error("Download", writeError.toString(), stackTrace);
        error = "$e\nFailed to write skipped image placeholder: $writeError";
      }
      _completeWaiters();
    }
  }

  int _retryDelaySeconds() {
    var usedRetries = 6 - retry;
    return usedRetries.clamp(1, 30);
  }

  Future<_ImageDownloadWrapper> wait() {
    if (isComplete || error != null || (isCancelled && _pendingWrite == null)) {
      return Future.value(this);
    }
    var c = Completer<_ImageDownloadWrapper>();
    completers.add(c);
    return c.future;
  }
}
