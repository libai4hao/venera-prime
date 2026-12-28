part of 'reader.dart';

extension _ReaderScaffoldBars on _ReaderScaffoldState {
  Widget buildTop() {
    final epName = context.reader.widget.chapters?.titles.elementAtOrNull(
      context.reader.chapter - 1,
    );

    return BlurEffect(
      child: Container(
        padding: EdgeInsets.only(top: context.padding.top),
        decoration: BoxDecoration(
          color: context.colorScheme.surface.toOpacity(0.92),
          border: Border(
            bottom: BorderSide(color: Colors.grey.toOpacity(0.5), width: 0.5),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          child: Row(
            children: [
              const SizedBox(width: 8),
              const BackButton(),
              const SizedBox(width: 8),
              Expanded(
                child: epName == null
                    ? Text(
                        context.reader.widget.name.displayText,
                        style: ts.s18,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            context.reader.widget.name.displayText,
                            style: ts.s16,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            epName.displayText,
                            style: ts.s12,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
              ),
              const SizedBox(width: 8),
              if (shouldShowChapterComments())
                Tooltip(
                  message: "Chapter Comments".tl,
                  child: IconButton(
                    icon: const Icon(Icons.comment),
                    onPressed: openChapterComments,
                  ),
                ),
              IconButton(
                tooltip: 'Reload'.tl,
                icon: const Icon(Icons.refresh),
                onPressed: context.reader.isLoading
                    ? null
                    : () async {
                        await context.reader.reloadVisibleImages();
                      },
              ),
              Tooltip(
                message: "Settings".tl,
                child: IconButton(
                  icon: const Icon(Icons.settings),
                  onPressed: openSetting,
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }

  bool isLiked() {
    return ImageFavoriteManager().has(
      context.reader.cid,
      context.reader.type.sourceKey,
      context.reader.eid,
      context.reader.page + context.reader.chapterPages.offset,
      context.reader.chapter,
    );
  }

  void addImageFavorite() async {
    try {
      String id = context.reader.cid;
      int ep = context.reader.chapter;
      String eid = context.reader.eid;
      String title = context.reader.history!.title;
      String subTitle = context.reader.history!.subtitle;
      int maxPage = context.reader.chapterPages.original.length;
      int? page = await selectImage();
      if (page == null) return;
      if (!mounted) return;
      page += 1 + context.reader.chapterPages.offset;
      String sourceKey = context.reader.type.sourceKey;
      String imageKey = context.reader.chapterPages.original[page - 1];
      List<String> tags = context.reader.widget.tags;
      String author = context.reader.widget.author;

      var epName =
          context.reader.widget.chapters?.titles.elementAtOrNull(
            context.reader.chapter - 1,
          ) ??
          "E${context.reader.chapter}";
      var translatedTags = tags.map((e) => e.translateTagsToCN).toList();

      if (isLiked()) {
        if (page == firstPage) {
          showToast(
            message: "The cover cannot be uncollected here".tl,
            context: context,
          );
          return;
        }
        ImageFavoriteManager().deleteImageFavorite([
          ImageFavorite(page, imageKey, null, eid, id, ep, sourceKey, epName),
        ]);
        showToast(
          message: "Uncollected the image".tl,
          context: context,
          seconds: 1,
        );
      } else {
        var imageFavoritesComic =
            ImageFavoriteManager().find(id, sourceKey) ??
            ImageFavoritesComic(
              id,
              [],
              title,
              sourceKey,
              tags,
              translatedTags,
              DateTime.now(),
              author,
              {},
              subTitle,
              maxPage,
            );
        ImageFavorite imageFavorite = ImageFavorite(
          page,
          imageKey,
          null,
          eid,
          id,
          ep,
          sourceKey,
          epName,
        );
        ImageFavoritesEp? imageFavoritesEp = imageFavoritesComic
            .imageFavoritesEp
            .firstWhereOrNull((e) {
              return e.ep == ep;
            });
        if (imageFavoritesEp == null) {
          if (page != firstPage) {
            var copy = imageFavorite.copyWith(
              page: firstPage,
              isAutoFavorite: true,
              imageKey: context.reader.chapterPages.original[0],
            );
            // 不是第一页的话, 自动塞一个封面进去
            imageFavoritesEp = ImageFavoritesEp(
              eid,
              ep,
              [copy, imageFavorite],
              epName,
              maxPage,
            );
          } else {
            imageFavoritesEp = ImageFavoritesEp(
              eid,
              ep,
              [imageFavorite],
              epName,
              maxPage,
            );
          }
          imageFavoritesComic.imageFavoritesEp.add(imageFavoritesEp);
        } else {
          if (imageFavoritesEp.eid != eid) {
            // 空字符串说明是从pica导入的, 那我们就手动刷一遍保证一致
            if (imageFavoritesEp.eid == "") {
              imageFavoritesEp.eid = eid;
            } else {
              // 避免多章节漫画源的章节顺序发生变化, 如果情况比较多, 做一个以eid为准更新ep的功能
              showToast(
                message:
                    "The chapter order of the comic may have changed, temporarily not supported for collection"
                        .tl,
                context: context,
              );
              return;
            }
          }
          imageFavoritesEp.imageFavorites.add(imageFavorite);
        }

        ImageFavoriteManager().addOrUpdateOrDelete(imageFavoritesComic);
        showToast(
          message: "Successfully collected".tl,
          context: context,
          seconds: 1,
        );
      }
      update();
    } catch (e, stackTrace) {
      Log.error("Image Favorite", e, stackTrace);
      if (mounted) {
        showToast(message: formatUserError(e), context: context, seconds: 1);
      }
    }
  }

  Widget buildBottom() {
    // Use maxPage for display (excluding chapter comments page)
    final displayPage = context.reader.page.clamp(1, context.reader.maxPage);
    var text = "E${context.reader.chapter} : P$displayPage";
    if (context.reader.widget.chapters == null) {
      text = "P$displayPage";
    }

    final buttons = [
      if (context.reader.twoPageSpread)
        PopupMenuButton<String>(
          key: const Key('reader-spread-options'),
          tooltip: 'Spread layout'.tl,
          icon: const Icon(Icons.menu_book_outlined),
          enabled: context.reader.canShiftImages,
          onSelected: (value) {
            final parts = value.split(':');
            context.reader.setSpreadOverride(
              parts.first == 'auto' ? null : parts.first,
              imageIndex: parts.length > 1 ? int.tryParse(parts[1]) : null,
            );
            update();
          },
          itemBuilder: (context) {
            final (start, end) = this.context.reader.imageLayout.range(
              this.context.reader.page,
            );
            return [
              if (end - start == 2)
                CheckedPopupMenuItem<String>(
                  value: 'pair',
                  checked: this.context.reader.joinedSpreadPairs.contains(
                    start,
                  ),
                  child: Text('Keep these pages as a spread'.tl),
                ),
              for (var index = start; index < end; index++) ...[
                PopupMenuItem(
                  value: 'spread:$index',
                  child: Text(
                    'P${index + 1}: ${"Show image across both pages".tl}',
                  ),
                ),
                PopupMenuItem(
                  value: 'page:$index',
                  child: Text('P${index + 1}: ${"Treat image as one page".tl}'),
                ),
              ],
              PopupMenuItem(
                value: 'auto',
                child: Text('Reset spread layout'.tl),
              ),
            ];
          },
        ),
      IconButton(
        key: const Key('reader-page-margin-toggle'),
        tooltip: 'Page margin'.tl,
        isSelected: _showPageMargin,
        icon: const Icon(Icons.horizontal_distribute),
        onPressed: () => _notifyState(() => _showPageMargin = !_showPageMargin),
      ),
      if (context.reader.imagesPerPage > 1) ...[
        IconButton(
          key: const Key('reader-previous-image'),
          tooltip: 'Previous image'.tl,
          icon: Icon(
            context.reader.mode == ReaderMode.galleryTopToBottom
                ? Icons.arrow_upward
                : isReversed
                ? Icons.arrow_forward
                : Icons.arrow_back,
          ),
          onPressed:
              context.reader.canShiftImages &&
                  context.reader.imageLayout.range(context.reader.page).$1 > 0
              ? () => context.reader.shiftImage(-1)
              : null,
        ),
        IconButton(
          key: const Key('reader-next-image'),
          tooltip: 'Next image'.tl,
          icon: Icon(
            context.reader.mode == ReaderMode.galleryTopToBottom
                ? Icons.arrow_downward
                : isReversed
                ? Icons.arrow_back
                : Icons.arrow_forward,
          ),
          onPressed:
              context.reader.canShiftImages &&
                  context.reader.imageLayout.range(context.reader.page).$1 <
                      context.reader.images!.length - 1
              ? () => context.reader.shiftImage(1)
              : null,
        ),
      ],
      Tooltip(
        message: "Collect the image".tl,
        child: IconButton(
          icon: Icon(isLiked() ? Icons.favorite : Icons.favorite_border),
          onPressed: addImageFavorite,
        ),
      ),
      if (App.isDesktop)
        Tooltip(
          message: "${"Full Screen".tl}(F12)",
          child: IconButton(
            icon: const Icon(Icons.fullscreen),
            onPressed: () {
              context.reader.fullscreen();
            },
          ),
        ),
      if (App.isAndroid)
        Tooltip(
          message: "Screen Rotation".tl,
          child: IconButton(
            icon: () {
              return switch (rotation) {
                ReaderOrientationMode.automatic => const Icon(
                  Icons.screen_rotation,
                ),
                ReaderOrientationMode.portrait => const Icon(
                  Icons.screen_lock_portrait,
                ),
                ReaderOrientationMode.landscape => const Icon(
                  Icons.screen_lock_landscape,
                ),
              };
            }.call(),
            onPressed: () {
              _notifyState(() {
                rotation = rotation.next;
              });
              unawaited(ReaderOrientationSystem.apply(rotation));
              if (_rememberOrientation) {
                ReaderOrientationMemory.remember(
                  comicId: context.reader.cid,
                  sourceKey: context.reader.type.sourceKey,
                  mode: rotation,
                );
              }
            },
          ),
        ),
      Tooltip(
        message: "Auto Page Turning".tl,
        child: IconButton(
          icon: context.reader.autoPageTurningTimer != null
              ? const Icon(Icons.timer)
              : const Icon(Icons.timer_sharp),
          onPressed: () {
            context.reader.autoPageTurning(
              context.reader.cid,
              context.reader.type,
            );
            update();
          },
        ),
      ),
      if (context.reader.widget.chapters != null)
        Tooltip(
          message: "Chapters".tl,
          child: IconButton(
            icon: const Icon(Icons.library_books),
            onPressed: openChapterDrawer,
          ),
        ),
      Tooltip(
        message: "Save Image".tl,
        child: IconButton(
          icon: const Icon(Icons.download),
          onPressed: saveCurrentImage,
        ),
      ),
      Tooltip(
        message: "Share".tl,
        child: IconButton(icon: const Icon(Icons.share), onPressed: share),
      ),
    ];

    Widget child = SizedBox(
      height: bottomBarHeight,
      child: Column(
        children: [
          if (_showPageMargin && !compactLandscape) buildPageMargin(),
          if (!compactLandscape) const SizedBox(height: 8),
          Row(
            children: [
              if (_showPageMargin && compactLandscape)
                Expanded(child: buildPageMargin()),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: () => !isReversed
                    ? !context.reader.isFirstChapterOfGroup
                          ? context.reader.toPrevChapter()
                          : context.reader.toPage(1)
                    : !context.reader.isLastChapterOfGroup
                    ? context.reader.toNextChapter()
                    : context.reader.toPage(context.reader.maxPage),
                icon: const Icon(Icons.first_page),
              ),
              SizedBox(
                width: 58,
                child: Text(
                  "$displayPage/${context.reader.maxPage}",
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              Expanded(child: buildSlider()),
              IconButton.filledTonal(
                onPressed: () => !isReversed
                    ? !context.reader.isLastChapterOfGroup
                          ? context.reader.toNextChapter()
                          : context.reader.toPage(context.reader.maxPage)
                    : !context.reader.isFirstChapterOfGroup
                    ? context.reader.toPrevChapter()
                    : context.reader.toPage(1),
                icon: const Icon(Icons.last_page),
              ),
              const SizedBox(width: 8),
            ],
          ),
          LayoutBuilder(
            builder: (context, constrains) {
              final small = (constrains.maxWidth - buttons.length * 50) < 120;
              final row = Row(
                mainAxisSize: small ? MainAxisSize.min : MainAxisSize.max,
                children: [
                  if (!small)
                    Container(
                      height: 24,
                      padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Center(child: Text(text)),
                    ).paddingLeft(16),
                  if (!small) const Spacer(),
                  for (var button in buttons)
                    if (!small) button.paddingHorizontal(4) else button,
                  if (!small) const SizedBox(width: 4),
                ],
              );
              return small
                  ? SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: row,
                    )
                  : row;
            },
          ),
        ],
      ),
    );

    return BlurEffect(
      child: Container(
        decoration: BoxDecoration(
          color: context.colorScheme.surface.toOpacity(0.92),
          border: isOpen
              ? Border(
                  top: BorderSide(
                    color: Colors.grey.toOpacity(0.5),
                    width: 0.5,
                  ),
                )
              : null,
        ),
        padding: EdgeInsets.only(bottom: context.padding.bottom),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}
