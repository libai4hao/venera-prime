import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/favorite_settings.dart';
import 'package:venera/foundation/image_provider/local_favorite_image.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/init.dart';
import 'package:venera/pages/follow_updates_page.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';
import 'dart:io';

import 'app.dart';
import 'comic_source/comic_source.dart';
import 'comic_type.dart';

part 'favorites/favorite_models.dart';
part 'favorites/local_favorites_manager.dart';
part 'favorites/local_favorites_folders.dart';
part 'favorites/local_favorites_comics.dart';
part 'favorites/local_favorites_updates.dart';
part 'favorites/local_favorites_transfer.dart';
