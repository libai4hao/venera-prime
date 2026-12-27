import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';

import 'support/temp_cleanup.dart';

void main() {
  test(
    'appdata persistence serializes saves and recovers after failure',
    () async {
      final root = await Directory.systemTemp.createTemp('appdata-persist-');
      App.dataPath = root.path;
      try {
        // Overlapping saves run in order; the later snapshot wins.
        appdata.settings['persistQueueTest'] = 'first';
        final first = appdata.saveData(false);
        appdata.settings['persistQueueTest'] = 'second';
        final second = appdata.saveData(false);
        await Future.wait([first, second]);
        final saved =
            jsonDecode(
                  File('${root.path}/appdata.json').readAsStringSync(),
                )['settings']['persistQueueTest']
                as String;
        expect(saved, 'second');

        // A failed save must not poison the queue for later writes.
        final blocker = File('${root.path}/not-a-directory')
          ..writeAsStringSync('x');
        App.dataPath = blocker.path;
        await expectLater(appdata.saveData(false), throwsA(anything));
        App.dataPath = root.path;
        appdata.settings['persistQueueTest'] = 'after-failure';
        await appdata.saveData(false);
        final recovered =
            jsonDecode(
                  File('${root.path}/appdata.json').readAsStringSync(),
                )['settings']['persistQueueTest']
                as String;
        expect(recovered, 'after-failure');

        // writeImplicitData queued before saveData must finish first.
        appdata.implicitData['persistQueueTest'] = 'implicit-first';
        appdata.writeImplicitData();
        appdata.settings['persistQueueTest'] = 'save-after-implicit';
        await appdata.saveData(false);
        final implicitFile = File('${root.path}/implicitData.json');
        expect(implicitFile.existsSync(), isTrue);
        expect(
          jsonDecode(implicitFile.readAsStringSync())['persistQueueTest'],
          'implicit-first',
        );

        appdata.implicitData['persistQueueTest'] = 'implicit-second';
        appdata.writeImplicitData();
        await appdata.flushPendingPersistence();
        expect(
          jsonDecode(implicitFile.readAsStringSync())['persistQueueTest'],
          'implicit-second',
        );
      } finally {
        appdata.settings['persistQueueTest'] = null;
        appdata.implicitData.remove('persistQueueTest');
        await deleteTempDir(root);
      }
    },
  );
}
