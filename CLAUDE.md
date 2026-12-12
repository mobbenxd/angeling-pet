# Angeling Pet

A floating macOS desktop pet (Swift/AppKit) that shows Claude Code session status, sends a message typed under a session's row to that session, rings reminders that it also adds to Calendar, shows the next Calendar meeting with a click to join, nudges you to rest and drink water, goes quiet during calls, meetings and screen mirroring, and shows unread counts for LINE and Discord. Distributed through GitHub Releases with a one-line installer.

## Layout

| Path | What |
|---|---|
| `src/main.swift` | The whole app, one file. Sections (`// MARK:`): sprite sheet, Bomber characters, session state, permission prompts, session chat (a message typed on the pet), Focus (jump to window), LINE, Discord, Updates, Reminders, Meetings (next Calendar events, read-only), Breaks (rest and water nudges from idle time), Quiet mode (call / meeting / mirroring detection), usage limits (Claude statusLine wrapper, Codex, AGY), rows/bubble, pet view, controller, settings window (SwiftUI), hotkeys (⌥⌘A/⌥⌘R always; ⌥⌘Y/⌥⌘N/⌥⌘1–4 only while a permission request waits), app entry plus debug modes |
| `hooks/angeling-hook.sh` | Claude Code hook (11 events). Writes `~/.claude/angeling-pet/state/<session>.json`, with a per-session mkdir lock and mktemp+mv writes |
| `hooks/angeling-permit.sh` | `PermissionRequest` hook (installed as `permit.sh`, timeout 600). Writes `permits/<id>.json`, waits for the app's `permits/<id>.answer` (allow/always/deny, or a JSON answers object for AskUserQuestion, sent back as `updatedInput.answers`); exits at once unless `permits/enabled` exists and Angeling runs (and for AskUserQuestion when `permits/no-questions` exists). Claude Code's own prompt shows meanwhile; answering it there usually SIGTERMs the hook, and otherwise the hook sees the tool's result in the transcript and exits |
| `hooks/angeling-inbox.sh` | `SessionStart` and `Stop` hook with `asyncRewake` (installed as `inbox.sh`, timeout 86400). Waits in the background for `inbox/<session>.<ms>.msg`, written by the app when a message is typed under a session's row (the app then pokes `inbox/<session>.fifo`), and exits 2 with the text, which Claude Code hands to Claude, waking an idle session. Exits at once unless `inbox/enabled` exists and `AI_AGENT` names Claude Code 2.1.345 or later (an older one would run it in the foreground and hang). `inbox/<session>.on` tells the app the session takes messages; on delivery the hook calls `hook.sh` with its own `AngelingMessage` event to update the row |
| `install.sh` / `uninstall.sh` | Installer: prebuilt app from a bundle, or builds from source. The Claude hook is optional |
| `get.sh` | One-line installer: downloads `Angeling.zip` from the latest release and runs its `install.sh` |
| `scripts/build.sh` | `swiftc` build into an `.app`. Version comes from `ANGELING_VERSION`, then the latest git tag, then `dev` |
| `scripts/sign.sh <app>` | Signs with the keychain's "Angeling Pet Signing" certificate, else ad-hoc. `build.sh` calls it; `package.sh` calls it with `--require-cert` |
| `scripts/package.sh <ver>` | Universal (arm64+x86_64) app plus release files in `dist/` |
| `scripts/import-characters.py <zip>` | Builds `assets/characters/` (sheets + `characters.json` frame table) from the Bomber character pack |
| `scripts/import-pet.swift <sheet> <id> "<Name>"` | Fits a generated sheet onto the Codex v2 grid as `assets/pets/<id>/` (Bee Husky came from `~/Downloads/huskey.png`, Banana Dog from `~/Downloads/banana-dog.webp`, Dino from `~/Downloads/dino.webp`, Business Unicorn from `~/Downloads/unicorn-sheet-fixed.png`, Banana Twins from `~/Downloads/banana-twins.png`, a source whose alpha was first cut hard at 128 to drop background-removal fringes) |
| `scripts/make-icon.swift <sheet> <out.icns>` | App icon from Angeling's first idle frame; `build.sh` runs it when the artwork is present (the icon is never committed) |
| `scripts/fetch-assets.sh` | Fills `assets/` from: a local Codex pet, then the latest release, then irowiki/myinstants |
| `docs/` | User guide in **Thai**. `docs/README.md` is the index; every page ends with a link back to it |

Runtime files: `~/Applications/Angeling.app`, `~/.claude/angeling-pet/` (hook, `permit.sh`, `inbox.sh`, artwork, `state/`, `permits/`, `inbox/`, `reminders.json`, `update.log`, and with limits on: `statusline.sh`, `statusline-orig.*`, `limits.json` from the status line, `limits-api.json` from the usage API, `limits-codex.json` and `limits-agy.json` for Codex and AGY), LaunchAgent `local.angeling.pet`, and UserDefaults domain `local.angeling.pet`.

## Build and check

```bash
./scripts/build.sh "$PWD/build/Angeling.app"      # compile check, doesn't touch the installed app
./scripts/build.sh && pkill -x Angeling; open ~/Applications/Angeling.app   # install locally
```

Screen recording isn't permitted, so verify UI with snapshot mode, which renders the window to a PNG and quits:

```bash
ANGELING_SNAPSHOT=/path/out.png build/Angeling.app/Contents/MacOS/Angeling
```

