part of '../comic_source_page.dart';

class _LibraryCatalogPage extends StatefulWidget {
  const _LibraryCatalogPage({required this.library, this.initialEntries});

  final ComicSourceLibrary library;
  final List<Map<String, dynamic>>? initialEntries;

  @override
  State<_LibraryCatalogPage> createState() => _LibraryCatalogPageState();
}

class _LibraryCatalogPageState extends State<_LibraryCatalogPage> {
  List<Map<String, dynamic>>? entries;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    entries = widget.initialEntries;
    loading = entries == null;
    if (loading) _load();
  }

  Future<void> _load() async {
    try {
      final result = await loadSourceLibraryCatalog(widget.library);
      if (mounted) {
        setState(() {
          entries = result;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          entries = [];
          loading = false;
        });
        context.showMessage(message: formatUserError(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.library.name)),
        body: Center(
          child: TextButton.icon(
            icon: const CircularProgressIndicator(),
            label: Text("View task".tl),
            onPressed: () => showBackgroundTask(
              context,
              BackgroundTasks.instance.latest(
                'source-catalog:${widget.library.id}',
              )!,
            ),
          ),
        ),
      );
    }
    final installed = ComicSource.all().map((source) => source.key).toSet();
    return Scaffold(
      appBar: AppBar(title: Text(widget.library.name)),
      body: ListView.builder(
        itemCount: entries!.length,
        itemBuilder: (context, index) {
          final entry = entries![index];
          final key = entry['key']?.toString() ?? '';
          final source = ComicSource.find(key);
          final provenance = source == null
              ? null
              : ComicSourceManager().provenanceFor(key);
          final url = resolveSourceDownloadUrl(
            url: entry['url']?.toString(),
            fileName: entry['fileName']?.toString(),
            listUrl: widget.library.url,
          );
          final entryFileName = url == null
              ? null
              : Uri.tryParse(url)?.pathSegments.lastOrNull;
          final currentFileName = source == null
              ? null
              : provenance?.sourceFileName ??
                    io.File(source.filePath).uri.pathSegments.last;
          final isCurrentVariant =
              provenance?.originId == widget.library.id &&
              entryFileName == currentFileName;
          return ListTile(
            title: Text(entry['name']?.toString() ?? key),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry['version']?.toString() ?? ''),
                if (entry['description']?.toString().trim().isNotEmpty == true)
                  Text(entry['description'].toString().trim()),
              ],
            ),
            trailing: installed.contains(key)
                ? isCurrentVariant
                      ? const Icon(Icons.check)
                      : IconButton(
                          tooltip: "Switch source library".tl,
                          icon: const Icon(Icons.swap_horiz),
                          onPressed: source == null || url == null
                              ? null
                              : () async {
                                  await _switchSourceLibrary(
                                    source: source,
                                    library: widget.library,
                                    url: url,
                                  );
                                  if (mounted) setState(() {});
                                },
                        )
                : IconButton(
                    tooltip: "Add".tl,
                    icon: const Icon(Icons.add),
                    onPressed: url == null
                        ? null
                        : () async {
                            await _installSourceFromLibrary(
                              url,
                              widget.library.id,
                            );
                            if (mounted) setState(() {});
                          },
                  ),
          );
        },
      ),
    );
  }
}

void _validatePages() {
  List explorePages = appdata.settings['explore_pages'];
  List categoryPages = appdata.settings['categories'];
  List networkFavorites = appdata.settings['favorites'];

  var totalExplorePages = ComicSource.all()
      .map((e) => e.explorePages.map((e) => e.title))
      .expand((element) => element)
      .toList();
  var totalCategoryPages = ComicSource.all()
      .map((e) => e.categoryData?.key)
      .where((element) => element != null)
      .map((e) => e!)
      .toList();
  var totalNetworkFavorites = ComicSource.all()
      .map((e) => e.favoriteData?.key)
      .where((element) => element != null)
      .map((e) => e!)
      .toList();

  for (var page in List.from(explorePages)) {
    if (!totalExplorePages.contains(page)) {
      explorePages.remove(page);
    }
  }
  for (var page in List.from(categoryPages)) {
    if (!totalCategoryPages.contains(page)) {
      categoryPages.remove(page);
    }
  }
  for (var page in List.from(networkFavorites)) {
    if (!totalNetworkFavorites.contains(page)) {
      networkFavorites.remove(page);
    }
  }

  appdata.settings['explore_pages'] = explorePages.toSet().toList();
  appdata.settings['categories'] = categoryPages.toSet().toList();
  appdata.settings['favorites'] = networkFavorites.toSet().toList();

  appdata.saveData();
}

void _addAllPagesWithComicSource(ComicSource source) {
  var explorePages = appdata.settings['explore_pages'];
  var categoryPages = appdata.settings['categories'];
  var networkFavorites = appdata.settings['favorites'];
  var searchPages = appdata.settings['searchSources'];

  if (source.explorePages.isNotEmpty) {
    for (var page in source.explorePages) {
      if (!explorePages.contains(page.title)) {
        explorePages.add(page.title);
      }
    }
  }
  if (source.categoryData != null &&
      !categoryPages.contains(source.categoryData!.key)) {
    categoryPages.add(source.categoryData!.key);
  }
  if (source.favoriteData != null &&
      !networkFavorites.contains(source.favoriteData!.key)) {
    networkFavorites.add(source.favoriteData!.key);
  }
  if (source.searchPageData != null && !searchPages.contains(source.key)) {
    searchPages.add(source.key);
  }

  appdata.settings['explore_pages'] = explorePages.toSet().toList();
  appdata.settings['categories'] = categoryPages.toSet().toList();
  appdata.settings['favorites'] = networkFavorites.toSet().toList();
  appdata.settings['searchSources'] = searchPages.toSet().toList();

  appdata.saveData();
}
