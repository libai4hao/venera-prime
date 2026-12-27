import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';

import 'support/temp_cleanup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'favorite folder names are quoted and validated across SQL paths',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'venera-favorites-table-',
      );
      App.dataPath = directory.path;
      const pathProviderChannel = MethodChannel(
        'plugins.flutter.io/path_provider',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            pathProviderChannel,
            (_) async => directory.path,
          );

      final manager = LocalFavoritesManager();
      manager.close();
      await manager.init();
      final special = "O'Reilly";
      manager.createFolder(special);
      manager.createFolder('Archive');
      expect(
        () => manager.createFolder('bad"name'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => manager.createFolder('bad\nname'),
        throwsA(isA<FormatException>()),
      );

      final comic = FavoriteItem(
        id: 'comic-1',
        name: 'Comic 1',
        coverPath: 'cover-1',
        author: 'Author',
        type: const ComicType(123),
        tags: const ['language:english'],
      );
      manager.addComic(special, comic);
      expect(manager.search('Comic'), hasLength(1));

      manager.moveFavorite(special, 'Archive', comic.id, comic.type);
      expect(manager.getFolderComics(special), isEmpty);
      expect(manager.getFolderComics('Archive'), hasLength(1));

      manager.batchCopyFavorites('Archive', special, [comic]);
      expect(manager.getFolderComics(special), hasLength(1));

      manager.batchMoveFavoritesToFolders('Archive', [special], [comic]);
      expect(manager.getFolderComics('Archive'), isEmpty);
      expect(manager.getFolderComics(special), hasLength(1));

      manager.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      await deleteTempDir(directory);
    },
  );
}
