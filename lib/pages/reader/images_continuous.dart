part of 'reader.dart';

class _ContinuousMode extends StatefulWidget {
  const _ContinuousMode({super.key});

  @override
  State<_ContinuousMode> createState() => _ContinuousModeState();
}

class _ContinuousModeState extends State<_ContinuousMode>
    implements _ImageViewController {
  late _ReaderState reader;

  var itemScrollController = ItemScrollController();
  var itemPositionsListener = ItemPositionsListener.create();
  var photoViewController = PhotoViewController();
  ScrollController? _scrollController;

  ScrollController get scrollController => _scrollController!;

  int get itemCount => reader.maxPage + 2;
  int listIndex(int page) => page;
  Widget? boundaryItem(int index) =>
      index == 0 || index == reader.maxPage + 1 ? const SizedBox() : null;
  ImageProvider imageAt(int index) => _createImageProvider(index, context);

  bool get isAtChapterStart =>
      _visibleImagesReady &&
      _scrollController?.hasClients == true &&
      scrollController.position.pixels <=
          scrollController.position.minScrollExtent + 0.5;

  bool get isAtChapterEnd =>
      _visibleImagesReady &&
      _scrollController?.hasClients == true &&
      scrollController.position.pixels >=
          scrollController.position.maxScrollExtent - 0.5;

  bool get _visibleImagesReady =>
      imageStates.isNotEmpty &&
      imageStates.every(
        (state) =>
            state is _ComicImageState &&
            (state._imageInfo != null || state._lastException != null),
      );

  bool scrollWithinPage({required bool forward}) {
    if (!_visibleImagesReady || _scrollController?.hasClients != true) {
      return false;
    }
    final position = scrollController.position;
    final remaining = forward
        ? position.maxScrollExtent - position.pixels
        : position.pixels - position.minScrollExtent;
    if (remaining <= 0.5) return false;
    smoothTo(
      position.viewportDimension * 0.9 * (forward ? 1 : -1),
      accelerate: false,
    );
    return true;
  }

  var isCTRLPressed = false;
  static var _isMouseScrolling = false;
  var fingers = 0;
  bool disableScroll = false;

  late List<bool> cached;

  int get preCacheCount => appdata.settings["preloadImageCount"];

  /// Whether the user was scrolling the page.
  /// The gesture detector has a delay to detect tap event.
  /// To handle the tap event, we need to know if the user was scrolling before the delay.
  bool isScrolling = false;

  var imageStates = <State<ComicImage>>{};

  bool prepareToPrevChapter = false;
  bool prepareToNextChapter = false;
  bool jumpToNextChapter = false;
  bool jumpToPrevChapter = false;

  bool _swipeStartedAtChapterStart = false;
  bool _swipeStartedAtChapterEnd = false;
  bool _chapterSwipeAllowed = false;
  Offset _chapterSwipeDelta = Offset.zero;
  bool _chapterNavigationPending = false;

  void _resetChapterSwipe() {
    _chapterSwipeAllowed = false;
    _swipeStartedAtChapterStart = false;
    _swipeStartedAtChapterEnd = false;
    _chapterSwipeDelta = Offset.zero;
    jumpToNextChapter = false;
    jumpToPrevChapter = false;
  }

  double _readingDelta(Offset delta) =>
      reader.mode == ReaderMode.continuousTopToBottom
      ? -delta.dy
      : reader.mode == ReaderMode.continuousRightToLeft
      ? delta.dx
      : -delta.dx;

  void _scrollInReadingDirection(double delta) {
    if (delta == 0 || _chapterNavigationPending) return;
    final forward = delta > 0;
    if (!isZoomedIn && (forward ? isAtChapterEnd : isAtChapterStart)) {
      _chapterNavigationPending = reader.turnPage(forward: forward);
      return;
    }
    smoothTo(delta);
  }

  bool isZoomedIn = false;
  bool isLongPressing = false;

  Size? _lastViewport;
  double? _lastCrossExtent;
  bool _restoringLayout = false;
  int _layoutGeneration = 0;
  (int, double)? _resizeAnchor;

  void _preservePositionOnResize(Size viewport, double crossExtent) {
    final previous = _lastViewport;
    final previousCross = _lastCrossExtent;
    _lastViewport = viewport;
    _lastCrossExtent = crossExtent;
    if (previous == null ||
        previousCross == null ||
        (previous == viewport && previousCross == crossExtent)) {
      return;
    }
    final vertical = reader.mode == ReaderMode.continuousTopToBottom;
    final oldMain = vertical ? previous.height : previous.width;
    final newMain = vertical ? viewport.height : viewport.width;
    if (_resizeAnchor == null) {
      final page = listIndex(reader.page);
      final position = itemPositionsListener.itemPositions.value
          .where((item) => item.index == page)
          .firstOrNull;
      _resizeAnchor = (
        page,
        position == null || previousCross <= 0
            ? 0.0
            : position.itemLeadingEdge * oldMain / previousCross,
      );
    }
    final (page, leadingOffset) = _resizeAnchor!;
    // Keep the same fraction of the current image above the viewport after
    // rescaling it, including rotations and adjustments made while reading.
    final alignment = newMain <= 0
        ? 0.0
        : leadingOffset * crossExtent / newMain;
    final generation = ++_layoutGeneration;
    _restoringLayout = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _layoutGeneration) return;
      if (itemScrollController.isAttached) {
        itemScrollController.jumpTo(index: page, alignment: alignment);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _layoutGeneration) {
          _restoringLayout = false;
          _resizeAnchor = null;
        }
      });
    });
  }

  @override
  void initState() {
    reader = context.reader;
    _openingAtChapterEnd = reader._alignContinuousChapterEnd;
    reader._alignContinuousChapterEnd = false;
    reader._imageViewController = this;
    itemPositionsListener.itemPositions.addListener(onPositionChanged);
    cached = List.filled(reader.maxPage + 2, false);
    Future.delayed(
      const Duration(milliseconds: 100),
      () => cacheImages(reader.page),
    );
    super.initState();
  }

  bool _openingAtChapterEnd = false;
  bool _endAlignmentScheduled = false;

  void _alignChapterEnd() {
    if (!_openingAtChapterEnd || _endAlignmentScheduled) return;
    _endAlignmentScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _endAlignmentScheduled = false;
      if (!mounted ||
          !_openingAtChapterEnd ||
          !_visibleImagesReady ||
          _scrollController?.hasClients != true) {
        return;
      }
      // Initial placeholder extents can move the list away from its end when
      // uncached images decode. Enter the previous chapter at the decoded end.
      final position = scrollController.position;
      position.jumpTo(position.maxScrollExtent);
      _openingAtChapterEnd = false;
    });
  }

  @override
  void dispose() {
    itemPositionsListener.itemPositions.removeListener(onPositionChanged);
    super.dispose();
  }

  void onPositionChanged() {
    if (_restoringLayout || itemPositionsListener.itemPositions.value.isEmpty) {
      return;
    }
    final visible = itemPositionsListener.itemPositions.value.where(
      (item) => item.itemTrailingEdge > 0.000001 && item.itemLeadingEdge < 1,
    );
    if (visible.isEmpty) return;
    // The listener also reports cached off-screen items, in no guaranteed order.
    var page = visible.map((item) => item.index).reduce(math.min);
    page = page.clamp(1, reader.maxPage);
    if (page != reader.page) {
      reader.setPage(page);
      context.readerScaffold.update();
    }
    cacheImages(page);
  }

  double? _futurePosition;

  void smoothTo(double offset, {bool accelerate = true}) {
    if (HardwareKeyboard.instance.isShiftPressed) {
      return;
    }
    final animationEnabled = context.reader.enablePageAnimation(
      context.reader.cid,
      context.reader.type,
    );
    var currentLocation = scrollController.position.pixels;
    var old = _futurePosition;
    _futurePosition ??= currentLocation;
    double k = accelerate
        ? (_futurePosition! - currentLocation).abs() / 1600 + 1
        : 1;
    final customSpeed = appdata.settings.getReaderSetting(
      context.reader.cid,
      context.reader.type.sourceKey,
      "readerScrollSpeed",
    );
    if (accelerate && customSpeed is num) {
      k *= customSpeed;
    }
    _futurePosition = _futurePosition! + offset * k;
    var beforeOffset = (_futurePosition! - currentLocation).abs();
    _futurePosition = _futurePosition!.clamp(
      scrollController.position.minScrollExtent,
      scrollController.position.maxScrollExtent,
    );
    var afterOffset = (_futurePosition! - currentLocation).abs();
    if (_futurePosition == old) return;
    var target = _futurePosition!;
    if (!animationEnabled) {
      // Respect the reader setting for drag/trackpad scrolling as well as
      // discrete page transitions (important for e-ink devices).
      scrollController.jumpTo(target);
      _futurePosition = null;
      return;
    }
    var duration = const Duration(milliseconds: 160);
    if (afterOffset < beforeOffset) {
      duration = duration * (afterOffset / beforeOffset);
      if (duration < Duration(milliseconds: 10)) {
        duration = Duration(milliseconds: 10);
      }
    }
    scrollController
        .animateTo(_futurePosition!, duration: duration, curve: Curves.linear)
        .then((_) {
          var current = scrollController.position.pixels;
          if (current == target && current == _futurePosition) {
            _futurePosition = null;
          }
        });
  }

  void onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      if (!_isMouseScrolling) {
        setState(() {
          _isMouseScrolling = true;
        });
      }
      if (isCTRLPressed) {
        return;
      }
      final horizontal = reader.mode != ReaderMode.continuousTopToBottom;
      final delta =
          horizontal && event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs()
          ? event.scrollDelta.dx *
                (reader.mode == ReaderMode.continuousRightToLeft ? -1 : 1)
          : event.scrollDelta.dy;
      _scrollInReadingDirection(delta);
    }
  }

  void cacheImages(int current) {
    for (int i = current + 1; i <= current + preCacheCount; i++) {
      if (i <= reader.maxPage && !cached[i]) {
        _preDownloadImage(i, context);
        cached[i] = true;
      }
    }
  }

  void onScroll() {
    if (prepareToPrevChapter) {
      jumpToNextChapter = false;
      jumpToPrevChapter =
          scrollController.offset <
          scrollController.position.minScrollExtent - _kChangeChapterOffset;
    } else if (prepareToNextChapter) {
      jumpToNextChapter =
          scrollController.offset >
          scrollController.position.maxScrollExtent + _kChangeChapterOffset;
      jumpToPrevChapter = false;
    }
  }

  bool onScaleUpdate([double? scale]) {
    if (prepareToNextChapter || prepareToPrevChapter) {
      setState(() {
        prepareToPrevChapter = false;
        prepareToNextChapter = false;
      });
      context.readerScaffold.setFloatingButton(0);
    }
    var isZoomedIn = (scale ?? photoViewController.scale) != 1.0;
    if (isZoomedIn) _resetChapterSwipe();
    if (isZoomedIn != this.isZoomedIn) {
      setState(() {
        this.isZoomedIn = isZoomedIn;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buildImages(context, constraints.biggest),
    );
  }

  Widget _buildImages(BuildContext context, Size viewport) {
    final margin = this.widget is _WaterfallMode
        ? (this.widget as _WaterfallMode).pageMargin
        : readerPageMargin(reader.cid, reader.type.sourceKey);
    final marginEnabled =
        appdata.settings.getReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'readerPageMarginEnabled',
        ) ==
        true;
    final imageWidth =
        !marginEnabled &&
            appdata.settings.getReaderSetting(
                  reader.cid,
                  reader.type.sourceKey,
                  'limitImageWidth',
                ) ==
                true &&
            viewport.width / viewport.height > 0.7 &&
            reader.mode == ReaderMode.continuousTopToBottom
        ? viewport.height * 0.7
        : viewport.width * (1 - margin * 2);
    final imageHeight = viewport.height * (1 - margin * 2);
    _preservePositionOnResize(
      viewport,
      reader.mode == ReaderMode.continuousTopToBottom
          ? imageWidth
          : imageHeight,
    );
    Widget widget = ScrollablePositionedList.builder(
      initialScrollIndex: listIndex(reader.page),
      itemScrollController: itemScrollController,
      itemPositionsListener: itemPositionsListener,
      scrollControllerCallback: (scrollController) {
        if (_scrollController != null) {
          _scrollController!.removeListener(onScroll);
        }
        _scrollController = scrollController;
        _scrollController!.addListener(onScroll);
      },
      itemCount: itemCount,
      addSemanticIndexes: false,
      scrollDirection: reader.mode == ReaderMode.continuousTopToBottom
          ? Axis.vertical
          : Axis.horizontal,
      reverse: reader.mode == ReaderMode.continuousRightToLeft,
      physics: isCTRLPressed || _isMouseScrolling || disableScroll
          ? const NeverScrollableScrollPhysics()
          : isZoomedIn
          ? const ClampingScrollPhysics()
          : const BouncingScrollPhysics(),
      itemBuilder: (context, index) {
        final boundary = boundaryItem(index);
        if (boundary != null) return boundary;
        double? width, height;
        if (reader.mode == ReaderMode.continuousLeftToRight ||
            reader.mode == ReaderMode.continuousRightToLeft) {
          height = double.infinity;
        } else {
          width = double.infinity;
        }

        ImageProvider image = imageAt(index);

        return ColoredBox(
          color: readerBackgroundColor(
            context,
            reader.cid,
            reader.type.sourceKey,
          ),
          child: Center(
            child: SizedBox(
              width: reader.mode == ReaderMode.continuousTopToBottom
                  ? imageWidth
                  : null,
              height: reader.mode == ReaderMode.continuousTopToBottom
                  ? null
                  : imageHeight,
              child: ComicImage(
                key: reader.waterfallEnabled
                    ? ValueKey(image)
                    : ValueKey('reader-continuous-image-$index'),
                // Bilinear filtering avoids mipmap work while large images are
                // continuously moving. Gallery mode keeps medium quality for zoom.
                filterQuality: FilterQuality.low,
                image: image,
                width: width,
                height: height,
                fit: BoxFit.contain,
                onInit: (state) => imageStates.add(state),
                onDispose: (state) => imageStates.remove(state),
                onImageReady: _alignChapterEnd,
              ),
            ),
          ),
        );
      },
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        scrollbars: false,
        dragDevices: _kTouchLikeDeviceTypes,
      ),
    );

    widget = ColoredBox(
      color: readerBackgroundColor(context, reader.cid, reader.type.sourceKey),
      child: widget,
    );

    widget = Stack(
      children: [
        Positioned.fill(child: buildBackground(context)),
        Positioned.fill(child: widget),
      ],
    );

    widget = Listener(
      onPointerDown: (event) {
        _openingAtChapterEnd = false;
        fingers++;
        _resetChapterSwipe();
        if (fingers == 1 && !isZoomedIn) {
          _chapterSwipeAllowed = true;
          _swipeStartedAtChapterStart = isAtChapterStart;
          _swipeStartedAtChapterEnd = isAtChapterEnd;
        }
        if (fingers > 1 && !disableScroll) {
          setState(() {
            disableScroll = true;
          });
        }
        _futurePosition = null;
        if (_isMouseScrolling) {
          setState(() {
            _isMouseScrolling = false;
          });
        }
      },
      onPointerUp: (event) {
        fingers--;
        if (fingers <= 1 && disableScroll) {
          setState(() {
            disableScroll = false;
          });
        }
        if (fingers == 0) {
          if (!_chapterSwipeAllowed) {
            _resetChapterSwipe();
            return;
          }
          final travel = _readingDelta(_chapterSwipeDelta);
          final crossTravel = reader.mode == ReaderMode.continuousTopToBottom
              ? _chapterSwipeDelta.dx.abs()
              : _chapterSwipeDelta.dy.abs();
          final nextSwipe =
              _swipeStartedAtChapterEnd &&
              travel >= _kChapterSwipeDistance &&
              travel > crossTravel;
          final prevSwipe =
              _swipeStartedAtChapterStart &&
              -travel >= _kChapterSwipeDistance &&
              -travel > crossTravel;
          if (!isZoomedIn &&
              !_chapterNavigationPending &&
              (jumpToPrevChapter || prevSwipe) &&
              !reader.isFirstChapterOfGroup) {
            context.readerScaffold.setFloatingButton(0);
            _chapterNavigationPending = reader.toPrevChapter(toLastPage: true);
          } else if (!isZoomedIn &&
              !_chapterNavigationPending &&
              (jumpToNextChapter || nextSwipe) &&
              !reader.isLastChapterOfGroup) {
            context.readerScaffold.setFloatingButton(0);
            _chapterNavigationPending = reader.toNextChapter();
          }
          _resetChapterSwipe();
        }
      },
      onPointerCancel: (event) {
        fingers--;
        _resetChapterSwipe();
        if (fingers <= 1 && disableScroll) {
          setState(() {
            disableScroll = false;
          });
        }
      },
      onPointerPanZoomUpdate: (event) {
        if (event.scale == 1.0) {
          _scrollInReadingDirection(_readingDelta(event.panDelta));
        }
      },
      onPointerMove: (event) {
        Offset value = event.delta;
        if (fingers == 1 && !isZoomedIn) {
          _chapterSwipeDelta += value;
        }
        if (photoViewController.scale == 1 || fingers != 1) {
          return;
        }
        Offset offset;
        var sp = scrollController.position;
        if (sp.pixels <= sp.minScrollExtent ||
            sp.pixels >= sp.maxScrollExtent) {
          offset = Offset(value.dx, value.dy);
        } else {
          if (reader.mode == ReaderMode.continuousTopToBottom) {
            offset = Offset(value.dx, 0);
          } else {
            offset = Offset(0, value.dy);
          }
        }
        if (isLongPressing) {
          offset += value;
        }
        photoViewController.updateMultiple(
          position: photoViewController.position + offset,
        );
      },
      onPointerSignal: onPointerSignal,
      child: widget,
    );

    widget = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollStartNotification) {
          isScrolling = true;
        } else if (notification is ScrollEndNotification) {
          isScrolling = false;
        }

        var scale = photoViewController.scale ?? 1.0;

        if (!reader.waterfallEnabled &&
            notification is ScrollUpdateNotification &&
            (scale - 1).abs() < 0.05) {
          if (!scrollController.hasClients) return false;
          if (scrollController.position.pixels <=
                  scrollController.position.minScrollExtent &&
              !reader.isFirstChapterOfGroup) {
            if (!prepareToPrevChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              context.readerScaffold.setFloatingButton(-1);
              setState(() {
                prepareToPrevChapter = true;
              });
            }
          } else if (scrollController.position.pixels >=
                  scrollController.position.maxScrollExtent &&
              !reader.isLastChapterOfGroup) {
            if (!prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              context.readerScaffold.setFloatingButton(1);
              setState(() {
                prepareToNextChapter = true;
              });
            }
          } else {
            context.readerScaffold.setFloatingButton(0);
            if (prepareToPrevChapter || prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              setState(() {
                prepareToPrevChapter = false;
                prepareToNextChapter = false;
              });
            }
          }
        }

        return false; // The reader gesture detector also observes the scroll.
      },
      child: widget,
    );
    final width = viewport.width;
    final height = viewport.height;

    return PhotoView.customChild(
      backgroundDecoration: BoxDecoration(
        color: readerBackgroundColor(
          context,
          reader.cid,
          reader.type.sourceKey,
        ),
      ),
      childSize: Size(width, height),
      minScale: 1.0,
      maxScale: 2.5,
      strictScale: true,
      controller: photoViewController,
      onScaleUpdate: onScaleUpdate,
      child: SizedBox(width: width, height: height, child: widget),
    );
  }

  Widget buildBackground(BuildContext context) {
    return Column(
      children: [
        SizedBox(height: context.padding.top + 16),
        if (prepareToPrevChapter)
          _SwipeChangeChapterProgress(
            controller: scrollController,
            isPrev: true,
          ),
        const Spacer(),
        if (prepareToNextChapter)
          _SwipeChangeChapterProgress(
            controller: scrollController,
            isPrev: false,
          ),
        SizedBox(height: 36),
      ],
    );
  }

  @override
  Future<void> animateToPage(int page) {
    return itemScrollController.scrollTo(
      index: listIndex(page),
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
  }

  @override
  void handleDoubleTap(Offset location) {
    if (appdata.settings['quickCollectImage'] == 'DoubleTap') {
      context.readerScaffold.addImageFavorite();
      return;
    }
    final initial = photoViewController.getInitialScale?.call();
    if (initial == null) return;
    double target;
    if (photoViewController.scale !=
        photoViewController.getInitialScale?.call()) {
      target = initial;
    } else {
      target = initial * 1.75;
    }
    var size = MediaQuery.of(context).size;
    photoViewController.animateScale?.call(
      target,
      Offset(size.width / 2 - location.dx, size.height / 2 - location.dy),
    );
    onScaleUpdate(target);
  }

  String? _longPressChapter;
  double? _longPressInitialScale;

  @override
  void handleLongPressDown(Offset location) {
    if (!appdata.settings['enableLongPressToZoom'] || isScrolling) {
      return;
    }
    final initial = photoViewController.getInitialScale?.call();
    if (initial == null) return;
    _longPressChapter = reader.eid;
    _longPressInitialScale = initial;
    double target = initial * 1.75;
    var size = reader.size;
    Offset zoomPosition;
    if (appdata.settings['longPressZoomPosition'] != 'center') {
      zoomPosition = Offset(
        size.width / 2 - location.dx,
        size.height / 2 - location.dy,
      );
    } else {
      zoomPosition = Offset(0, 0);
    }
    photoViewController.animateScale?.call(target, zoomPosition);
    onScaleUpdate(target);
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (!isLongPressing) return;
    isLongPressing = false;
    final target = _longPressInitialScale;
    _longPressInitialScale = null;
    if (_longPressChapter != reader.eid || target == null) return;
    photoViewController.animateScale?.call(target);
    onScaleUpdate(target);
  }

  @override
  void toPage(int page) {
    _openingAtChapterEnd = false;
    itemScrollController.jumpTo(index: listIndex(page));
    _futurePosition = null;
  }

  @override
  void handleKeyEvent(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.controlLeft ||
        event.logicalKey == LogicalKeyboardKey.controlRight) {
      setState(() {
        if (event is KeyDownEvent) {
          isCTRLPressed = true;
        } else if (event is KeyUpEvent) {
          isCTRLPressed = false;
        }
      });
    }
    if (event is KeyUpEvent) {
      return;
    }
    bool? forward;
    if (reader.mode == ReaderMode.continuousLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      forward = false;
    } else if (reader.mode == ReaderMode.continuousLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = false;
    } else if (reader.mode == ReaderMode.continuousRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = false;
    }
    if (forward != null) {
      _scrollInReadingDirection(
        scrollController.position.viewportDimension * (forward ? .25 : -.25),
      );
    }
  }

  @override
  bool handleOnTap(Offset location) {
    return false;
  }

  @override
  Future<Uint8List?> getImageByOffset(Offset offset) async {
    var imageKey = getImageKeyByOffset(offset);
    if (imageKey == null) return null;
    if (imageKey.startsWith("file://")) {
      return await File(imageKey.substring(7)).readAsBytes();
    } else {
      return CacheManager().readCache(
        "$imageKey@${context.reader.type.sourceKey}@${context.reader.cid}@${context.reader.eid}",
      );
    }
  }

  @override
  String? getImageKeyByOffset(Offset offset) {
    String? imageKey;
    for (var imageState in imageStates) {
      if ((imageState as _ComicImageState).containsPoint(offset)) {
        imageKey = (imageState.widget.image as ReaderImageProvider).imageKey;
      }
    }
    return imageKey;
  }
}

