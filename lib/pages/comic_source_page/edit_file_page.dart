part of '../comic_source_page.dart';

class _EditFilePage extends StatefulWidget {
  const _EditFilePage(this.path, this.onExit);

  final String path;

  final void Function() onExit;

  @override
  State<_EditFilePage> createState() => __EditFilePageState();
}

class __EditFilePageState extends State<_EditFilePage> {
  var current = '';

  @override
  void initState() {
    super.initState();
    current = File(widget.path).readAsStringSync();
  }

  @override
  void dispose() {
    File(widget.path).writeAsStringSync(current);
    widget.onExit();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: Appbar(title: Text("Edit".tl)),
      body: Column(
        children: [
          Container(height: 0.6, color: context.colorScheme.outlineVariant),
          Expanded(
            child: CodeEditor(
              initialValue: current,
              onChanged: (value) => current = value,
            ),
          ),
        ],
      ),
    );
  }
}

void showSourceUpdateDialog([Map<String, String>? checkedUpdates]) {
  final current = ComicSourceManager().availableUpdates;
  final updates = checkedUpdates ?? current;
  final stillCurrent =
      updates.length == current.length &&
      updates.entries.every((entry) => current[entry.key] == entry.value);
  final text = updates.entries
      .map(
        (entry) =>
            '${ComicSource.find(entry.key)?.name ?? entry.key}: ${entry.value}',
      )
      .join('\n');
  showDialog<void>(
    context: App.rootContext,
    builder: (context) => ContentDialog(
      title: "Updates".tl,
      content: Text(
        text.isEmpty ? "No updates".tl : text,
      ).paddingHorizontal(16),
      actions: [
        if (updates.isNotEmpty && stillCurrent)
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              final future = ComicSourcePage.updateAll();
              unawaited(
                future.catchError((Object error, StackTrace stack) {
                  Log.error('ComicSource', error, stack);
                  return SourceUpdateResult(0, 0, [error.toString()], false);
                }),
              );
              unawaited(
                showBackgroundTask(
                  App.rootContext,
                  BackgroundTasks.instance.latest('source-update-all')!,
                ),
              );
            },
            child: Text("Update all".tl),
          ),
      ],
    ),
  );
}
