# Venera Prime (fork)
[![flutter](https://img.shields.io/badge/flutter-3.41.4-blue)](https://flutter.dev/)

This repository (`libai4hao/venera-prime`) is an unofficial fork of [venera-app/venera-prime](https://github.com/venera-app/venera-prime), maintained independently with extra local-library, storage-migration, backup, and release-pipeline changes.

Venera Prime is a local comic reader that uses JavaScript scripts to access your personal comic collection, whether stored locally, on a NAS, or on other personal storage. Please do not use this software for illegal purposes.

## Fork notes
- Fork releases use `m`-prefixed tags (for example `m2.9.1`).
- The AltStore feed is published from this fork's releases (`alt_store.json`).
- Upstream synchronization uses `tool/sync-upstream.ps1`; see [Fork changes](doc/fork-changes.md) and [Release policy](doc/release-policy.md).

## Features
- Read local comics
- Use javascript to create comic sources
- Read comics from network sources
- Manage favorite comics
- Download comics
- View comments, tags, and other information of comics if the source supports
- Login to comment, rate, and other operations if the source supports

## Contributing

Code contributions are welcome. Fork this repository and [open a pull request](https://github.com/libai4hao/venera-prime/compare) against `master`. Describe what changed and how you tested it.

Use [Issues](https://github.com/libai4hao/venera-prime/issues) to report bugs or suggest features. If you used AI, include the model and its role at the end of your submission as described in [AGENTS.md](AGENTS.md#ai-参与披露).

## Build from source
1. Clone the repository
2. Install flutter, see [flutter.dev](https://flutter.dev/docs/get-started/install)
3. Install rust, see [rustup.rs](https://rustup.rs/)
4. Install Dart dependencies: `flutter pub get`
5. Build for your platform: e.g. `flutter build apk`

## Create a new comic source
See [Comic Source](doc/comic_source.md)

## Thanks

### Tags Translation
[EhTagTranslation](https://github.com/EhTagTranslation/Database)

The Chinese translation of the manga tags is from this project.

## Headless Mode
See [Headless Doc](doc/headless_doc.md)

