part of '../comic_source_page.dart';

typedef _CatalogSource = ({String version, String? url, String? fileName});

class ComicSourcePage extends StatelessWidget {
  const ComicSourcePage({super.key});

  static Future<bool> update(
    ComicSource source, [
    bool showLoading = true,
    String? candidateUrl,
    bool Function()? canApply,
  ]) async {
    if (!showLoading) {
      return _updateSource(
        source,
        candidateUrl: candidateUrl,
        canApply: canApply,
      );
    }
    final key = 'source-update:${source.key}';
    final future = BackgroundTasks.instance.run<bool>(
      key,
      '${"Update".tl}: ${source.name}',
      (task) async {
        if (task.cancelRequested) return false;
        task.update(total: 1, message: source.name);
        try {
          final updated = await _updateSource(
            source,
            candidateUrl: candidateUrl,
            task: task,
            canApply: canApply,
          );
          if (!updated && !task.cancelRequested) {
            task.addError("Update was not applied".tl);
          }
          task.update(
            completed: updated ? 1 : 0,
            message: updated ? "Updated".tl : "Update was not applied".tl,
          );
          return updated;
        } finally {
          task.onCancel = null;
          App.forceRebuild();
        }
      },
      cancellable: true,
    );
    unawaited(
      showBackgroundTask(
        App.rootContext,
        BackgroundTasks.instance.latest(key)!,
      ),
    );
    try {
      return await future;
    } catch (_) {
      // The task retains the failure even when its dialog has been minimized.
      return false;
    }
  }

