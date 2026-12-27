import 'package:flutter/widgets.dart';

/// Shared constants and controller contract for the favorites pages.
const kFavoritesLeftBarWidth = 256.0;

const kFavoritesTwoPanelChangeWidth = 720.0;

const kLocalAllFolderLabel = '^_^[%local_all%]^_^';

abstract interface class FolderList {
  void update();

  void updateFolders();
}

abstract interface class FavoritesPageController {
  String? get folder;

  bool get isNetwork;

  bool get isFolderShortcut;

  FolderList? get folderList;

  set folderList(FolderList? value);

  Widget buildLeading(BuildContext context);

  void setFolder(bool isNetwork, String? folder);

  VoidCallback? folderTitleTapAction(BuildContext context);

  void showFolderSelector();
}

class FavoritesPageScope extends InheritedWidget {
  const FavoritesPageScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final FavoritesPageController controller;

  static FavoritesPageController of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<FavoritesPageScope>();
    assert(scope != null, 'FavoritesPageScope not found in context');
    return scope!.controller;
  }

  static FavoritesPageController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<FavoritesPageScope>();
    assert(scope != null, 'FavoritesPageScope not found in context');
    return scope!.controller;
  }

  @override
  bool updateShouldNotify(FavoritesPageScope oldWidget) {
    return oldWidget.controller != controller;
  }
}
