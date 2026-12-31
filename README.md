<p align="center"><a href="https://github.com/aragans02/fakeflix">Home</a> &nbsp;·&nbsp; <b>iPhone and iPad</b> &nbsp;·&nbsp; <a href="https://github.com/aragans02/fakeflix/tree/MacOS">Mac</a> &nbsp;·&nbsp; <a href="https://github.com/aragans02/fakeflix/tree/Tizen">Samsung TV</a></p>

<p align="center"><img src="https://raw.githubusercontent.com/aragans02/fakeflix/main/docs/images/iphone.png" width="400" alt="Fakeflix for iPhone and iPad"></p>

# Fakeflix for iPhone and iPad

Films, shows, music and audiobooks from your own Jellyfin server.

**[Download Fakeflix.ipa](https://github.com/aragans02/fakeflix/releases/download/iphone-app/Fakeflix.ipa)** for iOS and iPadOS 26.1 or later

## Install

The app isn't in the App Store, so you sign it with your own Apple ID.

1. Download `Fakeflix.ipa` on your computer.
2. Open it in [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io) with your iPhone connected, and sign in with your Apple ID.
3. Open Fakeflix and enter your server's address.

With a free Apple ID the app stops opening after 7 days. Install it again to renew it.

## What it does

- **Films and shows:** downloads for offline viewing, skipping of intros, and requests for missing titles through Seerr (needs the Jellyfin Enhanced plugin on your server).
- **Music:** mixes made from your own library, lyrics, an equaliser, crossfade, and playlists brought over from Spotify and Apple Music.
- **Jam:** guests scan a QR code and choose the music from their browser while it plays on your iPhone. It needs the small [Jam service](https://github.com/aragans02/fakeflix/blob/main/docs/SERVER.md#jam) beside your Jellyfin server.
- **Audiobooks:** chapters, bookmarks, a sleep timer, playback speeds and a listening history for each book.
- **Search** that copes with typos, and **Siri and Shortcuts** actions across the app.
- **Home and away:** give your server more than one address and Fakeflix uses the one that answers. It respects Low Data Mode.

## What your server needs

Films, shows, music, audiobooks and downloads work with any Jellyfin server. Requests for films and shows, intro skipping, lyrics, Jam and requests for missing music each need something extra on the server. **[How to set each one up](https://github.com/aragans02/fakeflix/blob/main/docs/SERVER.md)**

## Privacy

Your Jellyfin sign-in goes only to your own server. What you type in search is also sent to Apple, Deezer and Lidarr's catalogue, and sometimes Wikipedia, to find music you don't have. You can turn that off in Settings. [The full list](https://github.com/aragans02/fakeflix/blob/main/docs/SECURITY.md#outside-services) says what goes where.

## Made with AI

Most of the code in Fakeflix was written by AI (Anthropic's Claude), directed by [Aragan](https://github.com/aragans02), who uses the apps on their own server. It's an early version that few people have tried, so expect rough edges. Try it with a Jellyfin account that isn't an administrator first.

## Build it yourself

You need a Mac with Xcode 26 or later and [Homebrew](https://brew.sh). Once per Mac:

```sh
git clone -b iPhone https://github.com/aragans02/fakeflix.git
cd fakeflix
brew install xcodegen
scripts/generate.sh
open Fakeflix.xcodeproj
```

In Xcode, choose your Apple ID team under Signing & Capabilities for the Fakeflix target, pick your iPhone and press Run. After that, `scripts/iphone.sh` builds and installs it from Terminal. With a free Apple ID the app stops opening after 7 days, and running the script again renews it.

<details>
<summary>Other scripts</summary>

| Command | What it does |
| --- | --- |
| `scripts/iphone.sh <branch>` | Moves this folder to a branch, then builds and installs it. |
| `scripts/update.sh [branch]` | Only moves the folder. Saves a backup branch first, and stops if a file holds edits that aren't on GitHub. |
| `scripts/build-ipa.sh` | Builds an unsigned `Fakeflix.ipa` for Sideloadly or AltStore. |
| `scripts/autobuild.sh` | Starts the watcher that compiles the app whenever `.build-request` is touched. Also `status`, `stop` and `once`. |

[AGENTS.md](AGENTS.md) covers the architecture, conventions and tests.

</details>

## Credits and licence

This app is a fork of **[Serafin](https://github.com/timsullivan2019/serafin)** by Timothy Sullivan, and wouldn't exist without it. The code is under the [MIT licence](LICENSE). The Serafin name and icon belong to its owner and aren't used here; see [TRADEMARK.md](TRADEMARK.md).