  static Future<bool> _updateSource(
    ComicSource source, {
    String? candidateUrl,
    BackgroundTask? task,
    bool Function()? canApply,
  }) async {
    if (task?.cancelRequested == true) return false;
    final manager = ComicSourceManager();
    if (!manager.tryStartUpdate(source.key)) {
      Log.info("ComicSource", "Update already running: ${source.key}");
      return false;
    }
    // Only attach cancellation after acquiring this source's update lock.
    // A second job must not cancel a source owned by another update.
    if (task != null) {
      task.onCancel = () => manager.cancelUpdate(source.key);
    }
    final downloadUrl =
        candidateUrl ?? manager.updateUrlFor(source.key) ?? source.url;
    final initialProvenance = manager.provenanceFor(source.key);
    if (!isHttpSourceUrl(downloadUrl)) {
      if (task != null) task.onCancel = null;
      manager.finishUpdate(source.key);
      throw Exception("Invalid url config");
    }
    ComicSourceParser? parser;
    try {
      manager.setUpdateState(source.key, ComicSourceUpdateState.downloading);
      Log.info(
        "ComicSource",
        "Update start: ${source.key} v${source.version} ${MyLogInterceptor.safeUrl(source.url)}",
      );
      // jsDelivr aggressively caches @main files. A cache-busting query is
      // required here because the source URL itself intentionally stays
      // stable for future updates.
      final selectedUri = Uri.parse(downloadUrl);
      var sourceUrl = selectedUri
          .replace(
            queryParameters: {
              ...selectedUri.queryParameters,
              "venera_update": DateTime.now().millisecondsSinceEpoch.toString(),
            },
          )
          .toString();
      // jsDelivr may serve a stale @main snapshot even with query params.
      // GitHub Raw reflects the current branch immediately.
      if (sourceUrl.startsWith("https://cdn.jsdelivr.net/gh/")) {
        sourceUrl = sourceUrl
            .replaceFirst(
              "https://cdn.jsdelivr.net/gh/",
              "https://raw.githubusercontent.com/",
            )
            .replaceFirst("@", "/");
      }
      Log.info(
        "ComicSource",
        "Fetching source content: ${MyLogInterceptor.safeUrl(sourceUrl)}",
      );
      var res = await AppDio().get<String>(
        sourceUrl,
        options: Options(
          responseType: ResponseType.plain,
          headers: {"cache-time": "no"},
        ),
      );
      Log.info(
        "ComicSource",
        "Downloaded ${source.key}: status=${res.statusCode}, bytes=${res.data?.length ?? 0}",
      );
      if (res.statusCode == null ||
          res.statusCode! < 200 ||
          res.statusCode! >= 300 ||
          res.data == null ||
          res.data!.trim().isEmpty) {
        throw Exception('Source download failed with status ${res.statusCode}');
      }
      if (task?.cancelRequested == true ||
          manager.isUpdateCancelled(source.key)) {
        manager.setUpdateState(source.key, ComicSourceUpdateState.canceled);
        return false;
      }
      final target = io.File(source.filePath);
      final temp = io.File('${target.path}.update.tmp');
      final backup = io.File('${target.path}.update.bak');
      Log.info("ComicSource", "Parsing ${source.key}");
      manager.setUpdateState(source.key, ComicSourceUpdateState.parsing);
      final currentParser = ComicSourceParser();
      parser = currentParser;
      final candidate = await currentParser.parse(
        res.data!,
        source.filePath,
        allowExistingKey: true,
        registerSource: false,
      );
      if (task?.cancelRequested == true ||
          manager.isUpdateCancelled(source.key)) {
        manager.setUpdateState(source.key, ComicSourceUpdateState.canceled);
        return false;
      }
      if (candidate.key != source.key) {
        throw ComicSourceParseException(
          'Source key changed from ${source.key} to ${candidate.key}',
        );
      }
      Log.info("ComicSource", "Writing ${source.key}: ${source.filePath}");
      manager.setUpdateState(source.key, ComicSourceUpdateState.writing);
      await temp.writeAsString(res.data!, flush: true);
      if (task?.cancelRequested == true ||
          manager.isUpdateCancelled(source.key)) {
        manager.setUpdateState(source.key, ComicSourceUpdateState.canceled);
        return false;
      }
      final currentProvenance = manager.provenanceFor(source.key);
      if (canApply?.call() == false ||
          !identical(ComicSource.find(source.key), source) ||
          currentProvenance?.originId != initialProvenance?.originId ||
          currentProvenance?.sourceFileName !=
              initialProvenance?.sourceFileName) {
        throw StateError('Source or library binding changed while updating');
      }
      await atomicReplaceWithBackup(
        target: target,
        temporary: temp,
        backup: backup,
      );
      currentParser.registerParsedSource();
      manager.replace(candidate);
      unawaited(SourceCheckManager.instance.check(candidate));
      manager.setUpdateUrl(source.key, downloadUrl);
      manager.removeAvailableUpdate(source.key);
      manager.setUpdateState(source.key, ComicSourceUpdateState.success);
      Log.info("ComicSource", "Update success: ${source.key}");
      return true;
    } catch (e) {
      Log.error("ComicSource", "Update failed: ${source.key}\n$e");
      if (task?.cancelRequested == true ||
          manager.isUpdateCancelled(source.key)) {
        manager.setUpdateState(source.key, ComicSourceUpdateState.canceled);
        return false;
      }
      manager.setUpdateState(source.key, ComicSourceUpdateState.failed);
      rethrow;
    } finally {
      if (task != null) task.onCancel = null;
      parser?.discardParsedSource();
      await io.File('${source.filePath}.update.tmp').deleteIgnoreError();
      manager.finishUpdate(source.key);
    }
  }

  static Future<int> checkComicSourceUpdate({
    Future<List<dynamic>> Function(ComicSourceLibrary library)? loadCatalog,
  }) => BackgroundTasks.instance.run<int>(
    'source-check',
    "Check source libraries".tl,
    (task) async {
      final count = await _checkComicSourceUpdate(
        task,
        loadCatalog: loadCatalog,
      );
      task.update(
        message: count < 0
            ? "Network error".tl
            : '@n source updates available'.tlParams({'n': count}),
      );
      if (count > 0) {
        final updates = ComicSourceManager().availableUpdates;
        task.resultLabel = "Updates".tl;
        task.onOpenResult = () => showSourceUpdateDialog(updates);
      }
      return count;
    },
  );

