part of '../favorites.dart';

String _getTimeString(DateTime time) {
  return time.toIso8601String().replaceFirst("T", " ").substring(0, 19);
}

String _importFavoriteString(
  Map<String, dynamic> json,
  String key, {
  String? fallbackKey,
  int maxLength = 4096,
  bool allowEmpty = true,
}) {
  final value = json[key] ?? (fallbackKey == null ? null : json[fallbackKey]);
  if (value is! String || value.length > maxLength) {
    throw FormatException('Invalid favorite field: $key');
  }
  if (!allowEmpty && value.isEmpty) {
    throw FormatException('Favorite field is empty: $key');
  }
  return value;
}

List<String> _importFavoriteTags(Object? value) {
  if (value is! List || value.length > 256) {
    throw const FormatException('Invalid favorite tags');
  }
  final tags = <String>[];
  var totalLength = 0;
  for (final tag in value) {
    if (tag is! String || tag.length > 1024) {
      throw const FormatException('Invalid favorite tag');
    }
    totalLength += tag.length;
    if (totalLength > 64 * 1024) {
      throw const FormatException('Favorite tags are too large');
    }
    tags.add(tag);
  }
  return tags;
}

class FavoriteItem implements Comic {
  String name;
  String author;
  ComicType type;
  @override
  List<String> tags;
  @override
  String id;
  String coverPath;
  late String time;

  FavoriteItem({
    required this.id,
    required this.name,
    required this.coverPath,
    required this.author,
    required this.type,
    required this.tags,
    DateTime? favoriteTime,
  }) {
    var t = favoriteTime ?? DateTime.now();
    time = _getTimeString(t);
  }

  FavoriteItem.fromRow(Row row)
    : name = row["name"],
      author = row["author"],
      type = ComicType(row["type"]),
      tags = (row["tags"] as String).split(","),
      id = row["id"],
      coverPath = row["cover_path"],
      time = row["time"] {
    tags.remove("");
  }

  @override
  bool operator ==(Object other) {
    return other is FavoriteItem && other.id == id && other.type == type;
  }

  @override
  int get hashCode => id.hashCode ^ type.hashCode;

  @override
  String toString() {
    var s = "FavoriteItem: $name $author $coverPath $hashCode $tags";
    if (s.length > 100) {
      return s.substring(0, 100);
    }
    return s;
  }

  @override
  String get cover => coverPath;

  @override
  String get description {
    var time = this.time.substring(0, 10);
    return appdata.settings['comicDisplayMode'] == 'detailed'
        ? "$time | ${type == ComicType.local ? 'local' : type.comicSource?.name ?? "Unknown"}"
        : "${type.comicSource?.name ?? "Unknown"} | $time";
  }

  @override
  String? get favoriteId => null;

  @override
  String? get language => null;

  @override
  int? get maxPage => null;

  @override
  String get sourceKey => type == ComicType.local
      ? 'local'
      : type.comicSource?.key ?? "Unknown:${type.value}";

  @override
  double? get stars => null;

  @override
  String? get subtitle => author;

  @override
  String get title => name;

  @override
  Map<String, dynamic> toJson() {
    return {
      "name": name,
      "author": author,
      "type": type.value,
      "tags": tags,
      "id": id,
      "coverPath": coverPath,
    };
  }

  static FavoriteItem fromJson(Map<String, dynamic> json) {
    final rawType = json["type"];
    if (rawType is! int) {
      throw const FormatException('Invalid favorite type');
    }
    var type = rawType;
    final coverPath = _importFavoriteString(json, 'coverPath');
    if (type == 0 && coverPath.startsWith('http')) {
      type = 'picacg'.hashCode;
    } else if (type == 1) {
      type = 'ehentai'.hashCode;
    } else if (type == 2) {
      type = 'jm'.hashCode;
    } else if (type == 3) {
      type = 'hitomi'.hashCode;
    } else if (type == 4) {
      type = 'wnacg'.hashCode;
    } else if (type == 6) {
      type = 'nhentai'.hashCode;
    }
    return FavoriteItem(
      id: _importFavoriteString(
        json,
        'id',
        fallbackKey: 'target',
        maxLength: 1024,
        allowEmpty: false,
      ),
      name: _importFavoriteString(json, 'name', allowEmpty: false),
      author: _importFavoriteString(json, 'author'),
      coverPath: coverPath,
      type: ComicType(type),
      tags: _importFavoriteTags(json["tags"] ?? const <String>[]),
    );
  }
}

class FavoriteItemWithFolderInfo extends FavoriteItem {
  String folder;

  FavoriteItemWithFolderInfo(FavoriteItem item, this.folder)
    : super(
        id: item.id,
        name: item.name,
        coverPath: item.coverPath,
        author: item.author,
        type: item.type,
        tags: item.tags,
      );
}

class FavoriteItemWithUpdateInfo extends FavoriteItem {
  String? updateTime;

  DateTime? lastCheckTime;

  /// Most recent failed attempt, separate from the successful baseline.
  DateTime? lastAttemptTime;

  bool hasNewUpdate;

  String? latestChapterName;

  Set<String> newChapterIds;

  FavoriteItemWithUpdateInfo(
    FavoriteItem item,
    this.updateTime,
    this.hasNewUpdate,
    int? lastCheckTime, {
    int? lastAttemptTime,
    this.latestChapterName,
    Set<String>? newChapterIds,
  }) : lastCheckTime = lastCheckTime == null
           ? null
           : DateTime.fromMillisecondsSinceEpoch(lastCheckTime),
       lastAttemptTime = lastAttemptTime == null
           ? null
           : DateTime.fromMillisecondsSinceEpoch(lastAttemptTime),
       newChapterIds = newChapterIds ?? <String>{},
       super(
         id: item.id,
         name: item.name,
         coverPath: item.coverPath,
         author: item.author,
         type: item.type,
         tags: item.tags,
       );

  @override
  String get description {
    var updateTime = this.updateTime ?? "Unknown";
    // Follow-updates markers may include an opaque chapter identity after
    // the display date (for example `2026-08-26|chapter|en`).
    if (updateTime.contains('|')) {
      updateTime = updateTime.split('|').first;
      // MangaDex markers use a zero-padded ISO date internally. Keep the
      // marker unchanged for comparisons, but match the app's date display
      // convention and omit padding from month/day in the visible label.
      final date = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(updateTime);
      if (date != null) {
        updateTime =
            '${date.group(1)}-${int.parse(date.group(2)!)}-${int.parse(date.group(3)!)}';
      }
    }
    var sourceName = type.comicSource?.name ?? "Unknown";
    final chapter = latestChapterName?.replaceAll('\n', ' ').trim();
    if (chapter != null && chapter.isNotEmpty) {
      return "$updateTime | $sourceName | $chapter";
    }
    return "$updateTime | $sourceName";
  }

  @override
  operator ==(Object other) {
    return other is FavoriteItemWithUpdateInfo &&
        other.updateTime == updateTime &&
        other.hasNewUpdate == hasNewUpdate &&
        other.latestChapterName == latestChapterName &&
        setEquals(other.newChapterIds, newChapterIds) &&
        super == other;
  }

  @override
  int get hashCode =>
      super.hashCode ^
      updateTime.hashCode ^
      hasNewUpdate.hashCode ^
      latestChapterName.hashCode ^
      Object.hashAllUnordered(newChapterIds);
}
