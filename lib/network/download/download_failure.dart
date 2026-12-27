part of '../download.dart';

enum DownloadFailureKind { comicInfo, cover, imageList, page, finalize }

/// Persisted download failure item without image URLs.
class DownloadFailure {
  const DownloadFailure({
    required this.kind,
    this.chapterId,
    this.chapterTitle,
    this.pageIndex,
    required this.message,
  });

  final DownloadFailureKind kind;
  final String? chapterId;
  final String? chapterTitle;
  final int? pageIndex;
  final String message;

  static String sanitizeMessage(Object error) {
    final cleaned = error.toString().replaceAll(
      RegExp(r'https?://\S+', caseSensitive: false),
      '<url>',
    );
    return cleaned.length > 500 ? '${cleaned.substring(0, 500)}...' : cleaned;
  }

  String get displayTarget {
    final chapter = (chapterTitle != null && chapterTitle!.isNotEmpty)
        ? chapterTitle!
        : (chapterId != null && chapterId!.isNotEmpty ? chapterId! : '');
    if (pageIndex != null) {
      return chapter.isEmpty
          ? 'P${pageIndex! + 1}'
          : '$chapter · P${pageIndex! + 1}';
    }
    return chapter.isEmpty ? kind.name : chapter;
  }

  bool matches(DownloadFailure other) =>
      kind == other.kind &&
      chapterId == other.chapterId &&
      pageIndex == other.pageIndex;

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    if (chapterId != null) 'chapterId': chapterId,
    if (chapterTitle != null) 'chapterTitle': chapterTitle,
    if (pageIndex != null) 'pageIndex': pageIndex,
    'message': sanitizeMessage(message),
  };

  static DownloadFailure? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kindName = raw['kind'] as String?;
    final kind = DownloadFailureKind.values
        .where((value) => value.name == kindName)
        .firstOrNull;
    if (kind == null) return null;
    final page = raw['pageIndex'];
    return DownloadFailure(
      kind: kind,
      chapterId: raw['chapterId'] as String?,
      chapterTitle: raw['chapterTitle'] as String?,
      pageIndex: page is num ? page.toInt() : null,
      message: sanitizeMessage(raw['message'] ?? ''),
    );
  }
}
