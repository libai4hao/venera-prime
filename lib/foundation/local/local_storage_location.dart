part of '../local.dart';

extension LocalManagerStorageLocation on LocalManager {
  void _checkNoMedia() {
    if (App.isAndroid) {
      var file = File(FilePath.join(path, '.nomedia'));
      if (!file.existsSync()) {
        file.createSync();
      }
    }
  }

  bool _isIgnoredMarkerEntity(FileSystemEntity entity) =>
      entity is File && LocalManager._isIgnoredMarkerFile(entity.name);

  Future<bool> _looksLikeExistingLibrary(Directory dir) async {
    if (!await dir.exists()) return false;
    var hasUserEntry = false;
    await for (final entity in dir.list(followLinks: false)) {
      if (_isIgnoredMarkerEntity(entity)) continue;
      hasUserEntry = true;
      if (entity is File) {
        final lower = entity.name.toLowerCase();
        if (lower == '.venera_download.json' ||
            lower == 'metadata.json' ||
            lower == 'comicinfo.xml') {
          return true;
        }
      } else if (entity is Directory) {
        try {
          await for (final child in entity.list(followLinks: false)) {
            if (child is File) {
              final lower = child.name.toLowerCase();
              if (lower == '.venera_download.json' ||
                  lower == 'metadata.json' ||
                  lower == 'comicinfo.xml' ||
                  lower.startsWith('cover.')) {
                return true;
              }
            }
          }
        } catch (_) {
          // Ignore unreadable child directories when probing heuristically.
        }
      }
    }
    if (dir.name == LocalManager.defaultLibraryFolderName && hasUserEntry) {
      return true;
    }
    return false;
  }

  Future<bool> _hasUserContents(Directory dir) async {
    if (!await dir.exists()) return false;
    await for (final entity in dir.list(followLinks: false)) {
      if (!_isIgnoredMarkerEntity(entity)) return true;
    }
    return false;
  }

  /// Returns true when the current storage directory contains non-marker files
  /// or folders (i.e. existing downloads or local library data).
  Future<bool> hasExistingDownloads() async {
    return _hasUserContents(directory);
  }

  bool isSameStoragePath(String otherPath) {
    return path_utils.canonicalize(path) == path_utils.canonicalize(otherPath);
  }

  Future<String> _pickUniqueSiblingLibraryPath(
    String parentPath, {
    bool skipBaseName = false,
  }) async {
    if (!skipBaseName) {
      final base = Directory(
        FilePath.join(parentPath, LocalManager.defaultLibraryFolderName),
      );
      if (!await base.exists()) return base.path;
    }
    for (var i = 2; i <= 999; i++) {
      final candidate = Directory(
        FilePath.join(parentPath, '${LocalManager.defaultLibraryFolderName} ($i)'),
      );
      if (!await candidate.exists()) return candidate.path;
    }
    return FilePath.join(
      parentPath,
      '${LocalManager.defaultLibraryFolderName} (${DateTime.now().millisecondsSinceEpoch})',
    );
  }

