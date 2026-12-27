import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/io.dart'
    show CopyCancelledException, copyDirectoryToSafNative;

class _LockedFile implements File {
  _LockedFile(this.actual);
  final File actual;
  @override
  String get path => actual.path;
  @override
  bool existsSync() => actual.existsSync();
  @override
  Future<File> delete({bool recursive = false}) async =>
      throw FileSystemException(
        'File locked by another process',
        path,
        const OSError('sharing violation', 32),
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _LockedDirectory implements Directory {
  _LockedDirectory(this.actual);
  final Directory actual;
  @override
  String get path => actual.path;
  @override
  bool existsSync() => actual.existsSync();
  @override
  Future<bool> exists() => actual.exists();
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => actual.list(recursive: recursive, followLinks: followLinks);
  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) => actual
      .listSync(recursive: recursive, followLinks: followLinks)
      .map((e) => e is File ? _LockedFile(e) : e)
      .toList();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final class _LockedOverrides extends IOOverrides {
  _LockedOverrides(this.locked);
  final String locked;
  @override
  Directory createDirectory(String path) {
    final directory = super.createDirectory(path);
    return path == locked ? _LockedDirectory(directory) : directory;
  }
}

void main() {
  test(
    'missing library needs explicit confirmation and is safe to scan',
    () async {
      final root = await Directory.systemTemp.createTemp('missing-library-');
      final manager = LocalManager()..close();
      try {
        App.dataPath = root.path;
        await manager.init();
        final old = manager.directory;
        await old.delete(recursive: true);
        final target = await Directory('${root.path}/replacement').create();
        expect(await manager.abandonedDownloads(), isEmpty);
        expect(
          await manager.setNewPath(target.path),
          'Directory does not exist',
        );
        expect(manager.path, old.path);
        expect(
          await manager.setNewPath(
            target.path,
            confirmedUnavailablePath: old.path,
          ),
          isNull,
        );
        expect(manager.path, target.path);
        expect(await old.exists(), isFalse);
      } finally {
        manager.close();
        await root.delete(recursive: true);
      }
    },
  );
  test(
    'committed storage migration survives Windows-style source cleanup failure',
    () async {
      final root = await Directory.systemTemp.createTemp('storage-move-');
      final old = Directory('${root.path}/old')..createSync();
      final target = Directory('${root.path}/new')..createSync();
      final bytes = List<int>.generate(200000, (i) => i % 251);
      File('${old.path}/page.jpg').writeAsBytesSync(bytes);
      App.dataPath = root.path;
      File('${root.path}/local_path').writeAsStringSync(old.path);
      final manager = LocalManager();
      manager.close();
      try {
        await manager.init();
        await IOOverrides.runWithIOOverrides(() async {
          expect(await manager.setNewPath(target.path), isNull);
        }, _LockedOverrides(old.path));
        expect(manager.path, target.path);
        expect(File('${root.path}/local_path').readAsStringSync(), target.path);
        expect(File('${target.path}/page.jpg').readAsBytesSync(), bytes);
        expect(File('${old.path}/page.jpg').existsSync(), isTrue);
        manager.close();
        await manager.init();
        expect(manager.path, target.path);
      } finally {
        manager.close();
        await root.delete(recursive: true);
      }
    },
  );

  test('an empty target still copies the library', () async {
    final root = await Directory.systemTemp.createTemp('storage-copy-');
    final old = Directory('${root.path}/old')..createSync();
    final target = Directory('${root.path}/new')..createSync();
    final comicDir = Directory('${old.path}/comic')..createSync();
    File('${comicDir.path}/1.jpg').writeAsStringSync('old');
    App.dataPath = root.path;
    File('${root.path}/local_path').writeAsStringSync(old.path);

    final manager = LocalManager();
    manager.close();
    await manager.init();
    try {
      await manager.add(
        LocalComic(
          id: '1',
          title: 'Comic',
          subtitle: '',
          tags: const [],
          directory: 'comic',
          chapters: null,
          cover: '1.jpg',
          comicType: ComicType.local,
          downloadedChapters: const [],
          createdAt: DateTime.utc(2026, 1, 1),
        ),
      );

      final result = await manager.migrateStoragePath(target.path);
      expect(result.switched, isTrue, reason: result.error);
      expect(manager.path, target.path);
      expect(File('${target.path}/comic/1.jpg').readAsStringSync(), 'old');
      // The old copy is cleaned up once the new path is committed.
      expect(File('${old.path}/comic/1.jpg').existsSync(), isFalse);
      expect(manager.find('1', ComicType.local)!.managedByApp, isTrue);
    } finally {
      manager.close();
      await root.delete(recursive: true);
    }
  });

  test('a non-empty target is adopted without copying', () async {
    final root = await Directory.systemTemp.createTemp('storage-adopt-');
    final old = Directory('${root.path}/old')..createSync();
    final target = Directory('${root.path}/new')..createSync();
    final oldComic = Directory('${old.path}/comic')..createSync();
    File('${oldComic.path}/1.jpg').writeAsStringSync('old');
    final newComic = Directory('${target.path}/comic')..createSync();
    File('${newComic.path}/1.jpg').writeAsStringSync('new');
    Directory('${target.path}/extra').createSync();
    App.dataPath = root.path;
    File('${root.path}/local_path').writeAsStringSync(old.path);

    final manager = LocalManager();
    manager.close();
    await manager.init();
    try {
      await manager.add(
        LocalComic(
          id: '1',
          title: 'Comic',
          subtitle: '',
          tags: const [],
          directory: 'comic',
          chapters: null,
          cover: '1.jpg',
          comicType: ComicType.local,
          downloadedChapters: const [],
          createdAt: DateTime.utc(2026, 1, 1),
        ),
      );

      final result = await manager.adoptExistingPath(target.path);
      expect(result.success, isTrue, reason: result.errorMessage);
      expect(manager.path, target.path);
      expect(File('${root.path}/local_path').readAsStringSync(), target.path);
      expect(File('${newComic.path}/1.jpg').readAsStringSync(), 'new');
      // Adoption never copies or deletes the previous root.
      expect(File('${oldComic.path}/1.jpg').readAsStringSync(), 'old');
      expect(File('${target.path}/comic/1.jpg').existsSync(), isTrue);

      final conflict = result.data.conflicts.single;
      expect(
        conflict.duplicatePath.replaceAll('\\', '/'),
        oldComic.path.replaceAll('\\', '/'),
      );
      final stored = manager.find('1', ComicType.local)!;
      expect(stored.directory, 'comic');
      expect(stored.managedByApp, isTrue);
      expect(
        stored.baseDir.replaceAll('\\', '/'),
        newComic.path.replaceAll('\\', '/'),
      );
    } finally {
      manager.close();
      await root.delete(recursive: true);
    }
  });

  test('adoption rolls back when the new path cannot be persisted', () async {
    final root = await Directory.systemTemp.createTemp('storage-rollback-');
    final old = Directory('${root.path}/old')..createSync();
    final target = Directory('${root.path}/new')..createSync();
    final oldComic = Directory('${old.path}/comic')..createSync();
    File('${oldComic.path}/1.jpg').writeAsStringSync('old');
    File('${target.path}/keep.jpg').writeAsStringSync('keep');
    App.dataPath = root.path;
    final pathFile = File('${root.path}/local_path')
      ..writeAsStringSync(old.path);

    final manager = LocalManager();
    manager.close();
    await manager.init();
    pathFile.deleteSync();
    Directory(pathFile.path).createSync();
    try {
      await manager.add(
        LocalComic(
          id: '1',
          title: 'Comic',
          subtitle: '',
          tags: const [],
          directory: 'comic',
          chapters: null,
          cover: '1.jpg',
          comicType: ComicType.local,
          downloadedChapters: const [],
          createdAt: DateTime.utc(2026, 1, 1),
        ),
      );

      final result = await manager.adoptExistingPath(target.path);
      expect(result.success, isFalse);
      expect(result.errorMessage, isNotNull);
      expect(manager.path, old.path);

      final stored = manager.find('1', ComicType.local)!;
      expect(stored.directory, 'comic');
      expect(File('${oldComic.path}/1.jpg').readAsStringSync(), 'old');
      expect(File('${target.path}/keep.jpg').existsSync(), isTrue);
    } finally {
      manager.close();
      await root.delete(recursive: true);
    }
  });

  test('native SAF copy reports progress and supports cancellation', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('flutter_saf/metadata');
    var polls = 0;
    var cancelCalled = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'startCopyToSaf':
              return 'op-1';
            case 'copyStatus':
              polls++;
              if (polls == 1) {
                return {
                  'scanning': false,
                  'totalFiles': 10,
                  'totalBytes': 1000,
                  'completedFiles': 4,
                  'completedBytes': 400,
                  'done': false,
                  'cancelled': false,
                  'error': null,
                };
              }
              return {
                'scanning': false,
                'totalFiles': 10,
                'totalBytes': 1000,
                'completedFiles': 10,
                'completedBytes': 1000,
                'done': true,
                'cancelled': false,
                'error': null,
              };
            case 'cancelCopy':
              cancelCalled = true;
              return null;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final progress = <(int, int)>[];
    await copyDirectoryToSafNative(
      '/tmp/src',
      'android://tree:abc',
      onProgress: (done, total, _, __) => progress.add((done, total)),
    );
    expect(progress, [(4, 10), (10, 10)]);
    expect(cancelCalled, isFalse);

    var shouldCancel = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'startCopyToSaf':
              return 'op-2';
            case 'copyStatus':
              if (!cancelCalled) {
                shouldCancel = true;
                return {
                  'scanning': false,
                  'totalFiles': 10,
                  'totalBytes': 1000,
                  'completedFiles': 2,
                  'completedBytes': 200,
                  'done': false,
                  'cancelled': false,
                  'error': null,
                };
              }
              return {
                'scanning': false,
                'totalFiles': 10,
                'totalBytes': 1000,
                'completedFiles': 2,
                'completedBytes': 200,
                'done': true,
                'cancelled': true,
                'error': null,
              };
            case 'cancelCopy':
              cancelCalled = true;
              return null;
          }
          return null;
        });

    await expectLater(
      () => copyDirectoryToSafNative(
        '/tmp/src',
        'android://tree:abc',
        isCancelled: () => shouldCancel,
      ),
      throwsA(isA<CopyCancelledException>()),
    );
    expect(cancelCalled, isTrue);
  });

  test(
    'migration rejects a target that contains the current library',
    () async {
      final root = await Directory.systemTemp.createTemp('storage-contain-');
      final old = await Directory(
        '${root.path}/old/nested',
      ).create(recursive: true);
      File('${old.path}/page.jpg').writeAsStringSync('old');
      final parent = Directory('${root.path}/old');
      App.dataPath = root.path;
      File('${root.path}/local_path').writeAsStringSync(old.path);
      final manager = LocalManager()..close();
      try {
        await manager.init();
        final result = await manager.migrateStoragePath(parent.path);
        expect(result.switched, isFalse);
        expect(
          result.error,
          'New storage path cannot contain the current storage path',
        );
        expect(manager.path, old.path);
        expect(File('${old.path}/page.jpg').readAsStringSync(), 'old');
      } finally {
        manager.close();
        await root.delete(recursive: true);
      }
    },
  );
}
