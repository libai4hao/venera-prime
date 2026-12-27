part of '../local.dart';

extension LocalManagerScanner on LocalManager {
  Future<bool> _isSymlink(FileSystemEntity entity) async {
    if (entity.path.startsWith('android://')) return false;
    return await FileSystemEntity.type(entity.path, followLinks: false) ==
        FileSystemEntityType.link;
  }

  Future<LocalRefreshResult> refresh({
    bool Function()? isCanceled,
    void Function(int processed, int total)? onProgress,
  }) async {
    final result = await _scanLibraryDirectory(
      rootPath: path,
      ignoreRelativeExisting: false,
      isCanceled: isCanceled,
      onProgress: onProgress,
    );
    if (result.canceled) {
      if (result.pendingUpserts.isNotEmpty) {
        _upsertComicsBatch(result.pendingUpserts);
        _notifyChanged();
      }
      return LocalRefreshResult(
        result.discovered,
        result.updated,
        result.missing,
        true,
      );
    }
    _upsertComicsBatch(result.pendingUpserts);
    _notifyChanged();
    return LocalRefreshResult(
      result.discovered,
      result.updated,
      result.missing,
      false,
    );
  }

  Future<
    ({
      List<LocalComic> pendingUpserts,
      int discovered,
      int updated,
      int missing,
      bool canceled,
    })
  >
  _scanLibraryDirectory({
    required String rootPath,
    required bool ignoreRelativeExisting,
    bool Function()? isCanceled,
    void Function(int processed, int total)? onProgress,
  }) async {
    final root = Directory(rootPath);
    if (!await root.exists()) {
      return (
        pendingUpserts: const <LocalComic>[],
        discovered: 0,
        updated: 0,
        missing: 0,
        canceled: true,
      );
    }
    final comicDirs = <Directory>[];
    final seenCanonicalDirs = <String>{};
    final frameWatch = Stopwatch()..start();

    Future<void> yieldFrameIfNeeded() async {
      if (frameWatch.elapsedMilliseconds >= 8) {
        await Future<void>.delayed(Duration.zero);
        frameWatch.reset();
      }
    }

    await for (final entity in root.list()) {
      if (isCanceled?.call() == true) {
        return (
          pendingUpserts: const <LocalComic>[],
          discovered: 0,
          updated: 0,
          missing: 0,
          canceled: true,
        );
      }
      if (entity is! Directory || await _isSymlink(entity)) {
        continue;
      }
      comicDirs.add(entity);
      seenCanonicalDirs.add(path_utils.canonicalize(entity.path));
      await yieldFrameIfNeeded();
    }

    final total = comicDirs.length;
    onProgress?.call(0, total);

    var discovered = 0;
    var updated = 0;
    var missing = 0;
    final allExisting = getComics(LocalSortType.timeDesc).where((comic) {
      if (!ignoreRelativeExisting) return true;
      return comic.directory.contains('/') || comic.directory.contains('\\');
    }).toList();
    final known = <String, LocalComic>{
      for (final comic in allExisting)
        path_utils.canonicalize(comic.baseDir): comic,
    };
    final knownByTitleOrDir = <String, String>{};
    for (final comic in allExisting) {
      knownByTitleOrDir.putIfAbsent(comic.title, () => comic.id);
      knownByTitleOrDir.putIfAbsent(comic.directory, () => comic.id);
    }
    var nextLocalId = int.parse(findValidId(ComicType.local));
    final pendingUpserts = <LocalComic>[];
    final progressWatch = Stopwatch()..start();

    for (var i = 0; i < total; i++) {
      if (isCanceled?.call() == true) {
        return (
          pendingUpserts: pendingUpserts,
          discovered: discovered,
          updated: updated,
          missing: missing,
          canceled: true,
        );
      }

      final entity = comicDirs[i];
      final canonical = path_utils.canonicalize(entity.path);
      final scanned = await _scanComicDirectory(entity);
      if (scanned == null) {
        await yieldFrameIfNeeded();
        if (progressWatch.elapsedMilliseconds >= 50 || i + 1 == total) {
          onProgress?.call(i + 1, total);
          progressWatch.reset();
        }
        continue;
      }

      final chapterDirs = <Directory>[];
      final chapterFirstImages = <String, String>{};
      var chapterPageCount = 0;
      for (final child in scanned.candidateChapters) {
        if (isCanceled?.call() == true) {
          return (
            pendingUpserts: pendingUpserts,
            discovered: discovered,
            updated: updated,
            missing: missing,
            canceled: true,
          );
        }
        final chapterImages = await _scanChapterImages(child);
        final firstImage = chapterImages.first;
        if (firstImage != null) {
          chapterDirs.add(child);
          chapterFirstImages[child.name] = firstImage;
          chapterPageCount += chapterImages.count;
        }
        await yieldFrameIfNeeded();
      }
      chapterDirs.sort((a, b) {
        final result = compareChapterTitles(a.name, b.name);
        return result == 0 ? naturalCompare(a.name, b.name) : result;
      });
      final metadata = await _readLocalMetadataFiles(
        scanned.metadataJsonFile,
        scanned.comicInfoXmlFile,
      );
      final cover =
          scanned.preferredCoverName ??
          scanned.firstRootImage ??
          (chapterDirs.isNotEmpty
              ? FilePath.join(
                  chapterDirs.first.name,
                  chapterFirstImages[chapterDirs.first.name]!,
                )
              : null);
      final pageCount = chapterDirs.isEmpty
          ? scanned.rootImageCount
          : chapterPageCount;
      final existing = known[canonical];
      if (existing != null) {
        updated++;
        final refreshedChapters = _chaptersFromDisk(existing, chapterDirs);
        var title = metadata?.title ?? existing.title;
        if (title != existing.title) {
          final duplicateId = knownByTitleOrDir[title];
          if (duplicateId != null && duplicateId != existing.id) {
            title = existing.title;
          } else {
            knownByTitleOrDir.remove(existing.title);
            knownByTitleOrDir[title] = existing.id;
          }
        }
        final refreshed = LocalComic(
          id: existing.id,
          title: title,
          subtitle: metadata?.author ?? existing.subtitle,
          descriptionText: metadata?.description ?? existing.descriptionText,
          tags: metadata?.tags ?? existing.tags,
          directory: existing.directory,
          chapters: refreshedChapters ?? existing.chapters,
          cover: cover ?? existing.cover,
          comicType: existing.comicType,
          downloadedChapters: _downloadedChapterIds(
            refreshedChapters ?? existing.chapters,
            chapterDirs,
          ),
          createdAt: existing.createdAt,
          managedByApp: existing.managedByApp,
          language: metadata?.language ?? existing.language,
          pageCount: pageCount > 0 ? pageCount : existing.pageCount,
        );
        if (!_sameLocalMetadata(existing, refreshed)) {
          pendingUpserts.add(refreshed);
        }
      } else if ((scanned.firstRootImage != null || chapterDirs.isNotEmpty) &&
          cover != null) {
        final chapters = chapterDirs.isEmpty
            ? null
            : ComicChapters({
                for (final chapter in chapterDirs) chapter.name: chapter.name,
              });
        final id = (nextLocalId++).toString();
        final title = metadata?.title ?? entity.name;
        final comic = LocalComic(
          id: id,
          title: title,
          subtitle: metadata?.author ?? '',
          descriptionText: metadata?.description ?? '',
          tags: metadata?.tags ?? const [],
          directory: entity.name,
          chapters: chapters,
          cover: cover,
          comicType: ComicType.local,
          downloadedChapters: chapters?.ids.toList() ?? const [],
          createdAt: validLocalModifiedTime((await entity.stat()).modified),
          language: metadata?.language,
          pageCount: pageCount > 0 ? pageCount : null,
        );
        knownByTitleOrDir.putIfAbsent(title, () => id);
        knownByTitleOrDir.putIfAbsent(comic.directory, () => id);
        pendingUpserts.add(comic);
        discovered++;
      }

      await yieldFrameIfNeeded();
      if (progressWatch.elapsedMilliseconds >= 50 || i + 1 == total) {
        onProgress?.call(i + 1, total);
        progressWatch.reset();
      }
    }

    for (final entry in known.entries) {
      if (seenCanonicalDirs.contains(entry.key)) continue;
      if (!await Directory(entry.value.baseDir).exists()) {
        missing++;
      }
      await yieldFrameIfNeeded();
    }
    return (
      pendingUpserts: pendingUpserts,
      discovered: discovered,
      updated: updated,
      missing: missing,
      canceled: false,
    );
  }

