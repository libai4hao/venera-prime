part of '../favorites.dart';

extension LocalFavoritesFolders on LocalFavoritesManager {
  /// Ensure the built-in Default and Follow Updates folders exist and are bound
  /// when not already configured by the user.
  void ensureDefaultFolders({bool save = true}) {
    if (!isInitialized) return;
    var changed = false;

    final currentDefault = FavoriteSettings.defaultFolder;
    if (currentDefault != null && existsFolder(currentDefault)) {
      if (appdata.settings[FavoriteSettings.defaultFolderKey] !=
              currentDefault ||
          appdata.settings[FavoriteSettings.legacyQuickFavoriteKey] !=
              currentDefault) {
        FavoriteSettings.setDefaultFolder(currentDefault);
        changed = true;
      }
    } else {
      final defaultName = 'Default Favorites'.tl;
      if (!existsFolder(defaultName)) {
        createFolder(defaultName);
      }
      FavoriteSettings.setDefaultFolder(defaultName);
      changed = true;
    }

    final followDisabled = FavoriteSettings.followDisabled;
    final currentFollow = FavoriteSettings.followFolder;
    if (currentFollow != null && existsFolder(currentFollow)) {
      prepareTableForFollowUpdates(currentFollow, false);
    } else if (!followDisabled) {
      final followName = 'Follow Updates'.tl;
      if (!existsFolder(followName)) {
        createFolder(followName);
      }
      prepareTableForFollowUpdates(followName, false);
      FavoriteSettings.setFollowFolder(followName);
      changed = true;
    }

    if (changed && save) {
      unawaited(appdata.saveData(false));
    }
  }

  String getOrCreateDefaultFavoriteFolder() {
    final current = FavoriteSettings.defaultFolder;
    if (current != null && existsFolder(current)) {
      return current;
    }
    ensureDefaultFolders();
    return FavoriteSettings.defaultFolder!;
  }

  void updateOrder(List<String> folders) {
    for (int i = 0; i < folders.length; i++) {
      _db.execute(
        """
        insert or replace into folder_order (folder_name, order_value)
        values (?, ?);
      """,
        [folders[i], i],
      );
    }
    notifyChanges();
  }

  int count(String folderName) {
    final table = _favoriteTable(folderName);
    return _db.select("""
      select count(*) as c
      from $table
    """).first["c"];
  }

  int maxValue(String folder) {
    final table = _favoriteTable(folder);
    return _db.select("""
        SELECT MAX(display_order) AS max_value
        FROM $table;
      """).firstOrNull?["max_value"] ??
        0;
  }

  int minValue(String folder) {
    final table = _favoriteTable(folder);
    return _db.select("""
        SELECT MIN(display_order) AS min_value
        FROM $table;
      """).firstOrNull?["min_value"] ??
        0;
  }

  /// create a folder
  String createFolder(String name, [bool renameWhenInvalidName = false]) {
    if (name.isEmpty) {
      if (renameWhenInvalidName) {
        int i = 0;
        while (existsFolder(i.toString())) {
          i++;
        }
        name = i.toString();
      } else {
        throw "name is empty!";
      }
    }
    if (existsFolder(name)) {
      if (renameWhenInvalidName) {
        var prevName = name;
        int i = 0;
        while (existsFolder(i.toString())) {
          i++;
        }
        name = prevName + i.toString();
      } else {
        throw Exception("Folder is existing");
      }
    }
    _favoriteTable(name);
    if (name == 'folder_order' || name == 'folder_sync') {
      throw const FormatException('Reserved favorite folder name');
    }
    if (name.length > 64) {
      throw const FormatException('Favorite folder name is too long');
    }
    final table = _favoriteTable(name);
    _db.execute("""
      create table $table(
        id text,
        name TEXT,
        author TEXT,
        type int,
        tags TEXT,
        cover_path TEXT,
        time TEXT,
        display_order int,
        translated_tags TEXT,
        primary key (id, type)
      );
    """);
    notifyChanges();
    counts[name] = 0;
    return name;
  }

  void linkFolderToNetwork(String folder, String source, String networkFolder) {
    _db.execute(
      """
      insert or replace into folder_sync (folder_name, source_key, source_folder)
      values (?, ?, ?);
    """,
      [folder, source, networkFolder],
    );
  }

  bool isLinkedToNetworkFolder(
    String folder,
    String source,
    String networkFolder,
  ) {
    var res = _db.select(
      """
      select * from folder_sync
      where folder_name == ? and source_key == ? and source_folder == ?;
    """,
      [folder, source, networkFolder],
    );
    return res.isNotEmpty;
  }

  /// delete a folder
  void deleteFolder(String name) {
    final table = _favoriteTable(name);
    _db.execute("""
      drop table $table;
    """);
    _db.execute(
      """
      delete from folder_order
      where folder_name == ?;
    """,
      [name],
    );
    _syncFolderSettingsOnChange(name, null);
    counts.remove(name);
    refreshHashedIds();
    notifyChanges();
  }

  void rename(String before, String after) {
    final beforeTable = _favoriteTable(before);
    final afterTable = _favoriteTable(after);
    if (existsFolder(after)) {
      throw "Name already exists!";
    }
    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute("""
        ALTER TABLE $beforeTable
        RENAME TO $afterTable;
      """);
      _db.execute(
        """
        update folder_order
        set folder_name = ?
        where folder_name == ?;
      """,
        [after, before],
      );
      _db.execute(
        """
        update folder_sync
        set folder_name = ?
        where folder_name == ?;
      """,
        [after, before],
      );
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    counts[after] = counts[before] ?? 0;
    counts.remove(before);
    _syncFolderSettingsOnChange(before, after);
    notifyChanges();
  }
}
