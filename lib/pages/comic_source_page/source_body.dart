part of '../comic_source_page.dart';

class _Body extends StatefulWidget {
  const _Body();

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  var url = "";

  void updateUI() {
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    ComicSourceManager().addListener(updateUI);
  }

  @override
  void dispose() {
    super.dispose();
    ComicSourceManager().removeListener(updateUI);
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(
          title: Text('Comic Source'.tl),
          style: AppbarStyle.shadow,
          actions: [
            IconButton(
              icon: const Icon(Icons.fact_check_outlined),
              tooltip: 'Check all sources'.tl,
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const _BatchCheckDialog(),
              ),
            ),
            Tooltip(
              message: 'Reorder'.tl,
              child: IconButton(
                icon: const Icon(Icons.reorder),
                onPressed: () => _showReorderDialog(context),
              ),
            ),
            Tooltip(
              message: 'Sort by name'.tl,
              child: IconButton(
                icon: const Icon(Icons.sort_by_alpha),
                onPressed: () => ComicSourceManager().sortByName(),
              ),
            ),
          ],
        ),
        buildCard(context),
        for (var source in ComicSource.all())
          _SliverComicSource(
            key: ValueKey(source.key),
            source: source,
            edit: edit,
            update: update,
            delete: delete,
          ),
        SliverPadding(padding: EdgeInsets.only(bottom: context.padding.bottom)),
      ],
    );
  }

  void _showReorderDialog(BuildContext context) {
    var keys = ComicSourceManager().all().map((source) => source.key).toList();
    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('Reorder comic sources'.tl),
          content: SizedBox(
            width: 420,
            height: 420,
            child: ReorderableListView.builder(
              itemCount: keys.length,
              onReorder: (oldIndex, newIndex) {
                if (newIndex > oldIndex) newIndex--;
                setState(() {
                  final key = keys.removeAt(oldIndex);
                  keys.insert(newIndex, key);
                });
              },
              itemBuilder: (context, index) {
                final source = ComicSource.find(keys[index]);
                return ListTile(
                  key: ValueKey(keys[index]),
                  leading: const Icon(Icons.drag_handle),
                  title: Text(source?.name ?? keys[index]),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              onPressed: () async {
                await ComicSourceManager().setOrder(keys);
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: Text('Confirm'.tl),
            ),
          ],
        ),
      ),
    );
  }

  void delete(ComicSource source) {
    showConfirmDialog(
      context: App.rootContext,
      title: "Delete".tl,
      content: "Delete comic source '@n' ?".tlParams({"n": source.name}),
      btnColor: context.colorScheme.error,
      onConfirm: () {
        var file = File(source.filePath);
        file.delete();
        ComicSourceManager().remove(source.key);
        SourceCheckManager.instance.clear(source.key);
        final selected = appdata.settings['aggregateSources'];
        if (selected is List) {
          appdata.settings['aggregateSources'] = selected
              .where((key) => key != source.key)
              .toList();
        }
        _validatePages();
        App.forceRebuild();
      },
    );
  }

  void edit(ComicSource source) async {
    if (App.isDesktop) {
      try {
        await Process.run("code", [source.filePath], runInShell: true);
        final rootContext = App.rootNavigatorKey.currentContext;
        if (rootContext == null || !rootContext.mounted) return;
        await showDialog(
          context: rootContext,
          builder: (context) => AlertDialog(
            title: const Text("Reload Configs"),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("cancel"),
              ),
              TextButton(
                onPressed: () async {
                  await ComicSourceManager().reload(sync: true);
                  App.forceRebuild();
                },
                child: const Text("continue"),
              ),
            ],
          ),
        );
        return;
      } catch (e) {
        //
      }
    }
    if (!mounted) return;
    context.to(
      () => _EditFilePage(source.filePath, () async {
        await ComicSourceManager().reload(sync: true);
        setState(() {});
      }),
    );
  }

  void update(ComicSource source, [bool showLoading = true]) {
    ComicSourcePage.update(source, showLoading);
  }

  Widget buildCard(BuildContext context) {
    return SliverToBoxAdapter(
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text("Add comic source".tl),
              leading: const Icon(Icons.dashboard_customize),
            ),
            TextField(
              decoration: InputDecoration(
                hintText: "URL",
                border: const UnderlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                suffix: IconButton(
                  onPressed: () => handleAddSource(url),
                  icon: const Icon(Icons.check),
                ),
              ),
              onChanged: (value) {
                url = value;
              },
              onSubmitted: handleAddSource,
            ).paddingHorizontal(16).paddingBottom(8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.library_books_outlined),
                  label: Text("Source libraries".tl),
                  onPressed: () =>
                      context.to(() => const SourceLibrariesPage()),
                ),
                FilledButton.tonalIcon(
                  icon: Icon(Icons.file_open_outlined),
                  label: Text("Use a config file".tl),
                  onPressed: _selectFile,
                ),
                FilledButton.tonalIcon(
                  icon: Icon(Icons.help_outline),
                  label: Text("Help".tl),
                  onPressed: help,
                ),
                const _CheckUpdatesButton(),
                if (ComicSourceManager().availableUpdates.isNotEmpty)
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.system_update_alt),
                    label: Text("Update all".tl),
                    onPressed: showSourceUpdateDialog,
                  ),
                ListenableBuilder(
                  listenable: Listenable.merge([
                    appdata.settings,
                    ComicSourceManager(),
                  ]),
                  builder: (context, _) =>
                      ComicSource.all().any(
                        (source) =>
                            ComicSourceLibraryManager.isUnbound(source.key),
                      )
                      ? FilledButton.tonalIcon(
                          icon: const Icon(Icons.link),
                          label: Text('Manual binding'.tl),
                          onPressed: () =>
                              context.to(() => const SourceBindingPage()),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ).paddingHorizontal(12).paddingVertical(8),
            const TaskStatusText(taskKey: 'source-check').paddingHorizontal(16),
            const TaskStatusText(
              taskKey: 'source-update-all',
            ).paddingHorizontal(16),
            ListenableBuilder(
              listenable: appdata.settings,
              builder: (context, _) => SwitchListTile(
                title: Text("Automatically update comic sources".tl),
                subtitle: Text(
                  "Only update sources from their bound libraries".tl,
                ),
                value: appdata.settings['autoUpdateComicSources'] == true,
                onChanged: (value) {
                  appdata.settings['autoUpdateComicSources'] = value;
                  unawaited(appdata.saveData());
                  if (value) unawaited(ComicSourcePage.runStartupUpdates());
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _selectFile() async {
    final file = await selectFile(ext: ["js"]);
    if (file == null) return;
    try {
      var fileName = file.name;
      var bytes = await file.readAsBytes();
      var content = utf8.decode(bytes);
      await addSource(content, fileName);
    } catch (e, s) {
      showRootMessage(message: formatUserError(e));
      Log.error("Add comic source", "$e\n$s");
    }
  }

  void help() {
    launchUrlString(
      "https://github.com/venera-app/venera/blob/master/doc/comic_source.md",
    );
  }

  Future<void> handleAddSource(String url, {String? originLibraryId}) async {
    if (url.isEmpty) {
      return;
    }
    var splits = url.split("/");
    splits.removeWhere((element) => element == "");
    var fileName = splits.last;
    bool cancel = false;
    var controller = showLoadingDialog(
      App.rootContext,
      onCancel: () => cancel = true,
      barrierDismissible: false,
      allowBackground: true,
      message: "Add comic source".tl,
    );
    try {
      var res = await AppDio().get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: {"cache-time": "no"},
        ),
      );
      if (cancel) return;
      await addSource(res.data!, fileName, originLibraryId: originLibraryId);
    } catch (e, s) {
      if (cancel) return;
      controller.fail(e);
      showRootMessage(message: formatUserError(e));
      Log.error("Add comic source", "$e\n$s");
    } finally {
      controller.close();
    }
  }

  Future<void> addSource(
    String js,
    String fileName, {
    String? originLibraryId,
  }) async {
    var comicSource = await ComicSourceParser().createAndParse(js, fileName);
    ComicSourceManager().add(
      comicSource,
      originLibraryId: originLibraryId,
      sourceFileName: fileName,
    );
    _addAllPagesWithComicSource(comicSource);
    unawaited(SourceCheckManager.instance.check(comicSource));
    await appdata.saveData();
    App.forceRebuild();
  }
}

Future<void> _installSourceFromLibrary(String url, String libraryId) async {
  final controller = showLoadingDialog(
    App.rootContext,
    barrierDismissible: false,
    allowBackground: true,
    message: "Add comic source".tl,
  );
  try {
    final response = await AppDio().get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {"cache-time": "no"},
      ),
    );
    if (response.statusCode == null ||
        response.statusCode! < 200 ||
        response.statusCode! >= 300 ||
        response.data == null) {
      throw Exception(
        'Source download failed with status ${response.statusCode}',
      );
    }
    final fileName = Uri.parse(url).pathSegments.last;
    final source = await ComicSourceParser().createAndParse(
      response.data!,
      fileName,
    );
    ComicSourceManager().add(
      source,
      originLibraryId: libraryId,
      sourceFileName: fileName,
    );
    _addAllPagesWithComicSource(source);
    unawaited(SourceCheckManager.instance.check(source));
    await appdata.saveData();
    App.forceRebuild();
  } catch (e, s) {
    controller.fail(e);
    Log.error("Install comic source", "$e\n$s");
    showRootMessage(message: formatUserError(e));
  } finally {
    controller.close();
  }
}

Future<void> _switchSourceLibrary({
  required ComicSource source,
  required ComicSourceLibrary library,
  required String url,
}) async {
  final confirmed = await showDialog<bool>(
    context: App.rootContext,
    builder: (context) => AlertDialog(
      title: Text("Switch source library".tl),
      content: Text(
        "Switch '@source' to the version provided by '@library'?".tlParams({
          "source": source.name,
          "library": library.name,
        }),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text("Cancel".tl),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text("Confirm".tl),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  final manager = ComicSourceManager();
  if (!await ComicSourcePage.update(source, true, url, () {
    final current = ComicSourceLibraryManager.find(library.id);
    return current != null && current.url == library.url;
  })) {
    return;
  }

  final provenance = manager.provenanceFor(source.key) ?? SourceProvenance();
  if (!provenance.libraryIds.contains(library.id)) {
    provenance.libraryIds.add(library.id);
  }
  provenance.originId = library.id;
  provenance.updateLibraryId = library.id;
  provenance.sourceFileName = Uri.parse(url).pathSegments.last;
  manager.updateProvenance(source.key, provenance);
  showRootMessage(message: "Source library switched".tl);
}
