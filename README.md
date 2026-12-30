# Fakeflix

A native Jellyfin client for iPhone and iPad: movies and shows, plus music and audiobooks. Fakeflix is a fork of [Serafin](https://github.com/timsullivan2019/serafin) by Timothy Sullivan (MIT licence); the Serafin name and icon belong to its owner and aren't used here.

## Building

You need Xcode 26 or later. Once per Mac:

```sh
brew install xcodegen
scripts/generate.sh
open Fakeflix.xcodeproj
```

In Xcode, choose your Apple ID team under Signing & Capabilities for the Fakeflix target, pick your iPhone and press Run. After that, Terminal is enough:

| Command | What it does |
| --- | --- |
| `scripts/iphone.sh` | Builds Fakeflix, installs it on your iPhone and says when it will expire. |
| `scripts/iphone.sh <branch>` | The same, after moving this folder to a branch of the fork. |
| `scripts/update.sh [branch]` | Only moves the folder. Saves a backup branch first, and stops if a file holds edits that aren't on GitHub. |
| `scripts/build-ipa.sh` | Builds an unsigned `Fakeflix.ipa` for Sideloadly or AltStore. |
| `scripts/autobuild.sh` | Starts the watcher that compiles the app whenever `.build-request` is touched. Also `status`, `stop` and `once`. |

With a free Apple ID the app stops opening after 7 days. `scripts/iphone.sh` renews it.

GitHub compiles and tests every pushed branch, and keeps the `.ipa` on the run's page for 14 days.

## Fakeflix for Mac

`scripts/build-dmg.sh` builds `Fakeflix.dmg` for Macs with Apple silicon on macOS 26.1 or later. Open it and drag Fakeflix to Applications. It's signed with your free Apple ID certificate when Xcode has made one, and to run locally otherwise; it isn't notarised, which needs a paid developer account. A copy built on your own Mac opens as usual; macOS blocks a downloaded one the first time, until you choose Open Anyway in System Settings > Privacy & Security. Unlike the iPhone app, it doesn't expire.

It has everything the iPad app has, and three things of its own:

- **Video plays with mpv**, so files such as MKV with image subtitles play as they are instead of being converted by the server. Space plays and pauses, the arrows skip 10 seconds, Z fills the window, S opens audio and subtitles, and Escape closes.
- **Live TV** has the channels, a 12-hour guide, and recordings. **SyncPlay** starts and joins Jellyfin's groups for watching together.
- **Server** shows Jellyfin's dashboard to administrators, and its web app for what Fakeflix has no screen for. It signs in on its own, so Quick Connect must be on.

---

## Upstream README

# Serafin

[![CI](https://github.com/timsullivan2019/serafin/actions/workflows/ci.yml/badge.svg)](https://github.com/timsullivan2019/serafin/actions/workflows/ci.yml)

Serafin is a native SwiftUI client for Jellyfin on iPhone and iPad, built around Liquid Glass so your own movies and shows look and feel like they belong in an Apple app. It talks only to your server, keeps your access token in the Keychain, and collects nothing about you. Serafin is an independent project and is not affiliated with or endorsed by the Jellyfin project.

## Building

Serafin needs Xcode 26 or later (iOS 26.1 is the minimum OS) and [XcodeGen](https://github.com/yonaskolb/XcodeGen), which generates the Xcode project from `project.yml`.

```sh
brew install xcodegen
xcodegen generate
open Serafin.xcodeproj
```

From the command line:

```sh
xcodebuild -scheme Serafin -destination 'platform=iOS Simulator,name=iPhone 17' build
xcodebuild -scheme Serafin -destination 'platform=iOS Simulator,name=iPhone 17' test
swift test --package-path Packages/SerafinKit
```

Contributors should read [AGENTS.md](AGENTS.md) for the architecture, conventions and security rules, and [docs/PLAN.md](docs/PLAN.md) for the work plan.

## Licence

The code is released under the [MIT licence](LICENSE). The Serafin name and icon are not covered by it; see [TRADEMARK.md](TRADEMARK.md).