Fakes for snapshots are listed in `docs/Development.md`:
- `ANGELING_EXPANDED`, `ANGELING_LIMITS`, `ANGELING_LIMIT_AGE`, `ANGELING_CODEX_LIMITS`, `ANGELING_AGY_LIMITS`, `ANGELING_LIMIT_MODE`, `ANGELING_LIMIT_PLACE`, `ANGELING_LIMIT_STYLE`, `ANGELING_LIMIT_WINDOWS`, `ANGELING_LIMIT_SIZE`, `ANGELING_LIMIT_OUTLINE`, `ANGELING_LIMIT_MODELS`, `ANGELING_HIDE_ACTIVITY`, `ANGELING_HOVER`, `ANGELING_EMOTE`, `ANGELING_FORM`, `ANGELING_SETTINGS`, `ANGELING_SETTINGS_HEIGHT`, `ANGELING_TEAMS_GUIDE`, `ANGELING_MENU`
- `ANGELING_LINE_UNREAD`, `ANGELING_DISCORD_UNREAD`, `ANGELING_REMINDERS`, `ANGELING_PARSE`, `ANGELING_MEETINGS`, `ANGELING_BREAK`, `ANGELING_WATER`, `ANGELING_QUIET`, `ANGELING_STATE_DIR`, `ANGELING_PERMIT_DIR`, `ANGELING_PERMIT_STEP`, `ANGELING_CHAT`, `ANGELING_CHAT_OPEN`, `ANGELING_CHAT_TEXT`, `ANGELING_CHAT_SEND`, `ANGELING_INBOX_DIR`, `ANGELING_THEME`
- `ANGELING_CHARACTER`, `ANGELING_ANIM`
- `ANGELING_FAKE_VERSION`, `ANGELING_LATEST_VERSION`, `ANGELING_RELEASE_NOTES`, `ANGELING_WHATS_NEW`, `ANGELING_UPDATE_NOW`, `ANGELING_UPDATE_CMD`

Installer tests go in a throwaway HOME:
- `env -i HOME=<tmp> PATH=/usr/bin:/bin:/usr/sbin:/sbin ANGELING_NO_LAUNCH=1 bash get.sh --no-login`
- Always pass `--no-login`; otherwise `launchctl` replaces the real `local.angeling.pet` login item.
- The installer's `pkill` closes the user's real Angeling, so reopen it afterwards.
- Never run `defaults delete local.angeling.pet` or `uninstall.sh --purge` in tests: `defaults` ignores HOME and wipes the user's real prefs.
- `uninstall.sh` in a throwaway HOME still runs `launchctl bootout` on the real `local.angeling.pet` login item (`launchctl` ignores HOME). Load it again afterwards: `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.angeling.pet.plist`.
- Keep named pipes out of a test project's folder: a hook that reads the working tree (git-ai's checkpoint) blocks on opening one and the session hangs at PreToolUse.

## Rules

- **Git**: `main` is protected, so all changes go through a branch and a PR. Commits use `k.chaipaphat@gmail.com`. Merge with `gh pr merge <n> --rebase --delete-branch`: squash makes GitHub author the commit with the noreply address, and `--author-email` is rejected. Merge or release only when the user says so.
- **Releases**: friends install and update from the latest release, not from `main`. Release steps:
  1. `./scripts/package.sh X.Y.Z`
  2. `gh release create vX.Y.Z dist/* --target main …` (every release must attach all of `dist/*`)
  3. verify with the real one-liner in a throwaway HOME

  Running apps notice a new release within 6 h.

  The app shows the release notes to users (the 🎁 row before updating, the ✨ row after), so every release's notes start with a `## มีอะไรใหม่` heading and up to four short Thai bullets (one line each, user-facing, no code names). Details in English can follow under another heading; without that heading the app falls back to the first top-level bullets.
- **Artwork** (Angeling sprite sheet, Ragnarok emotes, level-up sound) is © Gravity. It is never committed (see `.gitignore`); it ships only as release assets. The Bomber characters (`assets/characters/`, built by `scripts/import-characters.py`) follow the same rule and ship as `characters.zip`; extra Codex pets (`assets/pets/`, e.g. Bee Husky, Banana Dog, Dino, Business Unicorn, Smug Husky, Banana Twins) ship as `pets.zip`.
- **Privacy**: LINE and Discord show **counts only**, read from each app's Dock badge via `lsappinfo`. Do not read message contents or the Notification Center database, and do not ask for Full Disk Access. The user decided this explicitly.
- **UI text** is Thai and **code comments** are English, matching the existing style. Keep `main.swift` as one file and follow its section layout.
- **Signing** uses a self-signed certificate, "Angeling Pet Signing", kept only in the maintainer's login keychain (never committed). It makes the designated requirement bundle id + certificate, so macOS privacy grants (Calendar) survive updates; this was tested across two builds of a test app. Releases must be signed with it (`package.sh` refuses otherwise): one ad-hoc release makes every user re-allow Calendar. Builds without the certificate fall back to ad-hoc, which ties grants to the exact build. An earlier fixed-DR experiment on an ad-hoc signature did not make grants persist.
- **Self-update**: the installer must close its own parent app, so `install.sh` uses `pkill -a` (macOS `pkill` skips ancestors by default). Keep that flag.
- **Docs**: when behaviour changes, update `README.md` and the matching `docs/*.md` page, and check that every relative `.md` link resolves.
