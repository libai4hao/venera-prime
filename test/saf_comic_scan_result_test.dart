import 'package:flutter_test/flutter_test.dart';
import 'package:venera/utils/io.dart';

void main() {
  test('SafComicScanResult parses page counts', () {
    final result = SafComicScanResult.fromMap({
      'invalid': false,
      'rootImages': ['cover.jpg', '001.jpg'],
      'chapterFirstImages': {'ch1': '001.jpg'},
      'rootPageCount': 1,
      'chapterPageCount': 5,
    });

    expect(result.rootImages, ['cover.jpg', '001.jpg']);
    expect(result.chapterFirstImages, {'ch1': '001.jpg'});
    expect(result.rootPageCount, 1);
    expect(result.chapterPageCount, 5);
  });

  test('SafComicScanResult defaults page counts when omitted', () {
    final result = SafComicScanResult.fromMap({
      'invalid': false,
      'rootImages': ['cover.jpg'],
      'chapterFirstImages': <String, String>{},
    });

    expect(result.rootPageCount, 0);
    expect(result.chapterPageCount, 0);
  });
}
