part of '../local.dart';

String? _nonEmptyLanguage(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

class LocalComic with HistoryMixin implements Comic {
  @override
  final String id;

  @override
  final String title;

  @override
  final String subtitle;

  /// Optional description imported from local archive metadata.
  final String descriptionText;

  @override
  final List<String> tags;

  /// The name of the directory where the comic is stored
  final String directory;

  /// key: chapter id, value: chapter title
  ///
  /// chapter id is the name of the directory in `LocalManager.path/$directory`
  final ComicChapters? chapters;

  bool get hasChapters => chapters != null;

  /// relative path to the cover image
  @override
  final String cover;

  final ComicType comicType;

  final List<String> downloadedChapters;

  final DateTime createdAt;

  /// Whether deleting this record is allowed to remove its files.
  final bool managedByApp;

  /// Language code read from local metadata, when available.
  @override
  final String? language;

  /// Total number of pages stored on disk, when known.
  final int? pageCount;

  const LocalComic({
    required this.id,
    required this.title,
    required this.subtitle,
    this.descriptionText = '',
    required this.tags,
    required this.directory,
    required this.chapters,
    required this.cover,
    required this.comicType,
    required this.downloadedChapters,
    required this.createdAt,
    this.managedByApp = true,
    this.language,
    this.pageCount,
  });

  LocalComic.fromRow(Row row)
    : id = row['id'] as String,
      title = row['title'] as String,
      subtitle = row['subtitle'] as String,
      descriptionText = row['description'] as String? ?? '',
      tags = List.from(jsonDecode(row['tags'] as String)),
      directory = row['directory'] as String,
      chapters = ComicChapters.fromJsonOrNull(
        jsonDecode(row['chapters'] as String),
      ),
      cover = row['cover'] as String,
      comicType = ComicType(row['comic_type'] as int),
      downloadedChapters = List.from(
        jsonDecode(row['downloadedChapters'] as String),
      ),
      createdAt = DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      managedByApp = (row['managed_by_app'] as int? ?? 1) != 0,
      language = _nonEmptyLanguage(row['language']),
      pageCount = row['page_count'] as int?;

  File get coverFile => File(FilePath.join(baseDir, cover));

  String get baseDir => (directory.contains('/') || directory.contains('\\'))
      ? directory
      : FilePath.join(LocalManager().path, directory);

  bool get isMissing => !Directory(baseDir).existsSync();

  @override
  String get description => descriptionText;

  @override
  String get sourceKey =>
      comicType == ComicType.local ? "local" : comicType.sourceKey;

  @override
  Map<String, dynamic> toJson() {
    return {
      "title": title,
      "cover": cover,
      "id": id,
      "subTitle": subtitle,
      "tags": tags,
      "description": description,
      "sourceKey": sourceKey,
      "chapters": chapters?.toJson(),
    };
  }

  @override
  int? get maxPage => null;

  void read({String? chapterId}) {
    if (chapterId != null && !downloadedChapters.contains(chapterId)) return;
    var history = HistoryManager().find(id, comicType);
    int? firstDownloadedChapter;
    int? firstDownloadedChapterGroup;
    if (downloadedChapters.isNotEmpty && chapters != null) {
      final chapters = this.chapters!;
      if (chapters.isGrouped) {
        for (int i = 0; i < chapters.groupCount; i++) {
          var group = chapters.getGroupByIndex(i);
          var keys = group.keys.toList();
          for (int j = 0; j < keys.length; j++) {
            var chapterId = keys[j];
            if (downloadedChapters.contains(chapterId)) {
              firstDownloadedChapter = j + 1;
              firstDownloadedChapterGroup = i + 1;
              break;
            }
          }
          if (firstDownloadedChapter != null) break;
        }
      } else {
        var keys = chapters.allChapters.keys;
        for (int i = 0; i < keys.length; i++) {
          if (downloadedChapters.contains(keys.elementAt(i))) {
            firstDownloadedChapter = i + 1;
            break;
          }
        }
      }
    }
    if (history != null && chapters != null) {
      final group = history.group ?? 1;
      final chapterMap = chapters!.isGrouped
          ? (group > 0 && group <= chapters!.groupCount
                ? chapters!.getGroupByIndex(group - 1)
                : <String, String>{})
          : chapters!.allChapters;
      final savedChapter = history.ep > 0
          ? chapterMap.keys.elementAtOrNull(history.ep - 1)
          : null;
      if (!downloadedChapters.contains(savedChapter)) history = null;
    }
    if (chapterId != null && chapters != null) {
      history = null;
      if (chapters!.isGrouped) {
        for (var i = 0; i < chapters!.groupCount; i++) {
          final keys = chapters!.getGroupByIndex(i).keys.toList();
          final index = keys.indexOf(chapterId);
          if (index >= 0) {
            firstDownloadedChapter = index + 1;
            firstDownloadedChapterGroup = i + 1;
            break;
          }
        }
      } else {
        firstDownloadedChapter = chapters!.ids.toList().indexOf(chapterId) + 1;
      }
    }
    App.rootContext.to(
      () => Reader(
        type: comicType,
        cid: id,
        name: title,
        chapters: chapters,
        initialChapter: history?.ep ?? firstDownloadedChapter,
        initialPage: history?.page,
        initialChapterGroup: history?.group ?? firstDownloadedChapterGroup,
        history: history ?? History.fromModel(model: this, ep: 0, page: 0),
        author: subtitle,
        tags: tags,
      ),
    );
  }

  @override
  HistoryType get historyType => comicType;

  @override
  String? get subTitle => subtitle;

  @override
  String? get favoriteId => null;

  @override
  double? get stars => null;
}

class LocalMetadata {
  final String? title;
  final String? author;
  final String? description;
  final List<String>? tags;
  final String? language;

  const LocalMetadata({
    this.title,
    this.author,
    this.description,
    this.tags,
    this.language,
  });
}

/// A directory that exists in both the old local path and the newly adopted
/// download directory.
class LocalRestoreConflict {
  final String title;
  final String activePath;
  final String duplicatePath;

  const LocalRestoreConflict({
    required this.title,
    required this.activePath,
    required this.duplicatePath,
  });
}

/// Outcome of adopting an existing directory as the local library root.
class LocalPathAdoption {
  final String previousPath;
  final String adoptedPath;
  final List<LocalRestoreConflict> conflicts;

  const LocalPathAdoption({
    required this.previousPath,
    required this.adoptedPath,
    this.conflicts = const [],
  });
}

class _DirectoryUpdate {
  final String id;
  final ComicType comicType;
  final String directory;

  const _DirectoryUpdate(this.id, this.comicType, this.directory);
}

class StorageDirectoryInspection {
  const StorageDirectoryInspection({
    required this.selectedPath,
    required this.isSelectedNamedDefault,
    required this.hasUserContents,
    required this.existingLibraryPath,
    required this.suggestedNewPath,
  });

  final String selectedPath;
  final bool isSelectedNamedDefault;
  final bool hasUserContents;
  final String? existingLibraryPath;
  final String suggestedNewPath;

  bool get hasExistingLibrary => existingLibraryPath != null;
}

class StorageMigrationResult {
  const StorageMigrationResult({
    this.error,
    this.cleanupWarning,
    this.finalPath,
    this.switched = false,
  });

  final String? error;
  final String? cleanupWarning;
  final String? finalPath;
  final bool switched;

  bool get isSuccess => error == null;
}

class _DirectoryStats {
  const _DirectoryStats(this.files, this.bytes);

  final int files;
  final int bytes;
}

class _ScannedComicDir {
  final File? metadataJsonFile;
  final File? comicInfoXmlFile;
  final String? preferredCoverName;
  final String? firstRootImage;
  final int rootImageCount;
  final List<Directory> candidateChapters;

  const _ScannedComicDir({
    required this.metadataJsonFile,
    required this.comicInfoXmlFile,
    required this.preferredCoverName,
    required this.firstRootImage,
    required this.rootImageCount,
    required this.candidateChapters,
  });
}

class LocalRefreshResult {
  final int discovered;
  final int updated;
  final int missing;
  final bool canceled;

  const LocalRefreshResult(
    this.discovered,
    this.updated,
    this.missing,
    this.canceled,
  );
}

enum LocalSortType {
  name("name"),
  timeAsc("time_asc"),
  timeDesc("time_desc");

  final String value;

  const LocalSortType(this.value);

  static LocalSortType fromString(String value) {
    for (var type in values) {
      if (type.value == value) {
        return type;
      }
    }
    return name;
  }
}

DateTime validLocalModifiedTime(DateTime modified) =>
    modified.millisecondsSinceEpoch > 0 ? modified : DateTime.now();
