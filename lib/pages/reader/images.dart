part of 'reader.dart';

class _ReaderImages extends StatefulWidget {
  const _ReaderImages({super.key});

  @override
  State<_ReaderImages> createState() => _ReaderImagesState();
}

class _ReaderImagesState extends State<_ReaderImages> {
  String? error;

  bool inProgress = false;

  late _ReaderState reader;

  @override
  void initState() {
    reader = context.reader;
    context.readerScaffold._gestureDetectorState?.resetChapterScroll();
    reader.isLoading = true;
    super.initState();
  }

  @override
  void dispose() {
    super.dispose();
    ImageDownloader.cancelAllLoadingImages();
  }

  /// Handle jumping to last page when _jumpToLastPageOnLoad is true
  void _handleJumpToLastPage() {
    if (reader._jumpToLastPageOnLoad) {
      reader._page = reader.maxPage;
      reader._alignContinuousChapterEnd = reader.mode.isContinuous;
      reader._jumpToLastPageOnLoad = false;
    }
  }

  void load() async {
    if (inProgress) return;
    inProgress = true;
    if (reader.type == ComicType.local ||
        (LocalManager().isDownloaded(
          reader.cid,
          reader.type,
          reader.chapter,
          reader.widget.chapters,
        ))) {
      try {
        var images = await LocalManager().getImages(
          reader.cid,
          reader.type,
          reader.chapter,
        );
        if (!mounted) return;
        setState(() {
          reader.showPages(reader.trim.apply(images));
          reader.resolveChapterNavigation();
          reader.isLoading = false;
          inProgress = false;
          _handleJumpToLastPage();
          Future.microtask(() {
            reader.updateHistory();
          });
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          error = formatUserError(e);
          reader.isLoading = false;
          inProgress = false;
        });
      }
    } else {
      var cp = reader.widget.chapters?.ids.elementAtOrNull(reader.chapter - 1);
      try {
        var res = await reader.type.comicSource!.loadComicPages!(
          reader.widget.cid,
          cp,
        );
        if (res.error) {
          if (!mounted) return;
          setState(() {
            error = res.errorMessage;
            reader.isLoading = false;
            inProgress = false;
          });
        } else {
          if (!mounted) return;
          setState(() {
            reader.showPages(reader.trim.apply(res.data));
            reader.resolveChapterNavigation();
            reader.isLoading = false;
            inProgress = false;
            _handleJumpToLastPage();
            Future.microtask(() {
              reader.updateHistory();
            });
          });
        }
      } catch (e) {
        if (!mounted) return;
        setState(() {
          error = formatUserError(e);
          reader.isLoading = false;
          inProgress = false;
        });
      }
    }
    context.readerScaffold.update();
  }

  @override
  Widget build(BuildContext context) {
    if (reader.isLoading) {
      load();
      return const Center(child: CircularProgressIndicator());
    } else if (error != null) {
      return GestureDetector(
        onTap: () {
          context.readerScaffold.openOrClose();
        },
        child: SizedBox.expand(
          child: NetworkError(
            message: error!,
            retry: () {
              setState(() {
                reader.isLoading = true;
                error = null;
              });
            },
          ),
        ),
      );
    } else {
      if (reader.mode.isGallery) {
        var showComments =
            appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'showChapterComments',
            ) ==
            true;
        var showCommentsAtEnd =
            appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'showChapterCommentsAtEnd',
            ) ==
            true;
        return _GalleryMode(
          key: Key(
            '${reader.mode.key}_${reader._galleryReload}_${reader.imagesPerPage}_${reader.twoPageSpread}_${reader.showSingleImageOnFirstPage()}_${reader.imageGroupingOffset}_${reader.imageGroupingAnchor}_${reader.spreadLayoutRevision}_${showComments}_$showCommentsAtEnd',
          ),
        );
      } else {
        return reader.waterfallEnabled
            ? _WaterfallMode(
                pageMargin: readerPageMargin(reader.cid, reader.type.sourceKey),
              )
            : _ContinuousMode(key: Key(reader.mode.key));
      }
    }
  }
}
