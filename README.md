<p align="center"><a href="https://github.com/aragans02/fakeflix">Home</a> &nbsp;·&nbsp; <a href="https://github.com/aragans02/fakeflix/tree/iPhone">iPhone and iPad</a> &nbsp;·&nbsp; <b>Mac</b> &nbsp;·&nbsp; <a href="https://github.com/aragans02/fakeflix/tree/Tizen">Samsung TV</a></p>

<p align="center"><img src="https://raw.githubusercontent.com/aragans02/fakeflix/main/docs/images/macos.png" width="400" alt="Fakeflix for Mac"></p>

# Fakeflix for Mac

Films, shows, music, audiobooks and live TV from your own Jellyfin server.

**[Download Fakeflix.dmg](https://github.com/aragans02/fakeflix/releases/download/mac-app/Fakeflix.dmg)** for Macs with Apple silicon on macOS 26.1 or later

## Install

1. Open `Fakeflix.dmg` and drag Fakeflix to Applications.
2. Open Fakeflix. macOS blocks it the first time, because it isn't notarised, which needs a paid developer account.
3. Choose Open Anyway in System Settings > Privacy & Security.

Unlike the iPhone app, it doesn't expire.

## What it does

It has what the iPad app has, apart from the newest iPhone work such as book bookmarks and the wider Siri actions, and adds:

- **Video plays with mpv**, so files such as MKV with image subtitles play as they are instead of being converted by the server. Space plays and pauses, the arrows skip 10 seconds, Z fills the window, S opens audio and subtitles, and Escape closes.
- **Live TV** with the channels, a 12-hour guide, and recordings. **SyncPlay** starts and joins Jellyfin's groups for watching together.
- **Server** shows Jellyfin's dashboard to administrators, and its web app for what Fakeflix has no screen for. It signs in on its own, so Quick Connect must be on.

## What your server needs

Films, shows, music, audiobooks and downloads work with any Jellyfin server. Requests for films and shows, intro skipping, lyrics, Jam and requests for missing music each need something extra on the server. **[How to set each one up](https://github.com/aragans02/fakeflix/blob/main/docs/SERVER.md)**

## Privacy

Your Jellyfin sign-in goes only to your own server. What you type in search is also sent to Apple, Deezer and Lidarr's catalogue, and sometimes Wikipedia, to find music you don't have. You can turn that off in Settings › Privacy. Trailers come from YouTube. [The full list](https://github.com/aragans02/fakeflix/blob/main/docs/SECURITY.md#outside-services) says what goes where.

## Made with AI

Most of the code in Fakeflix was written by AI (Anthropic's Claude), directed by [Aragan](https://github.com/aragans02), who uses the apps on their own server. It's an early version that few people have tried, so expect rough edges. Try it with a Jellyfin account that isn't an administrator first.

## Build it yourself

You need Xcode 26 or later and [Homebrew](https://brew.sh).

```sh
git clone -b MacOS https://github.com/aragans02/fakeflix.git
cd fakeflix
brew install xcodegen
scripts/build-dmg.sh
```

This makes `Fakeflix.dmg` in the same folder, signed with your Apple ID certificate if Xcode has made one. A copy built on your own Mac opens as usual. [AGENTS.md](AGENTS.md) covers the architecture, conventions and tests.

## Credits and licence

This app is a fork of **[Serafin](https://github.com/timsullivan2019/serafin)** by Timothy Sullivan, and wouldn't exist without it. The code is under the [MIT licence](LICENSE). The Serafin name and icon belong to its owner and aren't used here; see [TRADEMARK.md](TRADEMARK.md). It also uses mpv and FFmpeg through MPVKit (LGPL 3.0).
