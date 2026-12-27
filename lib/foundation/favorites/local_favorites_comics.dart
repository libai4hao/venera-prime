part of '../favorites.dart';

extension LocalFavoritesComics on LocalFavoritesManager {
  List<String> find(String id, ComicType type) {
    var res = <String>[];
    for (var folder in folderNames) {
      final table = _favoriteTable(folder);
      var rows = _db.select(
        """
        select * from $table
        where id == ? and type == ?;
      """,
        [id, type.value],
      );
      if (rows.isNotEmpty) {
        res.add(folder);
      }
    }
    return res;
  }

  Future<List<String>> findWithModel(FavoriteItem item) async {
    var res = <String>[];
    for (var folder in folderNames) {
      final table = _favoriteTable(folder);
      var rows = _db.select(
        """
        select * from $table
        where id == ? and type == ?;
      """,
        [item.id, item.type.value],
      );
      if (rows.isNotEmpty) {
        res.add(folder);
      }
    }
    return res;
  }

  /// Start a new isolate to get the comics in the folder
  Future<List<FavoriteItem>> getFolderComicsAsync(String folder) {
    _favoriteTable(folder);
    return LocalFavoritesManager._getFolderComicsAsync(folder, "${App.dataPath}/local_favorite.db");
  }

  List<FavoriteItem> getAllComics() {
    var res = <FavoriteItem>{};
    for (final folder in folderNames) {
      final table = _favoriteTable(folder);
      var comics = _db.select("""
        select * from $table;
      """);
      res.addAll(comics.map((element) => FavoriteItem.fromRow(element)));
    }
    return res.toList();
  }

  /// Start a new isolate to get all the comics
  Future<List<FavoriteItem>> getAllComicsAsync() {
    return LocalFavoritesManager._getAllComicsAsync(folderNames, "${App.dataPath}/local_favorite.db");
  }

  void addTagTo(String folder, String id, String tag) {
    _db.execute(
      '''
      update ${_favoriteTable(folder)}
      set tags = ? || tags
      where id == ?
    ''',
      ['$tag,', id],
    );
    notifyChanges();
  }

  List<FavoriteItemWithFolderInfo> allComics() {
    var res = <FavoriteItemWithFolderInfo>[];
    for (final folder in folderNames) {
      final table = _favoriteTable(folder);
      var comics = _db.select("""
        select * from $table;
      """);
      res.addAll(
        comics.map(
          (element) =>
              FavoriteItemWithFolderInfo(FavoriteItem.fromRow(element), folder),
        ),
      );
    }
    return res;
  }

