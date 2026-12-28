part of 'settings_page.dart';

class AppSettings extends StatefulWidget {
  const AppSettings({super.key});

  @override
  State<AppSettings> createState() => _AppSettingsState();
}

class _AppSettingsState extends State<AppSettings> {
  Future<void> _cleanAbandonedDownload() async {
    try {
      final folders = await LocalManager().abandonedDownloads();
      if (!mounted) return;
      if (folders.isEmpty) {
        context.showMessage(message: 'No abandoned downloads'.tl);
        return;
      }
      final dir = await showDialog<Directory>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Clean abandoned downloads'.tl),
          children: [
            for (final folder in folders)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, folder),
                child: Text(folder.name),
              ),
          ],
        ),
      );
      if (dir == null || !mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete folder and all its files?'.tl),
          content: Text(dir.path),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel'.tl),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('Delete'.tl),
            ),
          ],
        ),
      );
      if (confirmed == true) {
        await ImportComic.withLibraryLock(
          () => LocalManager().deleteAbandonedDownload(dir),
        );
      }
    } catch (error) {
      if (mounted) context.showMessage(message: formatUserError(error));
    }
  }

  Future<void> _adoptSelectedStoragePath(
    BuildContext context,
    String path,
  ) async {
    final res = await ImportComic.withLibraryLock(
      () => LocalManager().adoptExistingPath(path),
    );
    if (!res.success) {
      final message = res.errorMessage ?? 'Failed to change local path'.tl;
      if (context.mounted) context.showMessage(message: message);
      return;
    }
    if (!context.mounted) return;
    context.showMessage(message: "Path set successfully".tl);
    setState(() {});
    final adoption = res.data;
    if (adoption.conflicts.isNotEmpty) {
      await context.to(
        () => LocalRestoreConflictsPage(
          conflicts: adoption.conflicts,
          previousRoot: adoption.previousPath,
        ),
      );
    }
  }

  bool _isSafStorageTarget(String target) =>
      target.startsWith('android://') ||
      LocalManager().path.startsWith('android://');

  Future<void> _switchToExistingLibrary(
    BuildContext context,
    String path,
  ) async {
    final err = await ImportComic.withLibraryLock(
      () => LocalManager().switchToExistingLibrary(path),
    );
    if (!context.mounted) return;
    context.showMessage(message: err ?? 'Path set successfully'.tl);
    if (err == null) setState(() {});
  }

  Future<void> _applyStoragePath(
    BuildContext context,
    String result, {
    bool isDefaultTarget = false,
  }) async {
    String? missing;
    try {
      final old = LocalManager().directory;
      if (!await old.exists()) {
        if (!context.mounted) return;
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              'Previous folder unavailable. Switch without moving files?'.tl,
            ),
            content: Text(old.path),
            actions: [
              for (final yes in [false, true])
                TextButton(
                  onPressed: () => Navigator.pop(ctx, yes),
                  child: Text((yes ? 'Continue' : 'Cancel').tl),
                ),
            ],
          ),
        );
        if (proceed != true) return;
        missing = old.path;
      }
    } catch (error) {
      if (context.mounted) {
        context.showMessage(message: formatUserError(error));
      }
      return;
    }

    String targetPath;
    if (isDefaultTarget) {
      targetPath = result;
      final defaultDir = Directory(targetPath);
      if (await defaultDir.exists()) {
        StorageDirectoryInspection inspection;
        try {
          inspection = await LocalManager().inspectStorageTarget(targetPath);
        } catch (error) {
          if (context.mounted) {
            context.showMessage(message: formatUserError(error));
          }
          return;
        }
        if (inspection.hasUserContents) {
          if (!context.mounted) return;
          final adopt = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('Built-in folder already has files'.tl),
              content: Text(
                'The default built-in folder already contains files:\n@path\n\nSwitch to it directly without copying or deleting?'
                    .tlParams({'path': targetPath}),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text('Cancel'.tl),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text('Switch directly'.tl),
                ),
              ],
            ),
          );
          if (adopt != true) return;
          if (!context.mounted) return;
          await _adoptSelectedStoragePath(context, targetPath);
          return;
        }
      }
    } else {
      StorageDirectoryInspection inspection;
      try {
        inspection = await LocalManager().inspectStorageTarget(result);
      } catch (error) {
        if (context.mounted) {
          context.showMessage(message: formatUserError(error));
        }
        return;
      }

      if (inspection.hasExistingLibrary) {
        if (!context.mounted) return;
        final action = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Existing library detected'.tl),
            content: Text(
              'An existing library may already be present at:\n@existing\n\nChoose whether to adopt it directly (no copy/delete) or create a new isolated folder:\n@next'
                  .tlParams({
                    'existing': inspection.existingLibraryPath!,
                    'next': inspection.suggestedNewPath,
                  }),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Cancel'.tl),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'create'),
                child: Text('Create separate folder'.tl),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, 'adopt'),
                child: Text('Use existing library'.tl),
              ),
            ],
          ),
        );
        if (action == null) return;
        if (!context.mounted) return;
        if (action == 'adopt') {
          final existingPath = inspection.existingLibraryPath!;
          if (_isSafStorageTarget(existingPath)) {
            await _switchToExistingLibrary(context, existingPath);
          } else {
            await _adoptSelectedStoragePath(context, existingPath);
          }
          return;
        }
        targetPath = inspection.suggestedNewPath;
      } else if (inspection.hasUserContents) {
        if (_isSafStorageTarget(result)) {
          // SAF cannot adopt an existing folder in place; offer the same
          // isolated-folder copy flow used by upstream instead of failing.
          if (!context.mounted) return;
          final create = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('Selected folder already contains files'.tl),
              content: Text(
                'The selected folder already contains files:\n@path\n\nSAF storage cannot adopt existing files in place. Create a separate folder and copy the current library into it?'
                    .tlParams({'path': result}),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text('Cancel'.tl),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text('Create separate folder'.tl),
                ),
              ],
            ),
          );
          if (create != true) return;
          targetPath = inspection.suggestedNewPath;
        } else {
          // A folder that already holds downloads is adopted in place without
          // copying or deleting files; duplicate copies are listed afterwards.
          if (!context.mounted) return;
          await _adoptSelectedStoragePath(context, result);
          return;
        }
      } else {
        // An empty folder is used directly as the new local library root.
        targetPath = result;
      }
    }

    var migrateFiles = true;
    if (missing == null &&
        !LocalManager().isSameStoragePath(targetPath) &&
        await LocalManager().hasExistingDownloads()) {
      if (!context.mounted) return;
      final moveChoice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Existing downloads detected'.tl),
          content: Text(
            'Existing downloads were found at:\n@old\n\nTarget folder:\n@next\n\nChoose "Migrate" to copy, verify, and clean up the old folder, or "Do not migrate" to switch paths and keep the old files.'
                .tlParams({'old': LocalManager().path, 'next': targetPath}),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel'.tl),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'skip'),
              child: Text('Do not migrate'.tl),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'migrate'),
              child: Text('Migrate'.tl),
            ),
          ],
        ),
      );
      if (moveChoice == null) return;
      migrateFiles = moveChoice == 'migrate';
    }

    if (!migrateFiles) {
      final targetDir = Directory(targetPath);
      var createdTargetDir = false;
      try {
        if (!await targetDir.exists()) {
          await targetDir.create(recursive: true);
          createdTargetDir = true;
        }
      } catch (error) {
        if (context.mounted) {
          context.showMessage(message: formatUserError(error));
        }
        return;
      }
      final err = await ImportComic.withLibraryLock(
        () => LocalManager().switchToExistingLibrary(targetPath),
      );
      if (err != null && createdTargetDir) {
        try {
          if (await targetDir.exists()) {
            await targetDir.delete(recursive: true);
          }
        } catch (_) {}
      }
      if (!context.mounted) return;
      context.showMessage(
        message:
            err ??
            'Path switched. Existing downloads were kept at the old folder.'.tl,
      );
      if (err == null) setState(() {});
      return;
    }

    var cancelled = false;
    final rootContext = App.rootNavigatorKey.currentContext;
    if (rootContext == null || !rootContext.mounted) return;
    var loadingDialog = showLoadingDialog(
      rootContext,
      allowBackground: true,
      withProgress: true,
      taskKey: 'storage-migration',
      onCancel: targetPath.startsWith('android://')
          ? () => cancelled = true
          : null,
      message: "Set New Storage Path".tl,
    );
    String? cleanupWarning;
    try {
      final res = await ImportComic.withLibraryLock(
        () => LocalManager().migrateStoragePath(
          targetPath,
          confirmedUnavailablePath: missing,
          createTargetIfMissing: true,
          isCancelled: () => cancelled,
          onProgress: (completedFiles, totalFiles, completedBytes, totalBytes) {
            if (totalFiles > 0) {
              loadingDialog.setProgress(completedFiles / totalFiles);
              loadingDialog.setMessage(
                '${"Set New Storage Path".tl} ($completedFiles/$totalFiles · ${bytesToReadableString(completedBytes)}/${bytesToReadableString(totalBytes)})',
              );
            }
          },
        ),
      );
      if (!res.isSuccess) loadingDialog.fail(res.error!);
      cleanupWarning = res.cleanupWarning;
      if (context.mounted) {
        context.showMessage(message: res.error ?? "Path set successfully".tl);
        if (res.switched) setState(() {});
      }
    } catch (error) {
      loadingDialog.fail(error);
      if (context.mounted) {
        context.showMessage(message: formatUserError(error));
      }
    } finally {
      loadingDialog.close();
    }
    if (cleanupWarning != null && App.rootContext.mounted) {
      await showDialog<void>(
        context: App.rootContext,
        builder: (ctx) => AlertDialog(
          title: Text('Old folder cleanup failed'.tl),
          content: SelectableText(cleanupWarning!),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Close'.tl),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(title: Text("App".tl)),
        _SettingPartTitle(title: "Background tasks".tl, icon: Icons.task_alt),
        _SwitchSetting(
          title: "Floating task button".tl,
          settingKey: 'showBackgroundTaskButton',
          subtitle: "Hiding the button does not stop background tasks.".tl,
        ).toSliver(),
        ListTile(
          title: HighlightedText(text: "Background tasks".tl),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showBackgroundTasks(context),
        ).toSliver(),
        _SettingPartTitle(title: "Data".tl, icon: Icons.storage),
        ListTile(
          title: HighlightedText(text: "Storage Path for local comics".tl),
          subtitle: Text(LocalManager().path, softWrap: false),
          trailing: IconButton(
            icon: const Icon(Icons.copy),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: LocalManager().path));
              context.showMessage(message: "Path copied to clipboard".tl);
            },
          ),
        ).toSliver(),
        _CallbackSetting(
          title: "Set New Storage Path".tl,
          subtitle:
              "Choose a folder. An empty folder is copied into; a folder that already holds downloads becomes the local path in place."
                  .tl,
          actionTitle: "Set".tl,
          callback: () async {
            String? result;
            try {
              if (App.isAndroid) {
                var picker = DirectoryPicker();
                result = (await picker.pickDirectory())?.path;
              } else if (App.isIOS) {
                result = await selectDirectoryIOS();
              } else {
                result = await selectDirectory();
              }
            } catch (error) {
              if (context.mounted) {
                context.showMessage(message: formatUserError(error));
              }
              return;
            }
            if (result == null) return;
            if (!context.mounted) return;
            await _applyStoragePath(context, result);
          },
        ).toSliver(),
        _CallbackSetting(
          title: "Restore default storage path".tl,
          subtitle:
              "Switch back to the app's built-in storage folder (faster downloads, cleared on uninstall)."
                  .tl,
          actionTitle: "Restore".tl,
          callback: () async {
            final defaultPath = await LocalManager().findDefaultPath();
            if (!context.mounted) return;
            if (LocalManager().isSameStoragePath(defaultPath)) {
              context.showMessage(
                message: "Already using default storage path".tl,
              );
              return;
            }
            await _applyStoragePath(
              context,
              defaultPath,
              isDefaultTarget: true,
            );
          },
        ).toSliver(),
        _CallbackSetting(
          title: 'Clean abandoned downloads'.tl,
          actionTitle: 'Select'.tl,
          callback: _cleanAbandonedDownload,
        ).toSliver(),
        _CallbackSetting(
          title: "Refresh local library".tl,
          callback: () async {
            var cancelled = false;
            final loading = showLoadingDialog(
              context,
              allowBackground: true,
              withProgress: true,
              message: 'Refresh local library'.tl,
              onCancel: () => cancelled = true,
            );
            try {
              final result = await ImportComic.withLibraryLock(
                () => LocalManager().refresh(
                  isCanceled: () => cancelled,
                  onProgress: (processed, total) {
                    if (total > 0) {
                      loading.setProgress(processed / total);
                      loading.setMessage(
                        '${"Refresh local library".tl} ($processed/$total)',
                      );
                    }
                  },
                ),
              );
              if (cancelled) return;
              LocalComicsPage.clearSizeCache();
              final message = "Found @found comics, @missing missing".tlParams({
                'found': result.discovered,
                'missing': result.missing,
              });
              loading.setMessage(message);
              if (context.mounted) context.showMessage(message: message);
            } catch (error) {
              loading.fail(error);
              if (context.mounted) {
                context.showMessage(message: formatUserError(error));
              }
            } finally {
              loading.close();
            }
          },
          actionTitle: "Refresh".tl,
        ).toSliver(),
        ValueListenableBuilder<int>(
          valueListenable: CacheManager().sizeListenable,
          builder: (context, size, _) => ListTile(
            title: HighlightedText(text: "Cache Size".tl),
            subtitle: Text(bytesToReadableString(size)),
          ),
        ).toSliver(),
        const CacheRetentionSetting().toSliver(),
        const TaskStatusText(
          taskKey: 'cache-cleanup',
        ).paddingHorizontal(16).toSliver(),
        _CallbackSetting(
          title: "Clear Cache".tl,
          actionTitle: "Clear".tl,
          callback: () async {
            var loadingDialog = showLoadingDialog(
              App.rootContext,
              barrierDismissible: false,
              allowCancel: false,
              allowBackground: true,
              taskKey: 'cache-clear',
              message: 'Clear Cache'.tl,
            );
            try {
              await CacheManager().clear();
              // Also drop decoded in-memory images so corrupted/black GPU
              // textures are not reused until process restart (#49).
              PaintingBinding.instance.imageCache.clear();
              PaintingBinding.instance.imageCache.clearLiveImages();
              if (context.mounted) {
                context.showMessage(message: "Cache cleared".tl);
              }
            } catch (error) {
              loadingDialog.fail(error);
            } finally {
              loadingDialog.close();
            }
          },
        ).toSliver(),
        _CallbackSetting(
          title: "Cache Limit".tl,
          subtitle: "${appdata.settings['cacheSize']} MB",
          callback: () {
            showInputDialog(
              context: context,
              title: "Set Cache Limit".tl,
              hintText: "Size in MB".tl,
              inputValidator: RegExp(r"^\d+$"),
              onConfirm: (value) {
                appdata.settings['cacheSize'] = int.parse(value);
                appdata.saveData();
                setState(() {});
                CacheManager().setLimitSize(appdata.settings['cacheSize']);
                return null;
              },
            );
          },
          actionTitle: 'Set'.tl,
        ).toSliver(),
        _CallbackSetting(
          title: "Export App Data".tl,
          subtitle:
              "Backups contain passwords, tokens and cookies. Store them securely and do not share them."
                  .tl,
          callback: () async {
            final includeDownloads = await showDialog<bool>(
              context: context,
              builder: (context) => SimpleDialog(
                title: Text('Export App Data'.tl),
                children: [
                  for (final include in [false, true])
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, include),
                      child: Text(
                        (include
                                ? 'Include downloaded comics'
                                : 'Accounts and settings only')
                            .tl,
                      ),
                    ),
                ],
              ),
            );
            if (includeDownloads == null || !context.mounted) return;
            final controller = showLoadingDialog(
              context,
              allowCancel: false,
              allowBackground: true,
              message: 'Export App Data'.tl,
            );
            File? file;
            try {
              file = await ImportComic.withLibraryLock(
                () => exportAppData(false, includeDownloads),
              );
              await saveFile(filename: "data.venera", file: file);
            } catch (error) {
              controller.fail(error);
              if (context.mounted) {
                context.showMessage(message: formatUserError(error));
              }
            } finally {
              await file?.deleteIgnoreError();
              controller.close();
            }
          },
          actionTitle: 'Export'.tl,
        ).toSliver(),
        _CallbackSetting(
          title: "Import App Data".tl,
          subtitle:
              "Import only trusted backups. Saved accounts and login sessions will be restored."
                  .tl,
          callback: () async {
            final file = await selectFile(ext: ['venera', 'picadata']);
            if (file == null || !context.mounted) return;
            // Backup import replaces live databases, so keep its view modal.
            final controller = showLoadingDialog(
              context,
              allowCancel: false,
              barrierDismissible: false,
              message: 'Import App Data'.tl,
            );
            final cacheFile = File(
              FilePath.join(App.cachePath, 'import_data_temp'),
            );
            var importResult = const ImportAppDataResult();
            var importedVenera = false;
            try {
              await file.saveTo(cacheFile.path);
              if (file.name.endsWith('picadata')) {
                await importPicaData(cacheFile);
              } else {
                importedVenera = true;
                importResult = await ImportComic.withLibraryLock(
                  () => importAppDataWithReport(cacheFile),
                );
              }
            } catch (error, stack) {
              controller.fail(error);
              Log.error('Import data', error, stack);
              if (context.mounted) {
                context.showMessage(message: 'Failed to import data'.tl);
              }
            } finally {
              await cacheFile.deleteIgnoreError();
              controller.close();
              App.forceRebuild();
            }
            if (importedVenera &&
                (importResult.settingsReport != null ||
                    importResult.skippedSources.isNotEmpty)) {
              final report = importResult.settingsReport;
              final lines = <String>[];
              if (report != null) {
                lines.add(
                  'Restored settings: @count'.tlParams({
                    'count': report.restoredCount,
                  }),
                );
                if (report.preservedFields.isNotEmpty) {
                  lines.add(
                    'Preserved local fields: @fields'.tlParams({
                      'fields': report.preservedFields.join(', '),
                    }),
                  );
                }
                if (report.discardedFields.isNotEmpty) {
                  lines.add(
                    'Discarded invalid fields: @fields'.tlParams({
                      'fields': report.discardedFields.join(', '),
                    }),
                  );
                }
              }
              if (importResult.skippedSources.isNotEmpty) {
                lines.add(
                  'Skipped empty source scripts: @files'.tlParams({
                    'files': importResult.skippedSources.join('\n'),
                  }),
                );
              }
              final rootContext = App.rootNavigatorKey.currentContext;
              if (rootContext != null && rootContext.mounted) {
                await showDialog<void>(
                  context: rootContext,
                  builder: (context) => AlertDialog(
                    title: Text(
                      (importResult.skippedSources.isNotEmpty ||
                                  (report?.discardedFields.isNotEmpty ?? false)
                              ? 'Import completed with warnings'
                              : 'Import completed')
                          .tl,
                    ),
                    scrollable: true,
                    content: SelectableText(lines.join('\n\n')),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text('Close'.tl),
                      ),
                    ],
                  ),
                );
              }
            }
          },
          actionTitle: 'Import'.tl,
        ).toSliver(),
        _CallbackSetting(
          title: "Data Sync".tl,
          subtitle:
              "WebDAV sync includes source accounts and cookies. Use a trusted HTTPS server."
                  .tl,
          callback: () async {
            showWebdavSettings(context);
          },
          actionTitle: 'Set'.tl,
        ).toSliver(),
        _CallbackSetting(
          title: "Reading statistics".tl,
          callback: () => context.to(() => const ReadingStatisticsPage()),
          actionTitle: "Open".tl,
        ).toSliver(),
        _CallbackSetting(
          title: "WebDAV config QR code".tl,
          subtitle: "Quickly migrate WebDAV settings to another device.".tl,
          callback: showWebdavConfigQrCode,
          actionTitle: 'Show'.tl,
        ).toSliver(),
        _CallbackSetting(
          title: "Scan WebDAV config QR code".tl,
          callback: scanWebdavConfigQrCode,
          actionTitle: 'Scan'.tl,
        ).toSliver(),
        _SettingPartTitle(title: "User".tl, icon: Icons.person_outline),
        SelectSetting(
          title: "Language".tl,
          settingKey: "language",
          optionTranslation: const {
            "system": "System",
            "zh-CN": "简体中文",
            "zh-TW": "繁體中文",
            "en-US": "English",
          },
          onChanged: () {
            App.forceRebuild();
          },
        ).toSliver(),
        _SwitchSetting(
          title: "Convert Traditional Chinese to Simplified".tl,
          settingKey: "convertTraditionalToSimplified",
          onChanged: () {
            App.forceRebuild();
          },
        ).toSliver(),
        if (!App.isLinux)
          _SwitchSetting(
            title: "Authorization Required".tl,
            settingKey: "authorizationRequired",
            onChanged: () async {
              var current = appdata.settings['authorizationRequired'];
              if (current) {
                final auth = LocalAuthentication();
                final bool canAuthenticateWithBiometrics =
                    await auth.canCheckBiometrics;
                final bool canAuthenticate =
                    canAuthenticateWithBiometrics ||
                    await auth.isDeviceSupported();
                if (!context.mounted) return;
                if (!canAuthenticate) {
                  context.showMessage(message: "Biometrics not supported".tl);
                  setState(() {
                    appdata.settings['authorizationRequired'] = false;
                  });
                  appdata.saveData();
                  return;
                }
              }
            },
          ).toSliver(),
      ],
    );
  }

  void showWebdavConfigQrCode() {
    var config = _WebdavQrConfig.fromCurrentSettings();
    if (!config.isValid) {
      context.showMessage(message: "WebDAV is not configured.".tl);
      return;
    }
    _showWebdavConfigQrCodeDialog(context, config);
  }

  Future<void> scanWebdavConfigQrCode() async {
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
    await _applyWebdavQrConfig(config, enableAutoSync: false);
    setState(() {});
    if (!mounted) return;
    await _promptAndSyncWebdavAfterQr(context, config);
  }

  Future<void> _applyWebdavQrConfig(
    _WebdavQrConfig config, {
    required bool enableAutoSync,
  }) async {
    appdata.settings['webdav'] = [config.url, config.user, config.pass];
    appdata.settings['disableSyncFields'] = config.disableSync;
    appdata.implicitData['webdavAutoSync'] = enableAutoSync && config.autoSync;
    appdata.writeImplicitData();
    await appdata.saveData(false);
  }
}