  /// Fills language and page count for records created before these fields
  /// existed. Runs once per session; imports and downloads populate them
  /// directly.
  Future<void> fillMissingMetadata() async {
    if (_metadataBackfillAttempted || !isInitialized) return;
    _metadataBackfillAttempted = true;
    try {
      var changed = false;
      for (final comic in getComics(LocalSortType.timeDesc)) {
        if (comic.language != null && comic.pageCount != null) continue;
        final root = Directory(comic.baseDir);
        if (!await root.exists()) continue;
        final scanned = await _scanComicDirectory(root);
        if (scanned == null) continue;
        var chapterPageCount = 0;
        var hasChapterImages = false;
        for (final chapter in scanned.candidateChapters) {
          if (await _isSymlink(chapter)) continue;
          final images = await _scanChapterImages(chapter);
          if (images.first != null) {
            hasChapterImages = true;
            chapterPageCount += images.count;
          }
        }
        final diskPageCount = hasChapterImages
            ? chapterPageCount
            : scanned.rootImageCount;
        final metadata = await _readLocalMetadataFiles(
          scanned.metadataJsonFile,
          scanned.comicInfoXmlFile,
        );
        final language = comic.language ?? metadata?.language;
        final pageCount =
            comic.pageCount ?? (diskPageCount > 0 ? diskPageCount : null);
        if (language == comic.language && pageCount == comic.pageCount) {
          continue;
        }
        await add(
          LocalComic(
            id: comic.id,
            title: comic.title,
            subtitle: comic.subtitle,
            descriptionText: comic.descriptionText,
            tags: comic.tags,
            directory: comic.directory,
            chapters: comic.chapters,
            cover: comic.cover,
            comicType: comic.comicType,
            downloadedChapters: comic.downloadedChapters,
            createdAt: comic.createdAt,
            managedByApp: comic.managedByApp,
            language: language,
            pageCount: pageCount,
          ),
        );
        changed = true;
      }
      if (changed) _notifyChanged();
    } catch (e, s) {
      _metadataBackfillAttempted = false;
      Log.error('Local', 'Failed to fill local comic metadata: $e', s);
    }
  }

