part of 'reader.dart';

class _ReaderScaffold extends StatefulWidget {
  const _ReaderScaffold({required this.child});

  final Widget child;

  @override
  State<_ReaderScaffold> createState() => _ReaderScaffoldState();
}

class _ReaderScaffoldState extends State<_ReaderScaffold> {
  bool _isOpen = false;
  bool _showPageMargin = false;

  bool get compactLandscape {
    final size = MediaQuery.sizeOf(context);
    return size.width >= 520 && size.width > size.height && size.height <= 600;
  }

  double get bottomBarHeight =>
      compactLandscape ? 96 : kBottomBarHeight + (_showPageMargin ? 56 : 0);
  double get topBarHeight => compactLandscape ? 48 : kTopBarHeight;

  static const kTopBarHeight = 56.0;

  static const kBottomBarHeight = 105.0;

  bool get isOpen => _isOpen;

  bool get isReversed =>
      context.reader.mode == ReaderMode.galleryRightToLeft ||
      context.reader.mode == ReaderMode.continuousRightToLeft;

  Color? _nightOverlay(BuildContext context) {
    final mode = appdata.settings.getReaderSetting(
      context.reader.cid,
      context.reader.type.sourceKey,
      'readerNightMode',
    );
    if (mode == null || mode == 'none') return null;
    final intensity =
        (appdata.settings.getReaderSetting(
                  context.reader.cid,
                  context.reader.type.sourceKey,
                  'readerNightModeIntensity',
                )
                as num?)
            ?.toDouble()
            .clamp(0.0, 0.8) ??
        0.25;
    final color = switch (mode) {
      'warm' => Colors.orange,
      'red' => Colors.red,
      _ => Colors.black,
    };
    return color.withValues(alpha: intensity);
  }

  int showFloatingButtonValue = 0;

  var lastValue = 0;

  _ReaderGestureDetectorState? _gestureDetectorState;

  void setFloatingButton(int value) {
    lastValue = showFloatingButtonValue;
    if (value == 0) {
      if (showFloatingButtonValue != 0) {
        showFloatingButtonValue = 0;
        update();
      }
    }
    if (value == 1 && showFloatingButtonValue == 0) {
      showFloatingButtonValue = 1;
      update();
    } else if (value == -1 && showFloatingButtonValue == 0) {
      showFloatingButtonValue = -1;
      update();
    }
  }

  _DragListener? _imageFavoriteDragListener;

  void addDragListener() async {
    if (!mounted) return;
    var readerMode = context.reader.mode;

    // 横向阅读的时候, 如果纵向滑就触发收藏, 纵向阅读的时候, 如果横向滑动就触发收藏
    if (appdata.settings['quickCollectImage'] == 'Swipe') {
      if (_imageFavoriteDragListener == null) {
        double distance = 0;
        _imageFavoriteDragListener = _DragListener(
          onMove: (offset) {
            switch (readerMode) {
              case ReaderMode.continuousTopToBottom:
              case ReaderMode.galleryTopToBottom:
                distance += offset.dx;
              case ReaderMode.continuousLeftToRight:
              case ReaderMode.galleryLeftToRight:
              case ReaderMode.galleryRightToLeft:
              case ReaderMode.continuousRightToLeft:
                distance += offset.dy;
            }
          },
          onEnd: () {
            if (distance.abs() > 150) {
              addImageFavorite();
            }
            distance = 0;
          },
        );
      }
      _gestureDetectorState!.addDragListener(_imageFavoriteDragListener!);
    } else if (_imageFavoriteDragListener != null) {
      _gestureDetectorState!.removeDragListener(_imageFavoriteDragListener!);
    }
  }

  @override
  void initState() {
    sliderFocus.canRequestFocus = false;
    sliderFocus.addListener(() {
      if (sliderFocus.hasFocus) {
        sliderFocus.nextFocus();
      }
    });
    super.initState();
    Future.delayed(const Duration(milliseconds: 200), addDragListener);
  }

  bool _orientationInitialized = false;
  bool _restoreOrientationOnExit = false;
  bool _rememberOrientation = false;
  bool? _entryWasPortrait;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_orientationInitialized || !App.isAndroid) return;
    _orientationInitialized = true;
    _entryWasPortrait =
        MediaQuery.orientationOf(context) == Orientation.portrait;
    _restoreOrientationOnExit = ReaderOrientationMemory.restoresOnExit;
    _rememberOrientation = ReaderOrientationMemory.remembersOrientation;
    if (_rememberOrientation) {
      rotation = ReaderOrientationMemory.modeFor(
        comicId: context.reader.cid,
        sourceKey: context.reader.type.sourceKey,
      );
      unawaited(ReaderOrientationSystem.apply(rotation));
    }
  }

  @override
  void dispose() {
    sliderFocus.dispose();
    if (_restoreOrientationOnExit && _entryWasPortrait != null) {
      unawaited(
        ReaderOrientationSystem.restore(wasPortrait: _entryWasPortrait!),
      );
    }
    super.dispose();
  }

  void openOrClose() {
    if (!_isOpen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      if (!appdata.settings['showSystemStatusBar']) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
      } else {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    }
    setState(() {
      _isOpen = !_isOpen;
    });
  }

  ReaderOrientationMode rotation = ReaderOrientationMode.automatic;

  void update() {
    setState(() {});
  }

  void updateOrientationBehavior() {
    setState(() {
      _restoreOrientationOnExit = ReaderOrientationMemory.restoresOnExit;
      _rememberOrientation = ReaderOrientationMemory.remembersOrientation;
    });
    if (_rememberOrientation) {
      ReaderOrientationMemory.remember(
        comicId: context.reader.cid,
        sourceKey: context.reader.type.sourceKey,
        mode: rotation,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOnChapterCommentsPage = context.reader.isOnChapterCommentsPage;
    final showStatusInfo =
        appdata.settings.getReaderSetting(
          context.reader.cid,
          context.reader.type.sourceKey,
          'enableClockAndBatteryInfoInReader',
        ) ==
        true;
    return Stack(
      children: [
        Positioned.fill(
          child: AbsorbPointer(
            absorbing: context.reader.isPageAnimating,
            child: ColoredBox(
              color: readerBackgroundColor(
                context,
                context.reader.cid,
                context.reader.type.sourceKey,
              ),
              child: widget.child,
            ),
          ),
        ),
        if (_nightOverlay(context) != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(color: _nightOverlay(context)!),
            ),
          ),
        if (appdata.settings['showPageNumberInReader'] == true &&
            !isOnChapterCommentsPage)
          buildPageInfoText(),
        if (showStatusInfo && !isOnChapterCommentsPage) buildStatusInfo(),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          right: 16,
          bottom: showFloatingButtonValue == 0 ? -58 : 36,
          child: buildEpChangeButton(),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          top: _isOpen ? 0 : -(topBarHeight + context.padding.top),
          left: 0,
          right: 0,
          height: topBarHeight + context.padding.top,
          child: buildTop(),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          bottom: _isOpen
              ? 0
              : -(bottomBarHeight + MediaQuery.of(context).padding.bottom),
          left: 0,
          right: 0,
          child: buildBottom(),
        ),
      ],
    );
  }

  var sliderFocus = FocusNode();

  void _notifyState(VoidCallback fn) => setState(fn);
}
