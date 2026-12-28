library;

import 'dart:async';
import 'package:venera/foundation/chapter_trim.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_memory_info/flutter_memory_info.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/custom_slider.dart';
import 'package:venera/components/rich_comment_content.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/utils/error_message.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/consts.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/global_state.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/reading_statistics.dart';
import 'package:venera/foundation/reader_orientation.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/clipboard_image.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/opencc.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/chapter_visibility.dart';
import 'package:venera/utils/chapter_order.dart';
import 'package:venera/utils/chapter_navigation.dart';
import 'package:venera/components/chapter_order_button.dart';
import 'package:venera/utils/reader_appearance.dart';
import 'package:venera/utils/reader_page_layout.dart';
import 'package:venera/utils/reader_spread_geometry.dart';
import 'package:venera/utils/volume.dart';
import 'package:window_manager/window_manager.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

part 'scaffold.dart';
part 'scaffold_bars.dart';
part 'scaffold_controls.dart';
part 'scaffold_widgets.dart';

part 'images.dart';
part 'images_gallery.dart';
part 'images_continuous.dart';
part 'images_swipe_progress.dart';
part 'images_helpers.dart';

part 'waterfall.dart';

part 'gesture.dart';

part 'comic_image.dart';

part 'loading.dart';

part 'chapters.dart';

part 'chapter_comments.dart';
part 'reader_state.dart';


abstract mixin class _ImagePerPageHandler {
  int imageGroupingOffset = 0;
  int? imageGroupingAnchor;

  Set<int> get standaloneSpreadImages;
  Set<int> get joinedSpreadPairs;
  int get spreadLayoutRevision;

  void resetImageGrouping() {
    imageGroupingOffset = 0;
    imageGroupingAnchor = null;
  }

  Object? _imageLayoutKey;
  ReaderPageLayout? _cachedImageLayout;

  ReaderPageLayout _layoutFor(int count, bool cover, bool spread) =>
      ReaderPageLayout(
        imageCount: images?.length ?? 0,
        imagesPerPage: count,
        singleCover: cover,
        offset: imageGroupingOffset,
        standaloneImages: spread ? standaloneSpreadImages : const {},
        joinedPairs: spread ? joinedSpreadPairs : const {},
        anchor: spread ? imageGroupingAnchor : null,
      );

  ReaderPageLayout get imageLayout {
    final key = (
      images,
      imagesPerPage,
      showSingleImageOnFirstPage(),
      imageGroupingOffset,
      imageGroupingAnchor,
      twoPageSpread,
      spreadLayoutRevision,
    );
    if (key != _imageLayoutKey) {
      _imageLayoutKey = key;
      _cachedImageLayout = _layoutFor(
        imagesPerPage,
        showSingleImageOnFirstPage(),
        twoPageSpread,
      );
    }
    return _cachedImageLayout!;
  }

  late int _lastImagesPerPage;

  late bool _lastOrientation;

  late bool _lastSingleImageOnFirstPage;
  late bool _lastTwoPageSpread;

  /// Track if we were on the chapter comments page before orientation change
  bool _wasOnCommentsPage = false;

  bool get isPortrait;

  int get page;

  set page(int value);

  ReaderMode get mode;

  String get cid;

  ComicType get type;

  /// Whether the current page is the chapter comments page
  bool get isOnChapterCommentsPage;

  /// Get the max page (excluding comments page)
  int get maxPage;

  /// Get images list for calculating maxPage
  List<String>? get images;

  void initImagesPerPage(int initialPage) {
    _lastImagesPerPage = imagesPerPage;
    _lastSingleImageOnFirstPage = showSingleImageOnFirstPage();
    _lastTwoPageSpread = twoPageSpread;
    _lastOrientation = isPortrait;
    _wasOnCommentsPage = false;
    if (imagesPerPage != 1) {
      if (showSingleImageOnFirstPage()) {
        page = ((initialPage - 1) / imagesPerPage).ceil() + 1;
      } else {
        page = (initialPage / imagesPerPage).ceil();
      }
    }
  }

  bool showSingleImageOnFirstPage() => appdata.settings.getReaderSetting(
    cid,
    type.sourceKey,
    'showSingleImageOnFirstPage',
  );

  bool get twoPageSpread =>
      (mode == ReaderMode.galleryLeftToRight ||
          mode == ReaderMode.galleryRightToLeft) &&
      appdata.settings.getReaderSetting(
            cid,
            type.sourceKey,
            'readerTwoPageSpread',
          ) ==
          true;

  /// The number of images displayed on one screen
  int get imagesPerPage {
    if (mode.isContinuous) return 1;
    if (twoPageSpread) return 2;
    if (isPortrait) {
      return appdata.settings.getReaderSetting(
            cid,
            type.sourceKey,
            'readerScreenPicNumberForPortrait',
          ) ??
          1;
    } else {
      return appdata.settings.getReaderSetting(
            cid,
            type.sourceKey,
            'readerScreenPicNumberForLandscape',
          ) ??
          1;
    }
  }

  /// Calculate maxPage with a specific imagesPerPage value
  int _calcMaxPage(int imagesPerPageValue, bool singleImageOnFirstPage) {
    return _layoutFor(
      imagesPerPageValue,
      singleImageOnFirstPage,
      _lastTwoPageSpread,
    ).pageCount;
  }

  /// Check if the number of images per page has changed
  void _checkImagesPerPageChange() {
    int currentImagesPerPage = imagesPerPage;
    bool currentOrientation = isPortrait;

    if (_lastImagesPerPage != currentImagesPerPage ||
        _lastTwoPageSpread != twoPageSpread ||
        _lastOrientation != currentOrientation ||
        _lastSingleImageOnFirstPage != showSingleImageOnFirstPage()) {
      // Calculate old maxPage using old imagesPerPage to correctly determine
      // if we were on the comments page before the orientation change
      int oldMaxPage = _calcMaxPage(
        _lastImagesPerPage,
        _lastSingleImageOnFirstPage,
      );
      _wasOnCommentsPage = page > oldMaxPage;

      _adjustPageForImagesPerPageChange(
        _lastImagesPerPage,
        currentImagesPerPage,
      );
      _lastImagesPerPage = currentImagesPerPage;
      _lastOrientation = currentOrientation;
      _lastSingleImageOnFirstPage = showSingleImageOnFirstPage();
      _lastTwoPageSpread = twoPageSpread;
    }
  }

  /// Adjust the page number when the number of images per page changes
  void _adjustPageForImagesPerPageChange(
    int oldImagesPerPage,
    int newImagesPerPage,
  ) {
    final previousImageIndex =
        _layoutFor(
          oldImagesPerPage,
          _lastSingleImageOnFirstPage,
          _lastTwoPageSpread,
        ).range(page).$1 +
        1;
    if (oldImagesPerPage != newImagesPerPage ||
        _lastTwoPageSpread != twoPageSpread ||
        _lastSingleImageOnFirstPage != showSingleImageOnFirstPage()) {
      resetImageGrouping();
    }
    int newPage = imageLayout.pageForImage(previousImageIndex);

    // Clamp to valid range (1 to maxPage)
    newPage = newPage.clamp(1, maxPage);

    // If we were on the comments page, stay on the comments page
    if (_wasOnCommentsPage) {
      page = maxPage + 1;
    } else {
      page = newPage;
    }
  }
}