  /// Reads metadata.json or ComicInfo.xml from a local comic directory.
  Future<LocalMetadata?> readLocalMetadata(Directory directory) async {
    final scanned = await _scanComicDirectory(directory);
    if (scanned == null) return null;
    return _readLocalMetadataFiles(
      scanned.metadataJsonFile,
      scanned.comicInfoXmlFile,
    );
  }

  Future<_ScannedComicDir?> _scanComicDirectory(Directory directory) async {
    File? metadataJsonFile;
    File? comicInfoXmlFile;
    String? preferredCoverName;
    String? firstRootImage;
    var rootImageCount = 0;
    final candidateChapters = <Directory>[];

    await for (final entry in directory.list()) {
      if (entry is File) {
        final name = entry.name;
        final lowerName = name.toLowerCase();
        if (lowerName == '.venera_download.json') {
          return null;
        }
        if (lowerName == 'metadata.json') {
          metadataJsonFile = entry;
        } else if (lowerName == 'comicinfo.xml') {
          comicInfoXmlFile = entry;
        } else if (LocalManager._imageExtensions.contains(entry.extension.toLowerCase())) {
          if (entry.basenameWithoutExt.toLowerCase() == 'cover') {
            if (preferredCoverName == null ||
                naturalCompare(name, preferredCoverName) < 0) {
              preferredCoverName = name;
            }
          } else if (!lowerName.startsWith('cover.')) {
            rootImageCount++;
            if (firstRootImage == null ||
                naturalCompare(name, firstRootImage) < 0) {
              firstRootImage = name;
            }
          }
        }
      } else if (entry is Directory && !await _isSymlink(entry)) {
        candidateChapters.add(entry);
      }
    }

    return _ScannedComicDir(
      metadataJsonFile: metadataJsonFile,
      comicInfoXmlFile: comicInfoXmlFile,
      preferredCoverName: preferredCoverName,
      firstRootImage: firstRootImage,
      rootImageCount: rootImageCount,
      candidateChapters: candidateChapters,
    );
  }

