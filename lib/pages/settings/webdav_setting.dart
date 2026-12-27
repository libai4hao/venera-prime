part of 'settings_page.dart';

Future<void> showWebdavSettings(BuildContext context) =>
    showPopUpWidget<void>(context, const _WebdavSetting());

class _WebdavSetting extends StatefulWidget {
  const _WebdavSetting();

  @override
  State<_WebdavSetting> createState() => _WebdavSettingState();
}

class _WebdavSettingState extends State<_WebdavSetting> {
  String url = "";
  String user = "";
  String pass = "";
  String disableSync = "";

  bool autoSync = true;

  bool isTesting = false;
  bool upload = true;

  @override
  void initState() {
    super.initState();
    if (appdata.settings['webdav'] is! List) {
      appdata.settings['webdav'] = [];
    }
    final rawDisableSync = appdata.settings['disableSyncFields'];
    if (rawDisableSync is String && rawDisableSync.trim().isNotEmpty) {
      disableSync = rawDisableSync;
    }
    var configs = appdata.settings['webdav'] as List;
    if (configs.length != 3 || configs.any((value) => value is! String)) {
      return;
    }
    url = configs[0];
    user = configs[1];
    pass = configs[2];
    autoSync = appdata.implicitData['webdavAutoSync'] ?? true;
  }

  void onAutoSyncChanged(bool value) {
    setState(() {
      autoSync = value;
    });
  }

  _WebdavQrConfig get currentConfig => _WebdavQrConfig.fromFields(
    url: url,
    user: user,
    pass: pass,
    disableSync: disableSync,
    autoSync: autoSync,
  );

  void showQrCode() {
    var config = currentConfig;
    if (!config.isValid) {
      context.showMessage(message: "WebDAV is not configured.".tl);
      return;
    }
    _showWebdavConfigQrCodeDialog(context, config);
  }

