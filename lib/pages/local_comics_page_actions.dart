part of 'local_comics_page.dart';

extension _LocalComicsPageActions on _LocalComicsPageState {
  void update() {
    if (!mounted) return;
    final placements = LocalManager().library.placements;
    final items = keyword.isEmpty
        ? LocalManager().getComics(sortType)
        : LocalManager().search(keyword);
    items.removeWhere((c) {
      final assigned = placements[(c.id, c.comicType.value)]?.folder;
      return uncategorized
          ? assigned != null
          : folder != null && assigned != folder;
    });
    if (favoriteFilter != LocalFavoriteFilter.all) {
      final favorites = LocalFavoritesManager();
      items.removeWhere((c) {
        final isFav =
            favorites.isInitialized && favorites.isExist(c.id, c.comicType);
        return favoriteFilter == LocalFavoriteFilter.favorited ? !isFav : isFav;
      });
    }
    if (customOrder) {
      final original = {for (var i = 0; i < items.length; i++) items[i]: i};
      items.sort((a, b) {
        final x = placements[(a.id, a.comicType.value)]?.position ?? 0x7fffffff;
        final y = placements[(b.id, b.comicType.value)]?.position ?? 0x7fffffff;
        return x == y ? original[a]!.compareTo(original[b]!) : x.compareTo(y);
      });
    }
    final byKey = <String, LocalComic>{
      for (final comic in items) _selectionKey(comic): comic,
    };
    final rebound = <LocalComic, bool>{};
    for (final comic in selectedComics.keys) {
      final current = byKey[_selectionKey(comic)];
      if (current != null) rebound[current] = true;
    }
    _notifyState(() {
      comics = items;
      selectedComics = rebound;
      _syncSizeCache(items);
    });
  }

  void _syncSizeCache(List<LocalComic> items) {
    final present = <String>{};
    for (final comic in items) {
      present.add(comic.baseDir);
      final signature = _sizeSignature(comic);
      if (_sizeSignatures[comic.baseDir] != signature) {
        _sizeSignatures[comic.baseDir] = signature;
        _sizes.remove(comic.baseDir);
      }
    }
    _sizes.removeWhere((key, _) => !present.contains(key));
    _sizeSignatures.removeWhere((key, _) => !present.contains(key));
  }

  Future<int> _size(LocalComic comic) async {
    try {
      var bytes = 0;
      await for (final entity in Directory(
        comic.baseDir,
      ).list(recursive: true, followLinks: false)) {
        if (entity is File) bytes += await entity.length();
      }
      return bytes;
    } catch (e) {
      Log.warning('Local', 'Failed to measure ${comic.baseDir}: $e');
      rethrow;
    }
  }

  Future<void> _openComic(LocalComic comic) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(comic.title),
        children: [
          SimpleDialogOption(
            child: Text('Read'.tl),
            onPressed: () {
              Navigator.pop(dialogContext);
              comic.read();
            },
          ),
          SimpleDialogOption(
            child: Text('View Detail'.tl),
            onPressed: () {
              Navigator.pop(dialogContext);
              if (comic.comicType == ComicType.local) {
                showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(comic.title),
                    content: SingleChildScrollView(
                      child: Text(
                        [
                          comic.subtitle,
                          comic.description,
                          comic.tags.join(', '),
                          comic.baseDir,
                        ].where((s) => s.isNotEmpty).join('\n\n'),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text('Close'.tl),
                      ),
                    ],
                  ),
                );
              } else {
                context.to(
                  () => ComicPage(id: comic.id, sourceKey: comic.sourceKey),
                );
              }
            },
          ),
          for (final entry
              in comic.chapters?.allChapters.entries ??
                  <MapEntry<String, String>>[])
            if (comic.downloadedChapters.contains(entry.key))
              SimpleDialogOption(
                child: Text(entry.value),
                onPressed: () {
                  Navigator.pop(dialogContext);
                  comic.read(chapterId: entry.key);
                },
              ),
        ],
      ),
    );
  }

  Future<void> _moveComics(List<LocalComic> items) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('Move to folder'.tl),
        children: [
          for (final target in [
            (id: null, name: 'Uncategorized'.tl),
            ...LocalManager().library.folders,
          ])
            SimpleDialogOption(
              child: Text(target.name),
              onPressed: () {
                LocalManager().library.move(
                  items.map((c) => (c.id, c.comicType.value)).toList(),
                  target.id,
                );
                Navigator.pop(dialogContext);
                update();
              },
            ),
        ],
      ),
    );
  }

  Future<void> _folderName({int? id, String name = ''}) async {
    final controller = TextEditingController(text: name);
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text((id == null ? 'New folder' : 'Rename folder').tl),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(errorText: error),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              onPressed: () {
                try {
                  if (id == null) {
                    LocalManager().library.createFolder(controller.text);
                  } else {
                    LocalManager().library.renameFolder(id, controller.text);
                  }
                  Navigator.pop(dialogContext);
                  update();
                } catch (failure, stack) {
                  Log.error(
                    'Local',
                    'Failed to update folder: $failure',
                    stack,
                  );
                  refresh(
                    () => error = 'Use a unique, non-empty folder name'.tl,
                  );
                }
              },
              child: Text('Save'.tl),
            ),
          ],
        ),
      ),
    );
    // Dialog transition may still hold its text field until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  Future<void> _reorder({bool folders = false}) async {
    final entries = folders
        ? LocalManager().library.folders
              .map((f) => (key: f.id as Object, label: f.name))
              .toList()
        : comics
              .map(
                (c) =>
                    (key: (c.id, c.comicType.value) as Object, label: c.title),
              )
              .toList();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text((folders ? 'Sort folders' : 'Custom order').tl),
          content: SizedBox(
            width: 480,
            height: 400,
            child: ReorderableListView.builder(
              itemCount: entries.length,
              onReorder: (oldIndex, newIndex) => refresh(() {
                if (newIndex > oldIndex) newIndex--;
                entries.insert(newIndex, entries.removeAt(oldIndex));
              }),
              itemBuilder: (context, index) => ListTile(
                key: ValueKey(entries[index].key),
                title: Text(entries[index].label),
                contentPadding: const EdgeInsets.only(left: 12, right: 48),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              onPressed: () {
                if (folders) {
                  LocalManager().library.reorderFolders(
                    entries.map((e) => e.key as int).toList(),
                  );
                } else {
                  LocalManager().library.reorderComics(
                    entries.map((e) => e.key as (String, int)).toList(),
                  );
                  customOrder = true;
                  appdata.implicitData['local_custom_order'] = true;
                  appdata.writeImplicitData();
                }
                Navigator.pop(dialogContext);
                update();
              },
              child: Text('Save'.tl),
            ),
          ],
        ),
      ),
    );
  }
}
