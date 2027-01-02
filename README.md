<div align="center">

<img src="./.github/readme-icon.svg" alt="" width="60" height="60">

<h1>Sonora for iOS</h1>

<p align="center">
  <a href="https://github.com/sonorahq/sonora-ios/releases">Releases</a>
  ·
  <a href="https://github.com/sonorahq/sonora">Desktop</a>
  ·
  <a href="https://github.com/sonorahq/sonora-android">Android</a>
</p>

[![License](https://img.shields.io/github/license/sonorahq/sonora-ios?style=flat-square&label=license&cacheSeconds=3600)](./COPYING)
![iOS 18 or later](https://img.shields.io/badge/iOS-18%2B-blue?style=flat-square)
\
[![Discord](https://img.shields.io/badge/Discord-5865F2?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/a8N8Tx23rV)
[![Matrix](https://img.shields.io/badge/Matrix-000000?style=for-the-badge&logo=matrix&logoColor=white)](https://matrix.to/#/#sonora:nolight.dev)
[![Support us](https://img.shields.io/badge/Support_us-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/R5A72AGYNZ)

### A native, familiar music streaming client

Stream from your favorite services and your own server in one **native** app.
</div>

<div align="center">
    <table>
      <tr>
        <td width="33%">
          <img width="720" height="1565" alt="Word-by-word lyrics of The Emptiness Machine" src="./.github/screenshots/lyrics.png" />
        </td>
        <td width="33%">
          <img width="720" height="1565" alt="The single Rotoscope by Spiritbox" src="./.github/screenshots/album.png" />
        </td>
        <td width="33%">
          <img width="720" height="1565" alt="The artist page of A Day To Remember" src="./.github/screenshots/artist.png" />
        </td>
      </tr>
    </table>
</div>

> [!IMPORTANT]
> **Sonora is not a piracy tool.**
>
> Sonora is not a platform for obtaining or sharing copyrighted material. We will not implement any functions that can be used to export decrypted streams, DRM licenses, content keys, or to convert protected streams into media files.
>
> Sonora is not designed to circumvent subscriptions or other restrictions put in place by music streaming platforms. If the service demands that you have a valid subscription in order to play back their tracks, so will Sonora.
>
> Features aimed at ripping, downloading, distributing, or gaining access to protected streaming content are out of scope for the project.

## Installation

Sonora needs an iPhone with iOS 18 or later.

Add this source to [AltStore Classic](https://altstore.io) or [SideStore](https://sidestore.io) and install Sonora from it.
New versions then appear there as updates.

```
https://sonorahq.github.io/sonora-ios/classic.json
```

You can also download the IPA from the [latest release](https://github.com/sonorahq/sonora-ios/releases/latest) and open it in
either app. Both sign Sonora with your Apple ID. With a free Apple ID the signature expires after 7 days, so refresh the app
before then. If you are asked about app extensions during the installation, keep them. They contain the widgets.

## Privacy

The [privacy policy](https://github.com/sonorahq/sonora/blob/main/docs/PRIVACY.md) lists what Sonora sends, to whom and when.

## Building

On a Mac you only need Xcode 27.2 and can skip to the build commands. Releases are built this way.

On Linux you need:

- Swift 6.4.2 for Linux from [swift.org](https://www.swift.org/install/linux/), unpacked so that the compiler is
  `~/sdks/swift-6.4.2/usr/bin/swiftc`
- `ld64.lld` from LLVM, `curl`, `jq` and Python 3
- [`rcodesign`](https://github.com/indygreg/apple-platform-rs) to create an IPA
- Xcode 27.2 as a `.xip` file from [Apple](https://developer.apple.com/download/all/), which requires a free Apple Account

With Nix, `nix develop` provides everything except Xcode.

Extract the iOS SDKs from Xcode once. This takes about a minute and 730 MB in `~/sdks/ios`. You can delete the `.xip` file
afterwards. Set `IOS_SDKS` to use a folder other than `~/sdks`.

```sh
scripts/sdk Xcode_27.2.xip
```

Then build the app:

```sh
scripts/build                      # simulator, build/sim/Sonora.app
scripts/build --device --release   # iPhone, build/device/Sonora.app
```

The app is not signed. Create an IPA for AltStore or SideStore with:

```sh
scripts/ipa                        # build/Sonora-VERSION.ipa
```

The script adds the app group that the app shares with its widgets. If you sign the app another way, give the app and
its widget extension the same app group. Without it the widgets are empty.

The script downloads the Rust core, which is built from [sonora-core](https://github.com/sonorahq/sonora-core) and shared by
all Sonora apps. [AGENTS.md](AGENTS.md) describes the code and how to build the core yourself.

## Community

Feel free to join our [Discord](https://discord.gg/a8N8Tx23rV) server and [Matrix](https://matrix.to/#/#sonora:nolight.dev) space.
Discord is the primary one, but we do have a Matrix bridge.

Report bugs in the [issue tracker](https://github.com/sonorahq/sonora-ios/issues).

## Translations

Sonora for iOS is available in 21 languages. The translations are [Fluent](https://projectfluent.org) files in `i18n/`, one per
language. To improve one, edit its file and open a pull request here. Untranslated messages are shown in English.

`scripts/fluent.py sync` adds missing translations from the [desktop app](https://github.com/sonorahq/sonora). It does not
overwrite translations edited here.

## Credits

Sonora for iOS uses [UniFFI](https://github.com/mozilla/uniffi-rs) for the Swift bindings of the Rust core.

## License

Copyright (C) 2026 Sonora Contributors.

Sonora is free software, released under the [GNU General Public License version
3 or later](COPYING).

Sonora is an unofficial client and is not affiliated with any of the services it supports.

The app also embeds the [Inter](https://github.com/rsms/inter) typeface (SIL Open Font License 1.1),
[Lucide](https://lucide.dev) icons (ISC) and service logos, whose licenses are in
[`App/Resources/Marks`](App/Resources/Marks/LICENSE).