  static Future<int> _checkComicSourceUpdate(
    BackgroundTask task, {
    Future<List<dynamic>> Function(ComicSourceLibrary library)? loadCatalog,
  }) async {
    ComicSourceManager().clearUpdateCandidates();
    ComicSourceLibraryManager.migrateLegacy();
    final libraries = ComicSourceLibraryManager.enabled();
    if (libraries.isEmpty) return 0;

    final catalogs = <String, Map<String, List<_CatalogSource>>>{};
    final offeredBy = <String, List<String>>{};
    final succeeded = <String>{};
    bool isCurrentLibrary(ComicSourceLibrary library) {
      final current = ComicSourceLibraryManager.find(library.id);
      return current?.enabled == true && current?.url == library.url;
    }

    task.update(total: libraries.length);
    var checked = 0;
    for (final library in libraries) {
      task.update(message: library.name);
      try {
        Log.info(
          "ComicSource",
          "Checking source library ${library.name}: "
              "${MyLogInterceptor.safeUrl(library.url)}",
        );
        final List<dynamic> raw;
        if (loadCatalog != null) {
          raw = await loadCatalog(library);
        } else {
          final response = await AppDio().get<String>(
            library.url,
            options: Options(headers: {"cache-time": "no"}),
          );
          if (response.statusCode != 200 || response.data == null) {
            throw StateError(
              'Source catalog request failed: ${response.statusCode}',
            );
          }
          final decoded = jsonDecode(response.data!);
          if (decoded is! List) {
            throw const FormatException('Invalid source catalog');
          }
          raw = decoded;
        }
        if (!isCurrentLibrary(library)) {
          throw StateError('Source library settings changed while checking');
        }
        final catalog = <String, List<_CatalogSource>>{};
        for (final entry in raw.whereType<Map>()) {
          final key = entry['key']?.toString();
          final version = entry['version']?.toString();
          if (key == null || version == null) continue;
          final downloadUrl = resolveSourceDownloadUrl(
            url: entry['url']?.toString(),
            fileName: entry['fileName']?.toString(),
            listUrl: library.url,
          );
          final resolvedFileName = downloadUrl == null
              ? entry['fileName']?.toString()
              : Uri.tryParse(downloadUrl)?.pathSegments.lastOrNull;
          (catalog[key] ??= <_CatalogSource>[]).add((
            version: version,
            url: downloadUrl,
            fileName: resolvedFileName,
          ));
          final providers = offeredBy[key] ??= <String>[];
          if (!providers.contains(library.id)) providers.add(library.id);
        }
        catalogs[library.id] = catalog;
        succeeded.add(library.id);
        ComicSourceLibraryManager.markChecked(library.id);
      } catch (e, s) {
        Log.error("ComicSource", "${library.name}: $e", s);
        task.addError('${library.name}: $e');
      } finally {
        task.update(completed: ++checked);
      }
    }
    for (final library in libraries) {
      if (succeeded.contains(library.id) && !isCurrentLibrary(library)) {
        succeeded.remove(library.id);
        task.addError(
          '${library.name}: Source library settings changed while checking',
        );
      }
    }
    for (final providers in offeredBy.values) {
      providers.removeWhere((id) => !succeeded.contains(id));
    }
    if (succeeded.isEmpty) return -1;

    final manager = ComicSourceManager();
    final updates = <String, String>{};
    final provenanceUpdates = <String, SourceProvenance>{};
    for (final source in ComicSource.all()) {
      final provenance =
          manager.provenanceFor(source.key) ?? SourceProvenance();
      final origin = provenance.originId == null
          ? null
          : ComicSourceLibraryManager.find(provenance.originId!);
      String? updateLibraryId;
      if (origin != null &&
          succeeded.contains(origin.id) &&
          catalogs[origin.id]?.containsKey(source.key) == true) {
        updateLibraryId = origin.id;
      } else if (origin != null) {
        // Keep the source bound to its maintainer during a transient outage.
        updateLibraryId = null;
      } else {
        updateLibraryId = offeredBy[source.key]?.firstOrNull;
      }

      final offered = offeredBy[source.key];
      if (offered != null || succeeded.isNotEmpty) {
        final ids = <String>[];
        for (final id in provenance.libraryIds) {
          final library = ComicSourceLibraryManager.find(id);
          if (library != null && library.enabled && !ids.contains(id)) {
            ids.add(id);
          }
        }
        for (final id in offered ?? const <String>[]) {
          if (!ids.contains(id)) ids.add(id);
        }
        provenance.libraryIds = ids;
        provenance.updateLibraryId = updateLibraryId;
        provenanceUpdates[source.key] = provenance;
      }

      final candidates = updateLibraryId == null
          ? null
          : catalogs[updateLibraryId]?[source.key];
      final localFileName = io.File(source.filePath).uri.pathSegments.last;
      final preferredFileName = provenance.sourceFileName ?? localFileName;
      _CatalogSource? selected;
      if (candidates != null) {
        selected = candidates.firstWhereOrNull(
          (entry) => entry.fileName == preferredFileName,
        );
        if (selected == null &&
            provenance.sourceFileName == null &&
            candidates.isNotEmpty) {
          selected = candidates.first;
          for (final candidate in candidates.skip(1)) {
            try {
              if (compareSemVer(candidate.version, selected!.version)) {
                selected = candidate;
              }
            } catch (_) {
              // Keep the first valid catalog entry when versions are invalid.
            }
          }
        }
      }
      if (selected != null) {
        if (selected.fileName == preferredFileName &&
            provenance.sourceFileName == null) {
          provenance.sourceFileName = preferredFileName;
          provenanceUpdates[source.key] = provenance;
        }
        if (selected.url != null) {
          manager.setUpdateUrl(source.key, selected.url!);
        }
        try {
          if (compareSemVer(selected.version, source.version)) {
            updates[source.key] = selected.version;
          }
        } catch (e) {
          Log.warning("ComicSource", "Invalid version for ${source.key}: $e");
          task.addError('${source.name}: $e');
        }
      }
    }
    ComicSourceLibraryManager.setProvenanceBatch(provenanceUpdates);
    manager.setAvailableUpdates(updates);
    Log.info("ComicSource", "Source check complete: ${updates.length} updates");
    return updates.length;
  }

