part of 'reader.dart';

extension _ReaderContext on BuildContext {
  _ReaderState get reader => findAncestorStateOfType<_ReaderState>()!;

  _ReaderScaffoldState get readerScaffold =>
      findAncestorStateOfType<_ReaderScaffoldState>()!;
}

class Reader extends StatefulWidget {
  const Reader({
    super.key,
    required this.type,
    required this.cid,
    required this.name,
    required this.chapters,
    required this.history,
    this.initialPage,
    this.initialChapter,
    this.initialChapterGroup,
    required this.author,
    required this.tags,
  });

  final ComicType type;

  final String author;

  final List<String> tags;

  final String cid;

  final String name;

  final ComicChapters? chapters;

  /// Starts from 1, invalid values equal to 1
  final int? initialPage;

  /// Starts from 1, invalid values equal to 1
  final int? initialChapter;

  /// Starts from 1, invalid values equal to 1
  final int? initialChapterGroup;

  final History history;

  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader>
    with
        _ReaderLocation,
        _ReaderWindow,
        _VolumeListener,
        _ImagePerPageHandler,
        WidgetsBindingObserver {
  @override
  void update() {
    if (mounted) setState(() {});
  }

  bool get waterfallEnabled =>
      mode == ReaderMode.continuousTopToBottom &&
      appdata.settings.getReaderSetting(
            cid,
            type.sourceKey,
            'readerWaterfall',
          ) ==
          true;

  /// Map input to reading order before resolving page and chapter boundaries.
  @override
  bool turnPage({required bool forward}) {
    if (isLoading) return false;
    final controller = _imageViewController;
    if (controller is _WaterfallModeState) {
      return controller.scrollWithinPage(forward: forward);
    }
    if (controller is _ContinuousModeState) {
      // Several short images can remain visible at the end. The first visible
      // image number alone does not identify the actual chapter boundary.
      if (forward && controller.isAtChapterEnd) {
        return !isLastChapterOfGroup && toNextChapter();
      }
      if (!forward && controller.isAtChapterStart) {
        return !isFirstChapterOfGroup && toPrevChapter(toLastPage: true);
      }
      // Step through long images by viewport, regardless of their page number.
      return controller.scrollWithinPage(forward: forward);
    }
    if (forward) {
      return toNextPage() || (!isLastChapterOfGroup && toNextChapter());
    }
    return toPrevPage() ||
        (!isFirstChapterOfGroup && toPrevChapter(toLastPage: true));
  }

  /// The maximum page number for images only (excluding chapter comments page).
  /// This is used for display purposes and history recording.
  @override
  int get maxPage {
    return imageLayout.pageCount;
  }

  bool get canShiftImages =>
      !isLoading &&
      !isPageAnimating &&
      !isOnChapterCommentsPage &&
      imagesPerPage > 1 &&
      images?.isNotEmpty == true;

  Future<void> reloadVisibleImages() async {
    // PhotoView renders single images directly, outside ComicImage's registry.
    final controller = _imageViewController;
    if (controller is _GalleryModeState &&
        !isOnChapterCommentsPage &&
        !isLoading) {
      final (start, end) = imageLayout.range(page);
      if (end - start == 1 && (imagesPerPage == 1 || !twoPageSpread)) {
        final original = ReaderImageProvider(
          images![start],
          type.comicSource?.key,
          cid,
          eid,
          start + 1 + chapterPages.offset,
        );
        try {
          if (!original.imageKey.startsWith('file://')) {
            await ImageDownloader.invalidateComicImage(
              original.imageKey,
              original.sourceKey,
              cid,
              eid,
            );
          }
          await original.evict();
          if (mounted && identical(controller, _imageViewController)) {
            setState(() => _galleryReload++);
          }
        } catch (error, stack) {
          Log.error('Reload Image', error, stack);
          if (mounted) context.showMessage(message: formatUserError(error));
        }
        return;
      }
    }
    final states = switch (_imageViewController) {
      _GalleryModeState controller => controller.imageStates,
      _ContinuousModeState controller => controller.imageStates,
      _ => <State<ComicImage>>{},
    };
    final box = context.findRenderObject() as RenderBox;
    final viewport = box.localToGlobal(Offset.zero) & box.size;
    for (final state in states.toList()) {
      if (!state.mounted) continue;
      final imageBox = state.context.findRenderObject() as RenderBox;
      if (!viewport.overlaps(
        imageBox.localToGlobal(Offset.zero) & imageBox.size,
      )) {
        continue;
      }
      try {
        await (state as _ComicImageState).reload();
      } catch (error, stack) {
        Log.error('Reload Image', error, stack);
        if (mounted) context.showMessage(message: formatUserError(error));
      }
    }
  }

  void shiftImage(int delta) {
    if (!canShiftImages) return;
    final start = imageLayout.range(page).$1;
    final target = (start + delta).clamp(0, images!.length - 1);
    if (target == start) return;
    final previousOffset = imageGroupingOffset;
    if (start == 0 && delta > 0 && imageLayout.firstPageCount < imagesPerPage) {
      imageGroupingOffset++;
      page = 1;
      update();
      return;
    }
    imageGroupingOffset = imageLayout.offsetForStart(target);
    if (target == 0 && imageLayout.singleCover) {
      imageGroupingOffset = previousOffset + 1;
    }
    if (twoPageSpread) imageGroupingAnchor = target;
    if (previousOffset == imageGroupingOffset && !twoPageSpread) {
      toPage(imageLayout.pageForImage(target + 1), animate: false);
      return;
    }
    page = imageLayout.pageForImage(target + 1);
    update();
  }

  /// Total pages including chapter comments page (used for internal page control).
  @override
  int get totalPages {
    var pages = maxPage;
    if (_shouldShowChapterCommentsAtEnd) pages++;
    return pages;
  }

  /// Whether the current page is the chapter comments page.
  @override
  bool get isOnChapterCommentsPage {
    return _shouldShowChapterCommentsAtEnd && _page > maxPage;
  }

  bool get _shouldShowChapterCommentsAtEnd {
    if (mode != ReaderMode.galleryLeftToRight &&
        mode != ReaderMode.galleryRightToLeft) {
      return false;
    }
    if (widget.chapters == null) return false;
    var source = ComicSource.find(type.sourceKey);
    if (source?.chapterCommentsLoader == null) return false;
    return appdata.settings.getReaderSetting(
              cid,
              type.sourceKey,
              'showChapterComments',
            ) ==
            true &&
        appdata.settings.getReaderSetting(
              cid,
              type.sourceKey,
              'showChapterCommentsAtEnd',
            ) ==
            true;
  }

  @override
  ComicType get type => widget.type;

  @override
  String get cid => widget.cid;

  String get eid => widget.chapters?.ids.elementAtOrNull(chapter - 1) ?? '0';

  @override
  List<String>? images;

  ChapterPages chapterPages = const ChapterPages([], [], 0);
  ChapterTrim get trim =>
      ChapterTrim.read(appdata.settings['comicPageSkips'], type.sourceKey, cid);
  void showPages(ChapterPages pages) {
    chapterPages = pages;
    images = pages.visible;
    prepareSpreadLayout();
  }

  int _galleryReload = 0;
  void refreshTrim() {
    if (isLoading || images?.isNotEmpty != true) return;
    _initialSpreadImage =
        imageLayout.range(page.clamp(1, maxPage)).$1 + 1 + chapterPages.offset;
    _chapterSession++;

    update();
  }

  final spreadImageSizes = <int, Size>{};
  final _spreadOverrides = <int, String>{};

  @override
  int spreadLayoutRevision = 0;

  int? _initialSpreadImage;

  String get _spreadSettingsKey => jsonEncode([type.sourceKey, cid, eid]);

  @override
  Set<int> get standaloneSpreadImages {
    final result = <int>{
      for (final entry in spreadImageSizes.entries)
        if (isWideReaderImage(entry.value)) entry.key,
    };
    for (final entry in _spreadOverrides.entries) {
      if (entry.value == 'spread') result.add(entry.key);
      if (entry.value == 'page') result.remove(entry.key);
    }
    return result;
  }

  @override
  Set<int> get joinedSpreadPairs => {
    for (final entry in _spreadOverrides.entries)
      if (entry.value == 'pair') entry.key,
  };

  /// Called once for a freshly loaded chapter, before constructing its gallery.
  void prepareSpreadLayout() {
    spreadImageSizes.clear();
    _spreadOverrides.clear();
    final saved = appdata.settings['readerSpreadOverrides'];
    final chapterSettings = saved is Map ? saved[_spreadSettingsKey] : null;
    if (chapterSettings is Map) {
      for (final entry in chapterSettings.entries) {
        final index =
            (int.tryParse(entry.key.toString()) ?? -1) - chapterPages.offset;
        final kind = entry.value;
        if (index >= 0 &&
            index < images!.length &&
            (kind == 'pair' || kind == 'spread' || kind == 'page')) {
          _spreadOverrides[index] = kind as String;
        }
      }
    }
    spreadLayoutRevision++;
    _page = imageLayout.pageForImage(
      chapterPages.toVisible(_initialSpreadImage ?? 1),
    );
    _initialSpreadImage = null;
  }

  /// Decoding supplies dimensions without downloading the image a second time.
  /// Preserve the source image, including when the comments screen is open.
  bool applySpreadImageSizes(Map<int, Size> sizes) {
    final oldStandalone = standaloneSpreadImages;
    final wasComments = isOnChapterCommentsPage;
    final image = imageLayout.range(page).$1 + 1;
    spreadImageSizes.addAll(sizes);
    if (setEquals(oldStandalone, standaloneSpreadImages)) return false;
    spreadLayoutRevision++;
    _page = wasComments ? maxPage + 1 : imageLayout.pageForImage(image);
    // Invalidate an animation whose screen numbers belonged to the old layout.
    _navigationId++;
    _animationCount = 0;
    _pendingPage = null;
    update();
    return true;
  }

  /// Overrides are per comic/chapter, independent of reader setting scopes.
  void setSpreadOverride(String? kind, {int? imageIndex}) {
    if (!twoPageSpread || !canShiftImages) return;
    final (start, end) = imageLayout.range(page);
    if (kind == 'pair' && end - start != 2) return;
    final target = imageIndex ?? start;
    if (target < start || target >= end) return;
    if (kind != null && kind != 'pair' && kind != 'page' && kind != 'spread') {
      return;
    }
    if (kind == null) {
      // A forced single-page override may now be the second image of a pair.
      for (var index = start; index < end; index++) {
        _spreadOverrides.remove(index);
      }
    } else {
      _spreadOverrides.remove(target);
      if (_spreadOverrides[target - 1] == 'pair') {
        _spreadOverrides.remove(target - 1);
      }
    }
    if (kind == 'pair') {
      if (_spreadOverrides[start - 1] == 'pair') {
        _spreadOverrides.remove(start - 1);
      }
      _spreadOverrides.remove(start + 1);
    }
    if (kind != null) _spreadOverrides[kind == 'pair' ? start : target] = kind;
    final saved = appdata.settings['readerSpreadOverrides'];
    final all = saved is Map
        ? Map<String, dynamic>.from(saved)
        : <String, dynamic>{};
    if (_spreadOverrides.isEmpty) {
      all.remove(_spreadSettingsKey);
    } else {
      all[_spreadSettingsKey] = {
        for (final entry in _spreadOverrides.entries)
          (entry.key + chapterPages.offset).toString(): entry.value,
      };
    }
    appdata.settings['readerSpreadOverrides'] = all;
    unawaited(appdata.saveData());
    spreadLayoutRevision++;
    _page = imageLayout.pageForImage(start + 1);
    updateHistory();
    update();
  }

  @override
  late ReaderMode mode;

  @override
  bool get isPortrait =>
      MediaQuery.of(context).orientation == Orientation.portrait;

  History? history;

  @override
  bool isLoading = false;

  bool _showWhiteRefreshOverlay = false;
  Timer? _whiteRefreshOverlayTimer;
  bool _whiteRefreshOverlayReady = false;
  DateTime? _readingSessionStarted;
  bool _markedComplete = false;

  var focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readingSessionStarted = ReadingStatisticsManager().isRecordingEnabled
        ? DateTime.now()
        : null;
    mode = ReaderMode.fromKey(
      appdata.settings.getReaderSetting(cid, type.sourceKey, 'readerMode'),
    );
    page = widget.initialPage ?? 1;
    if (page < 1) {
      page = 1;
    }
    chapter = widget.initialChapter ?? 1;
    if (chapter < 1) {
      chapter = 1;
    }
    if (widget.initialChapterGroup != null) {
      for (int i = 0; i < (widget.initialChapterGroup! - 1); i++) {
        chapter += widget.chapters!.getGroupByIndex(i).length;
      }
    }
    if (widget.initialPage != null) {
      page = widget.initialPage!;
      if (page < 1) {
        page = 1;
      }
    }
    history = widget.history;
    _initialSpreadImage = widget.initialPage ?? 1;
    if (!appdata.settings.getReaderSetting(
      cid,
      type.sourceKey,
      'showSystemStatusBar',
    )) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
    }
    if (appdata.settings.getReaderSetting(
      cid,
      type.sourceKey,
      'enableTurnPageByVolumeKey',
    )) {
      handleVolumeEvent();
    }
    setImageCacheSize();
    Future.delayed(const Duration(milliseconds: 200), () {
      LocalFavoritesManager().onRead(cid, type);
    });
  }

  bool _isInitialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isInitialized) {
      initImagesPerPage(widget.initialPage ?? 1);
      _isInitialized = true;
    } else {
      // For orientation changed
      _checkImagesPerPageChange();
    }
    initReaderWindow();
    if (!_whiteRefreshOverlayReady) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _whiteRefreshOverlayReady = true;
      });
    }
  }

  void setImageCacheSize() async {
    var availableRAM = await MemoryInfo.getFreePhysicalMemorySize();
    if (availableRAM == null) return;
    int maxImageCacheSize;
    if (availableRAM < 1 << 30) {
      maxImageCacheSize = 100 << 20;
    } else if (availableRAM < 2 << 30) {
      maxImageCacheSize = 200 << 20;
    } else if (availableRAM < 4 << 30) {
      maxImageCacheSize = 300 << 20;
    } else {
      maxImageCacheSize = 500 << 20;
    }
    Log.info(
      "Reader",
      "Detect available RAM: $availableRAM, set image cache size to $maxImageCacheSize",
    );
    PaintingBinding.instance.imageCache.maximumSizeBytes = maxImageCacheSize;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _commitReadingSession();
    if (isFullscreen) {
      fullscreen();
    }
    autoPageTurningTimer?.cancel();
    _whiteRefreshOverlayTimer?.cancel();
    focusNode.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    stopVolumeEvent();
    Future.microtask(() {
      DataSync().onDataChanged();
    });
    PaintingBinding.instance.imageCache.maximumSizeBytes = 100 << 20;
    disposeReaderWindow();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _commitReadingSession();
    } else if (state == AppLifecycleState.resumed &&
        _readingSessionStarted == null &&
        ReadingStatisticsManager().isRecordingEnabled) {
      _readingSessionStarted = DateTime.now();
    }
  }

  void _commitReadingSession() {
    final started = _readingSessionStarted;
    _readingSessionStarted = null;
    if (started == null || images == null || images!.isEmpty) return;
    ReadingStatisticsManager().recordSession(
      comic: widget.history,
      startedAt: started,
      endedAt: DateTime.now(),
    );
  }

  void _markReadLaterComplete() {
    if (_markedComplete ||
        appdata.settings.getReaderSetting(
              cid,
              type.sourceKey,
              'removeReadLaterOnComplete',
            ) !=
            true ||
        isOnChapterCommentsPage ||
        images == null ||
        images!.isEmpty ||
        page < maxPage ||
        chapter != chapterSequence.lastChapter(widget.chapters)) {
      return;
    }
    _markedComplete = true;
    ReadLaterManager().remove(cid, type);
  }

  @override
  Widget build(BuildContext context) {
    _checkImagesPerPageChange();
    return KeyboardListener(
      focusNode: focusNode,
      autofocus: true,
      onKeyEvent: onKeyEvent,
      child: Overlay.wrap(
        child: Stack(
          children: [
            _ReaderScaffold(
              child: _ReaderGestureDetector(
                child: _ReaderImages(
                  key: Key(
                    waterfallEnabled
                        ? 'waterfall-$_chapterSession'
                        : '$chapter-$_chapterSession',
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _showWhiteRefreshOverlay ? 1 : 0,
                  duration: const Duration(milliseconds: 40),
                  curve: Curves.linear,
                  child: const ColoredBox(color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void onKeyEvent(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.f12 && event is KeyUpEvent) {
      fullscreen();
    }
    _imageViewController?.handleKeyEvent(event);
  }

  @override
  int get maxChapter => widget.chapters?.length ?? 1;

  @override
  void onPageChanged() {
    flashWhiteScreenOnPageTurn();
    updateHistory();
    _markReadLaterComplete();
  }

  void flashWhiteScreenOnPageTurn() {
    if (!_whiteRefreshOverlayReady) {
      return;
    }
    if (mode.isContinuous) {
      return;
    }
    if (appdata.settings.getReaderSetting(
          cid,
          type.sourceKey,
          'flashWhiteScreenOnPageTurn',
        ) !=
        true) {
      return;
    }
    _whiteRefreshOverlayTimer?.cancel();
    if (!_showWhiteRefreshOverlay) {
      setState(() {
        _showWhiteRefreshOverlay = true;
      });
    }
    _whiteRefreshOverlayTimer = Timer(const Duration(milliseconds: 90), () {
      if (!mounted) {
        return;
      }
      setState(() {
        _showWhiteRefreshOverlay = false;
      });
    });
  }

  /// Prevent multiple history updates in a short time.
  /// `HistoryManager().addHistoryAsync` is a high-cost operation because it creates a new isolate.
  Timer? _updateHistoryTimer;

  void updateHistory() {
    if (history != null) {
      // page >= maxPage handles both last image page and chapter comments page
      if (page >= maxPage) {
        /// Record the last image of chapter
        history!.page = chapterPages.original.length;
      } else {
        /// Record the first image of the page
        history!.page = imageLayout.range(page).$1 + 1 + chapterPages.offset;
      }
      history!.maxPage = chapterPages.original.length;
      if (widget.chapters?.isGrouped ?? false) {
        int g = 0;
        int c = chapter;
        while (c > widget.chapters!.getGroupByIndex(g).length) {
          c -= widget.chapters!.getGroupByIndex(g).length;
          g++;
        }
        history!.readEpisode.add('${g + 1}-$c');
        history!.ep = c;
        history!.group = g + 1;
      } else {
        history!.readEpisode.add(chapter.toString());
        history!.ep = chapter;
      }
      history!.time = DateTime.now();
      _updateHistoryTimer?.cancel();
      _updateHistoryTimer = Timer(const Duration(seconds: 1), () {
        HistoryManager().addHistoryAsync(history!);
        _updateHistoryTimer = null;
      });
    }
  }

  ChapterOrder get chapterOrder => ChapterOrder.forComic(cid, type.sourceKey);

  ChapterNavigation? _chapterNavigation;
  int? _chapterNavigationIndex;

  ChapterReadingOrder get chapterReadingOrder =>
      ChapterReadingOrder.forComic(cid, type.sourceKey);

  String get _chapterGroupKey {
    final chapters = widget.chapters;
    final first = chapters == null
        ? 1
        : ChapterNavigation.groupRange(chapters, chapter).$1;
    return '$cid@${type.sourceKey}@$first';
  }

  ChapterSequence get chapterSequence {
    final order = chapterReadingOrder;
    final learned = appdata.settings['detectedChapterReadingOrder'];
    return ChapterSequence(
      descending:
          order == ChapterReadingOrder.reverse ||
          order == ChapterReadingOrder.automatic &&
              learned is Map &&
              learned[_chapterGroupKey] == true,
    );
  }

  void resolveChapterNavigation() {
    _chapterNavigationIndex = chapter;
    _chapterNavigation = ChapterNavigation.fromCache(widget.chapters, chapter);
    final descending = _chapterNavigation?.descendingFrom(chapter);
    if (descending == null) return;
    final saved = appdata.settings['detectedChapterReadingOrder'];
    if (saved is Map && saved[_chapterGroupKey] == descending) return;
    appdata.settings['detectedChapterReadingOrder'] = <String, dynamic>{
      if (saved is Map) ...Map<String, dynamic>.from(saved),
      _chapterGroupKey: descending,
    };
    appdata.saveData();
  }

  int? adjacentChapter({required bool forward}) {
    if (chapterReadingOrder == ChapterReadingOrder.automatic &&
        _chapterNavigationIndex == chapter &&
        _chapterNavigation != null) {
      return forward ? _chapterNavigation!.next : _chapterNavigation!.previous;
    }
    return chapterSequence.adjacent(widget.chapters, chapter, forward: forward);
  }

  bool get isFirstChapterOfGroup => adjacentChapter(forward: false) == null;
  bool get isLastChapterOfGroup => adjacentChapter(forward: true) == null;

  @override
  bool toNextChapter() {
    final target = adjacentChapter(forward: true);
    return target != null && toChapter(target);
  }

  @override
  bool toPrevChapter({bool toLastPage = false}) {
    final target = adjacentChapter(forward: false);
    return target != null && toChapter(target, toLastPage: toLastPage);
  }

  /// Get the size of the reader.
  /// The size is not always the same as the size of the screen.
  Size get size {
    var renderBox = context.findRenderObject() as RenderBox;
    return renderBox.size;
  }
}