  Future<void> scanQrCode() async {
    if (App.isWindows || App.isLinux) {
      context.showMessage(
        message: "QR scanning is not supported on this platform.".tl,
      );
      return;
    }
    var config = await context.to<_WebdavQrConfig>(
      () => const _WebdavQrScannerPage(),
    );
    if (!mounted || config == null) {
      return;
    }
    setState(() {
      url = config.url;
      user = config.user;
      pass = config.pass;
      disableSync = config.disableSync;
      autoSync = false;
    });
    appdata.settings['webdav'] = [config.url, config.user, config.pass];
    appdata.settings['disableSyncFields'] = config.disableSync;
    appdata.implicitData['webdavAutoSync'] = false;
    appdata.writeImplicitData();
    await appdata.saveData(false);
    if (!mounted) return;
    final shouldClose = await _promptAndSyncWebdavAfterQr(context, config);
    if (shouldClose && mounted) {
      App.rootPop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopUpWidgetScaffold(
      title: "Webdav",
      body: SingleChildScrollView(
        child: Column(
          children: [
            const SizedBox(height: 12),
            TextField(
              decoration: InputDecoration(
                labelText: "URL",
                hintText: "A valid WebDav directory URL".tl,
                border: OutlineInputBorder(),
              ),
              controller: TextEditingController(text: url),
              onChanged: (value) => url = value,
            ),
            const SizedBox(height: 12),
            TextField(
              decoration: InputDecoration(
                labelText: "Username".tl,
                border: const OutlineInputBorder(),
              ),
              controller: TextEditingController(text: user),
              onChanged: (value) => user = value,
            ),
            const SizedBox(height: 12),
            TextField(
              decoration: InputDecoration(
                labelText: "Password".tl,
                border: const OutlineInputBorder(),
              ),
              controller: TextEditingController(text: pass),
              onChanged: (value) => pass = value,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.qr_code_2),
                    label: Text("Config QR code".tl),
                    onPressed: showQrCode,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text("Scan config".tl),
                    onPressed: scanQrCode,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              decoration: InputDecoration(
                labelText: "Skip Setting Fields (Optional)".tl,
                hintText: "field0, field1, field2, ...",
                hintStyle: TextStyle(color: Theme.of(context).hintColor),
                border: OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(Icons.help_outline),
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: Text("Skip Setting Fields".tl),
                        content: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "When sync data, skip certain setting fields, which means these won't be uploaded / override."
                                  .tl,
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    "See source code for available fields.".tl,
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: IconButton(
                                    icon: const Icon(Icons.open_in_new),
                                    onPressed: () {
                                      launchUrlString(
                                        "https://github.com/venera-app/venera/blob/b08f11f6ac49bd07d34b4fcde233ed07e86efbc9/lib/foundation/appdata.dart#L138",
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              controller: TextEditingController(text: disableSync),
              onChanged: (value) => disableSync = value,
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: Icon(Icons.sync),
              title: Text("Auto Sync Data".tl),
              contentPadding: EdgeInsets.zero,
              trailing: Switch(value: autoSync, onChanged: onAutoSyncChanged),
            ),
            const SizedBox(height: 12),
            RadioGroup<bool>(
              groupValue: upload,
              onChanged: (value) {
                setState(() {
                  upload = value ?? upload;
                });
              },
              child: Row(
                children: [
                  Text("Operation".tl),
                  Radio<bool>(value: true),
                  Text("Upload".tl),
                  Radio<bool>(value: false),
                  Text("Download".tl),
                ],
              ),
            ),
            const SizedBox(height: 16),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              child: autoSync
                  ? Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              "Once the operation is successful, app will automatically sync data with the server."
                                  .tl,
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 16),
            Center(
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.save_outlined),
                    label: Text('Save'.tl),
                    onPressed: isTesting
                        ? null
                        : () async {
                            appdata.settings['webdav'] =
                                url.trim().isEmpty &&
                                    user.trim().isEmpty &&
                                    pass.trim().isEmpty
                                ? []
                                : [url.trim(), user, pass];
                            appdata.settings['disableSyncFields'] = disableSync;
                            appdata.implicitData['webdavAutoSync'] = autoSync;
                            appdata.writeImplicitData();
                            await appdata.saveData(false);
                            if (!context.mounted) return;
                            context.showMessage(message: 'Saved'.tl);
                            App.rootPop();
                          },
                  ),
                  Button.filled(
                    isLoading: isTesting,
                    onPressed: () async {
                      var oldConfig = appdata.settings['webdav'];
                      var oldAutoSync = appdata.implicitData['webdavAutoSync'];
                      var oldDisableSync =
                          appdata.settings['disableSyncFields'];
                      final sync = DataSync();

                      if (url.trim().isEmpty &&
                          user.trim().isEmpty &&
                          pass.trim().isEmpty) {
                        appdata.settings['webdav'] = [];
                        appdata.implicitData['webdavAutoSync'] = false;
                        appdata.writeImplicitData();
                        appdata.saveData(false);
                        context.showMessage(message: "Saved".tl);
                        App.rootPop();
                        return;
                      }

                      void restoreOldConfig() {
                        appdata.settings['webdav'] = oldConfig;
                        appdata.settings['disableSyncFields'] = oldDisableSync;
                        appdata.implicitData['webdavAutoSync'] = oldAutoSync;
                        appdata.writeImplicitData();
                        appdata.saveData(false);
                      }

                      appdata.settings['webdav'] = [url.trim(), user, pass];
                      appdata.settings['disableSyncFields'] = disableSync;
                      appdata.implicitData['webdavAutoSync'] = autoSync;
                      appdata.writeImplicitData();

                      setState(() {
                        isTesting = true;
                      });
                      var testResult = upload
                          ? await sync.uploadData(force: true)
                          : await sync.downloadData();
                      if (!context.mounted) {
                        restoreOldConfig();
                        return;
                      }
                      if (testResult.error &&
                          upload &&
                          DataSync.isRemoteNewerError(
                            testResult.errorMessage,
                          )) {
                        final decision = await _confirmOverwriteNewerRemote(
                          context,
                          testResult.errorMessage!,
                        );
                        if (!context.mounted) {
                          restoreOldConfig();
                          return;
                        }
                        if (decision == 'download') {
                          testResult = await sync.downloadData();
                        } else if (decision == 'upload') {
                          testResult = await sync.uploadData(
                            force: true,
                            allowOverwriteNewer: true,
                          );
                        } else {
                          restoreOldConfig();
                          setState(() {
                            isTesting = false;
                          });
                          return;
                        }
                      }
                      if (!context.mounted) {
                        if (testResult.error) {
                          restoreOldConfig();
                        }
                        return;
                      }
                      if (testResult.error) {
                        setState(() {
                          isTesting = false;
                        });
                        restoreOldConfig();
                        context.showMessage(message: testResult.errorMessage!);
                        context.showMessage(message: "Saved Failed".tl);
                      } else {
                        appdata.saveData(false);
                        context.showMessage(message: "Saved".tl);
                        App.rootPop();
                      }
                    },
                    child: Text("Continue".tl),
                  ),
                ],
              ),
            ),
          ],
        ).paddingHorizontal(16),
      ),
    );
  }
}