ImageProvider _createImageProviderFromKey(
  String imageKey,
  BuildContext context,
  int page,
) {
  var reader = context.reader;
  return ReaderImageProvider(
    imageKey,
    reader.type.comicSource?.key,
    reader.cid,
    reader.eid,
    page + reader.chapterPages.offset,
    enableResize: reader
        .mode
        .isContinuous, // For continuous mode, we need to resize the image to improve performance
  );
}

ImageProvider _createImageProvider(int page, BuildContext context) {
  var reader = context.reader;
  var imageKey = reader.images![page - 1];
  return _createImageProviderFromKey(imageKey, context, page);
}

/// [_precacheImage] is used to precache the image for the given page.
/// The image is cached using the flutter's [precacheImage] method.
/// The image will be downloaded and decoded into memory.
void _precacheImage(int page, BuildContext context) {
  if (page <= 0 || page > context.reader.images!.length) {
    return;
  }
  precacheImage(_createImageProvider(page, context), context);
}

/// [_preDownloadImage] is used to download the image for the given page.
/// The image is downloaded using the [CacheManager] and saved to the local storage.
void _preDownloadImage(int page, BuildContext context) {
  if (page <= 0 || page > context.reader.images!.length) {
    return;
  }
  var reader = context.reader;
  var imageKey = reader.images![page - 1];
  if (imageKey.startsWith("file://")) {
    return;
  }
  var cid = reader.cid;
  var eid = reader.eid;
  var sourceKey = reader.type.comicSource?.key;
  ImageDownloader.loadComicImage(imageKey, sourceKey, cid, eid);
}
