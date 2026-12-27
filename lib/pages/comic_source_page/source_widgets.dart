part of '../comic_source_page.dart';

class _CheckUpdatesButton extends StatelessWidget {
  const _CheckUpdatesButton();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BackgroundTasks.instance,
      builder: (context, _) {
        final running =
            BackgroundTasks.instance.latest('source-check')?.isRunning == true;
        return FilledButton.tonalIcon(
          icon: const Icon(Icons.update),
          label: Text(running ? "Checking".tl : "Check updates".tl),
          onPressed: () {
            final future = ComicSourcePage.checkComicSourceUpdate();
            unawaited(
              future.catchError((Object error, StackTrace stack) {
                Log.error('ComicSource', error, stack);
                return -1;
              }),
            );
            unawaited(
              showBackgroundTask(
                context,
                BackgroundTasks.instance.latest('source-check')!,
              ),
            );
          },
        );
      },
    );
  }
}

class _CallbackSetting extends StatefulWidget {
  const _CallbackSetting({required this.setting, required this.sourceKey});

  final MapEntry<String, Map<String, dynamic>> setting;

  final String sourceKey;

  @override
  State<_CallbackSetting> createState() => _CallbackSettingState();
}

class _CallbackSettingState extends State<_CallbackSetting> {
  String get key => widget.setting.key;

  String get buttonText => widget.setting.value['buttonText'] ?? "Click";

  String get title => widget.setting.value['title'] ?? key;

  bool isLoading = false;

  Future<void> onClick() async {
    var func = widget.setting.value['callback'];
    var result = func([]);
    if (result is Future) {
      setState(() {
        isLoading = true;
      });
      try {
        await result;
      } finally {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title.ts(widget.sourceKey)),
      trailing: Button.normal(
        onPressed: onClick,
        isLoading: isLoading,
        child: Text(buttonText.ts(widget.sourceKey)),
      ).fixHeight(32),
    );
  }
}