  /// Startup checks share the same jobs as the manual controls.
  static Future<void> runStartupUpdates() async {
    try {
      await checkComicSourceUpdate();
      if (appdata.settings['autoUpdateComicSources'] == true &&
          automaticUpdateKeys().isNotEmpty) {
        await updateAll(automatic: true);
      }
    } catch (error, stack) {
      Log.error(
        'ComicSource',
        'Background source update failed: $error',
        stack,
      );
    }
  }

  static List<String> automaticUpdateKeys() {
    final manager = ComicSourceManager();
    return manager.availableUpdates.keys.where((key) {
      final provenance = manager.provenanceFor(key);
      final origin = provenance?.originId;
      return origin != null &&
          provenance!.updateLibraryId == origin &&
          ComicSourceLibraryManager.find(origin)?.enabled == true;
    }).toList();
  }

  static Future<SourceUpdateResult> updateAll({bool automatic = false}) {
    final manager = ComicSourceManager();
    final keys = automatic
        ? automaticUpdateKeys()
        : manager.availableUpdates.keys.toList();
    final urls = {for (final key in keys) key: manager.updateUrlFor(key)};
    return DataSync.runBatched(
      () => runSourceUpdates(
        keys: keys,
      name: (key) => ComicSource.find(key)?.name ?? key,
      // The installer attaches cancellation once it owns the source lock.
      cancel: (_) {},
      update: (key) async {
        // Re-evaluate bindings because catalogs/settings may change while a
        // previous script is downloading. Auto-update never adopts a library.
        if (automatic &&
            (appdata.settings['autoUpdateComicSources'] != true ||
                !automaticUpdateKeys().contains(key))) {
          return false;
        }
        if (!manager.availableUpdates.containsKey(key) ||
            manager.updateUrlFor(key) != urls[key]) {
          throw StateError('Source update candidates changed; check again');
        }
        final source = ComicSource.find(key);
        if (source == null) throw StateError('Source is no longer available');
        return _updateSource(
          source,
          task: BackgroundTasks.instance.latest('source-update-all'),
          canApply: () {
            return manager.updateUrlFor(key) == urls[key] &&
                (!automatic ||
                    (appdata.settings['autoUpdateComicSources'] == true &&
                        automaticUpdateKeys().contains(key)));
          },
        );
      },
      onFinished: (result) async {
        final history = appdata.implicitData['comicSourceUpdateHistory'] is List
            ? List<dynamic>.from(
                appdata.implicitData['comicSourceUpdateHistory'],
              )
            : <dynamic>[];
        history.insert(0, {
          'time': DateTime.now().millisecondsSinceEpoch,
          'total': result.total,
          'success': result.succeeded,
          'failed': result.errors.length,
          'canceled': result.cancelled,
          'errors': result.errors,
        });
        if (history.length > 20) history.removeRange(20, history.length);
        appdata.implicitData['comicSourceUpdateHistory'] = history;
        appdata.writeImplicitData();
        App.forceRebuild();
      },
    ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: const _Body());
  }
}
