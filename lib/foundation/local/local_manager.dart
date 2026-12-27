part of '../local.dart';

class LocalManager with ChangeNotifier {
  static const defaultLibraryFolderName = 'VeneraPrime';

  static const _ignoredMarkerFiles = {
    '.nomedia',
    '.ds_store',
    'thumbs.db',
    'desktop.ini',
  };

  static bool _isIgnoredMarkerFile(String name) =>
      _ignoredMarkerFiles.contains(name.toLowerCase());

  static LocalManager? _instance;

  LocalManager._();

  factory LocalManager() {
    return _instance ??= LocalManager._();
  }

  late Database _db;

  bool isInitialized = false;
  Future<void>? _initializing;

  /// path to the directory where all the comics are stored
  late String path;

  bool _changingPath = false;

  Directory get directory => Directory(path);

  static Future<_DirectoryStats> _walkDirectoryStats(String rootPath) async {
    var files = 0;
    var bytes = 0;
    Future<void> walk(Directory dir) async {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          if (_isIgnoredMarkerFile(entity.name)) continue;
          files++;
          bytes += await File(entity.path).length();
        } else if (entity is Directory) {
          await walk(entity);
        } else {
          throw FileSystemException(
            'Unsupported filesystem entry during verification',
            entity.path,
          );
        }
      }
    }

    await walk(Directory(rootPath));
    return _DirectoryStats(files, bytes);
  }

  late LocalLibrary library;

  static const _imageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'jpe',
    'avif',
    'bmp',
  };

  bool _metadataBackfillAttempted = false;

  List<DownloadTask> downloadingTasks = [];

  bool isDownloadQueuePaused = false;

  Future<void> _taskSaveTail = Future<void>.value();
  Timer? _scheduledTaskSave;

  static int _deleteBatchId = 0;

  /// Keep each deletion batch independent: another batch must never replace or
  /// deduplicate work that has already removed its corresponding DB records.
  static void _deleteDirectories(List<Directory> directories) {
    if (directories.isEmpty) return;
    final paths = directories.map((dir) => dir.path).toList();
    final storagePath = LocalManager().path;
    final root = storagePath.startsWith('android://')
        ? storagePath
        : path_utils.canonicalize(storagePath);
    unawaited(
      BackgroundTasks.instance
          .run<void>('local-delete:${++_deleteBatchId}', 'Delete local files', (
            task,
          ) async {
            task.update(completed: 0, total: paths.length);
            final progress = ReceivePort();
            final subscription = progress.listen((completed) {
              task.update(completed: completed as int);
            });
            late List<String> errors;
            try {
              errors = await _deleteDirectoriesInIsolate(
                paths,
                root,
                progress.sendPort,
              );
            } finally {
              await subscription.cancel();
              progress.close();
            }
            for (final error in errors) {
              task.addError(error);
              Log.error('LocalManager', error);
            }
            task.update(completed: paths.length);
          })
          .catchError((Object error, StackTrace stack) {
            // BackgroundTasks.run has already retained the failure for inspection.
            Log.error(
              'LocalManager',
              'Failed to run local directory cleanup: $error',
              stack,
            );
          }),
    );
  }

  // Only send paths, the captured storage root, and a SendPort to the worker.
  // In particular, do not capture the UI task/notifier in an isolate closure.
  static Future<List<String>> _deleteDirectoriesInIsolate(
    List<String> paths,
    String root,
    SendPort progress,
  ) => Isolate.run(() async {
    var errors = <String>[];
    final saf = root.startsWith('android://');
    final needsSaf = saf || paths.any((path) => path.startsWith('android://'));
    if (needsSaf) {
      await SAFTaskWorker().init();
    }
    try {
      await overrideIO(() async {
        var completed = 0;
        for (var path in paths) {
          var dir = Directory(path);
          try {
            final target = path_utils.canonicalize(path);
            var current = target;
            var safe = saf
                ? _isSafChild(root, path)
                : target != root && path_utils.isWithin(root, target);
            while (safe && !saf) {
              if (FileSystemEntity.typeSync(current, followLinks: false) ==
                  FileSystemEntityType.link) {
                safe = false;
                break;
              }
              if (current == root) break;
              final parent = path_utils.dirname(current);
              if (parent == current ||
                  (parent != root && !path_utils.isWithin(root, parent))) {
                safe = false;
                break;
              }
              current = parent;
            }
            if (!safe) {
              throw const FileSystemException(
                'Refusing to delete a path outside local storage',
              );
            }
            for (var attempt = 0; attempt < 3; attempt++) {
              if (!await dir.exists()) {
                break;
              }
              if (FileSystemEntity.typeSync(dir.path, followLinks: false) ==
                  FileSystemEntityType.link) {
                throw const FileSystemException(
                  'Refusing to delete a symbolic link',
                );
              }
              try {
                await dir.delete(recursive: true);
              } catch (e) {
                if (attempt == 2) rethrow;
              }
              if (!await dir.exists()) {
                break;
              }
              await Future.delayed(Duration(milliseconds: 100 * (attempt + 1)));
            }
            if (await dir.exists()) {
              throw FileSystemException(
                'Directory still exists after delete retries',
                dir.path,
              );
            }
          } catch (e, s) {
            errors.add(
              "Failed to delete local directory ${dir.path}: "
              "$e\n${s.toString()}",
            );
          } finally {
            progress.send(++completed);
          }
        }
      });
    } finally {
      if (needsSaf) {
        SAFTaskWorker().dispose();
      }
    }
    return errors;
  });

  static bool _isSafChild(String root, String target) {
    if (!target.startsWith('$root/')) return false;
    return target
        .substring(root.length + 1)
        .split('/')
        .every((part) => part.isNotEmpty && part != '.' && part != '..');
  }

  static String getChapterDirectoryName(String name) {
    var builder = StringBuffer();
    for (var i = 0; i < name.length; i++) {
      var char = name[i];
      if (char == '/' ||
          char == '\\' ||
          char == ':' ||
          char == '*' ||
          char == '?' ||
          char == '"' ||
          char == '<' ||
          char == '>' ||
          char == '|') {
        builder.write('_');
      } else {
        builder.write(char);
      }
    }
    return builder.toString();
  }

  void _notifyChanged() => notifyListeners();

  @override
  void dispose() {
    super.dispose();
    close();
  }
}