abstract mixin class _VolumeListener {
  bool turnPage({required bool forward});

  VolumeListener? volumeListener;

  void onDown() {
    turnPage(forward: true);
  }

  void onUp() {
    turnPage(forward: false);
  }

  void handleVolumeEvent() {
    if (!App.isAndroid) {
      // Currently only support Android
      return;
    }
    if (volumeListener != null) {
      volumeListener?.cancel();
    }
    volumeListener = VolumeListener(onDown: onDown, onUp: onUp)..listen();
  }

  void stopVolumeEvent() {
    if (volumeListener != null) {
      volumeListener?.cancel();
      volumeListener = null;
    }
  }
}

abstract mixin class _ReaderLocation {
  void resetImageGrouping();
  int _page = 1;
  int? _pendingPage;

  /// Flag to indicate that the page should jump to the last page after images are loaded.
  bool _jumpToLastPageOnLoad = false;
  bool _alignContinuousChapterEnd = false;

  int get page => _page;

  set page(int value) {
    _page = value;
    onPageChanged();
  }

  int chapter = 1;
  int _chapterSession = 0;

  int get maxPage;

  /// Total pages including chapter comments page (for internal page control).
  int get totalPages;

  int get maxChapter;

  bool get isLoading;

  String get cid;

  ComicType get type;

  void update();

  bool enablePageAnimation(String cid, ComicType type) => appdata.settings
      .getReaderSetting(cid, type.sourceKey, 'enablePageAnimation');

  _ImageViewController? _imageViewController;

  void onPageChanged();

  void setPage(int page) {
    // Prevent page change during animation
    if (_animationCount > 0 && _pendingPage != null && page != _pendingPage) {
      return;
    }
    this.page = page;
  }

  bool _validatePage(int page) {
    return page >= 1 && page <= totalPages;
  }

  /// Returns true if the page is changed
  bool toNextPage() {
    return toPage((_pendingPage ?? page) + 1);
  }

  /// Returns true if the page is changed
  bool toPrevPage() {
    return toPage((_pendingPage ?? page) - 1);
  }

  int _animationCount = 0;
  int _navigationId = 0;

  bool toPage(int page, {bool animate = true}) {
    if (_validatePage(page)) {
      if (page == (_pendingPage ?? this.page) &&
          page != 1 &&
          page != totalPages) {
        return false;
      }
      final navigationId = ++_navigationId;
      // Interrupt an earlier transition with a jump instead of overlapping it.
      final hasAnimation =
          animate && _animationCount == 0 && enablePageAnimation(cid, type);
      if (hasAnimation) {
        _pendingPage = page;
        _animationCount = 1;
        update();
        void finishAnimation() {
          if (navigationId != _navigationId) return;
          _animationCount = 0;
          _pendingPage = null;
          update();
        }

        _imageViewController!
            .animateToPage(page)
            .then(
              (_) {
                finishAnimation();
              },
              onError: (Object error, StackTrace stack) {
                finishAnimation();
                Log.error('Reader navigation', error, stack);
              },
            );
      } else {
        _animationCount = 0;
        _pendingPage = null;
        this.page = page;
        update();
        _imageViewController!.toPage(page);
      }
      return true;
    }
    return false;
  }

  bool get isPageAnimating => _animationCount > 0;

  bool _validateChapter(int chapter) {
    return chapter >= 1 && chapter <= maxChapter;
  }

  /// Returns true if the chapter is changed
  bool toNextChapter() {
    return toChapter(chapter + 1);
  }

  /// Returns true if the chapter is changed
  /// If [toLastPage] is true, the page will be set to the last page of the previous chapter.
  bool toPrevChapter({bool toLastPage = false}) {
    return toChapter(chapter - 1, toLastPage: toLastPage);
  }

  bool toChapter(int c, {bool toLastPage = false}) {
    if (_validateChapter(c) && !isLoading) {
      _chapterSession++;
      chapter = c;
      resetImageGrouping();
      page = 1;
      _jumpToLastPageOnLoad = toLastPage;
      update();
      return true;
    }
    return false;
  }

  Timer? autoPageTurningTimer;

  void autoPageTurning(String cid, ComicType type) {
    if (autoPageTurningTimer != null) {
      autoPageTurningTimer!.cancel();
      autoPageTurningTimer = null;
    } else {
      int interval = appdata.settings.getReaderSetting(
        cid,
        type.sourceKey,
        'autoPageTurningInterval',
      );
      autoPageTurningTimer = Timer.periodic(Duration(seconds: interval), (_) {
        if (page == maxPage) {
          autoPageTurningTimer!.cancel();
        }
        toNextPage();
      });
    }
  }
}

