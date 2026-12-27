part of '../home_page.dart';

class _ReadLater extends StatefulWidget {
  const _ReadLater();
  @override
  State<_ReadLater> createState() => _ReadLaterState();
}

class _ReadLaterState extends State<_ReadLater> {
  List<ReadLaterComic> comics = ReadLaterManager().getAll();
  @override
  void initState() {
    super.initState();
    ReadLaterManager().addListener(_update);
  }

  @override
  void dispose() {
    ReadLaterManager().removeListener(_update);
    super.dispose();
  }

  void _update() {
    if (mounted) setState(() => comics = ReadLaterManager().getAll());
  }

  @override
  Widget build(BuildContext context) {
    if (comics.isEmpty) return const SliverPadding(padding: EdgeInsets.zero);
    return SliverToBoxAdapter(
      child: Container(
        margin: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: _compactHome(context) ? 3 : 8,
        ),
        decoration: BoxDecoration(
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
            width: .6,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.watch_later_outlined),
              title: Text('Read later'.tl),
              trailing: const Icon(Icons.arrow_right),
              onTap: () => context.to(() => const ReadLaterPage()),
            ),
            SizedBox(
              height: _homeCoverHeight(context) + 4,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: comics.length,
                itemBuilder: (context, index) => SimpleComicTile(
                  coverHeight: _homeCoverHeight(context),
                  comic: comics[index],
                  onTap: () => context.to(
                    () => ComicPage(
                      id: comics[index].id,
                      sourceKey: comics[index].sourceKey,
                      cover: comics[index].cover,
                      title: comics[index].title,
                    ),
                  ),
                ).paddingHorizontal(8).paddingVertical(2),
              ),
            ).paddingHorizontal(8).paddingBottom(8),
          ],
        ),
      ),
    );
  }
}

class _ReadingStatisticsPreview extends StatefulWidget {
  const _ReadingStatisticsPreview();

  @override
  State<_ReadingStatisticsPreview> createState() =>
      _ReadingStatisticsPreviewState();
}

class _ReadingStatisticsPreviewState extends State<_ReadingStatisticsPreview> {
  final manager = ReadingStatisticsManager();

  @override
  void initState() {
    super.initState();
    manager.addListener(_update);
  }

  @override
  void dispose() {
    manager.removeListener(_update);
    super.dispose();
  }

  void _update() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final week = [
      for (var i = 6; i >= 0; i--)
        manager.durationForDay(DateTime(now.year, now.month, now.day - i)),
    ];
    final weekTotal = week.fold(0, (sum, value) => sum + value);
    final maximum = week.fold(0, (max, value) => value > max ? value : max);

    return SliverToBoxAdapter(
      child: Container(
        margin: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: _compactHome(context) ? 3 : 8,
        ),
        decoration: BoxDecoration(
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
            width: .6,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.insights_outlined),
              title: Text('Reading statistics'.tl),
              subtitle: Text(
                manager.isRecordingEnabled
                    ? '${'Last 7 days'.tl}: ${formatReadingDuration(weekTotal)}'
                    : 'Reading statistics paused'.tl,
              ),
              trailing: const Icon(Icons.arrow_right),
              onTap: () => context.to(() => const ReadingStatisticsPage()),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: _PreviewMetric(
                      label: 'Today'.tl,
                      value: formatReadingDuration(week.last),
                    ),
                  ),
                  Expanded(
                    child: _PreviewMetric(
                      label: 'Last 7 days'.tl,
                      value: formatReadingDuration(weekTotal),
                    ),
                  ),
                  Expanded(
                    child: _PreviewMetric(
                      label: 'Total'.tl,
                      value: formatReadingDuration(manager.totalDuration()),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 74,
                    height: 42,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final value in week)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 1,
                              ),
                              child: FractionallySizedBox(
                                heightFactor: maximum == 0
                                    ? .04
                                    : (value / maximum).clamp(.04, 1.0),
                                alignment: Alignment.bottomCenter,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.primary
                                        .withValues(alpha: .72),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewMetric extends StatelessWidget {
  const _PreviewMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: ts.s12),
      const SizedBox(height: 4),
      Text(value, style: ts.s16),
    ],
  );
}
