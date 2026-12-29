# Topnook: notes for Claude Code

A macOS notch app in Swift, based on Boring Notch (GPL v3). The person asking may not be a developer: use plain words.

## Installing it for someone

1. Check the Mac: `uname -m` must say `arm64`, and `sw_vers -productVersion` must be 14 or higher.
2. Tell them first: the app isn't checked by Apple, because its maker has no paid developer account. Installing means trusting this repository. Offer to build from source instead if they prefer, which needs Xcode.
3. If Boring Notch or another notch app is running, say that both would draw over the notch, and ask whether to quit it. Don't delete it.
4. Read `scripts/install.sh`, then run it. It needs no admin password. Never use `sudo`, and never turn off Gatekeeper or other macOS protection to get past a problem.
5. Topnook opens a welcome window. Go through the permissions with them using the table in `README.md`. They click Allow themselves.
6. Ask whether they want the Claude Code status. It needs Node (`command -v node`); if there is none, say so and skip it. Otherwise clone the repository and run `node claude-code/install.js`. It starts with their next session.
7. To open Topnook at login: Topnook's Settings > General.

Prayer times, the iCloud backup and Anghami are off at first. Settings > Prayer and Settings > Extras switch them on. Mention them, don't switch them on unasked.

**Updating** is the same script again. **Removing**: run `node claude-code/install.js --remove` if the status was on, quit Topnook, and move it to the Trash. Notes, screenshots and clipboard history stay in `~/Library/Containers/io.github.m7mdwb.topnook`. Only delete that folder if they ask, and tell them the notes go with it.

## If something is wrong

- Nothing at the notch: check that Topnook is running (`pgrep -x Topnook`) and that no other notch app is.
- Clipboard history stays empty: System Settings > Privacy & Security > Paste from Other Apps, allow Topnook.
- They skipped a calendar permission: opening Topnook's Settings > Calendar asks again.
- Calendar is empty: the account has to be in the Mac's own Calendar app.
- Playing but silent on AirPods: an iPhone probably took them. Press Play here on the card, or pick the AirPods again in the sound menu.

## Changing the code

- Build with `scripts/build.sh`. Errors land in `build-log.txt`.
- The project and folders keep the name `boringNotch`, so changes from the original are easy to bring over. The app, its ID and everything on screen say Topnook.
- What Topnook adds is in `boringNotch/components/`: `Pins`, `Prayer`, `EventAlerts`, `Extras` and `FromVeylit`. New files there join the build by themselves.
- The app is sandboxed. Folders outside its container need an entry in `boringNotch.entitlements`.
- Keep `LICENSE`, `THIRD_PARTY_LICENSES` and `LICENSE-Veylit.txt`. Anyone who gets a changed app must be able to get its source.