  /// Inspects a user-selected directory to decide whether to offer adopting
  /// an existing library or creating an isolated `VeneraPrime` directory.
  Future<StorageDirectoryInspection> inspectStorageTarget(
    String selectedPath,
  ) async {
    final selectedDir = Directory(selectedPath);
    if (!await selectedDir.exists()) {
      throw const FileSystemException('Directory does not exist');
    }
    final isDefaultNamed = selectedDir.name == LocalManager.defaultLibraryFolderName;
    final hasContents = await _hasUserContents(selectedDir);
    String? existingLibraryPath;

    if (await _looksLikeExistingLibrary(selectedDir)) {
      existingLibraryPath = selectedPath;
    } else if (!isDefaultNamed) {
      final childDefault = Directory(
        FilePath.join(selectedPath, LocalManager.defaultLibraryFolderName),
      );
      if (await childDefault.exists() && await _hasUserContents(childDefault)) {
        existingLibraryPath = childDefault.path;
      }
    }

    final String suggestedNewPath;
    if (isDefaultNamed && !hasContents) {
      // Selected an empty VeneraPrime folder: use it directly without
      // escaping the folder or creating a numbered sibling.
      suggestedNewPath = selectedPath;
    } else if (isDefaultNamed && selectedPath.startsWith('android://')) {
      // SAF only grants write permission inside the selected tree, so avoid
      // nesting an identical VeneraPrime/VeneraPrime child directory.
      suggestedNewPath = await _pickUniqueSiblingLibraryPath(
        selectedPath,
        skipBaseName: true,
      );
    } else {
      final parentForNew = isDefaultNamed
          ? path_utils.dirname(selectedPath)
          : selectedPath;
      suggestedNewPath = await _pickUniqueSiblingLibraryPath(parentForNew);
    }

    return StorageDirectoryInspection(
      selectedPath: selectedPath,
      isSelectedNamedDefault: isDefaultNamed,
      hasUserContents: hasContents,
      existingLibraryPath: existingLibraryPath,
      suggestedNewPath: suggestedNewPath,
    );
  }

  /// Switches storage path to an existing library directory without copying,
  /// deleting, renaming, or creating numbered sibling directories.
  Future<String?> switchToExistingLibrary(String existingPath) async {
    if (_changingPath) {
      return "Storage path change already in progress";
    }
    final targetDir = Directory(existingPath);
    if (!await targetDir.exists()) {
      return "Directory does not exist";
    }
    final sourcePath = path_utils.canonicalize(path);
    final destinationPath = path_utils.canonicalize(existingPath);
    if (sourcePath == destinationPath) {
      return null;
    }
    if (downloadingTasks.isNotEmpty) {
      return 'Please finish or cancel downloads before changing the storage path'
          .tl;
    }
    _changingPath = true;
    try {
      if (App.isAndroid && !await targetDir.joinFile('.nomedia').exists()) {
        await targetDir.joinFile('.nomedia').create();
      }
      // Scan the target library BEFORE changing path or modifying local.db so
      // any SAF/IO failure leaves the previous path and database rows intact.
      final scanned = await _scanLibraryDirectory(
        rootPath: existingPath,
        ignoreRelativeExisting: true,
      );
      if (scanned.canceled) {
        return "Directory does not exist";
      }
      await atomicWriteString(
        File(FilePath.join(App.dataPath, 'local_path')),
        existingPath,
      );
      path = existingPath;
      _replaceRelativeLibraryRecords(scanned.pendingUpserts);
      _notifyChanged();
      return null;
    } catch (e, s) {
      Log.error("IO", e, s);
      return e.toString();
    } finally {
      _changingPath = false;
    }
  }

  Future<_DirectoryStats> _measureDirectory(Directory root) async {
    final rootPath = root.path;
    final isSaf = rootPath.startsWith('android://');
    // Keep custom unit-test IOOverrides working on the current isolate while
    // still running production local paths off the UI isolate.
    if (!isSaf && hasCustomIOOverrides) {
      return LocalManager._walkDirectoryStats(rootPath);
    }
    return Isolate.run(() async {
      if (isSaf) {
        await SAFTaskWorker().init();
        try {
          return await overrideIO(() => LocalManager._walkDirectoryStats(rootPath));
        } finally {
          SAFTaskWorker().dispose();
        }
      }
      return LocalManager._walkDirectoryStats(rootPath);
    });
  }