  /// Scans one chapter directory once, returning the first image name and the
  /// number of page images it holds (cover images excluded).
  Future<({String? first, int count})> _scanChapterImages(
    Directory chapterDir,
  ) async {
    String? first;
    var count = 0;
    await for (final entry in chapterDir.list()) {
      if (entry is! File) continue;
      if (!LocalManager._imageExtensions.contains(entry.extension.toLowerCase())) continue;
      final name = entry.name;
      if (name.toLowerCase().startsWith('cover.')) continue;
      count++;
      if (first == null || naturalCompare(name, first) < 0) {
        first = name;
      }
    }
    return (first: first, count: count);
  }

  Future<LocalMetadata?> _readLocalMetadataFiles(
    File? jsonFile,
    File? xmlFile,
  ) async {
    if (jsonFile != null) {
      try {
        final decoded = jsonDecode(await jsonFile.readAsString());
        if (decoded is Map) {
          String? text(String key) {
            final value = decoded[key];
            if (value is! String || value.length > 1024 * 1024) return null;
            final trimmed = value.trim();
            return trimmed.isEmpty ? null : trimmed;
          }

          final rawTags = decoded['tags'];
          List<String>? tags;
          if (rawTags is List && rawTags.length <= 256) {
            final values = rawTags.whereType<String>().toList();
            if (values.length == rawTags.length &&
                values.every((value) => value.length <= 1024)) {
              tags = values;
            }
          } else if (rawTags is String && rawTags.length <= 64 * 1024) {
            tags = rawTags
                .split(RegExp(r'[,;|]'))
                .map((value) => value.trim())
                .where((value) => value.isNotEmpty)
                .take(256)
                .toList();
          }
          return LocalMetadata(
            title: text('title') ?? text('Title'),
            author: text('author') ?? text('Author'),
            description: text('description') ?? text('summary'),
            tags: tags,
            language:
                text('language') ?? text('Language') ?? text('LanguageISO'),
          );
        }
      } catch (e) {
        Log.warning('Local', 'Failed to read metadata.json: $e');
      }
    }

    if (xmlFile != null) {
      try {
        final document = XmlDocument.parse(await xmlFile.readAsString());
        String read(String name) {
          return document.descendants
              .whereType<XmlElement>()
              .where((element) => element.localName == name)
              .map((element) => element.innerText.trim())
              .where((value) => value.isNotEmpty)
              .join(', ');
        }

        String? nullableText(String value) => value.isEmpty ? null : value;
        final genres = read('Genre')
            .split(RegExp(r'[,;]'))
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .take(256)
            .toList();
        return LocalMetadata(
          title: nullableText(read('Title')),
          author:
              (nullableText(read('Writer')) ?? nullableText(read('Penciller'))),
          description: nullableText(read('Summary')),
          tags: genres,
          language:
              nullableText(read('LanguageISO')) ??
              nullableText(read('Language')),
        );
      } catch (e) {
        Log.warning('Local', 'Failed to read ComicInfo.xml: $e');
      }
    }
    return null;
  }

