part of '../home_page.dart';

Object? _cachedLayoutSource;
HomeLayout? _cachedHomeLayout;

// Layout parsing is hot in build; reuse it until settings replace the object.
HomeLayout _homeLayout() {
  final source = appdata.settings['homeLayout'];
  if (_cachedHomeLayout == null || !identical(_cachedLayoutSource, source)) {
    _cachedLayoutSource = source;
    _cachedHomeLayout = HomeLayout.fromJson(source);
  }
  return _cachedHomeLayout!;
}

bool _compactHome(BuildContext context) => _homeLayout().compact;

// Each preview tile has two pixels of padding above and below its cover.
double _homeCoverHeight(BuildContext context) =>
    _compactHome(context) ? 108 : 132;

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appdata.settings,
    builder: (context, _) => _buildHome(context),
  );

  Widget _buildHome(BuildContext context) {
    final layout = _homeLayout();
    const modules = <String, Widget>{
      'search': _SearchBar(),
      'sync': _SyncDataWidget(),
      'random': _RandomComicAction(),
      'history': _History(),
      'readLater': _ReadLater(),
      'statistics': _ReadingStatisticsPreview(),
      'local': _Local(),
      'updates': FollowUpdatesWidget(),
      'sources': _ComicSourceWidget(),
      'images': ImageFavorites(),
    };
    var widget = SmoothCustomScrollView(
      slivers: [
        SliverPadding(padding: EdgeInsets.only(top: context.padding.top)),
        for (final id in layout.order)
          if (!layout.hidden.contains(id) || id == 'sync')
            SliverVisibility(
              key: ValueKey(id),
              visible: !layout.hidden.contains(id),
              // The sync module also observes lifecycle resume events.
              maintainState: id == 'sync',
              sliver:
                  modules[id] ??
                  _FavoriteFolderPreview(folder: layout.folders[id]!),
            ),
        SliverPadding(padding: EdgeInsets.only(top: context.padding.bottom)),
      ],
    );
    return Theme(
      data: Theme.of(context).copyWith(
        visualDensity: layout.compact
            ? VisualDensity.compact
            : Theme.of(context).visualDensity,
        listTileTheme: Theme.of(context).listTileTheme.copyWith(
          dense: layout.compact,
          minVerticalPadding: layout.compact ? 0 : null,
        ),
      ),
      child: context.width > changePoint ? widget.paddingHorizontal(8) : widget,
    );
  }
}

class _RandomComicAction extends StatelessWidget {
  const _RandomComicAction();

  Future<void> _pick(BuildContext context) async {
    final folders = LocalFavoritesManager().folderNames;
    final initial = RandomComicFilter.load(folders);
    var submitted = false;
    final result = await showDialog<Comic?>(
      context: context,
      builder: (context) {
        var collection = initial.collection;
        var folder = initial.folder;
        var status = initial.status;
        return StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: Text('Random comic'.tl),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<RandomComicCollection>(
                  key: ValueKey('random-collection-$collection'),
                  initialValue: collection,
                  decoration: InputDecoration(labelText: 'From'.tl),
                  items: [
                    DropdownMenuItem(
                      value: RandomComicCollection.favorites,
                      child: Text('Favorites'.tl),
                    ),
                    DropdownMenuItem(
                      value: RandomComicCollection.history,
                      child: Text('History'.tl),
                    ),
                    DropdownMenuItem(
                      value: RandomComicCollection.local,
                      child: Text('Local'.tl),
                    ),
                  ],
                  onChanged: (value) => setState(() {
                    collection = value ?? RandomComicCollection.favorites;
                    if (collection != RandomComicCollection.favorites) {
                      folder = '';
                    }
                  }),
                ),
                if (collection == RandomComicCollection.favorites)
                  DropdownButtonFormField<String>(
                    key: ValueKey('random-folder-$folder'),
                    initialValue: folder,
                    decoration: InputDecoration(labelText: 'Folder'.tl),
                    items: [
                      DropdownMenuItem(value: '', child: Text('All'.tl)),
                      ...folders.map(
                        (name) =>
                            DropdownMenuItem(value: name, child: Text(name)),
                      ),
                    ],
                    onChanged: (value) => setState(() => folder = value ?? ''),
                  ),
                DropdownButtonFormField<RandomComicStatus>(
                  key: ValueKey('random-status-$status'),
                  initialValue: status,
                  decoration: InputDecoration(labelText: 'Status'.tl),
                  items: [
                    DropdownMenuItem(
                      value: RandomComicStatus.any,
                      child: Text('Any'.tl),
                    ),
                    DropdownMenuItem(
                      value: RandomComicStatus.notStarted,
                      child: Text('Not started'.tl),
                    ),
                    DropdownMenuItem(
                      value: RandomComicStatus.inProgress,
                      child: Text('In progress'.tl),
                    ),
                    DropdownMenuItem(
                      value: RandomComicStatus.completed,
                      child: Text('Completed'.tl),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => status = value ?? RandomComicStatus.any),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('Cancel'.tl),
              ),
              TextButton(
                onPressed: () {
                  RandomComicFilter(
                    collection: collection,
                    folder: folder,
                    status: status,
                  ).save();
                  Navigator.of(context).pop();
                },
                child: Text('Save preferences'.tl),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.shuffle),
                label: Text('Pick'.tl),
                onPressed: () {
                  submitted = true;
                  RandomComicFilter(
                    collection: collection,
                    folder: folder,
                    status: status,
                  ).save();
                  final candidates = switch (collection) {
                    RandomComicCollection.history => RandomComicPicker.history(),
                    RandomComicCollection.local => RandomComicPicker.local(),
                    RandomComicCollection.favorites =>
                      RandomComicPicker.favorites(
                        folder.isEmpty ? null : folder,
                      ),
                  };
                  Navigator.of(
                    context,
                  ).pop(RandomComicPicker.pick(candidates, status: status));
                },
              ),
            ],
          ),
        );
      },
    );
    if (!submitted) return;
    if (!context.mounted) return;
    final comic = result;
    if (comic == null) {
      context.showMessage(message: 'No random comic candidate'.tl);
      return;
    }
    if (comic is LocalComic) {
      comic.read();
    } else {
      context.to(
        () => ComicPage(
          id: comic.id,
          sourceKey: comic.sourceKey,
          cover: comic.cover,
          title: comic.title,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: ListTile(
      leading: const Icon(Icons.shuffle),
      title: Text('Random comic'.tl),
      onTap: () => _pick(context),
    ),
  );
}


class _SearchBar extends StatelessWidget {
  const _SearchBar();

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Container(
        height: _compactHome(context) ? 40 : (App.isMobile ? 52 : 46),
        width: double.infinity,
        margin: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: _compactHome(context) ? 3 : 8,
        ),
        child: Material(
          color: context.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(32),
          child: InkWell(
            borderRadius: BorderRadius.circular(32),
            onTap: () {
              context.to(() => const SearchPage());
            },
            child: Row(
              children: [
                const SizedBox(width: 16),
                const Icon(Icons.search),
                const SizedBox(width: 8),
                Text('Search'.tl, style: ts.s16),
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
