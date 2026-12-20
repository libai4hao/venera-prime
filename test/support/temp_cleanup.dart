import 'dart:io';

/// 删除测试用临时目录。
///
/// Windows 上文件句柄释放有延迟，直接删除会抛 PathAccessException；这里重试若干轮，
/// 仍被占用就跳过（把目录留给系统临时目录清理），避免清理动作把用例判成失败。
Future<void> deleteTempDir(Directory dir) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    if (!dir.existsSync()) return;
    try {
      dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
  // ignore: avoid_print
  print('临时目录仍被占用，跳过删除：${dir.path}');
}