  ComicChapters? _chaptersFromDisk(
    LocalComic existing,
    List<Directory> chapterDirs,
  ) {
    if (chapterDirs.isEmpty) return existing.chapters;
    final diskNames = chapterDirs.map((directory) => directory.name).toSet();
    final chapters = <String, String>{};
    final existingChapters = existing.chapters?.allChapters ?? const {};
    if (existing.comicType != ComicType.local) {
      // Network downloads may only contain a subset of the source chapters.
      // Keep the source metadata and add any chapter directories introduced
      // by an older export or a manual filesystem change.
      chapters.addAll(existingChapters);
    } else {
      for (final entry in existingChapters.entries) {
        final directoryName = LocalManager.getChapterDirectoryName(entry.key);
        if (diskNames.contains(entry.key) ||
            diskNames.contains(directoryName)) {
          chapters[entry.key] = entry.value;
        }
      }
    }
    for (final directory in chapterDirs) {
      if (!chapters.keys.any(
        (id) => LocalManager.getChapterDirectoryName(id) == directory.name,
      )) {
        chapters[directory.name] = directory.name;
      }
    }
    return chapters.isEmpty ? null : ComicChapters(chapters);
  }

  List<String> _downloadedChapterIds(
    ComicChapters? chapters,
    List<Directory> chapterDirs,
  ) {
    if (chapters == null || chapterDirs.isEmpty) return const [];
    final existingIds = chapters.allChapters.keys.toList();
    return chapterDirs
        .map((directory) {
          return existingIds.firstWhere(
            (id) =>
                id == directory.name ||
                LocalManager.getChapterDirectoryName(id) == directory.name,
            orElse: () => directory.name,
          );
        })
        .toSet()
        .toList();
  }

  bool _sameLocalMetadata(LocalComic a, LocalComic b) {
    return a.title == b.title &&
        a.subtitle == b.subtitle &&
        a.descriptionText == b.descriptionText &&
        a.cover == b.cover &&
        a.language == b.language &&
        a.pageCount == b.pageCount &&
        _sameList(a.tags, b.tags) &&
        _sameList(a.downloadedChapters, b.downloadedChapters) &&
        jsonEncode(a.chapters?.toJson()) == jsonEncode(b.chapters?.toJson());
  }

  bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<List<String>> getImages(String id, ComicType type, Object ep) async {
    if (ep is! String && ep is! int) {
      throw "Invalid ep";
    }
    var comic = find(id, type) ?? (throw "Comic Not Found");
    var directory = Directory(comic.baseDir);
    if (comic.hasChapters) {
      var cid = ep is int
          ? comic.chapters!.ids.elementAt(ep - 1)
          : (ep as String);
      cid = LocalManager.getChapterDirectoryName(cid);
      directory = Directory(FilePath.join(directory.path, cid));
    }
    var files = <File>[];
    await for (var entity in directory.list()) {
      if (entity is File) {
        // Do not exclude comic.cover, since it may be the first page of the chapter.
        // A file with name starting with 'cover.' is not a comic page.
        if (entity.name.toLowerCase().startsWith('cover.')) {
          continue;
        }
        //Hidden file in some file system
        if (entity.name.startsWith('.')) {
          continue;
        }
        // Ignore metadata and unrelated files; passing them to the image
        // decoder can crash when a local comic folder contains extra files.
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
        if (!imageExtensions.contains(entity.extension.toLowerCase())) {
          continue;
        }
        files.add(entity);
      }
    }
    files.sort((a, b) => naturalCompare(a.name, b.name));
    return files.map((e) => "file://${e.path}").toList();
  }

  bool isDownloaded(
    String id,
    ComicType type, [
    int? ep,
    ComicChapters? chapters,
  ]) {
    var comic = find(id, type);
    if (comic == null) return false;
    if (comic.chapters == null || ep == null) return true;
    if (chapters != null) {
      if (comic.chapters?.length != chapters.length) {
        // update
        add(
          LocalComic(
            id: comic.id,
            title: comic.title,
            subtitle: comic.subtitle,
            descriptionText: comic.descriptionText,
            tags: comic.tags,
            directory: comic.directory,
            chapters: chapters,
            cover: comic.cover,
            comicType: comic.comicType,
            downloadedChapters: comic.downloadedChapters,
            createdAt: comic.createdAt,
            managedByApp: comic.managedByApp,
            language: comic.language,
            pageCount: comic.pageCount,
          ),
        );
      }
    }
    return comic.downloadedChapters.contains(
      (chapters ?? comic.chapters)!.ids.elementAtOrNull(ep - 1),
    );
  }
}
