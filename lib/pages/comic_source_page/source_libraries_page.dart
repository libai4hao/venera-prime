part of '../comic_source_page.dart';

class SourceLibrariesPage extends StatefulWidget {
  const SourceLibrariesPage({super.key});

  @override
  State<SourceLibrariesPage> createState() => _SourceLibrariesPageState();
}

class _SourceLibrariesPageState extends State<SourceLibrariesPage> {
  List<ComicSourceLibrary> get libraries => ComicSourceLibraryManager.all();

  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_changed);
    super.dispose();
  }

  void _addLibrary() {
    _editLibrary();
  }

  void _editLibrary([ComicSourceLibrary? library]) {
    var name = library?.name ?? '';
    var url = library?.url ?? '';
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(library == null ? "Add library".tl : "Edit library".tl),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              decoration: InputDecoration(labelText: "Library name".tl),
              initialValue: name,
              onChanged: (value) => name = value,
            ),
            TextFormField(
              decoration: const InputDecoration(
                labelText: "URL",
                hintText: "index.json",
              ),
              initialValue: url,
              onChanged: (value) => url = value,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text("Cancel".tl),
          ),
          FilledButton(
            onPressed: () {
              final existing = findLibraryByUrl(libraries, url);
              if (!isHttpSourceUrl(url) ||
                  (library != null &&
                      existing != null &&
                      existing.id != library.id)) {
                context.showMessage(message: "Invalid URL".tl);
                return;
              }
              if (library == null) {
                ComicSourceLibraryManager.add(name, url);
              } else {
                ComicSourceLibraryManager.edit(
                  library.id,
                  name: name,
                  url: url,
                );
              }
              Navigator.pop(dialogContext);
              setState(() {});
            },
            child: Text("Confirm".tl),
          ),
        ],
      ),
    );
  }

  void _removeLibrary(ComicSourceLibrary library) {
    showConfirmDialog(
      context: context,
      title: "Delete library".tl,
      content: "Delete library '@n'? Installed sources are kept.".tlParams({
        "n": library.name,
      }),
      onConfirm: () {
        ComicSourceLibraryManager.remove(library.id);
        setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = libraries;
    return Scaffold(
      appBar: AppBar(
        title: Text("Source libraries".tl),
        actions: [
          const _CheckUpdatesButton(),
          IconButton(
            tooltip: "Add library".tl,
            icon: const Icon(Icons.add),
            onPressed: _addLibrary,
          ),
        ],
      ),
      body: items.isEmpty
          ? Center(child: Text("No source libraries".tl))
          : ReorderableListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              onReorder: (oldIndex, newIndex) {
                if (newIndex > oldIndex) newIndex--;
                ComicSourceLibraryManager.reorder(oldIndex, newIndex);
                setState(() {});
              },
              itemBuilder: (context, index) {
                final library = items[index];
                return ListTile(
                  key: ValueKey(library.id),
                  leading: ReorderableDragStartListener(
                    index: index,
                    child: const Icon(Icons.drag_handle),
                  ),
                  title: Text(library.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(library.url),
                      Text(
                        library.lastChecked == null
                            ? "Never checked".tl
                            : 'Last checked: @time'.tlParams({
                                'time': DateTime.fromMillisecondsSinceEpoch(
                                  library.lastChecked!,
                                ).toLocal().toString().split('.').first,
                              }),
                      ),
                    ],
                  ),
                  onTap: () =>
                      context.to(() => _LibraryCatalogPage(library: library)),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'toggle') {
                        ComicSourceLibraryManager.setEnabled(
                          library.id,
                          !library.enabled,
                        );
                        setState(() {});
                      } else if (value == 'edit') {
                        _editLibrary(library);
                      } else if (value == 'delete') {
                        _removeLibrary(library);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'toggle',
                        child: Text(
                          library.enabled ? "Disable".tl : "Enable".tl,
                        ),
                      ),
                      PopupMenuItem(value: 'edit', child: Text("Edit".tl)),
                      PopupMenuItem(value: 'delete', child: Text("Delete".tl)),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

Future<List<Map<String, dynamic>>> loadSourceLibraryCatalog(
  ComicSourceLibrary library,
) {
  return BackgroundTasks.instance.run<List<Map<String, dynamic>>>(
    'source-catalog:${library.id}',
    library.name,
    (task) async {
      final response = await AppDio().get<String>(
        library.url,
        options: Options(headers: {"cache-time": "no"}),
      );
      if (response.statusCode != 200 || response.data == null) {
        throw StateError(
          'Source catalog request failed: ${response.statusCode}',
        );
      }
      final raw = jsonDecode(response.data!);
      if (raw is! List) throw const FormatException('Invalid source catalog');
      final entries = raw
          .whereType<Map>()
          .map(Map<String, dynamic>.from)
          .toList();
      final current = ComicSourceLibraryManager.find(library.id);
      if (current == null || current.url != library.url) {
        throw StateError('Source library settings changed while checking');
      }
      ComicSourceLibraryManager.markChecked(library.id);
      task.update(message: '@n sources'.tlParams({'n': entries.length}));
      task.resultLabel = "View source catalog".tl;
      task.onOpenResult = () => App.rootContext.to(
        () => _LibraryCatalogPage(library: library, initialEntries: entries),
      );
      return entries;
    },
  );
}
