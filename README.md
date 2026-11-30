<p align="center"><img src="docs/images/app-icon.png" alt="Last Call app icon" width="160"></p>

<h1 align="center">Last Call</h1>

Last Call is a macOS menu bar app that shows your Claude, Codex (ChatGPT) and Gemini 5-hour session usage and weekly usage as percentages, with the time each one resets. The tick on each bar marks how much of the window has passed, so “Behind pace” means you’ve used less than an even share so far.

<p align="center"><img src="docs/images/screenshot.png" alt="Last Call’s popover open below its menu bar item: Current Session 10% used, resets in 47 min; This Week 36% used, resets Fri 3:00 AM; both behind pace" width="600"></p>

## Where the numbers come from

### Claude

Last Call reads the Claude Code sign-in from the login Keychain (item “Claude Code-credentials”) by running `/usr/bin/security`, then requests `https://api.anthropic.com/api/oauth/usage` with that access token. When the token is within 5 minutes of expiring, Last Call refreshes it at `https://platform.claude.com/v1/oauth/token` and writes the new tokens back to the same Keychain item, so Claude Code stays signed in. Nothing is sent anywhere else, and tokens are never logged or shown.

When “Show API Equivalent (Beta)” is on in Settings, the dollar figure under Current Session and This Week is computed from the transcripts in `~/.claude/projects` at Anthropic API list prices. It counts only Claude Code on this Mac, not claude.ai, the Claude apps, or other devices. The transcripts are read locally, and nothing is sent anywhere. Last Call keeps the last 8 days of token counts and file read positions in `~/Library/Caches/com.danielmccullum.LastCall/`.

It polls every 5 minutes (plus or minus 15 seconds), when the popover opens and the data is more than 60 seconds old, and after the Mac wakes. After an HTTP 429 the interval doubles, up to 30 minutes. While signed out it checks the Keychain every 60 seconds.

### Codex

Last Call reads the newest `rate_limits` record from the Codex session logs in `~/.codex/sessions` (or `$CODEX_HOME/sessions`), checking files from the last 8 days. It never reads `auth.json` and makes no network requests. Codex records these numbers with each request, so they are as of your last Codex request, and a window whose reset time has passed shows 0%. Last Call checks every 60 seconds, when the popover opens, and after the Mac wakes.

### Gemini

Gemini.app and Antigravity.app each run a local agent server that writes its process ID, port and CSRF token to a file in `~/.gemini/antigravity/daemon`. Last Call reads those files, skips any whose process has quit, and posts `RetrieveUserQuotaSummary` to each running server at `http://127.0.0.1:<port>`. Nothing is sent off your Mac, and Last Call reads no Google sign-in.

The response lists model groups (for example “Gemini Models” and “Claude and GPT models”), each with a 5-hour and a weekly limit, or only a weekly limit on the free tier. The popover shows the Gemini models group in the same rows as Claude and Codex, and any other group in smaller rows below, like Claude’s Opus and Sonnet rows. Other groups appear only once you’ve used one of their models. The menu bar item and notifications use the Gemini models group. When Gemini.app and Antigravity.app are signed in to different accounts, each group's name ends with the app it came from, for example “Gemini Models · Antigravity”.

Last Call checks every 2 minutes, when the popover opens and the data is more than 30 seconds old, and after the Mac wakes. While neither app is open, the popover shows the last numbers dimmed.

## Setup

### Claude

Sign in to Claude Code once. In Terminal:

```
claude /login
```

If Last Call finds no sign-in, the popover shows “Sign in to Claude Code to see your limits.” with a Copy Sign-In Command button that puts `claude /login` on the pasteboard.

### Codex

Send one request in Codex CLI or the Codex app. Until Codex has recorded its limits, the popover shows “No Codex usage found.”

### Gemini

Open Gemini.app or Antigravity.app. Until one is open, the popover shows “Open Gemini or Antigravity to see your limits.”

### Services and menu bar items

Settings › General › Services turns Claude, Codex and Gemini on or off. Codex starts on if `~/.codex/sessions` exists, and Gemini if `~/.gemini/antigravity/daemon` exists. Settings › General › Menu Bar › Items, shown when more than one is on, has two options:

- One Item: a single menu bar item with a service switch at the top of the popover. ⌘1, ⌘2 and ⌘3 select the services in the switch's order while the popover is open.
- One per Service: one item per service, each with its own style. Claude defaults to capsules, Codex to rings and Gemini to ring.

Settings › General › Menu Bar › Style picks the glyph:

- Capsules: two bars, 5-hour session on top, weekly below.
- Rings: two open arcs, 5-hour session outside, weekly inside.
- Ring: one full circle for the 5-hour session, filled clockwise from 12 o’clock. Weekly is not drawn.

With more than one service on, each item shows a letter (A for Claude, O for Codex, G for Gemini; set under Letters, empty for none). Put Letters Inside Rings draws it in the centre of Rings or Ring instead of before the glyph.

Notifications, including bells and reset alerts, are set per service in Settings › Notifications.

## Build

Requires macOS 26 and Xcode 26 or later.

```
Scripts/build-app.sh
```

This builds `dist/Last Call.app` and signs it ad hoc. `Build Last Call.command` does the same when double-clicked in Finder, then opens the app.

```
swift build
swift test
```

## Layout

- `Sources/LastCallKit/Codex`: Codex session log reader.
- `Sources/LastCallKit/Gemini`: Gemini and Antigravity local quota reader.
- `Sources/LastCallKit`: credentials, token refresh, usage client, models, pace math, formatting, notification rules.
- `Sources/LastCallApp`: menu bar item, popover, Settings, About, notifications, App Intent.
- `Tests/LastCallKitTests`: JSON decoding, pace math, countdown formatting, token expiry, refresh flow, notification rules, Codex log reading, Gemini quota reading.

## License

Copyright © 2026 Daniel McCullum. Last Call is free software under the [GNU General Public License v3.0](LICENSE): you may use, change and share it, and anything you distribute that's built from it must be shared under the same license.