  Future<void> _deleteDirectoryContentsOffMain(
    Directory dir, {
    required bool removeEmptyDefaultShell,
  }) async {
    final dirPath = dir.path;
    final isSaf = dirPath.startsWith('android://');
    if (!isSaf && hasCustomIOOverrides) {
      await dir.deleteContents(recursive: true);
      if (removeEmptyDefaultShell &&
          await dir.exists() &&
          await dir.list(followLinks: false).isEmpty) {
        await dir.delete();
      }
      return;
    }
    await Isolate.run(() async {
      Future<void> clean() async {
        final target = Directory(dirPath);
        if (!await target.exists()) return;
        await for (final entity in target.list(followLinks: false)) {
          await entity.delete(recursive: true);
        }
        if (removeEmptyDefaultShell &&
            await target.exists() &&
            await target.list(followLinks: false).isEmpty) {
          await target.delete();
        }
      }

      if (isSaf) {
        await SAFTaskWorker().init();
        try {
          await overrideIO(clean);
        } finally {
          SAFTaskWorker().dispose();
        }
      } else {
        await clean();
      }
    });
  }

  Future<void> _rollbackTargetDirectory(
    Directory newDir, {
    required bool createdTargetDirectory,
  }) async {
    try {
      if (createdTargetDirectory) {
        if (await newDir.exists()) {
          await newDir.delete(recursive: true);
        }
      } else {
        await newDir.deleteContents(recursive: true);
      }
    } catch (error, stack) {
      Log.warning('IO', 'Failed to clean incomplete migration target: $error');
      Log.error('IO', error, stack);
    }
  }

