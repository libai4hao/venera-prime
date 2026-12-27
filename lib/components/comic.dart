part of 'components.dart';

ComicType comicTypeForComic(Comic comic) {
  if (comic is FavoriteItem) {
    return comic.type;
  }
  if (comic is ReadLaterComic) {
    return comic.type;
  }
  if (comic is History) {
    return comic.type;
  }
  if (comic is LocalComic) {
    // Network downloads are stored as LocalComic but keep their download
    // source type. Only local-library entries have ComicType.local.
    return comic.comicType;
  }
  return comicTypeFromSourceKey(comic.sourceKey);
}

String _resolvedSourceKeyForComic(Comic comic) => resolveSourceKeyForComicType(
  comicTypeForComic(comic),
  fallbackSourceKey: comic.sourceKey,
);

ImageProvider? _findImageProvider(Comic comic) {
  ImageProvider image;
  final resolvedSourceKey = _resolvedSourceKeyForComic(comic);
  if (comic is LocalComic) {
    image = LocalComicImageProvider(comic);
  } else if (comic is History) {
    image = HistoryImageProvider(comic);
  } else if (comic is ReadLaterComic && comic.type == ComicType.local) {
    final local = LocalManager().find(comic.id, ComicType.local);
    if (local == null) return null;
    image = FileImage(local.coverFile);
  } else if (resolvedSourceKey == 'local') {
    var localComic = LocalManager().find(comic.id, ComicType.local);
    if (localComic == null) {
      return null;
    }
    image = FileImage(localComic.coverFile);
  } else {
    image = CachedImageProvider(
      comic.cover,
      sourceKey: resolvedSourceKey,
      cid: comic.id,
      fallbackToLocalCover: comic is FavoriteItem,
    );
  }
  return image;
}

/// Optional metadata rendered on a comic tile. Used by local library tiles
