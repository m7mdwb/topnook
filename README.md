<p align="center"><img src="docs/icon.png" width="140" alt="Topnook icon"></p>
<h1 align="center">Topnook</h1>

Topnook puts your MacBook's notch to work. Move the pointer up to it and it opens: music, today's calendar, sticky notes, screenshots, a focus timer. Move away and it's just the notch again.

It's a modified version of [Boring Notch](https://github.com/TheBoredTeam/boring.notch), made for my own Mac and now shared with friends.

## What it does

- **Music**: cover, song time and controls for whatever is playing.
- **Pins**: sticky notes with tick boxes, and copied screenshots. Drag them into any app. Search finds the words inside a screenshot in English, Turkish and Arabic.
- **Clipboard history**: press Control-Option-V. It's on from the start and keeps one day. Copies from password managers are skipped.
- **Calendar**: a card before a meeting with a Join button, and one when a reminder is due.
- **Focus timer**, with a small countdown beside the notch.
- **AirPods**: battery when they connect, and a card with a Play here button when your iPhone takes them mid-song.
- **Claude Code**: shows when Claude is working, done, or waiting for you.
- **Privacy**: hides notes, screenshots and events while you share your screen. Browser sharing may not be noticed, so Control-Option-H hides everything by hand.
- **Off until you switch them on**: prayer times, a daily backup to your iCloud Drive, and Anghami controls.

## What you need

A Mac with an Apple chip (M1 or newer) and macOS 14 or newer. So far it has only been tested on macOS 27.

## Install

### With Claude Code

Open Claude Code and paste this:

```
Install Topnook on this Mac from https://github.com/m7mdwb/topnook
Follow the instructions in its CLAUDE.md, and explain each permission before I click Allow.
```

### By hand

Run this in Terminal. It downloads the latest release, checks it, and puts it in Applications.

```bash
curl -fsSL https://raw.githubusercontent.com/m7mdwb/topnook/main/scripts/install.sh | bash
```

To update later, run the same thing again. Your notes and settings stay.

> [!IMPORTANT]
> I don't pay for an Apple developer account, so Apple hasn't checked this app. If you download the zip in a browser, macOS will block it, and you'd have to allow it in System Settings > Privacy & Security. If you'd rather not trust a ready-made app, build it from the source below.

### From source

You need Xcode from the App Store.

```bash
git clone https://github.com/m7mdwb/topnook.git
cd topnook
scripts/build.sh
open build/Build/Products/Release
```

Drag Topnook to Applications. An app you build yourself asks for its permissions again after every build.

## Permissions

macOS asks for each of these. Say no to any you don't need, and only that part stops working.

| Permission | What it's for |
|---|---|
| Calendar and Reminders | Meeting and reminder cards |
| Bluetooth | AirPods battery |
| Paste from other apps | Clipboard history and pinned screenshots |
| System Audio Recording | The moving waveform, and pausing Anghami when something else plays |
| Camera | The mirror |
| Contacts | Photos next to message notifications |
| Control of Music, Spotify or Messages | Playing music and sending replies from the notch |
| Accessibility (macOS 27 calls it Device Control and Data Access) | Replacing the volume and brightness pop-ups, showing notifications |

## Your data

Notes, screenshots and clipboard history stay on your Mac. There is no account and no tracking. Topnook goes online for lyrics (lrclib.net), Apple Music and Anghami covers and an animation file, if you use those parts. The iCloud backup is off by default. If you switch it on, pinned clipboard items are copied to your iCloud Drive too, so don't pin passwords or bank details.

## Claude Code status

```bash
node claude-code/install.js            # on
node claude-code/install.js --remove   # off
```

This needs [Node](https://nodejs.org). It adds a hook to `~/.claude/settings.json` and saves a copy of the old file next to it. The hook writes the state, the time, the session's ID, the folder name and which app Claude runs in to `~/Library/Caches/Topnook`. It never writes your prompts or Claude's answers.

## Remove it

Quit Topnook from the menu bar and drag it to the Trash. If you used the Claude Code status, run the remove command above first.

Your notes, screenshots and clipboard history stay in `~/Library/Containers/io.github.m7mdwb.topnook`. Delete that folder too if you want them gone.

## Credits and licence

Topnook is based on [Boring Notch](https://github.com/TheBoredTeam/boring.notch) 2.8-rc.2 by TheBoredTeam and its contributors, and was changed in December 2026. The charging light, clipboard history, headphone battery and privacy mode are adapted from [Veylit](https://github.com/code-savan/veylit). The output picker comes from [Atoll](https://github.com/Ebullioscopic/Atoll).

It's free software under the [GNU GPL v3](LICENSE), with no warranty. Other licences are in [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES). Topnook isn't connected to or endorsed by any of these projects.
