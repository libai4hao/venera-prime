import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorite_folder_title_action.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/init.dart';
import 'package:venera/pages/favorites/favorites_overview.dart';
import 'package:venera/pages/favorites/favorites_shared.dart';
import 'package:venera/pages/favorites/local_favorites_page.dart';
import 'package:venera/pages/favorites/network_favorites_page.dart';
import 'package:venera/pages/favorites/side_bar.dart';
import 'package:venera/utils/translations.dart';

export 'package:venera/pages/favorites/favorite_actions.dart';
export 'package:venera/pages/favorites/favorites_shared.dart';
export 'package:venera/pages/favorites/network_favorites_page.dart'
    show NetworkFavoritePage;

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key, this.initialLocalFolder});

  final String? initialLocalFolder;

  @override
  State<FavoritesPage> createState() => FavoritesPageState();
}

class FavoritesPageState extends State<FavoritesPage>
    implements FavoritesPageController {
  String? _folder;

  bool _isNetwork = false;

  bool _openLocalSearch = false;

  FolderList? _folderList;

  @override
  String? get folder => _folder;

  @override
  bool get isNetwork => _isNetwork;

  @override
  FolderList? get folderList => _folderList;

  @override
  set folderList(FolderList? value) => _folderList = value;

  // Home shortcuts are pushed routes, not the persistent Favorites tab.
  @override
  bool get isFolderShortcut => widget.initialLocalFolder != null;

  @override
  Widget buildLeading(BuildContext context) {
    if (isFolderShortcut) {
      return IconButton(
        tooltip: 'Back'.tl,
        icon: const Icon(Icons.arrow_back),
        onPressed: () => Navigator.maybePop(context),
      );
    }
    return context.width <= kFavoritesTwoPanelChangeWidth
        ? IconButton(
            tooltip: 'Folders'.tl,
            icon: const Icon(Icons.menu),
            color: context.colorScheme.primary,
            onPressed: showFolderSelector,
          )
        : const SizedBox();
  }

  @override
  void setFolder(bool isNetwork, String? folder) {
    setState(() {
      _isNetwork = isNetwork;
      _folder = folder;
      _openLocalSearch = false;
    });
    _saveFolderSelection(isNetwork, folder);
  }

  void searchLocalFavorites() {
    setState(() {
      _isNetwork = false;
      _folder = kLocalAllFolderLabel;
      _openLocalSearch = true;
    });
    _saveFolderSelection(false, kLocalAllFolderLabel);
  }

  @override
  VoidCallback? folderTitleTapAction(BuildContext context) {
    final action = FavoriteFolderTitleAction.fromStorage(
      appdata.settings['favoriteFolderTitleAction'],
    );
    if (action == FavoriteFolderTitleAction.returnToOverview) {
      return () => setFolder(false, null);
    }
    return context.width < kFavoritesTwoPanelChangeWidth
        ? showFolderSelector
        : null;
  }

  void _saveFolderSelection(bool isNetwork, String? folder) {
    folderList?.update();
    appdata.implicitData['favoriteFolder'] = {
      'name': folder,
      'isNetwork': isNetwork,
    };
    appdata.writeImplicitData();
  }

  void _onComicSourcesChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void initState() {
    var data = appdata.implicitData['favoriteFolder'];
    if (data != null) {
      _folder = data['name'];
      _isNetwork = data['isNetwork'] ?? false;
    }
    if (widget.initialLocalFolder != null) {
      _folder = widget.initialLocalFolder;
      _isNetwork = false;
    }
    if (_folder != null &&
        !_isNetwork &&
        !LocalFavoritesManager().existsFolder(_folder!)) {
      _folder = null;
    }
    ComicSourceManager().addListener(_onComicSourcesChanged);
    super.initState();
  }

  @override
  void dispose() {
    ComicSourceManager().removeListener(_onComicSourcesChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = FavoritesPageScope(
      controller: this,
      child: IconTheme(
        data: IconThemeData(color: Theme.of(context).colorScheme.secondary),
        child: Stack(
          children: [
            AnimatedPositioned(
              left: context.width <= kFavoritesTwoPanelChangeWidth
                  ? -kFavoritesLeftBarWidth
                  : 0,
              top: 0,
              bottom: 0,
              duration: const Duration(milliseconds: 200),
              child: (const FavoritesSideBar()).fixWidth(
                kFavoritesLeftBarWidth,
              ),
            ),
            Positioned(
              top: 0,
              left: context.width <= kFavoritesTwoPanelChangeWidth
                  ? 0
                  : kFavoritesLeftBarWidth,
              right: 0,
              bottom: 0,
              child: buildBody(),
            ),
          ],
        ),
      ),
    );
    final handlesNetworkBack = !isFolderShortcut && folder != null && isNetwork;
    return PopScope(
      canPop: !handlesNetworkBack,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && handlesNetworkBack) {
          setFolder(false, null);
        }
      },
      child: body,
    );
  }

  @override
  void showFolderSelector() {
    Navigator.of(App.rootContext).push(PageRouteBuilder(
      barrierDismissible: true,
      fullscreenDialog: true,
      opaque: false,
      barrierColor: Colors.black.toOpacity(0.36),
      pageBuilder: (context, animation, secondary) {
        return Align(
          alignment: Alignment.centerLeft,
          child: Material(
            child: SizedBox(
              width: min(300, context.width - 16),
              child: FavoritesSideBar(
                withAppbar: true,
                favPage: this,
                onSelected: () {
                  context.pop();
                },
              ),
            ),
          ),
        );
      },
      transitionsBuilder: (context, animation, secondary, child) {
        var offset =
            Tween<Offset>(begin: const Offset(-1, 0), end: const Offset(0, 0));
        return SlideTransition(
          position: offset.animate(CurvedAnimation(
            parent: animation,
            curve: Curves.fastOutSlowIn,
          )),
          child: child,
        );
      },
    ));
  }

  Widget buildBody() {
    if (folder == null) {
      return FavoritesOverview(
        onShowFolders: showFolderSelector,
        onOpenLocalSearch: searchLocalFavorites,
      );
    }
    if (!isNetwork) {
      return LocalFavoritesPage(
        folder: folder!,
        initialSearch: _openLocalSearch,
        key: PageStorageKey(
          "local_${folder}_${_openLocalSearch ? 'search' : 'browse'}",
        ),
      );
    } else {
      var favoriteData = getFavoriteDataOrNull(folder!);
      if (favoriteData == null) {
        if (ComicSourceManager().isInitializing) {
          return const Material(
            child: DelayedProgressIndicator(),
          );
        }
        if (ComicSourceManager().hasInitializationError) {
          return NetworkError(
            message: "${'Initialize comic sources'.tl}: ${'Failed'.tl}",
            retry: () {
              unawaited(
                ensureComicSourcesInitialized().catchError((
                  Object error,
                  StackTrace stack,
                ) {
                  Log.error('Favorites', error, stack);
                }),
              );
            },
            withAppbar: false,
          );
        }
        _folder = null;
        _isNetwork = false;
        return buildBody();
      } else {
        return NetworkFavoritePage(favoriteData,
            key: PageStorageKey("network_$folder"));
      }
    }
  }
}
