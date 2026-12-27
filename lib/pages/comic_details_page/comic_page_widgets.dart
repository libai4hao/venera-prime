part of 'comic_page.dart';

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.text,
    required this.onPressed,
    this.activeIcon,
    this.isActive,
    this.isLoading,
    this.iconColor,
  });

  final Widget icon;

  final Widget? activeIcon;

  final bool? isActive;

  final String text;

  final void Function() onPressed;

  final bool? isLoading;

  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: context.colorScheme.outlineVariant,
          width: 0.6,
        ),
      ),
      child: InkWell(
        onTap: () {
          if (!(isLoading ?? false)) {
            onPressed();
          }
        },
        borderRadius: BorderRadius.circular(18),
        child: IconTheme.merge(
          data: IconThemeData(size: 20, color: iconColor),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isLoading ?? false)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              else
                (isActive ?? false) ? (activeIcon ?? icon) : icon,
              const SizedBox(width: 8),
              Text(text),
            ],
          ).paddingHorizontal(16),
        ),
      ),
    );
  }
}

class SelectDownloadChapter extends StatefulWidget {
  const SelectDownloadChapter(
    this.eps,
    this.finishSelect,
    this.downloadedEps, {
    this.queuedEps = const [],
    this.isAppend = false,
    super.key,
  });

  final List<String> eps;
  final void Function(List<int>) finishSelect;
  final List<int> downloadedEps;
  final List<int> queuedEps;
  final bool isAppend;

  @override
  State<SelectDownloadChapter> createState() => _SelectDownloadChapterState();
}

class _SelectDownloadChapterState extends State<SelectDownloadChapter> {
  final selected = <int>{};
  final scroll = ScrollController();
  late final queued = widget.queuedEps.toSet();
  late final downloaded = {...widget.downloadedEps, ...widget.queuedEps};
  Timer? timer;
  double extent = 64;
  double pointer = 0;
  int? anchor;
  int? last;
  Set<int> before = {};

  int indexAt(double y) =>
      ((scroll.offset + y.clamp(0, scroll.position.viewportDimension - 0.01)) /
              extent)
          .floor()
          .clamp(0, widget.eps.length - 1);

  void stopAutoScroll() {
    timer?.cancel();
    timer = null;
  }

  double edgeVelocity(double y) {
    final height = scroll.position.viewportDimension;
    final edge = (height / 4).clamp(0.0, 56.0);
    return y < edge
        ? -9.0
        : y > height - edge
        ? 9.0
        : 0.0;
  }

  void stop() {
    stopAutoScroll();
    anchor = last = null;
    before = {};
  }

  void selectRange() {
    final start = anchor;
    if (start == null || !scroll.hasClients) return;
    final end = indexAt(pointer);
    if (end == last) return;
    last = end;
    setState(() {
      selected
        ..clear()
        ..addAll(before);
      final step = end < start ? -1 : 1;
      for (int i = start; i != end + step; i += step) {
        if (downloaded.contains(i)) continue;
        if (before.contains(start)) {
          selected.remove(i);
        } else {
          selected.add(i);
        }
      }
    });
  }