  /// Migrates storage contents to [newPath], verifies file counts and byte
  /// totals before committing the path switch, and reports old-directory
  /// cleanup failures instead of ignoring them silently.
  Future<StorageMigrationResult> migrateStoragePath(
    String newPath, {
    String? confirmedUnavailablePath,
    bool createdTargetDirectory = false,
    bool createTargetIfMissing = false,
    CopyProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (_changingPath) {
      return const StorageMigrationResult(
        error: "Storage path change already in progress",
      );
    }
    var newDir = Directory(newPath);
    final sourcePath = path_utils.canonicalize(path);
    final destinationPath = path_utils.canonicalize(newPath);
    if (sourcePath == destinationPath) {
      return StorageMigrationResult(finalPath: newPath, switched: true);
    }
    if (downloadingTasks.isNotEmpty) {
      if (createdTargetDirectory &&
          !path_utils.isWithin(sourcePath, destinationPath)) {
        await _rollbackTargetDirectory(newDir, createdTargetDirectory: true);
      }
      return StorageMigrationResult(
        error:
            'Please finish or cancel downloads before changing the storage path'
                .tl,
      );
    }
    if (path_utils.isWithin(sourcePath, destinationPath)) {
      return const StorageMigrationResult(
        error: "New storage path cannot be inside the current storage path",
      );
    }
    if (path_utils.isWithin(destinationPath, sourcePath)) {
      return const StorageMigrationResult(
        error: "New storage path cannot contain the current storage path",
      );
    }
    var ownsTargetDir = createdTargetDirectory;
    if (!await newDir.exists()) {
      if (!createTargetIfMissing) {
        return const StorageMigrationResult(error: "Directory does not exist");
      }
      await newDir.create(recursive: true);
      ownsTargetDir = true;
    }
    if (await _hasUserContents(newDir)) {
      return const StorageMigrationResult(error: "Directory is not empty");
    }
    _changingPath = true;
    var copied = false;
    try {
      final oldDirectory = directory;
      final migrate = await oldDirectory.exists();
      if (!migrate && confirmedUnavailablePath != oldDirectory.path) {
        if (ownsTargetDir) {
          await _rollbackTargetDirectory(newDir, createdTargetDirectory: true);
        }
        return const StorageMigrationResult(error: 'Directory does not exist');
      }
      if (isCancelled?.call() == true) {
        await _rollbackTargetDirectory(
          newDir,
          createdTargetDirectory: ownsTargetDir,
        );
        return StorageMigrationResult(error: 'Migration cancelled'.tl);
      }
      _DirectoryStats? expectedStats;
      try {
        if (migrate) {
          expectedStats = await _measureDirectory(oldDirectory);
          await copyDirectoryIsolate(
            oldDirectory,
            newDir,
            onProgress: onProgress,
            isCancelled: isCancelled,
          );
          final actualStats = await _measureDirectory(newDir);
          if (actualStats.files != expectedStats.files ||
              actualStats.bytes != expectedStats.bytes) {
            await _rollbackTargetDirectory(
              newDir,
              createdTargetDirectory: ownsTargetDir,
            );
            return StorageMigrationResult(
              error:
                  'Migration verification failed (source: ${expectedStats.files} files / ${expectedStats.bytes} bytes, target: ${actualStats.files} files / ${actualStats.bytes} bytes). Original folder has been kept.',
            );
          }
        }
      } on CopyCancelledException {
        await _rollbackTargetDirectory(
          newDir,
          createdTargetDirectory: ownsTargetDir,
        );
        return StorageMigrationResult(error: 'Migration cancelled'.tl);
      } catch (e, s) {
        Log.error("IO", e, s);
        await _rollbackTargetDirectory(
          newDir,
          createdTargetDirectory: ownsTargetDir,
        );
        return StorageMigrationResult(
          error:
              'Migration failed or could not be verified: $e. Original folder has been kept.',
        );
      }
      if (App.isAndroid && !await newDir.joinFile('.nomedia').exists()) {
        await newDir.joinFile('.nomedia').create();
      }
      await atomicWriteString(
        File(FilePath.join(App.dataPath, 'local_path')),
        newPath,
      );
      copied = true;
      path = newPath;
      _notifyChanged();

      // Only clean the old directory after copy + verification + commit succeed.
      String? cleanupWarning;
      if (migrate) {
        try {
          await _deleteDirectoryContentsOffMain(
            oldDirectory,
            removeEmptyDefaultShell:
                oldDirectory.name == LocalManager.defaultLibraryFolderName,
          );
        } catch (error, stack) {
          cleanupWarning =
              'Storage path switched to the new folder, but cleaning the old folder failed: $error. Please review the old folder manually.';
          Log.warning('IO', cleanupWarning);
          Log.error('IO', error, stack);
        }
      }
      return StorageMigrationResult(
        finalPath: newPath,
        switched: true,
        cleanupWarning: cleanupWarning,
      );
    } catch (e, s) {
      if (!copied) {
        // Never leave a half-copied tree behind: a later adoption would
        // otherwise trust it as a complete copy of the old library.
        try {
          await newDir.deleteContents(recursive: true);
        } catch (cleanupError) {
          Log.warning(
            'IO',
            'Failed to clean up incomplete storage copy: $cleanupError',
          );
        }
      }
      Log.error("IO", e, s);
      return StorageMigrationResult(error: e.toString());
    } finally {
      _changingPath = false;
    }
  }

  // return error message if failed
  Future<String?> setNewPath(
    String newPath, {
    String? confirmedUnavailablePath,
    bool createdTargetDirectory = false,
    CopyProgressCallback? onProgress,
    bool Function()? isCancelled,
    void Function(String warning)? onWarning,
  }) async {
    final result = await migrateStoragePath(
      newPath,
      confirmedUnavailablePath: confirmedUnavailablePath,
      createdTargetDirectory: createdTargetDirectory,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    if (result.cleanupWarning != null) {
      onWarning?.call(result.cleanupWarning!);
    }
    return result.error;
  }

  Future<String?> _checkWritableDirectory(Directory directory) async {
    final probe = File(
      FilePath.join(
        directory.path,
        '.venera_write_test_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      await probe.writeAsString('');
      await probe.delete();
      return null;
    } catch (e) {
      probe.deleteIgnoreError();
      return 'Selected directory is not writable: @error'.tlParams({
        'error': e.toString(),
      });
    }
  }

  bool _hasComicAtPath(String candidate) {
    final target = path_utils.canonicalize(candidate);
    return getComics(
      LocalSortType.timeDesc,
    ).any((comic) => path_utils.canonicalize(comic.baseDir) == target);
  }

  /// Switches the local library root to an existing directory without copying
  /// or deleting any files.
  ///
  /// Relative entries keep pointing at the new root. Entries that only exist
  /// under the previous root are rewritten to absolute paths and marked as
  /// unmanaged so they remain readable but are never deleted by the library.
  Future<Res<LocalPathAdoption>> adoptExistingPath(String newPath) async {
    if (_changingPath) {
      return const Res.error('Storage path change already in progress');
    }
    if (path.startsWith('android://') || newPath.startsWith('android://')) {
      return const Res.error(
        'Adopting an existing directory is not supported while storage uses SAF',
      );
    }
    final newDir = Directory(newPath);
    if (!await newDir.exists()) {
      return const Res.error('Directory does not exist');
    }
    final sourcePath = path_utils.canonicalize(path);
    final destinationPath = path_utils.canonicalize(newPath);
    final previousPath = path;
    if (sourcePath == destinationPath) {
      return Res(
        LocalPathAdoption(previousPath: previousPath, adoptedPath: path),
      );
    }
    if (downloadingTasks.isNotEmpty) {
      return const Res.error(
        'Please finish or cancel downloads before changing the storage path',
      );
    }
    if (path_utils.isWithin(sourcePath, destinationPath) ||
        path_utils.isWithin(destinationPath, sourcePath)) {
      return const Res.error(
        'The selected directory cannot be inside the current local path, or contain it',
      );
    }
    final writableError = await _checkWritableDirectory(newDir);
    if (writableError != null) {
      return Res.error(writableError);
    }

    final conflicts = <LocalRestoreConflict>[];
    final updates = <_DirectoryUpdate>[];
    for (final comic in getComics(LocalSortType.timeDesc)) {
      var directory = comic.directory;
      final isRelative = !directory.contains('/') && !directory.contains('\\');
      if (isRelative) {
        final oldComicPath = FilePath.join(previousPath, directory);
        final newComicPath = FilePath.join(newPath, directory);
        final oldExists = Directory(oldComicPath).existsSync();
        final newExists = Directory(newComicPath).existsSync();
        if (oldExists && newExists) {
          conflicts.add(
            LocalRestoreConflict(
              title: comic.title,
              activePath: newComicPath,
              duplicatePath: oldComicPath,
            ),
          );
        } else if (oldExists && !newExists) {
          directory = oldComicPath;
        }
      }
      updates.add(_DirectoryUpdate(comic.id, comic.comicType, directory));
    }

    _changingPath = true;
    try {
      path = newPath;
      await _persistPath();
      _checkNoMedia();
      _db.execute('BEGIN;');
      try {
        for (final update in updates) {
          final baseDir =
              update.directory.contains('/') || update.directory.contains('\\')
              ? update.directory
              : FilePath.join(newPath, update.directory);
          final managed = _isManagedPath(baseDir);
          _db.execute(
            'UPDATE comics SET directory = ?, managed_by_app = ? '
            'WHERE id = ? AND comic_type = ?;',
            [
              update.directory,
              managed ? 1 : 0,
              update.id,
              update.comicType.value,
            ],
          );
        }
        _db.execute('COMMIT;');
      } catch (_) {
        _db.execute('ROLLBACK;');
        rethrow;
      }
      _metadataBackfillAttempted = false;
      _notifyChanged();
      return Res(
        LocalPathAdoption(
          previousPath: previousPath,
          adoptedPath: newPath,
          conflicts: conflicts,
        ),
      );
    } catch (e, s) {
      path = previousPath;
      try {
        await _persistPath();
      } catch (_) {}
      Log.error('Local', 'Failed to adopt local path: $e', s);
      return Res.error(e.toString());
    } finally {
      _changingPath = false;
    }
  }

  Future<String?> deleteLegacyDuplicate(
    String duplicatePath,
    String previousRoot,
  ) async {
    if (!_isSafeSubdirectory(previousRoot, duplicatePath)) {
      return 'Refusing to delete a directory outside the old local path'.tl;
    }
    if (!await Directory(duplicatePath).exists()) {
      return 'Directory not found'.tl;
    }
    if (_hasComicAtPath(duplicatePath)) {
      return 'A library entry still references this directory'.tl;
    }
    try {
      await overrideIO(() => Directory(duplicatePath).delete(recursive: true));
      return null;
    } catch (e, s) {
      Log.error('Local', 'Failed to delete duplicate copy: $e', s);
      return e.toString();
    }
  }

  Future<String?> renameLegacyDuplicate(
    String duplicatePath,
    String previousRoot,
  ) async {
    if (!_isSafeSubdirectory(previousRoot, duplicatePath)) {
      return 'Refusing to rename a directory outside the old local path'.tl;
    }
    final directory = Directory(duplicatePath);
    if (!await directory.exists()) {
      return 'Directory not found'.tl;
    }
    if (_hasComicAtPath(duplicatePath)) {
      return 'A library entry still references this directory'.tl;
    }
    final newName = findValidDirectoryName(
      previousRoot,
      '${directory.name} (old copy)',
    );
    final target = FilePath.join(previousRoot, newName);
    try {
      await overrideIO(() => directory.rename(target));
      return null;
    } catch (e, s) {
      Log.error('Local', 'Failed to rename duplicate copy: $e', s);
      return e.toString();
    }
  }

  Future<String> findDefaultPath() async {
    if (App.isAndroid) {
      var external = await getExternalStorageDirectories();
      if (external != null && external.isNotEmpty) {
        return FilePath.join(external.first.path, 'local');
      } else {
        return FilePath.join(App.dataPath, 'local');
      }
    } else if (App.isIOS) {
      var oldPath = FilePath.join(App.dataPath, 'local');
      if (Directory(oldPath).existsSync() &&
          Directory(oldPath).listSync().isNotEmpty) {
        return oldPath;
      } else {
        var directory = await getApplicationDocumentsDirectory();
        return FilePath.join(directory.path, 'local');
      }
    } else {
      return FilePath.join(App.dataPath, 'local');
    }
  }

  Future<void> _checkPathValidation() async {
    var testFile = File(FilePath.join(path, 'venera_test'));
    try {
      testFile.createSync();
      testFile.deleteSync();
    } catch (e) {
      if (path.startsWith('android://')) {
        Log.error("IO", "SAF storage unavailable; keeping configured path: $e");
        return;
      }
      Log.error(
        "IO",
        "Failed to create test file in local path: $e\nUsing default path instead.",
      );
      path = await findDefaultPath();
      await _persistPath();
    }
  }

  Future<void> _persistPath() async {
    await atomicWriteString(
      File(FilePath.join(App.dataPath, 'local_path')),
      path,
    );
  }

  bool _isManagedPath(String candidate) {
    if (path.startsWith('android://')) return LocalManager._isSafChild(path, candidate);
    return _isSafeSubdirectory(path, candidate);
  }

  /// Whether [candidate] is a strict subdirectory of [rootPath] without any
  /// symlinked path component.
  bool _isSafeSubdirectory(String rootPath, String candidate) {
    final root = path_utils.canonicalize(rootPath);
    final target = path_utils.canonicalize(candidate);
    if (target == root || !path_utils.isWithin(root, target)) return false;

    // A canonical string alone does not protect against an existing symlink
    // in a path component. Reject links before any caller writes or deletes.
    var current = target;
    while (true) {
      if (FileSystemEntity.typeSync(current, followLinks: false) ==
          FileSystemEntityType.link) {
        return false;
      }
      if (current == root) break;
      final parent = path_utils.dirname(current);
      if (parent == current ||
          (parent != root && !path_utils.isWithin(root, parent))) {
        return false;
      }
      current = parent;
    }
    return true;
  }

  bool isManagedPath(String candidate) => _isManagedPath(candidate);
}
