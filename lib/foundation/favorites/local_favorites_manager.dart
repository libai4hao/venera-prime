part of '../favorites.dart';

String _favoriteTable(String name) {
  if (name.isEmpty ||
      name.length > 128 ||
      name.contains('"') ||
      name.codeUnits.any((value) => value < 0x20 || value == 0x7f)) {
    throw const FormatException('Invalid favorite folder name');
  }
  return '"$name"';
}

class LocalFavoritesManager with ChangeNotifier {
  factory LocalFavoritesManager() =>
      cache ?? (cache = LocalFavoritesManager._create());

  LocalFavoritesManager._create();

  static LocalFavoritesManager? cache;

  late Database _db;

  late Map<String, int> counts;
  Future<void>? _initializing;
  bool isInitialized = false;

  var _hashedIds = <String, int>{};

  static String _identityKey(String id, int type) => '$type\u0000$id';

  int get totalComics {
    return _hashedIds.length;
  }

  int folderComics(String folder) {
    _favoriteTable(folder);
    return counts[folder] ?? 0;
  }

  Future<void> init() => _initializing ??= _initWithReset();

  Future<void> _initWithReset() async {
    try {
      await _initInternal();
    } catch (_) {
      _initializing = null;
      isInitialized = false;
      counts = {};
      _hashedIds = {};
      try {
        _db.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _initInternal() async {
    counts = {};
    _db = sqlite3.open("${App.dataPath}/local_favorite.db");
    _db.execute("""
      create table if not exists folder_order (
        folder_name text primary key,
        order_value int
      );
    """);
    _db.execute("""
      create table if not exists folder_sync (
        folder_name text primary key,
        source_key text,
        source_folder text
      );
    """);
    var folderNames = _getFolderNamesWithDB();
    for (var folder in folderNames) {
      final table = _favoriteTable(folder);
      var columns = _db.select("""
        pragma table_info($table);
      """);
      if (!columns.any((element) => element["name"] == "translated_tags")) {
        _db.execute("""
          alter table $table
          add column translated_tags TEXT;
        """);
        var comics = getFolderComics(folder);
        for (var comic in comics) {
          var translatedTags = _translateTags(comic.tags);
          _db.execute(
            """
            update $table
            set translated_tags = ?
            where id == ? and type == ?;
          """,
            [translatedTags, comic.id, comic.type.value],
          );
        }
      }
    }
    await appdata.ensureInit();
    // Make sure the follow updates folder is ready
    var followUpdateFolder = appdata.settings['followUpdatesFolder'];
    if (followUpdateFolder is String &&
        folderNames.contains(followUpdateFolder)) {
      prepareTableForFollowUpdates(followUpdateFolder, false);
    } else {
      appdata.settings['followUpdatesFolder'] = null;
    }
    await initCounts();
    isInitialized = true;
  }

  void _syncFolderSettingsOnChange(String oldName, String? newName) {
    var settingsChanged = false;
    if (appdata.settings[FavoriteSettings.defaultFolderKey] == oldName ||
        appdata.settings[FavoriteSettings.legacyQuickFavoriteKey] == oldName) {
      FavoriteSettings.setDefaultFolder(newName);
      settingsChanged = true;
    }
    if (FavoriteSettings.followFolder == oldName) {
      FavoriteSettings.setFollowFolder(newName);
      if (newName == null) {
        FavoriteSettings.setFollowDisabled(true);
      }
      settingsChanged = true;
      updateFollowUpdatesUI();
    }
    if (settingsChanged) {
      unawaited(appdata.saveData());
    }
  }

  String? _activeFollowFolder() {
    final folder = FavoriteSettings.followFolder;
    if (folder == null || !existsFolder(folder)) {
      return null;
    }
    return folder;
  }

  Set<String> _parseStringSet(Object? raw) {
    if (raw is! String || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toSet();
      }
    } catch (e, s) {
      Log.error('Favorites', 'Invalid JSON string list: $e', s);
    }
    return <String>{};
  }

  FavoriteItemWithUpdateInfo _rowToUpdateInfo(Row row) {
    return FavoriteItemWithUpdateInfo(
      FavoriteItem.fromRow(row),
      row['last_update_time'] as String?,
      row['has_new_update'] == 1,
      row['last_check_time'] as int?,
      lastAttemptTime: row['last_attempt_time'] as int?,
      latestChapterName: row.keys.contains('last_update_chapter')
          ? row['last_update_chapter'] as String?
          : null,
      newChapterIds: row.keys.contains('new_chapter_ids')
          ? _parseStringSet(row['new_chapter_ids'])
          : null,
    );
  }

  Future<void> initCounts() async {
    for (var folder in folderNames) {
      counts[folder] = count(folder);
    }
    _hashedIds = await _initHashedIds(
      folderNames,
      "${App.dataPath}/local_favorite.db",
    );
    notifyListeners();
  }

  void refreshHashedIds() {
    _initHashedIds(folderNames, "${App.dataPath}/local_favorite.db").then(
      (value) {
        _hashedIds = value;
        notifyListeners();
      },
      onError: (Object error, StackTrace stack) {
        Log.error(
          'Favorites',
          'Failed to refresh identity cache: $error',
          stack,
        );
      },
    );
  }

  void reduceHashedId(String id, int type) {
    final identity = _identityKey(id, type);
    if (_hashedIds.containsKey(identity)) {
      if (_hashedIds[identity]! > 1) {
        _hashedIds[identity] = _hashedIds[identity]! - 1;
      } else {
        _hashedIds.remove(identity);
      }
    }
  }

  static Future<Map<String, int>> _initHashedIds(
    List<String> folders,
    String dbPath,
  ) {
    return Isolate.run(() {
      final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
      try {
        var hashedIds = <String, int>{};
        for (var folder in folders) {
          var rows = db.select(
            'select id, type from ${_favoriteTable(folder)};',
          );
          for (var row in rows) {
            var id = row["id"] as String;
            var type = row["type"] as int;
            final identity = _identityKey(id, type);
            hashedIds[identity] = (hashedIds[identity] ?? 0) + 1;
          }
        }
        return hashedIds;
      } finally {
        db.dispose();
      }
    });
  }

  List<String> _getTablesWithDB() {
    final tables = _db
        .select("SELECT name FROM sqlite_master WHERE type='table';")
        .map((element) => element["name"] as String)
        .toList();
    return tables;
  }

  List<String> _getFolderNamesWithDB() {
    final folders = _getTablesWithDB();
    folders.remove('folder_sync');
    folders.remove('folder_order');
    folders.removeWhere((folder) {
      try {
        _favoriteTable(folder);
        return false;
      } catch (_) {
        Log.warning('Favorites', 'Ignoring invalid favorite table name');
        return true;
      }
    });
    var folderToOrder = <String, int>{};
    for (var folder in folders) {
      var res = _db.select(
        """
        select * from folder_order
        where folder_name == ?;
      """,
        [folder],
      );
      if (res.isNotEmpty) {
        folderToOrder[folder] = res.first["order_value"];
      } else {
        folderToOrder[folder] = 0;
      }
    }
    // Legacy backups may omit folder_order rows or contain tied values.
    // Keep SQLite's original table order for ties; List.sort is not stable.
    final originalOrder = folders.asMap().map((i, name) => MapEntry(name, i));
    folders.sort((a, b) {
      final order = folderToOrder[a]!.compareTo(folderToOrder[b]!);
      return order != 0
          ? order
          : originalOrder[a]!.compareTo(originalOrder[b]!);
    });
    return folders;
  }

  List<String> get folderNames => _getFolderNamesWithDB();

  List<FavoriteItem> getFolderComics(String folder) {
    final table = _favoriteTable(folder);
    var rows = _db.select("""
        select * from $table
        ORDER BY display_order;
      """);
    return rows.map((element) => FavoriteItem.fromRow(element)).toList();
  }

  static Future<List<FavoriteItem>> _getFolderComicsAsync(
    String folder,
    String dbPath,
  ) {
    return Isolate.run(() {
      var db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
      try {
        var rows = db.select('''
          select * from ${_favoriteTable(folder)}
          ORDER BY display_order;
        ''');
        return rows.map((element) => FavoriteItem.fromRow(element)).toList();
      } finally {
        db.dispose();
      }
    });
  }

  static Future<List<FavoriteItem>> _getAllComicsAsync(
    List<String> folders,
    String dbPath,
  ) {
    return Isolate.run(() {
      var db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
      try {
        var res = <FavoriteItem>{};
        for (final folder in folders) {
          var comics = db.select('select * from ${_favoriteTable(folder)};');
          res.addAll(comics.map((element) => FavoriteItem.fromRow(element)));
        }
        return res.toList();
      } finally {
        db.dispose();
      }
    });
  }

  bool existsFolder(String name) {
    return folderNames.contains(name);
  }

  (String?, String?) findLinked(String folder) {
    var res = _db.select(
      """
      select * from folder_sync
      where folder_name == ?;
    """,
      [folder],
    );
    if (res.isEmpty) {
      return (null, null);
    }
    return (res.first["source_key"], res.first["source_folder"]);
  }

  String _translateTags(List<String> tags) {
    var res = <String>[];
    for (var tag in tags) {
      var translated = tag.translateTagsToCN;
      if (translated != tag) {
        res.add(translated);
      }
    }
    return res.join(",");
  }

  Future<void> clearAll() async {
    close();
    File("${App.dataPath}/local_favorite.db").deleteSync();
    await init();
  }

  void close() {
    if (!isInitialized) return;
    _db.dispose();
    isInitialized = false;
    counts = {};
    _hashedIds = {};
    _initializing = null;
  }

  void notifyChanges() {
    notifyListeners();
  }
}