  bool comicExists(String folder, String id, ComicType type) {
    final table = _favoriteTable(folder);
    var res = _db.select(
      """
      select * from $table
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    return res.isNotEmpty;
  }

  FavoriteItem getComic(String folder, String id, ComicType type) {
    final table = _favoriteTable(folder);
    var res = _db.select(
      """
      select * from $table
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    if (res.isEmpty) {
      throw Exception("Comic not found");
    }
    return FavoriteItem.fromRow(res.first);
  }

  /// add comic to a folder.
  /// return true if success, false if already exists
  bool addComic(
    String folder,
    FavoriteItem comic, [
    int? order,
    String? updateTime,
  ]) {
    return addComicWithMetadata(
      folder,
      comic,
      order: order,
      metadata: updateTime == null
          ? null
          : FavoriteUpdateMetadata(updateTime: updateTime),
    );
  }

  bool addComicWithMetadata(
    String folder,
    FavoriteItem comic, {
    int? order,
    FavoriteUpdateMetadata? metadata,
  }) {
    if (!existsFolder(folder)) {
      throw Exception("Folder does not exists");
    }
    final table = _favoriteTable(folder);
    var res = _db.select(
      """
      select * from $table
      where id == ? and type == ?;
    """,
      [comic.id, comic.type.value],
    );
    if (res.isNotEmpty) {
      return false;
    }
    var translatedTags = _translateTags(comic.tags);
    final params = [
      comic.id,
      comic.name,
      comic.author,
      comic.type.value,
      comic.tags.join(","),
      comic.coverPath,
      comic.time,
      translatedTags,
    ];
    if (order != null) {
      _db.execute(
        """
        insert into $table (id, name, author, type, tags, cover_path, time, translated_tags, display_order)
        values (?, ?, ?, ?, ?, ?, ?, ?, ?);
      """,
        [...params, order],
      );
    } else if (appdata.settings['newFavoriteAddTo'] == "end") {
      _db.execute(
        """
        insert into $table (id, name, author, type, tags, cover_path, time, translated_tags, display_order)
        values (?, ?, ?, ?, ?, ?, ?, ?, ?);
      """,
        [...params, maxValue(folder) + 1],
      );
    } else {
      _db.execute(
        """
        insert into $table (id, name, author, type, tags, cover_path, time, translated_tags, display_order)
        values (?, ?, ?, ?, ?, ?, ?, ?, ?);
      """,
        [...params, minValue(folder) - 1],
      );
    }
    if (metadata != null && !metadata.isEmpty) {
      var columns = _db.select("""
      pragma table_info($table);
    """);
      final colNames = columns.map((e) => e["name"] as String).toSet();
      final setClauses = <String>[];
      final updateParams = <Object?>[];
      if (metadata.updateTime != null && colNames.contains("last_update_time")) {
        setClauses.add("last_update_time = ?");
        updateParams.add(metadata.updateTime);
      }
      if (metadata.chapterIds != null &&
          colNames.contains("last_update_chapters")) {
        setClauses.add("last_update_chapters = ?");
        updateParams.add(jsonEncode(metadata.chapterIds));
      }
      if (metadata.latestChapterName != null &&
          colNames.contains("last_update_chapter")) {
        setClauses.add("last_update_chapter = ?");
        updateParams.add(metadata.latestChapterName);
      }
      if (setClauses.isNotEmpty) {
        _db.execute(
          """
          update $table
          set ${setClauses.join(', ')}
          where id == ? and type == ?;
        """,
          [...updateParams, comic.id, comic.type.value],
        );
      }
    }
    if (counts[folder] == null) {
      counts[folder] = count(folder);
    } else {
      counts[folder] = counts[folder]! + 1;
    }
    final identity = LocalFavoritesManager._identityKey(comic.id, comic.type.value);
    _hashedIds[identity] = (_hashedIds[identity] ?? 0) + 1;
    notifyChanges();
    return true;
  }

  /// Adds multiple comics atomically and notifies listeners once after all
  /// database writes have completed.
  ///
  /// Returns the number of comics that were inserted. Comics already present
  /// in the folder are ignored.
  int addComics(String folder, List<FavoriteItem> comics) {
    if (!existsFolder(folder)) {
      throw Exception("Folder does not exists");
    }
    if (comics.isEmpty) {
      return 0;
    }

    final table = _favoriteTable(folder);
    final addToEnd = appdata.settings['newFavoriteAddTo'] == "end";
    var displayOrder = addToEnd ? maxValue(folder) + 1 : minValue(folder) - 1;
    final inserted = <FavoriteItem>[];

    _db.execute("BEGIN TRANSACTION");
    try {
      for (final comic in comics) {
        final translatedTags = _translateTags(comic.tags);
        _db.execute(
          """
          insert or ignore into $table
            (id, name, author, type, tags, cover_path, time, translated_tags, display_order)
          values (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """,
          [
            comic.id,
            comic.name,
            comic.author,
            comic.type.value,
            comic.tags.join(","),
            comic.coverPath,
            comic.time,
            translatedTags,
            displayOrder,
          ],
        );
        if (_db.updatedRows == 0) {
          continue;
        }
        inserted.add(comic);
        displayOrder += addToEnd ? 1 : -1;
      }
      _db.execute("COMMIT");
    } catch (_) {
      _db.execute("ROLLBACK");
      rethrow;
    }

    if (inserted.isEmpty) {
      return 0;
    }
    counts[folder] = counts[folder] == null
        ? count(folder)
        : counts[folder]! + inserted.length;
    for (final comic in inserted) {
      final identity = LocalFavoritesManager._identityKey(comic.id, comic.type.value);
      _hashedIds[identity] = (_hashedIds[identity] ?? 0) + 1;
    }
    notifyChanges();
    return inserted.length;
  }

  void moveFavorite(
    String sourceFolder,
    String targetFolder,
    String id,
    ComicType type,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }
    final targetTable = _favoriteTable(targetFolder);
    final sourceTable = _favoriteTable(sourceFolder);

    var res = _db.select(
      """
    select * from $targetTable
    where id == ? and type == ?;
  """,
      [id, type.value],
    );

    if (res.isNotEmpty) {
      return;
    }

    _db.execute(
      """
      insert into $targetTable (id, name, author, type, tags, cover_path, time, display_order)
      select id, name, author, type, tags, cover_path, time, ?
      from $sourceTable
      where id == ? and type == ?;
    """,
      [minValue(targetFolder) - 1, id, type.value],
    );

    _db.execute(
      """
    delete from $sourceTable
    where id == ? and type == ?;
  """,
      [id, type.value],
    );

    notifyChanges();
  }

  void batchMoveFavorites(
    String sourceFolder,
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    batchMoveFavoritesToFolders(sourceFolder, [targetFolder], items);
  }

