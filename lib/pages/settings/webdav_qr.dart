part of 'settings_page.dart';

Future<String?> _confirmOverwriteNewerRemote(
  BuildContext context,
  String message,
) {
  final detail = message.replaceFirst(DataSync.remoteNewerPrefix, '').trim();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text("Remote backup is newer".tl),
      content: Text(
        "A newer backup already exists on WebDAV (@detail).\n\nUploading now will advance the version and may prune today's previous backup. Download first to stay safe, or confirm overwrite."
            .tlParams({'detail': detail}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text("Cancel".tl),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'upload'),
          child: Text("Upload anyway".tl),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, 'download'),
          child: Text("Download".tl),
        ),
      ],
    ),
  );
}

Future<String?> _showWebdavPostScanDialog(BuildContext context, String url) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text("WebDAV configuration imported".tl),
      content: Text(
        "WebDAV URL:\n@url\n\nChoose whether to upload local data, download remote data, or skip syncing for now."
            .tlParams({'url': url}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'skip'),
          child: Text("Skip".tl),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'upload'),
          child: Text("Upload".tl),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, 'download'),
          child: Text("Download".tl),
        ),
      ],
    ),
  );
}

Future<bool> _promptAndSyncWebdavAfterQr(
  BuildContext context,
  _WebdavQrConfig config,
) async {
  final action = await _showWebdavPostScanDialog(context, config.url);
  if (!context.mounted) return false;
  if (action == null || action == 'skip') {
    appdata.implicitData['webdavAutoSync'] = false;
    appdata.writeImplicitData();
    context.showMessage(
      message:
          "WebDAV configuration imported (auto-sync paused to prevent overwriting remote backups)."
              .tl,
    );
    return true;
  }
  final sync = DataSync();
  var chosen = action;
  var allowOverwrite = false;
  while (true) {
    final loading = showLoadingDialog(
      App.rootContext,
      message:
          (chosen == 'upload' ? 'Uploading data...' : 'Downloading data...').tl,
      trackTask: false,
    );
    Res<bool> res;
    try {
      res = chosen == 'upload'
          ? await sync.uploadData(
              force: true,
              allowOverwriteNewer: allowOverwrite,
            )
          : await sync.downloadData();
    } catch (e) {
      loading.close();
      if (context.mounted) {
        context.showMessage(message: formatUserError(e));
      }
      return false;
    }
    loading.close();
    if (!context.mounted) return false;
    if (res.error &&
        chosen == 'upload' &&
        DataSync.isRemoteNewerError(res.errorMessage)) {
      final decision = await _confirmOverwriteNewerRemote(
        context,
        res.errorMessage!,
      );
      if (!context.mounted) return false;
      if (decision == 'download') {
        chosen = 'download';
        continue;
      }
      if (decision == 'upload') {
        allowOverwrite = true;
        continue;
      }
      return false;
    }
    if (res.error) {
      context.showMessage(message: res.errorMessage ?? "Sync failed".tl);
      return false;
    }
    if (config.autoSync) {
      appdata.implicitData['webdavAutoSync'] = true;
      appdata.writeImplicitData();
    }
    context.showMessage(
      message:
          (chosen == 'upload' ? 'Upload completed' : 'Download completed').tl,
    );
    return true;
  }
}

void _showWebdavConfigQrCodeDialog(
  BuildContext context,
  _WebdavQrConfig config,
) {
  var data = config.toQrData();
  showDialog(
    context: context,
    builder: (context) {
      return ContentDialog(
        title: "WebDAV config QR code".tl,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              "Scan this QR code on another device to import the WebDAV configuration."
                  .tl,
            ).paddingHorizontal(16),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: QrImageView(
                data: data,
                version: QrVersions.auto,
                size: math.min(context.width - 96, 280),
                backgroundColor: Colors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
              ),
            ).toCenter(),
            const SizedBox(height: 12),
            Text(
              "The QR code contains your WebDAV password. Only show it to trusted devices."
                  .tl,
              style: ts.s14,
            ).paddingHorizontal(16),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: data));
              context.showMessage(message: "Copied to clipboard".tl);
            },
            child: Text("Copy".tl),
          ),
          TextButton(onPressed: context.pop, child: Text("Close".tl)),
        ],
      );
    },
  );
}

