part of '../favorites.dart';

extension LocalFavoritesUpdates on LocalFavoritesManager {
  bool isFollowing(String id, ComicType type) {
    final folder = _activeFollowFolder();
    if (folder == null) return false;
    return comicExists(folder, id, type);
  }

  FavoriteItemWithUpdateInfo? getFollowUpdateInfo(String id, ComicType type) {
    final folder = _activeFollowFolder();
    if (folder == null) return null;
    final table = _favoriteTable(folder);
    final rows = _db.select(
      '''
      select * from $table
      where id == ? and type == ?;
    ''',
      [id, type.value],
    );
    if (rows.isEmpty) return null;
    return _rowToUpdateInfo(rows.first);
  }

  Set<String>? getSavedChapterBaseline(
    String folder,
    String id,
    ComicType type,
  ) {
    if (!existsFolder(folder)) return null;
    final table = _favoriteTable(folder);
    final columns = _db.select('pragma table_info($table);');
    if (!columns.any((e) => e['name'] == 'last_update_chapters')) {
      return null;
    }
    final rows = _db.select(
      'select last_update_chapters from $table where id == ? and type == ?;',
      [id, type.value],
    );
    if (rows.isEmpty) return null;
    final saved = rows.first['last_update_chapters'] as String?;
    if (saved == null) return null;
    return _parseStringSet(saved);
  }

  void onRead(String id, ComicType type) async {
    if (appdata.settings['moveFavoriteAfterRead'] == "none") {
      markAsRead(id, type);
      return;
    }
    var followUpdatesFolder = appdata.settings['followUpdatesFolder'];
    for (final folder in folderNames) {
      final table = _favoriteTable(folder);
      var rows = _db.select(
        """
        select * from $table
        where id == ? and type == ?;
      """,
        [id, type.value],
      );
      if (rows.isNotEmpty) {
        var newTime = DateTime.now()
            .toIso8601String()
            .replaceFirst("T", " ")
            .substring(0, 19);
        String updateLocationSql = "";
        if (appdata.settings['moveFavoriteAfterRead'] == "end") {
          int maxValue =
              _db.select("""
            SELECT MAX(display_order) AS max_value
            FROM $table;
          """).firstOrNull?["max_value"] ??
              0;
          updateLocationSql = "display_order = ${maxValue + 1},";
        } else if (appdata.settings['moveFavoriteAfterRead'] == "start") {
          int minValue =
              _db.select("""
            SELECT MIN(display_order) AS min_value
            FROM $table;
          """).firstOrNull?["min_value"] ??
              0;
          updateLocationSql = "display_order = ${minValue - 1},";
        }
        _db.execute(
          """
            UPDATE $table
            SET 
              $updateLocationSql
              ${followUpdatesFolder == folder ? "has_new_update = 0, new_chapter_ids = NULL," : ""}
              time = ?
            WHERE id == ? and type == ?;
          """,
          [newTime, id, type.value],
        );
        if (followUpdatesFolder == folder) {
          updateFollowUpdatesUI();
        }
      }
    }
    notifyChanges();
  }

  void prepareTableForFollowUpdates(String table, [bool clearData = true]) {
    final quotedTable = _favoriteTable(table);
    // check if the table has the column "last_update_time" "has_new_update" "last_check_time"
    var columns = _db.select("""
      pragma table_info($quotedTable);
    """);
    if (!columns.any((element) => element["name"] == "last_update_time")) {
      _db.execute("""
        alter table $quotedTable
        add column last_update_time TEXT;
      """);
    }
    if (!columns.any((element) => element["name"] == "has_new_update")) {
      _db.execute("""
        alter table $quotedTable
        add column has_new_update int;
      """);
    }
    if (clearData) {
      _db.execute("""
        update $quotedTable
        set has_new_update = 0;
      """);
    }
    if (!columns.any((element) => element["name"] == "last_check_time")) {
      _db.execute("""
        alter table $quotedTable
        add column last_check_time int;
      """);
    }
    if (!columns.any((element) => element['name'] == 'last_attempt_time')) {
      _db.execute(
        'ALTER TABLE $quotedTable ADD COLUMN last_attempt_time INTEGER;',
      );
    }
    if (!columns.any((element) => element['name'] == 'last_update_chapters')) {
      _db.execute(
        'ALTER TABLE $quotedTable ADD COLUMN last_update_chapters TEXT;',
      );
    }
    if (!columns.any((element) => element['name'] == 'last_update_chapter')) {
      _db.execute(
        'ALTER TABLE $quotedTable ADD COLUMN last_update_chapter TEXT;',
      );
    }
    if (!columns.any((element) => element['name'] == 'new_chapter_ids')) {
      _db.execute(
        'ALTER TABLE $quotedTable ADD COLUMN new_chapter_ids TEXT;',
      );
    }
    if (clearData) {
      _db.execute("""
        update $quotedTable
        set new_chapter_ids = NULL;
      """);
    }
  }

