import 'dart:async';
import 'dart:convert';
import 'package:path/path.dart' as paths;

import 'package:flutter_saf/flutter_saf.dart' show AndroidDirectory;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show ChangeNotifier;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/background_tasks.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/download_debug_stats.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/error_message.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/archive_security.dart';

import 'file_downloader.dart';
import 'download_page.dart';

part 'download/download_failure.dart';
part 'download/download_task.dart';
part 'download/images_download_task.dart';
part 'download/download_retry.dart';
part 'download/image_download_wrapper.dart';
part 'download/transfer_speed_mixin.dart';
part 'download/archive_download_task.dart';
part 'download/images_download_task_staging.dart';
part 'download/images_download_task_planning.dart';
part 'download/images_download_task_lifecycle.dart';
part 'download/images_download_task_resume.dart';
