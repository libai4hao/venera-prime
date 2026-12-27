part of 'reader.dart';

class _GalleryMode extends StatefulWidget {
  const _GalleryMode({super.key});

  @override
  State<_GalleryMode> createState() => _GalleryModeState();
}

class _GalleryModeState extends State<_GalleryMode>
    implements _ImageViewController {
  late PageController controller;

  int get preCacheCount => appdata.settings["preloadImageCount"];

  var photoViewControllers = <int, PhotoViewController>{};

  double? _lastPageMargin;
  final _unmarginedInitialScales = <int, double>{};
  final _pendingSpreadSizes = <int, Size>{};
  bool _spreadSizeUpdateScheduled = false;
  Timer? _spreadSizeRetry;
  final _spreadMetadataStreams = <int, (ImageStream, ImageStreamListener)>{};

  void _queueSpreadSize(int index, Size size) {
    if (!mounted) return;
    if (reader.spreadImageSizes[index] == size ||
        _pendingSpreadSizes[index] == size) {
      return;
    }
    _pendingSpreadSizes[index] = size;
    if (_spreadSizeUpdateScheduled) return;
    _spreadSizeUpdateScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _flushSpreadSizes());
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _flushSpreadSizes() {
    if (!mounted) return;
    if (reader.isPageAnimating) {
      _spreadSizeRetry?.cancel();
      _spreadSizeRetry = Timer(
        const Duration(milliseconds: 50),
        _flushSpreadSizes,
      );
      return;
    }
    _spreadSizeUpdateScheduled = false;
    final sizes = Map<int, Size>.of(_pendingSpreadSizes);
    _pendingSpreadSizes.clear();
    if (sizes.isEmpty) return;
    if (reader.applySpreadImageSizes(sizes)) {
      reader.updateHistory();
      context.readerScaffold.update();
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _spreadSizeRetry?.cancel();
    keyRepeatTimer?.cancel();
    for (final (stream, listener) in _spreadMetadataStreams.values) {
      stream.removeListener(listener);
    }
    _spreadMetadataStreams.clear();
    super.dispose();
  }

  late _ReaderState reader;

  bool get showChapterCommentsAtEnd {
    if (reader.mode != ReaderMode.galleryLeftToRight &&
        reader.mode != ReaderMode.galleryRightToLeft) {
      return false;
    }
    if (reader.widget.chapters == null) return false;
    var source = ComicSource.find(reader.type.sourceKey);
    if (source?.chapterCommentsLoader == null) return false;
    return appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'showChapterComments',
            ) ==
            true &&
        appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'showChapterCommentsAtEnd',
            ) ==
            true;
  }

  int get totalImagePages {
    return reader.maxPage;
  }

  int get totalPages => reader.totalPages;

  bool isChapterCommentsPage(int pageIndex) {
    return showChapterCommentsAtEnd && pageIndex == totalImagePages + 1;
  }

  var imageStates = <State<ComicImage>>{};

  bool isLongPressing = false;

  int fingers = 0;

  @override
  void initState() {
    reader = context.reader;
    controller = PageController(initialPage: reader.page);
    reader._imageViewController = this;
    Future.microtask(() {
      if (!mounted) return;
      context.readerScaffold.setFloatingButton(0);
    });
    super.initState();
  }

  /// Get the range of images for the given page. [page] is 1-based.
  (int start, int end) getPageImagesRange(int page) {
    return reader.imageLayout.range(page);
  }

  /// Get the image indices for current page. Returns null if no images.
  /// Returns a single index if only one image, or a range if multiple images.
  (int, int)? getCurrentPageImageRange() {
    if (reader.images == null || reader.images!.isEmpty) {
      return null;
    }
    var (startIndex, endIndex) = getPageImagesRange(reader.page);
    return (startIndex, endIndex);
  }

  void cache(int startPage) {
    for (int i = startPage - 1; i <= startPage + preCacheCount; i++) {
      if (i == startPage ||
          i <= 0 ||
          i > totalPages ||
          isChapterCommentsPage(i)) {
        continue;
      }
      _cachePage(i, i == startPage + 1 || i == startPage - 1);
    }
  }

  void _cachePage(int page, bool shouldPreCache) {
    if (isChapterCommentsPage(page)) return;
    var (startIndex, endIndex) = getPageImagesRange(page);
    for (int i = startIndex; i < endIndex; i++) {
      if (shouldPreCache && reader.twoPageSpread) {
        _precacheSpreadImage(i);
      } else if (shouldPreCache) {
        _precacheImage(i + 1, context);
      } else {
        _preDownloadImage(i + 1, context);
      }
    }
  }

  void _precacheSpreadImage(int index) {
    if (_spreadMetadataStreams.containsKey(index)) return;
    final stream = _createImageProvider(
      index + 1,
      context,
    ).resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    void release() {
      if (_spreadMetadataStreams[index]?.$2 != listener) return;
      stream.removeListener(listener);
      _spreadMetadataStreams.remove(index);
    }

    listener = ImageStreamListener((info, synchronous) {
      _queueSpreadSize(
        index,
        Size(info.image.width.toDouble(), info.image.height.toDouble()),
      );
      // Match precacheImage's ownership and keep it alive through this frame.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        info.dispose();
        release();
      });
    }, onError: (Object error, StackTrace? stack) => release());
    _spreadMetadataStreams[index] = (stream, listener);
    stream.addListener(listener);
  }

  Widget _buildChapterCommentsPage() {
    var source = ComicSource.find(reader.type.sourceKey);
    var chapters = reader.widget.chapters;
    if (source == null || chapters == null) return const SizedBox();
    var chapterIndex = reader.chapter - 1;
    return _EmbeddedChapterCommentsPage(
      comicId: reader.cid,
      epId: chapters.ids.elementAt(chapterIndex),
      source: source,
      comicTitle: reader.widget.name,
      chapterTitle: chapters.titles.elementAt(chapterIndex),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = constraints.biggest;
        final margin = readerPageMargin(reader.cid, reader.type.sourceKey);
        final previousMargin = _lastPageMargin;
        _lastPageMargin = margin;
        if (previousMargin != null && previousMargin != margin) {
          final ratio = (1 - margin * 2) / (1 - previousMargin * 2);
          for (final entry in photoViewControllers.entries) {
            final (start, end) = getPageImagesRange(entry.key);
            if (end - start != 1 || reader.twoPageSpread) continue;
            final scale = entry.value.scale;
            if (scale == null) continue;
            final initialScale = entry.value.getInitialScale?.call();
            if (initialScale != null) {
              _unmarginedInitialScales.putIfAbsent(
                entry.key,
                () => initialScale / (1 - previousMargin * 2),
              );
            }
            // PhotoView retains its scale when only initialScale changes.
            entry.value.updateMultiple(
              scale: scale * ratio,
              position: entry.value.position * ratio,
            );
          }
        }
        return Listener(
          onPointerDown: (event) {
            fingers++;
          },
          onPointerUp: (event) {
            fingers--;
          },
          onPointerCancel: (event) {
            fingers--;
          },
          onPointerMove: (event) {
            if (isLongPressing) {
              var controller = photoViewControllers[reader.page]!;
              Offset value = event.delta;
              if (isLongPressing) {
                controller.updateMultiple(
                  position: controller.position + value,
                );
              }
            }
          },
          child: PhotoViewGallery.builder(
            backgroundDecoration: BoxDecoration(
              color: readerBackgroundColor(
                context,
                reader.cid,
                reader.type.sourceKey,
              ),
            ),
            reverse: reader.mode == ReaderMode.galleryRightToLeft,
            scrollDirection: reader.mode == ReaderMode.galleryTopToBottom
                ? Axis.vertical
                : Axis.horizontal,
            itemCount: totalPages + 2,
            builder: (BuildContext context, int index) {
              if (index == 0 || index == totalPages + 1) {
                return PhotoViewGalleryPageOptions.customChild(
                  child: const SizedBox(),
                );
              } else if (isChapterCommentsPage(index)) {
                return PhotoViewGalleryPageOptions.customChild(
                  child: _buildChapterCommentsPage(),
                );
              } else {
                var (startIndex, endIndex) = getPageImagesRange(index);
                List<String> pageImages = reader.images!.sublist(
                  startIndex,
                  endIndex,
                );

                cache(index);

                photoViewControllers[index] ??= PhotoViewController();

                if (reader.imagesPerPage == 1 ||
                    (pageImages.length == 1 && !reader.twoPageSpread)) {
                  return PhotoViewGalleryPageOptions(
                    filterQuality: FilterQuality.medium,
                    initialScale: margin == 0
                        ? null
                        : PhotoViewComputedScale.contained * (1 - margin * 2),
                    controller: photoViewControllers[index],
                    imageProvider: _createImageProviderFromKey(
                      pageImages[0],
                      context,
                      startIndex + 1,
                    ),
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, s, retry) {
                      return NetworkError(
                        message: error.toString(),
                        retry: retry,
                      );
                    },
                  );
                }

                return PhotoViewGalleryPageOptions.customChild(
                  childSize: viewportSize,
                  controller: photoViewControllers[index],
                  minScale: PhotoViewComputedScale.contained * 1.0,
                  maxScale: PhotoViewComputedScale.covered * 10.0,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: viewportSize.width * margin,
                      vertical: viewportSize.height * margin,
                    ),
                    child: buildPageImages(
                      pageImages,
                      startIndex,
                      singleCover:
                          index == 1 && reader.imageLayout.firstPageCount == 1,
                    ),
                  ),
                );
              }
            },
            pageController: controller,
            loadingBuilder: (context, event) {
              return PhotoView.customChild(
                childSize: viewportSize,
                initialScale: PhotoViewComputedScale.contained,
                minScale: PhotoViewComputedScale.contained * 1.0,
                maxScale: PhotoViewComputedScale.covered * 10.0,
                backgroundDecoration: BoxDecoration(
                  color: readerBackgroundColor(
                    context,
                    reader.cid,
                    reader.type.sourceKey,
                  ),
                ),
                child: Center(
                  child: SizedBox(
                    width: 20.0,
                    height: 20.0,
                    child: CircularProgressIndicator(
                      backgroundColor: readerBackgroundColor(
                        context,
                        reader.cid,
                        reader.type.sourceKey,
                      ),
                      value: event == null || event.expectedTotalBytes == null
                          ? null
                          : event.cumulativeBytesLoaded /
                                event.expectedTotalBytes!,
                    ),
                  ),
                ),
              );
            },
            onPageChanged: (i) {
              if (i == 0) {
                if (reader.isFirstChapterOfGroup ||
                    !reader.toPrevChapter(toLastPage: true)) {
                  controller.jumpToPage(1);
                }
              } else if (i == totalPages + 1) {
                if (reader.isLastChapterOfGroup || !reader.toNextChapter()) {
                  controller.jumpToPage(totalPages);
                }
              } else {
                reader.setPage(i);
                context.readerScaffold.update();
                // Auto close toolbar when entering chapter comments page
                if (isChapterCommentsPage(i) && context.readerScaffold.isOpen) {
                  context.readerScaffold.openOrClose();
                }
              }
              // Remove other pages' controllers to reset their state.
              var keys = photoViewControllers.keys.toList();
              for (var key in keys) {
                if (key != i) {
                  photoViewControllers.remove(key);
                  _unmarginedInitialScales.remove(key);
                }
              }
            },
          ),
        );
      },
    );
  }

  Widget buildPageImages(
    List<String> images,
    int startIndex, {
    bool singleCover = false,
  }) {
    if (reader.twoPageSpread) {
      return _buildBookSpread(images, startIndex, singleCover: singleCover);
    }
    final axis = reader.mode == ReaderMode.galleryTopToBottom
        ? Axis.vertical
        : Axis.horizontal;
    final reverse = reader.mode == ReaderMode.galleryRightToLeft;
    // Keep the original image index when reversing visual order. Network
    // sources can use that index to resolve an image request.
    var slots = List<int?>.generate(images.length, (i) => i);
    if (reader.twoPageSpread && slots.length == 1) {
      slots = singleCover ? [null, 0] : [0, null];
    }
    if (reverse) slots = slots.reversed.toList();
    final children = <Widget>[];
    for (var slot = 0; slot < slots.length; slot++) {
      final imageIndex = slots[slot];
      children.add(
        Expanded(
          child: imageIndex == null
              ? const SizedBox.expand(key: ValueKey('reader-spread-blank'))
              : ComicImage(
                  key: ValueKey(
                    'reader-spread-image-${startIndex + imageIndex + 1}',
                  ),
                  width: double.infinity,
                  height: double.infinity,
                  image: _createImageProviderFromKey(
                    images[imageIndex],
                    context,
                    startIndex + imageIndex + 1,
                  ),
                  fit: BoxFit.contain,
                  alignment: slots.length != 2
                      ? Alignment.center
                      : axis == Axis.vertical
                      ? (slot == 0
                            ? Alignment.bottomCenter
                            : Alignment.topCenter)
                      : (slot == 0
                            ? Alignment.centerRight
                            : Alignment.centerLeft),
                  onInit: (state) => imageStates.add(state),
                  onDispose: (state) => imageStates.remove(state),
                ),
        ),
      );
    }
    return axis == Axis.vertical
        ? Column(children: children)
        : Row(children: children);
  }

  Widget _buildBookSpread(
    List<String> images,
    int startIndex, {
    required bool singleCover,
  }) {
    var slots = List<int?>.generate(images.length, (i) => i);
    if (slots.length == 1 &&
        !reader.standaloneSpreadImages.contains(startIndex)) {
      slots = singleCover ? [null, 0] : [0, null];
    }
    if (reader.mode == ReaderMode.galleryRightToLeft) {
      slots = slots.reversed.toList();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final rects = readerSpreadRects(constraints.biggest, [
          for (final slot in slots)
            slot == null ? null : reader.spreadImageSizes[startIndex + slot],
        ]);
        return Stack(
          children: [
            for (var i = 0; i < rects.length; i++)
              Positioned.fromRect(
                rect: rects[i],
                child: slots[i] == null
                    ? const SizedBox.expand(
                        key: ValueKey('reader-spread-blank'),
                      )
                    : ComicImage(
                        key: ValueKey(
                          'reader-spread-image-${startIndex + slots[i]! + 1}',
                        ),
                        image: _createImageProviderFromKey(
                          images[slots[i]!],
                          context,
                          startIndex + slots[i]! + 1,
                        ),
                        width: rects[i].width,
                        height: rects[i].height,
                        fit: BoxFit.contain,
                        onImageSize: (size) =>
                            _queueSpreadSize(startIndex + slots[i]!, size),
                        onInit: imageStates.add,
                        onDispose: imageStates.remove,
                      ),
              ),
          ],
        );
      },
    );
  }

  @override
  Future<void> animateToPage(int page) {
    if ((page - controller.page!.round()).abs() > 1) {
      controller.jumpToPage(page > controller.page! ? page - 1 : page + 1);
    }
    return controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
  }

  @override
  void toPage(int page) {
    controller.jumpToPage(page);
  }

  @override
  void handleDoubleTap(Offset location) {
    if (appdata.settings['quickCollectImage'] == 'DoubleTap') {
      context.readerScaffold.addImageFavorite();
      return;
    }
    final controller = photoViewControllers[reader.page];
    final initial = initialScaleForPage();
    if (controller == null || initial == null) return;
    if (reader.twoPageSpread) {
      if ((controller.scale ?? initial) > initial * 1.05) {
        controller.animateScale?.call(initial, Offset.zero);
        return;
      }
      final (start, end) = getPageImagesRange(reader.page);
      final viewport = context.findRenderObject();
      if (end - start == 2 && viewport is RenderBox) {
        for (final imageState in imageStates) {
          final key = imageState.widget.key;
          if (key != ValueKey('reader-spread-image-${start + 1}') &&
              key != ValueKey('reader-spread-image-$end')) {
            continue;
          }
          final box = imageState.context.findRenderObject();
          if (box is! RenderBox || !box.hasSize) continue;
          final origin = box.localToGlobal(Offset.zero);
          final globalRect = origin & box.size;
          if (!globalRect.contains(location)) continue;
          final center = viewport.globalToLocal(globalRect.center);
          final target =
              initial * (viewport.size.width / box.size.width).clamp(1.0, 4.0);
          controller.animateScale?.call(
            target,
            (viewport.size.center(Offset.zero) - center) * (target / initial),
          );
          return;
        }
      }
    }
    controller.onDoubleClick?.call();
  }

  @override
  void handleLongPressDown(Offset location) {
    if (!appdata.settings['enableLongPressToZoom'] || fingers != 1) {
      return;
    }
    final photoViewController = photoViewControllers[reader.page];
    final initial = initialScaleForPage();
    if (photoViewController == null ||
        initial == null ||
        photoViewController.animateScale == null) {
      return;
    }
    _longPressChapter = reader.eid;
    _longPressController = photoViewController;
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
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (!isLongPressing) {
      return;
    }
    final controller = _longPressController;
    final initial = _longPressInitialScale;
    _longPressController = null;
    _longPressInitialScale = null;
    if (_longPressChapter == reader.eid &&
        identical(controller, photoViewControllers[reader.page]) &&
        initial != null) {
      controller?.animateScale?.call(initial);
    }
    isLongPressing = false;
  }

  String? _longPressChapter;
  PhotoViewController? _longPressController;
  double? _longPressInitialScale;

  double? initialScaleForPage() {
    final unmarginedScale = _unmarginedInitialScales[reader.page];
    if (unmarginedScale != null) {
      return unmarginedScale *
          (1 - readerPageMargin(reader.cid, reader.type.sourceKey) * 2);
    }
    return photoViewControllers[reader.page]?.getInitialScale?.call();
  }

  Timer? keyRepeatTimer;

  @override
  void handleKeyEvent(KeyEvent event) {
    bool? forward;
    if (reader.mode == ReaderMode.galleryLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      forward = false;
    } else if (reader.mode == ReaderMode.galleryLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = false;
    } else if (reader.mode == ReaderMode.galleryRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = false;
    }
    if (event is KeyDownEvent) {
      if (keyRepeatTimer != null) {
        keyRepeatTimer!.cancel();
        keyRepeatTimer = null;
      }
      if (forward == true) {
        reader.turnPage(forward: true);
      } else if (forward == false) {
        reader.turnPage(forward: false);
      }
    }
    if (event is KeyRepeatEvent && keyRepeatTimer == null) {
      keyRepeatTimer = Timer.periodic(
        reader.enablePageAnimation(reader.cid, reader.type)
            ? const Duration(milliseconds: 200)
            : const Duration(milliseconds: 50),
        (timer) {
          if (!mounted) {
            timer.cancel();
            return;
          } else if (forward == true) {
            reader.turnPage(forward: true);
          } else if (forward == false) {
            reader.turnPage(forward: false);
          }
        },
      );
    }
    if (event is KeyUpEvent && keyRepeatTimer != null) {
      keyRepeatTimer!.cancel();
      keyRepeatTimer = null;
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
    var range = getCurrentPageImageRange();
    if (range == null) return null;

    var (startIndex, endIndex) = range;
    int actualImageCount = endIndex - startIndex;

    if (actualImageCount == 1) {
      return reader.images![startIndex];
    }

    for (var imageState in imageStates) {
      if ((imageState as _ComicImageState).containsPoint(offset)) {
        var imageKey =
            (imageState.widget.image as ReaderImageProvider).imageKey;
        int index = reader.images!.indexOf(imageKey);
        if (index >= startIndex && index < endIndex) {
          return imageKey;
        }
      }
    }

    return reader.images![startIndex];
  }
}

const Set<PointerDeviceKind> _kTouchLikeDeviceTypes = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

const double _kChangeChapterOffset = 160;

// Use finger travel for a new swipe at the boundary. Elastic overscroll is
// damped and may be unavailable when a short chapter fits in the viewport.
const double _kChapterSwipeDistance = 64;