  void move(double y) {
    if (anchor == null || !scroll.hasClients) return;
    pointer = y;
    selectRange();
    if (edgeVelocity(y) == 0) {
      stopAutoScroll();
      return;
    }
    timer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (anchor == null || !scroll.hasClients) return stop();
      final velocity = edgeVelocity(pointer);
      if (velocity == 0) return stopAutoScroll();
      final next = (scroll.offset + velocity).clamp(
        0.0,
        scroll.position.maxScrollExtent,
      );
      if (next == scroll.offset) return stopAutoScroll();
      scroll.jumpTo(next);
      selectRange();
    });
  }

  @override
  void dispose() {
    stop();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final queuedSubtitleExtra = queued.isEmpty
        ? 0.0
        : textScaler.scale(12) * 1.6;
    extent = 24 + textScaler.scale(16) * 2.8 + queuedSubtitleExtra;
    return Scaffold(
      appBar: Appbar(
        title: Text(
          '${(widget.isAppend ? "Append Download" : "Download").tl} (${selected.length})',
        ),
        actions: [
          IconButton(
            tooltip: 'Clear'.tl,
            icon: const Icon(Icons.deselect),
            onPressed: selected.isEmpty ? null : () => setState(selected.clear),
          ),
        ],
        backgroundColor: context.colorScheme.surfaceContainerLow,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: GestureDetector(
              onLongPressStart: (details) {
                if (widget.eps.isEmpty ||
                    !scroll.hasClients ||
                    details.localPosition.dy + scroll.offset >=
                        extent * widget.eps.length) {
                  return;
                }
                final i = indexAt(details.localPosition.dy);
                if (downloaded.contains(i)) return;
                before = {...selected};
                anchor = i;
                move(details.localPosition.dy);
              },
              onLongPressMoveUpdate: (details) =>
                  move(details.localPosition.dy),
              onLongPressEnd: (_) => stop(),
              onLongPressCancel: stop,
              child: ListView.builder(
                controller: scroll,
                itemExtent: extent,
                padding: EdgeInsets.zero,
                itemCount: widget.eps.length,
                itemBuilder: (context, i) => CheckboxListTile(
                  title: Text(
                    widget.eps[i].displayText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: queued.contains(i) &&
                          !widget.downloadedEps.contains(i)
                      ? Text("Queued".tl, style: ts.s12)
                      : null,
                  value: downloaded.contains(i) || selected.contains(i),
                  onChanged: downloaded.contains(i)
                      ? null
                      : (value) => setState(() {
                          if (value == true) {
                            selected.add(i);
                          } else {
                            selected.remove(i);
                          }
                        }),
                ),
              ),
            ),
          ),
          Container(
            height: 50,
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: context.colorScheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: TextButton(
                    onPressed: () {
                      var res = <int>[];
                      for (int i = 0; i < widget.eps.length; i++) {
                        if (!downloaded.contains(i)) {
                          res.add(i);
                        }
                      }
                      widget.finishSelect(res);
                      context.pop();
                    },
                    child: Text(
                      (widget.isAppend ? "Append All" : "Download All").tl,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: FilledButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () {
                            widget.finishSelect(selected.toList()..sort());
                            context.pop();
                          },
                    child: Text(
                      (widget.isAppend
                              ? "Append Selected"
                              : "Download Selected")
                          .tl,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
              ],
            ),
          ),
          SizedBox(height: MediaQuery.of(context).padding.bottom),
        ],
      ),
    );
  }
}

class _ComicPageLoadingPlaceHolder extends StatelessWidget {
  const _ComicPageLoadingPlaceHolder({
    this.cover,
    this.title,
    required this.sourceKey,
    required this.cid,
    this.heroID,
  });

  final String? cover;

  final String? title;

  final String sourceKey;

  final String cid;

  final int? heroID;

  @override
  Widget build(BuildContext context) {
    Widget buildContainer(
      double? width,
      double? height, {
      Color? color,
      double? radius,
    }) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: color ?? context.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(radius ?? 4),
        ),
      );
    }

    return Shimmer(
      color: context.isDarkMode ? Colors.grey.shade700 : Colors.white,
      child: Column(
        children: [
          Appbar(title: Text(""), backgroundColor: context.colorScheme.surface),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 16),
              buildImage(context),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text((title ?? "").displayText, style: ts.s18)
                    else
                      buildContainer(200, 25),
                    const SizedBox(height: 8),
                    buildContainer(80, 20),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (context.width < changePoint)
            Row(
              children: [
                Expanded(child: buildContainer(null, 36, radius: 18)),
                const SizedBox(width: 16),
                Expanded(child: buildContainer(null, 36, radius: 18)),
              ],
            ).paddingHorizontal(16),
          const Divider(),
          const SizedBox(height: 8),
          Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
            ).fixHeight(24).fixWidth(24),
          ),
        ],
      ),
    );
  }

  Widget buildImage(BuildContext context) {
    Widget child;
    if (cover != null) {
      child = AnimatedImage(
        image: CachedImageProvider(cover!, sourceKey: sourceKey, cid: cid),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
      );
    } else {
      child = const SizedBox();
    }

    return Hero(
      tag: "cover$heroID",
      child: Container(
        decoration: BoxDecoration(
          color: context.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: context.colorScheme.outlineVariant,
              blurRadius: 1,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        height: 144,
        width: 144 * 0.72,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}
