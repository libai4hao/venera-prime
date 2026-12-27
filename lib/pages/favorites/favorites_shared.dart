/// Shared constants and controller contract for the favorites pages.
const kFavoritesLeftBarWidth = 256.0;

const kFavoritesTwoPanelChangeWidth = 720.0;

const kLocalAllFolderLabel = '^_^[%local_all%]^_^';

abstract interface class FolderList {
  void update();

  void updateFolders();
}
