part of '../local.dart';

extension LocalManagerDatabase on LocalManager {
  Future<void> init() => _initializing ??= _initWithReset();

  Future<void> _initWithReset() async {
    try {
      await _initInternal();
    } catch (_) {
      _initializing = null;
      isInitialized = false;
      try {
        _db.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _initInternal() async {
    if (isInitialized) return;
    final dbPath = '${App.dataPath}/local.db';
    try {
      _db = sqlite3.open(dbPath);
      final integrity = _db.select('PRAGMA integrity_check;');
      if (integrity.isEmpty || integrity.first[0] != 'ok') {
        throw StateError('local database integrity check failed');
      }
      _db.execute('''
      CREATE TABLE IF NOT EXISTS comics (
        id TEXT NOT NULL,
        title TEXT NOT NULL,
        subtitle TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        tags TEXT NOT NULL,
        directory TEXT NOT NULL,
        chapters TEXT NOT NULL,
        cover TEXT NOT NULL,
        comic_type INTEGER NOT NULL,
          downloadedChapters TEXT NOT NULL,
          created_at INTEGER,
          managed_by_app INTEGER NOT NULL DEFAULT 1,
          language TEXT,
          page_count INTEGER,
          PRIMARY KEY (id, comic_type)
      );
    ''');
    } catch (e, s) {
      Log.error(
        'Local',
        'Database is corrupt; preserving it and creating a new one: $e',
        s,
      );
      try {
        _db.dispose();
      } catch (_) {}
      final backup = File(
        '$dbPath.corrupt.${DateTime.now().millisecondsSinceEpoch}',
      );
      File(dbPath).renameSync(backup.path);
      _db = sqlite3.open(dbPath);
      _db.execute('''
        CREATE TABLE comics (
          id TEXT NOT NULL, title TEXT NOT NULL, subtitle TEXT NOT NULL,
          description TEXT NOT NULL DEFAULT '',
          tags TEXT NOT NULL, directory TEXT NOT NULL, chapters TEXT NOT NULL,
          cover TEXT NOT NULL, comic_type INTEGER NOT NULL,
          downloadedChapters TEXT NOT NULL, created_at INTEGER,
          managed_by_app INTEGER NOT NULL DEFAULT 1,
          language TEXT, page_count INTEGER,
          PRIMARY KEY (id, comic_type)
        );
      ''');
    }
    library = LocalLibrary(_db);
    final columns = _db.select('PRAGMA table_info(comics);');
    if (!columns.any((row) => row['name'] == 'description')) {
      _db.execute(
        "ALTER TABLE comics ADD COLUMN description TEXT NOT NULL DEFAULT '';",
      );
    }
    if (!columns.any((row) => row['name'] == 'managed_by_app')) {
      _db.execute(
        'ALTER TABLE comics ADD COLUMN managed_by_app INTEGER NOT NULL DEFAULT 1;',
      );
    }
    if (!columns.any((row) => row['name'] == 'language')) {
      _db.execute('ALTER TABLE comics ADD COLUMN language TEXT;');
    }
    if (!columns.any((row) => row['name'] == 'page_count')) {
      _db.execute('ALTER TABLE comics ADD COLUMN page_count INTEGER;');
    }
    if (File(FilePath.join(App.dataPath, 'local_path')).existsSync()) {
      final pathFile = File(FilePath.join(App.dataPath, 'local_path'));
      path = pathFile.readAsStringSync().trim();
      if (path.isEmpty ||
          (!path.startsWith('android://') && !directory.existsSync())) {
        path = await findDefaultPath();
        await _persistPath();
      }
    } else {
      path = await findDefaultPath();
      await _persistPath();
    }
    try {
      if (!directory.existsSync()) {
        await directory.create();
      }
    } catch (e, s) {
      Log.error("IO", "Failed to create local folder: $e", s);
    }
    await _checkPathValidation();
    try {
      _checkNoMedia();
    } catch (e, s) {
      Log.error("IO", "Failed to create .nomedia: $e", s);
    }
    isInitialized = true;
  }

  String findValidId(ComicType type) {
    final res = _db.select(
      '''
      SELECT id FROM comics WHERE comic_type = ?
      ORDER BY CAST(id AS INTEGER) DESC
      LIMIT 1;
      ''',
      [type.value],
    );
    if (res.isEmpty) {
      return '1';
    }
    return (int.parse((res.first[0])) + 1).toString();
  }

  void _upsertComicRow(LocalComic comic, [String? id]) {
    var old = find(id ?? comic.id, comic.comicType);
    // A resumed task may report chapters already present in the database.
    // Merge idempotently so retries never duplicate chapter identifiers.
    var downloaded = <String>{...comic.downloadedChapters};
    if (old != null) {
      downloaded.addAll(old.downloadedChapters);
    }
    _db.execute(
      '''INSERT INTO comics
         (id, title, subtitle, description, tags, directory, chapters, cover,
          comic_type, downloadedChapters, created_at, managed_by_app,
          language, page_count)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id, comic_type) DO UPDATE SET
           title = excluded.title, subtitle = excluded.subtitle,
           description = excluded.description, tags = excluded.tags,
           directory = excluded.directory, chapters = excluded.chapters,
           cover = excluded.cover, downloadedChapters = excluded.downloadedChapters,
           created_at = excluded.created_at, managed_by_app = excluded.managed_by_app,
           language = COALESCE(excluded.language, comics.language),
           page_count = COALESCE(excluded.page_count, comics.page_count);''',
      [
        id ?? comic.id,
        comic.title,
        comic.subtitle,
        comic.description,
        jsonEncode(comic.tags),
        comic.directory,
        jsonEncode(comic.chapters),
        comic.cover,
        comic.comicType.value,
        jsonEncode(downloaded.toList()),
        comic.createdAt.millisecondsSinceEpoch,
        comic.managedByApp ? 1 : 0,
        comic.language,
        comic.pageCount,
      ],
    );
  }

  Future<void> add(LocalComic comic, [String? id]) async {
    _upsertComicRow(comic, id);
    _notifyChanged();
  }

  void _upsertComicsBatch(List<LocalComic> comics) {
    if (comics.isEmpty) return;
    _db.execute('BEGIN;');
    try {
      for (final comic in comics) {
        _upsertComicRow(comic);
      }
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  void _replaceRelativeLibraryRecords(List<LocalComic> comics) {
    _db.execute('BEGIN;');
    try {
      _db.execute(
        r"DELETE FROM comics WHERE instr(directory, '/') = 0 AND instr(directory, '\') = 0;",
      );
      for (final comic in comics) {
        _upsertComicRow(comic);
      }
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  void remove(String id, ComicType comicType) async {
    final existing = find(id, comicType);
    _db.execute('DELETE FROM comics WHERE id = ? AND comic_type = ?;', [
      id,
      comicType.value,
    ]);
    if (existing != null) {
      unawaited(invalidateLocalComicCover(existing));
    }
    _notifyChanged();
  }

  void removeComic(LocalComic comic) {
    remove(comic.id, comic.comicType);
    _notifyChanged();
  }

  List<LocalComic> getComics(LocalSortType sortType) {
    var res = _db.select('''
      SELECT * FROM comics
      ORDER BY
        ${sortType.value == 'name' ? 'title' : 'created_at'}
        ${sortType.value == 'time_asc' ? 'ASC' : 'DESC'}
      ;
    ''');
    return res.map((row) => LocalComic.fromRow(row)).toList();
  }

  LocalComic? find(String id, ComicType comicType) {
    final res = _db.select(
      'SELECT * FROM comics WHERE id = ? AND comic_type = ?;',
      [id, comicType.value],
    );
    if (res.isEmpty) {
      return null;
    }
    return LocalComic.fromRow(res.first);
  }

  void close() {
    if (!isInitialized) return;
    _db.dispose();
    isInitialized = false;
    _initializing = null;
  }

  List<LocalComic> getRecent() {
    final res = _db.select('''
      SELECT * FROM comics
      ORDER BY created_at DESC
      LIMIT 20;
    ''');
    return res.map((row) => LocalComic.fromRow(row)).toList();
  }

  int get count {
    final res = _db.select('''
      SELECT COUNT(*) FROM comics;
    ''');
    return res.first[0] as int;
  }

  LocalComic? findByName(String name) {
    final res = _db.select(
      '''
      SELECT * FROM comics
      WHERE title = ? OR directory = ?;
    ''',
      [name, name],
    );
    if (res.isEmpty) {
      return null;
    }
    return LocalComic.fromRow(res.first);
  }

  List<LocalComic> search(String keyword) {
    final res = _db.select(
      '''
      SELECT * FROM comics
      WHERE title LIKE ? OR tags LIKE ? OR subtitle LIKE ?
      ORDER BY created_at DESC;
    ''',
      ['%$keyword%', '%$keyword%', '%$keyword%'],
    );
    return res.map((row) => LocalComic.fromRow(row)).toList();
  }

  bool _inLibrary(String dir) => getComics(
    LocalSortType.timeDesc,
  ).any((comic) => path_utils.equals(comic.baseDir, dir));

  Future<bool> _isAbandoned(Directory dir) async {
    if (!isManagedPath(dir.path) || !path_utils.equals(dir.parent.path, path)) {
      return false;
    }
    final marker = dir.joinFile('.venera_download.json');
    if (!await marker.exists()) return false;
    return !_inLibrary(dir.path) &&
        !downloadingTasks.any(
          (task) =>
              task.path != null && path_utils.equals(task.path!, dir.path),
        );
  }

  Future<List<Directory>> abandonedDownloads() async {
    final result = <Directory>[];
    final root = directory;
    if (!await root.exists()) return result;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is Directory && await _isAbandoned(entity)) result.add(entity);
    }
    return result;
  }

  Future<void> deleteAbandonedDownload(Directory dir) async {
    if (!await _isAbandoned(dir)) {
      throw StateError('Download directory is in use');
    }
    await dir.delete(recursive: true);
  }
}
