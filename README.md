# GramMusic · MIXTRAX Pro (iOS)

A clean, ad-free iPhone music player inspired by **Pioneer MIXTRAX**, combining **Telegram Bot Sync**, **local audio imports (MP3 / M4A / FLAC / WAV / AAC)**, **100% offline non-stop DJ mixing**, and a **studio-grade Hi-Fi audio engine**.

> Built with SwiftUI & CoreAudio · No Mac or Xcode required (unsigned `.ipa` built via GitHub Actions for Feather / SideStore / AltStore / Sideloadly).

## ✨ Key Features

- **Pioneer MIXTRAX Non-Stop Engine**
  - Dual-deck seamless mixing with **5 DJ transition styles**: `Crossfade`, `Echo Out`, `Filter Sweep` (real biquad low-pass sweep), `Vinyl Brake` (varispeed turntable drop), and `Cut`
  - **On-device BPM & Loudness Analysis** (`AVAudioFile` + `Accelerate/vDSP`) with **Smart BPM Matching Order**
  - Play length modes (`Full`, `90s Mix`, `60s Mix`), adjustable blend duration (`4s / 8s / 12s / 16s`), and quiet intro/outro trimming
  - **Sleep Timer** with smooth 10-second fade-out
- **Hi-Fi Audio Engine (Apple Music / Car Stereo Tuned)**
  - **10-band octave biquad Equalizer** (`32 Hz → 16 kHz`) with automatic headroom preamp to prevent bass clipping
  - Continuous **`tanh` soft-knee mastering limiter** (zero digital crackle)
  - **`48 kHz` preferred sample rate** & subtle **Mid/Side Stereo Width** control
  - **Sound Check** per-track loudness normalization (`-14 dBFS` target)
  - Classic acoustic voicing presets: **`Harman Curve`**, **`Pioneer Punch`**, **`JBL Signature`**, **`Car Bass`**, `Electronic`, `Vocal Booster`, `Night`, and more
- **Car Mode**
  - High-contrast driving screen with extra-large touch controls, live BPM badge, quick EQ presets, and screen keep-awake
  - Lock Screen / steering-wheel Bluetooth media controls (Play/Pause, Skip, Seek, Favorite)
- **Offline-First Library**
  - **No `my.telegram.org` API keys required**: connect a free `@BotFather` bot to sync private/public channel audio posts & forwarded songs (up to Telegram's 20 MB Bot API limit)
  - **Import Files** via native `UIDocumentPicker(asCopy: true)` for local MP3 / M4A / FLAC / WAV / AAC files (no size limit)
  - **Favorites (❤️)**, **Recently Played**, **Custom Playlists**, **Sort Menu** (`Date`, `BPM`, `Title`, `Artist`, `Duration`, `Recent`)
  - **Auto-Clean Track Names** (strips `@channel`, `320kbps`, `_`, `.mp3` clutter) & manual tag editing
  - **Duplicate Finder & Cleanup**, **Offline Cache Size Cap** (`1 / 2 / 5 / 10 GB` or `Unlimited`) protecting Favorites and local imports
- **Synced Lyrics (Offline Cached)**
  - Fetches timed LRC lyrics from **LRCLIB** and caches them permanently on device for offline display

## 📲 Installation (iPhone)

1. Go to the latest green run in **Actions → Build Unsigned iOS IPA** (or **Releases**).
2. Download `GramMusic-unsigned-ipa.zip` and extract `GramMusic-unsigned.ipa`.
3. Install using **Feather**, **SideStore**, **AltStore**, or **Sideloadly**.
4. Inside the app, choose **Connect `@BotFather` Bot · No API Keys** (or **Try Demo Mode**), add your bot as Admin to any channel (or forward tracks to the bot DM), tap **Sync Now**, or use **Import Files** for local lossless tracks.

## Notes

- Telegram Bot API's standard `getFile` limit is **20 MB per file**; use **Import Files** for larger FLAC/WAV files.
- Official Dolby Atmos mixes and proprietary vendor SDKs (e.g., Clari-Fi / Sound Retriever / CarPlay entitlements) are not available on unsigned sideloaded apps. The included `Harman Curve`, `Pioneer Punch`, and `JBL Signature` presets are open mathematical EQ voicings paired with clean soft-knee limiting and headroom management.
- Based on the open-source `grammusic-ios` codebase (Firebase removed for clean personal/community builds).