class _WebdavQrConfig {
  const _WebdavQrConfig({
    required this.url,
    required this.user,
    required this.pass,
    required this.disableSync,
    required this.autoSync,
  });

  static const _type = "venera.webdav";
  static const _version = 1;

  final String url;
  final String user;
  final String pass;
  final String disableSync;
  final bool autoSync;

  bool get isValid => url.trim().isNotEmpty;

  factory _WebdavQrConfig.fromCurrentSettings() {
    var configs = appdata.settings['webdav'];
    var url = "";
    var user = "";
    var pass = "";
    if (configs is List && configs.whereType<String>().length == 3) {
      url = configs[0];
      user = configs[1];
      pass = configs[2];
    }
    var disableSync = appdata.settings['disableSyncFields'];
    return _WebdavQrConfig(
      url: url,
      user: user,
      pass: pass,
      disableSync: disableSync is String ? disableSync : "",
      autoSync: appdata.implicitData['webdavAutoSync'] ?? true,
    );
  }

  factory _WebdavQrConfig.fromFields({
    required String url,
    required String user,
    required String pass,
    required String disableSync,
    required bool autoSync,
  }) {
    return _WebdavQrConfig(
      url: url,
      user: user,
      pass: pass,
      disableSync: disableSync,
      autoSync: autoSync,
    );
  }

  String toQrData() {
    return jsonEncode({
      "type": _type,
      "version": _version,
      "webdav": {
        "url": url,
        "user": user,
        "pass": pass,
        "autoSync": autoSync,
        "disableSyncFields": disableSync,
      },
    });
  }

  static _WebdavQrConfig? tryParse(String data) {
    try {
      var json = jsonDecode(data);
      if (json is! Map ||
          json["type"] != _type ||
          json["version"] != _version ||
          json["webdav"] is! Map) {
        return null;
      }
      var webdav = json["webdav"] as Map;
      var url = webdav["url"];
      var user = webdav["user"];
      var pass = webdav["pass"];
      if (url is! String || user is! String || pass is! String) {
        return null;
      }
      var disableSync = webdav["disableSyncFields"];
      var autoSync = webdav["autoSync"];
      return _WebdavQrConfig(
        url: url,
        user: user,
        pass: pass,
        disableSync: disableSync is String ? disableSync : "",
        autoSync: autoSync is bool ? autoSync : true,
      );
    } catch (_) {
      return null;
    }
  }
}

class _WebdavQrScannerPage extends StatefulWidget {
  const _WebdavQrScannerPage();

  @override
  State<_WebdavQrScannerPage> createState() => _WebdavQrScannerPageState();
}

class _WebdavQrScannerPageState extends State<_WebdavQrScannerPage> {
  final controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );

  bool handled = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void handleDetect(BarcodeCapture capture) {
    if (handled) {
      return;
    }
    for (var barcode in capture.barcodes) {
      var data = barcode.rawValue;
      if (data == null) {
        continue;
      }
      var config = _WebdavQrConfig.tryParse(data);
      if (config == null || !config.isValid) {
        context.showMessage(message: "Invalid WebDAV config QR code.".tl);
        continue;
      }
      handled = true;
      controller.stop();
      context.pop(config);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: Appbar(title: Text("Scan WebDAV config QR code".tl)),
      body: Stack(
        children: [
          MobileScanner(
            controller: controller,
            onDetect: handleDetect,
            onDetectError: (error, stackTrace) {
              context.showMessage(message: formatUserError(error));
            },
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              color: Colors.black.withValues(alpha: 0.6),
              child: Text(
                "Point the camera at a Venera WebDAV config QR code.".tl,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