mixin class _ReaderWindow {
  bool isFullscreen = false;

  late WindowFrameController windowFrame;

  bool _isInit = false;

  void initReaderWindow() {
    if (!App.isDesktop || _isInit) return;
    windowFrame = WindowFrame.of(App.rootContext);
    windowFrame.addCloseListener(onWindowClose);
    _isInit = true;
  }

  void fullscreen() async {
    if (!App.isDesktop) return;
    await windowManager.hide();
    await windowManager.setFullScreen(!isFullscreen);
    await windowManager.show();
    isFullscreen = !isFullscreen;
    final rootContext = App.rootNavigatorKey.currentContext;
    if (rootContext != null && rootContext.mounted) {
      WindowFrame.of(rootContext).setWindowFrame(!isFullscreen);
    }
  }

  bool onWindowClose() {
    if (Navigator.of(App.rootContext).canPop()) {
      Navigator.of(App.rootContext).pop();
      return false;
    } else {
      return true;
    }
  }

  void disposeReaderWindow() {
    if (!App.isDesktop) return;
    windowFrame.removeCloseListener(onWindowClose);
  }
}

enum ReaderMode {
  galleryLeftToRight('galleryLeftToRight'),
  galleryRightToLeft('galleryRightToLeft'),
  galleryTopToBottom('galleryTopToBottom'),
  continuousTopToBottom('continuousTopToBottom'),
  continuousLeftToRight('continuousLeftToRight'),
  continuousRightToLeft('continuousRightToLeft');

  final String key;

  bool get isGallery => key.startsWith('gallery');

  bool get isContinuous => key.startsWith('continuous');

  const ReaderMode(this.key);

  static ReaderMode fromKey(String key) {
    for (var mode in values) {
      if (mode.key == key) {
        return mode;
      }
    }
    return galleryLeftToRight;
  }
}

abstract interface class _ImageViewController {
  void toPage(int page);

  Future<void> animateToPage(int page);

  void handleDoubleTap(Offset location);

  void handleLongPressDown(Offset location);

  void handleLongPressUp(Offset location);

  void handleKeyEvent(KeyEvent event);

  /// Returns true if the event is handled.
  bool handleOnTap(Offset location);

  Future<Uint8List?> getImageByOffset(Offset offset);

  String? getImageKeyByOffset(Offset offset);
}

Future<void> _saveReaderImage(
  BuildContext context, {
  required Uint8List data,
  required String filename,
}) async {
  try {
    await saveFile(data: data, filename: filename);
  } catch (e, s) {
    Log.error('Reader', 'Failed to save image: $e', s);
    if (context.mounted) {
      context.showMessage(message: formatUserError(e));
    }
  }
}
