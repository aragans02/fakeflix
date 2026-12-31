![Fakeflix: your Jellyfin library on iPhone, iPad, Mac and Samsung TV](https://raw.githubusercontent.com/aragans02/fakeflix/main/docs/images/banner.png)

# Fakeflix

Fakeflix plays the films, shows, music and audiobooks on your own [Jellyfin](https://jellyfin.org) server. Pick your device:

<table>
<tr>
<td align="center" width="33%"><a href="https://github.com/aragans02/fakeflix/tree/iPhone"><img src="https://raw.githubusercontent.com/aragans02/fakeflix/main/docs/images/iphone.png" alt="Fakeflix for iPhone and iPad"></a></td>
<td align="center" width="33%"><a href="https://github.com/aragans02/fakeflix/tree/MacOS"><img src="https://raw.githubusercontent.com/aragans02/fakeflix/main/docs/images/macos.png" alt="Fakeflix for Mac"></a></td>
<td align="center" width="33%"><a href="https://github.com/aragans02/fakeflix/tree/Tizen"><img src="https://raw.githubusercontent.com/aragans02/fakeflix/main/docs/images/tizen.png" alt="Fakeflix for Samsung TV"></a></td>
</tr>
<tr>
<td align="center"><b><a href="https://github.com/aragans02/fakeflix/tree/iPhone">iPhone and iPad</a></b><br>iOS and iPadOS 26.1 or later</td>
<td align="center"><b><a href="https://github.com/aragans02/fakeflix/tree/MacOS">Mac</a></b><br>macOS 26.1 or later, Apple silicon</td>
<td align="center"><b><a href="https://github.com/aragans02/fakeflix/tree/Tizen">Samsung TV</a></b><br>Used on Tizen 9</td>
</tr>
<tr>
<td align="center"><b><a href="https://github.com/aragans02/fakeflix/releases/download/iphone-app/Fakeflix.ipa">Download the app</a></b><br><a href="https://github.com/aragans02/fakeflix/tree/iPhone#install">How to install it</a></td>
<td align="center"><b><a href="https://github.com/aragans02/fakeflix/releases/download/mac-app/Fakeflix.dmg">Download the app</a></b><br><a href="https://github.com/aragans02/fakeflix/tree/MacOS#install">How to install it</a></td>
<td align="center"><b><a href="https://github.com/aragans02/fakeflix/releases/download/tv-app/Fakeflix.wgt">Download the app</a></b><br><a href="https://github.com/aragans02/fakeflix/tree/Tizen#install">How to install it</a></td>
</tr>
</table>

You need your own Jellyfin server. Fakeflix comes with nothing to watch or listen to.

## What each app has

| | iPhone and iPad | Mac | Samsung TV |
| --- | :---: | :---: | :---: |
| Films and shows | ✓ | ✓ | ✓ |
| Requests through Seerr | ✓ | ✓ | ✓ |
| Music, lyrics and Jam | ✓ | ✓ | |
| Audiobooks | ✓ | ✓ | |
| Downloads for offline | ✓ | ✓ | |
| Bookmarks and history in audiobooks | ✓ | | |
| Siri and Shortcuts across the app | ✓ | | |
| Live TV and SyncPlay | | ✓ | |
| Profile picker | | | ✓ |

## The code

| Branch | What it holds |
| --- | --- |
| `main` | This page and the current iPhone and iPad code, which the Mac app grew from |
| [`iPhone`](https://github.com/aragans02/fakeflix/tree/iPhone) | Work on the iPhone and iPad app |
| [`MacOS`](https://github.com/aragans02/fakeflix/tree/MacOS) | The Mac app |
| [`Tizen`](https://github.com/aragans02/fakeflix/tree/Tizen) | The Samsung TV app, which shares no code with the others |

[AGENTS.md](AGENTS.md) covers the architecture, conventions and tests, and [SECURITY.md](docs/SECURITY.md) covers security.

## Credits and licence

The iPhone and Mac apps are a fork of **[Serafin](https://github.com/timsullivan2019/serafin)** by Timothy Sullivan, and wouldn't exist without it. Their code is under the [MIT licence](LICENSE). The Serafin name and icon belong to its owner and aren't used here; see [TRADEMARK.md](TRADEMARK.md). The Mac app also uses mpv and FFmpeg through MPVKit (LGPL 3.0).

Fakeflix is an independent project. It isn't affiliated with or endorsed by Jellyfin, Serafin or Netflix.