  bool updateUpdateTime(
    String folder,
    String id,
    ComicType type,
    String? updateTime, {
    bool markNewUpdate = true,
    List<String>? chapterIds,
    String? latestChapterName,
    List<String>? newChapterIds,
  }) {
    final table = _favoriteTable(folder);
    final rows = _db.select(
      """
      select last_update_time, has_new_update, last_update_chapters,
             last_update_chapter, new_chapter_ids
      from $table
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    // A favorite can be removed while its source request is in flight.
    if (rows.isEmpty) return false;
    final old = rows.first;
    Set<String>? oldChapters;
    final savedChapters = old['last_update_chapters'] as String?;
    if (savedChapters != null) {
      try {
        oldChapters = (jsonDecode(savedChapters) as List)
            .whereType<String>()
            .toSet();
      } catch (e, s) {
        Log.error('Check Updates', 'Invalid chapter baseline: $e', s);
      }
    }
    final detectedAddedIds =
        oldChapters != null && chapterIds != null
            ? chapterIds.where((id) => !oldChapters!.contains(id)).toList()
            : const <String>[];
    final addedChapter = detectedAddedIds.isNotEmpty;
    final changed =
        markNewUpdate &&
        ((updateTime != null && old['last_update_time'] != updateTime) ||
            addedChapter);
    // Rechecks and baseline migrations must not acknowledge an unread update.
    final wasUnread = old['has_new_update'] == 1;
    final hasNewUpdate = wasUnread || changed;
    final mergedNewIds = <String>{
      if (wasUnread) ..._parseStringSet(old['new_chapter_ids']),
      if (changed) ...(newChapterIds ?? detectedAddedIds),
    };
    final oldChapterName = old['last_update_chapter'] as String?;
    final nextChapterName =
        (wasUnread && !changed && oldChapterName != null)
            ? oldChapterName
            : (latestChapterName ?? oldChapterName);
    _db.execute(
      """
      update $table
      set last_update_time = ?, has_new_update = ?, last_check_time = ?,
          last_update_chapters = ?, last_update_chapter = ?,
          new_chapter_ids = ?, last_attempt_time = NULL
      where id == ? and type == ?;
    """,
      [
        updateTime ?? old['last_update_time'],
        hasNewUpdate ? 1 : 0,
        DateTime.now().millisecondsSinceEpoch,
        chapterIds == null ? savedChapters : jsonEncode(chapterIds),
        nextChapterName,
        mergedNewIds.isEmpty ? null : jsonEncode(mergedNewIds.toList()),
        id,
        type.value,
      ],
    );
    return changed;
  }

  void recordFailedUpdateAttempt(String folder, String id, ComicType type) {
    // The folder or favorite may have been removed while the request ran.
    if (!existsFolder(folder)) return;
    final table = _favoriteTable(folder);
    _db.execute(
      'UPDATE $table SET last_attempt_time = ? WHERE id == ? AND type == ?;',
      [DateTime.now().millisecondsSinceEpoch, id, type.value],
    );
  }

  void updateCheckTime(String folder, String id, ComicType type) {
    final table = _favoriteTable(folder);
    _db.execute(
      """
      update $table
      set last_check_time = ?
      where id == ? and type == ?;
    """,
      [DateTime.now().millisecondsSinceEpoch, id, type.value],
    );
  }

  int countUpdates(String folder) {
    final table = _favoriteTable(folder);
    return _db.select("""
      select count(*) as c from $table
      where has_new_update == 1;
    """).first['c'];
  }

  List<FavoriteItemWithUpdateInfo> getUpdates(String folder) {
    final table = _favoriteTable(folder);
    if (!existsFolder(folder)) {
      return [];
    }
    var res = _db.select("""
      select * from $table
      where has_new_update == 1;
    """);
    return res.map(_rowToUpdateInfo).toList();
  }

  List<FavoriteItemWithUpdateInfo> getComicsWithUpdatesInfo(String folder) {
    final table = _favoriteTable(folder);
    if (!existsFolder(folder)) {
      return [];
    }
    var res = _db.select("""
      select * from $table;
    """);
    return res.map(_rowToUpdateInfo).toList();
  }

  void markAsRead(String id, ComicType type) {
    var folder = appdata.settings['followUpdatesFolder'];
    if (folder is! String || folder.isEmpty || !existsFolder(folder)) {
      return;
    }
    final table = _favoriteTable(folder);
    _db.execute(
      """
      update $table
      set has_new_update = 0, new_chapter_ids = NULL
      where id == ? and type == ? and has_new_update == 1;
    """,
      [id, type.value],
    );
    if (_db.updatedRows > 0) {
      notifyChanges();
      updateFollowUpdatesUI();
    }
  }
}
