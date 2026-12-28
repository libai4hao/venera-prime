import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/widgets.dart' show ChangeNotifier;
import 'package:flutter_saf/flutter_saf.dart';
import 'package:path/path.dart' as path_utils;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:xml/xml.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/background_tasks.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/download_scheduler.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/image_provider/local_cover_cache.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/init.dart';
import 'package:venera/network/download.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/natural_sort.dart';
import 'package:venera/utils/chapter_title_sort.dart';
import 'package:venera/utils/atomic_file.dart';

import 'local_library.dart';
import 'app.dart';
import 'history.dart';
import 'res.dart';

part 'local/local_models.dart';
part 'local/local_manager.dart';
part 'local/local_storage_location.dart';
part 'local/local_database.dart';
part 'local/local_scanner.dart';
part 'local/local_download_queue.dart';
part 'local/local_deletion.dart';