  void batchMoveFavoritesToFolders(
    String sourceFolder,
    Iterable<String> targetFolders,
    List<FavoriteItem> items,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    final targets = targetFolders
        .toSet()
        .where((folder) => folder != sourceFolder)
        .toList();
    for (final folder in targets) {
      if (!existsFolder(folder)) {
        throw Exception("Target folder does not exist");
      }
    }
    if (targets.isEmpty || items.isEmpty) return;
    final sourceTable = _favoriteTable(sourceFolder);

    _db.execute("BEGIN TRANSACTION");
    try {
      for (final targetFolder in targets) {
        final targetTable = _favoriteTable(targetFolder);
        var displayOrder = maxValue(targetFolder) + 1;
        for (final item in items) {
          _db.execute(
            """
            insert or ignore into $targetTable
              (id, name, author, type, tags, cover_path, time, translated_tags, display_order)
            select id, name, author, type, tags, cover_path, time, translated_tags, ?
            from $sourceTable
            where id == ? and type == ?;
          """,
            [displayOrder, item.id, item.type.value],
          );
          displayOrder++;
        }
      }
      for (final item in items) {
        _db.execute(
          """
          delete from $sourceTable
          where id == ? and type == ?;
        """,
          [item.id, item.type.value],
        );
      }
    } catch (e) {
      Log.error("Batch Move Favorites", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");

    for (final folder in targets) {
      counts[folder] = count(folder);
    }
    counts[sourceFolder] = count(sourceFolder);
    refreshHashedIds();

    notifyChanges();
  }

  void batchCopyFavorites(
    String sourceFolder,
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }
    if (sourceFolder == targetFolder || items.isEmpty) {
      return;
    }

    final targetTable = _favoriteTable(targetFolder);
    final sourceTable = _favoriteTable(sourceFolder);
    _db.execute("BEGIN TRANSACTION");
    var displayOrder = maxValue(targetFolder) + 1;
    try {
      for (var item in items) {
        _db.execute(
          """
          insert or ignore into $targetTable
            (id, name, author, type, tags, cover_path, time, translated_tags, display_order)
          select id, name, author, type, tags, cover_path, time, translated_tags, ?
          from $sourceTable
          where id == ? and type == ?;
        """,
          [displayOrder, item.id, item.type.value],
        );

        displayOrder++;
      }
    } catch (e) {
      Log.error("Batch Copy Favorites", e.toString());
      _db.execute("ROLLBACK");
      return;
    }

    _db.execute("COMMIT");

    // Update counts
    counts[targetFolder] = count(targetFolder);
    refreshHashedIds();

    notifyChanges();
  }

  void deleteComicWithId(String folder, String id, ComicType type) {
    final table = _favoriteTable(folder);
    LocalFavoriteImageProvider.delete(id, type.value);
    _db.execute(
      """
      delete from $table
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    if (counts[folder] != null) {
      counts[folder] = counts[folder]! - 1;
    } else {
      counts[folder] = count(folder);
    }
    reduceHashedId(id, type.value);
    notifyChanges();
  }

  void batchDeleteComics(String folder, List<FavoriteItem> comics) {
    final table = _favoriteTable(folder);
    _db.execute("BEGIN TRANSACTION");
    try {
      for (var comic in comics) {
        LocalFavoriteImageProvider.delete(comic.id, comic.type.value);
        _db.execute(
          """
          delete from $table
          where id == ? and type == ?;
        """,
          [comic.id, comic.type.value],
        );
      }
      if (counts[folder] != null) {
        counts[folder] = counts[folder]! - comics.length;
      } else {
        counts[folder] = count(folder);
      }
    } catch (e) {
      Log.error("Batch Delete Comics", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");
    for (var comic in comics) {
      reduceHashedId(comic.id, comic.type.value);
    }
    notifyChanges();
  }

  void batchDeleteComicsInAllFolders(List<ComicID> comics) {
    _db.execute("BEGIN TRANSACTION");
    var folderNames = _getFolderNamesWithDB();
    try {
      for (var comic in comics) {
        LocalFavoriteImageProvider.delete(comic.id, comic.type.value);
        for (var folder in folderNames) {
          final table = _favoriteTable(folder);
          _db.execute(
            """
            delete from $table
            where id == ? and type == ?;
          """,
            [comic.id, comic.type.value],
          );
        }
      }
    } catch (e) {
      Log.error("Batch Delete Comics in All Folders", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");
    unawaited(initCounts());
    notifyChanges();
  }

  Future<int> removeInvalid() async {
    final sourceManager = ComicSourceManager();
    if (!sourceManager.isReady ||
        sourceManager.isInitializing ||
        sourceManager.hasInitializationError) {
      try {
        await ensureComicSourcesInitialized();
      } catch (e, s) {
        Log.error(
          'LocalFavorites',
          'Abort removeInvalid because comic source initialization failed: $e',
          s,
        );
        return 0;
      }
    }
    if (!sourceManager.isReady || sourceManager.hasInitializationError) {
      Log.warning(
        'LocalFavorites',
        'Abort removeInvalid because comic sources are not ready',
      );
      return 0;
    }
    return DataSync.runBatched(() async {
      int count = 0;
      await Future.microtask(() {
        var all = allComics();
        for (var c in all) {
          var comicSource = c.type.comicSource;
          if ((c.type == ComicType.local &&
                  LocalManager().find(c.id, c.type) == null) ||
              (c.type != ComicType.local && comicSource == null)) {
            deleteComicWithId(c.folder, c.id, c.type);
            count++;
          }
        }
      });
      return count;
    });
  }

  void reorder(List<FavoriteItem> newFolder, String folder) async {
    final table = _favoriteTable(folder);
    if (!existsFolder(folder)) {
      throw Exception("Failed to reorder: folder not found");
    }
    _db.execute("BEGIN TRANSACTION");
    try {
      for (int i = 0; i < newFolder.length; i++) {
        _db.execute(
          """
          update $table
          set display_order = ?
          where id == ? and type == ?;
        """,
          [i, newFolder[i].id, newFolder[i].type.value],
        );
      }
    } catch (e) {
      Log.error("Reorder", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");
    notifyChanges();
  }

  List<FavoriteItem> searchInFolder(String folder, String keyword) {
    final table = _favoriteTable(folder);
    var keywordList = keyword.split(" ");
    keyword = keywordList.first;
    keyword = "%$keyword%";
    var res = _db.select(
      """
      SELECT * FROM $table
      WHERE name LIKE ? OR author LIKE ? OR tags LIKE ? OR translated_tags LIKE ?;
    """,
      [keyword, keyword, keyword, keyword],
    );
    var comics = res.map((e) => FavoriteItem.fromRow(e)).toList();
    bool test(FavoriteItem comic, String keyword) {
      if (comic.name.contains(keyword)) {
        return true;
      } else if (comic.author.contains(keyword)) {
        return true;
      } else if (comic.tags.any((element) => element.contains(keyword))) {
        return true;
      }
      return false;
    }

    for (var i = 1; i < keywordList.length; i++) {
      comics = comics
          .where((element) => test(element, keywordList[i]))
          .toList();
    }
    return comics;
  }

  List<FavoriteItem> search(String keyword) {
    var keywordList = keyword.split(" ");
    final keywordPattern = "%${keywordList.first}%";
    var comics = <FavoriteItem>{};
    for (var table in folderNames) {
      final quotedTable = _favoriteTable(table);
      var res = _db.select(
        """
        SELECT * FROM $quotedTable
        WHERE name LIKE ? OR author LIKE ? OR tags LIKE ? OR translated_tags LIKE ?;
      """,
        [keywordPattern, keywordPattern, keywordPattern, keywordPattern],
      );
      for (var comic in res) {
        comics.add(FavoriteItem.fromRow(comic));
      }
      if (comics.length > 200) {
        break;
      }
    }

    bool test(FavoriteItem comic, String keyword) {
      keyword = keyword.trim();
      if (keyword.isEmpty) {
        return true;
      }
      if (comic.name.contains(keyword)) {
        return true;
      } else if (comic.author.contains(keyword)) {
        return true;
      } else if (comic.tags.any((element) => element.contains(keyword))) {
        return true;
      }
      return false;
    }

    return comics.where((element) {
      for (var i = 1; i < keywordList.length; i++) {
        if (!test(element, keywordList[i])) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  void editTags(String id, String folder, List<String> tags) {
    final table = _favoriteTable(folder);
    _db.execute(
      """
        update $table
        set tags = ?
        where id == ?;
      """,
      [tags.join(","), id],
    );
    notifyChanges();
  }

  bool isExist(String id, ComicType type) {
    for (final folder in folderNames) {
      final table = _favoriteTable(folder);
      if (_db.select(
        'SELECT 1 FROM $table WHERE id = ? AND type = ? LIMIT 1;',
        [id, type.value],
      ).isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  void updateInfo(String folder, FavoriteItem comic, [bool notify = true]) {
    final table = _favoriteTable(folder);
    _db.execute(
      """
      update $table
      set name = ?, author = ?, cover_path = ?, tags = ?
      where id == ? and type == ?;
    """,
      [
        comic.name,
        comic.author,
        comic.coverPath,
        comic.tags.join(","),
        comic.id,
        comic.type.value,
      ],
    );
    if (notify) {
      notifyChanges();
    }
  }
}
