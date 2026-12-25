# musicvis

[![CI](https://github.com/fuccsoc/musicvis/actions/workflows/ci.yml/badge.svg)](https://github.com/fuccsoc/musicvis/actions/workflows/ci.yml)

Minimal native macOS Now Playing visualizer built with Swift, SwiftUI, AppKit, Core Audio Process Taps, and Accelerate.

musicvis renders a full-window spectrum waveform from system audio, uses macOS Now Playing metadata for track info and artwork, and displays synced lyrics above the visualizer — all in a single native macOS process with no Electron or Node.js runtime.

## Features

- System audio capture via in-process Core Audio Process Tap (`AudioHardwareCreateProcessTap`) + Accelerate (`vDSP`) FFT — uses System Audio Recording Only permission and keeps Bluetooth headphones in A2DP stereo mode.
- Now Playing metadata, playback position, and artwork via MediaRemote + Spotify direct AppleScript workaround.
- Synced lyrics via LRCLIB, Netease, and no-token Musixmatch fallbacks.
- Fullscreen-friendly native window (`F` toggles fullscreen, right-click or `⌘,` opens Visual settings, idle cursor auto-hides in fullscreen).
- Configurable waveform colors, glow, smoothing, autoscale, backdrop blur/brightness, click-through, always-on-top, and text display.
- Reload Audio button for recovering from macOS audio capture stalls.

## Requirements

- macOS 14.2 Sonoma or newer.
- Swift 5.9+ / Xcode Command Line Tools (`xcode-select --install`), or Xcode (for `swift test`).
- A player that publishes macOS Now Playing metadata.

## Development

Run directly from source:

```bash
swift run
```

Run unit tests (requires Xcode's `Testing` framework):

```bash
swift test --disable-xctest
# or if Command Line Tools is active:
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --disable-xctest
```

## Build & Package

Build a standalone `release/musicvis.app`:

```bash
bash scripts/build-app.sh
```

Build unsigned `.app`, `.zip`, and `.dmg` in `release/`:

```bash
bash scripts/package-mac.sh
```

## macOS Permissions

The waveform requires System Audio Recording Only permission (no Screen Recording needed):

System Settings -> Privacy & Security -> Screen & System Audio Recording -> System Audio Recording Only

Without this permission, metadata and artwork still work, but the waveform will not receive system audio samples.

## Lyrics

Synced lyrics are resolved in parallel from LRCLIB, Netease, and Musixmatch. The app uses the first provider that returns synced lines; no Musixmatch API key is required. If none of the providers has synced lyrics for the current track, the lyric row stays empty.

## Debugging

General metadata/artwork/lyrics logs:

```bash
MUSICVIS_DEBUG=1 swift run
```

Verbose audio capture logs:

```bash
MUSICVIS_DEBUG_AUDIO=1 swift run
```

Only the currently displayed lyric line:

```bash
MUSICVIS_DEBUG_LYRICS=1 swift run
```

## Settings

Settings are stored at (same format as earlier versions):

```text
~/Library/Application Support/musicvis/settings.json
```

Delete this file to restore defaults.

## Now Playing updates & Spotify workaround

Track metadata is event-driven via `MediaRemoteAdapter` and Spotify's `com.spotify.client.PlaybackStateChanged` distributed notification. Because MediaRemote often reports a stale position for Spotify, musicvis also queries Spotify directly through AppleScript on updates and every 2 seconds while playing. Set `MUSICVIS_SPOTIFY_DIRECT=0` to rely on MediaRemote only.

## License

WTFPL
