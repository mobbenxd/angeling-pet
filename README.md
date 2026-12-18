# Angeling Pet

A floating macOS desktop pet. Angeling, a little pink angel from Ragnarok Online, sits in a corner of your screen and:

- **reminds you** of things at the time you set (with the Ragnarok level-up sound) and puts them in your Calendar;
- **shows your LINE unread count** (from LINE's Dock badge; no message is read);
- **shows your Discord unread count** (DMs and @mentions, from Discord's Dock badge; no message is read);
- **reports your [Claude Code](https://claude.com/claude-code) sessions**, in the spirit of the Codex desktop pet: what each one is doing, which ones need you, and which ones have finished. Click to jump to a session.

Claude Code is optional: reminders, LINE and Discord work without it.

> เพ็ตลอยบนเดสก์ท็อป macOS: ตั้งเตือนพร้อมบันทึกลงปฏิทิน, บอกข้อความ LINE ที่ยังไม่อ่าน และรายงานงานของ Claude Code (ไม่มี Claude ก็ใช้ได้)

## Quick start

You need macOS 13 or later. No Xcode, git or Homebrew is needed.

1. Open **Terminal**: press ⌘ Space, type `Terminal`, then press Enter.
2. Paste this line and press Enter:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/mobbenxd/angeling-pet/main/get.sh | bash
   ```
3. Wait about 10 seconds for `Done!`. Angeling appears in the bottom-right corner and will start at every login.
4. Press **⌥⌘R** to set your first reminder. Click **Allow Full Access** when macOS asks about Calendar.

If you use Claude Code, it's picked up automatically. **⌥⌘A** shows or hides Angeling, and right-clicking it opens the menu; ตั้งค่า… (⌘,) opens the settings window.

### ติดตั้ง (ภาษาไทย)

1. เปิดแอป **Terminal**: กด ⌘ Space พิมพ์ `Terminal` แล้วกด Enter
2. วางคำสั่งข้างบน (บรรทัดที่ขึ้นต้นด้วย `curl`) แล้วกด Enter
3. รอประมาณ 10 วินาทีจนขึ้น `Done!` Angeling จะโผล่ที่มุมขวาล่าง และเปิดเองทุกครั้งที่เปิดเครื่อง
4. กด **⌥⌘R** เพื่อตั้งเตือน ถ้า macOS ถามเรื่องปฏิทิน ให้กด **Allow Full Access**

ต้องเป็น macOS 13 ขึ้นไป ขั้นตอนแบบละเอียดพร้อมวิธีแก้ปัญหาอยู่ที่ **[คู่มือการติดตั้ง](docs/Installation.md)**

## Documentation

The full guide (in Thai) is in **[docs/](docs/README.md)**.

| Getting started | Using Angeling | Maintenance and development |
|---|---|---|
| [Requirements](docs/Requirements.md) | [Usage: clicks, menus, hotkey](docs/Usage.md) | [Troubleshooting](docs/Troubleshooting.md) |
| [Installation](docs/Installation.md) | [Activity bubble and statuses](docs/Activity-Bubble.md) | [Updating and uninstalling](docs/Updating-and-Uninstalling.md) |
| [First run](docs/First-Run.md) | [Reminders](docs/Reminders.md) | [How it works](docs/How-It-Works.md) |
| | [Next meeting from Calendar](docs/Meetings.md) | [Development](docs/Development.md) |
| | [Break and water nudges](docs/Breaks.md) | |
| | [Quiet mode](docs/Quiet-Mode.md) | |
| | [LINE notifications](docs/LINE-Notifications.md) | |
| | [Discord notifications](docs/Discord-Notifications.md) | |
| | [Claude, Codex and AGY usage limits](docs/Usage-Limits.md) | |
| | [Emotes and animations](docs/Emotes-and-Animations.md) | |
| | [Use a different pet](docs/Custom-Pet.md) | |
| | [Answer permission prompts](docs/Permission-Buttons.md) | |
| | [Message a session from the bubble](docs/Session-Chat.md) | |

## ขนาดตัวละคร

ตั้งค่า → หน้าตา → ขนาดตัวละคร: ปรับ 100–250% แล้วเห็นผลทันที มีปุ่ม 100%, 150%, 200% และคืนค่า แอปจำขนาดแยกแต่ละตัวละคร โดย Chawee & Ma Jing เริ่มที่ 150% ตัวอื่น 100% กล่องข้อความและปุ่มไม่ขยายตาม ตัวละครขยายจากตำแหน่งเท้าเดิม ยกเว้นเมื่อจำเป็นต้องขยับให้อยู่ในขอบจอ

## Features

- **Activity bubble**: one row per session, showing its status (กำลังทำ / ต้องดูตอนนี้ / ติดปัญหา / เสร็จแล้ว), what it is doing right now, the prompt, and the task-list progress.
- **Finished tasks**: shown in green until you open or dismiss them, or for 30 minutes.
- **Collapse and expand**: the bubble shows either the two rows that matter most (with what each session is doing now; the rest counted in a "+N อื่น ๆ" line that turns orange when it hides a session waiting on you) or every session in full. Click "+N อื่น ๆ" to expand, or switch from the right-click menu. Hiding and showing the bubble with the eye button next to Angeling brings back the full list. Angeling remembers the choice. While collapsed, LINE and Discord counts move to badges on Angeling.
- **Claude, Codex and AGY usage limits** (each off by default, ตั้งค่า… → limit; with more than one on, each gets its own named row and bar, Claude first; the menu bar menu lists every provider's windows with reset times): the bubble's top row shows the weekly and 5-hour limits, e.g. `สัปดาห์ 62% · 5 ชม. 40%`, coloured blue, orange from 60% and red above 85%. Without a 5-hour window it shows the weekly reset day instead. When the bubble is hidden, Angeling shows them underneath: a power bar of two outlined pills (week on top, 5-hour below) and a label with both numbers, 5-hour first (`5 ชม. 40% · สัปดาห์ 62%`), or `limit: รอข้อมูล…` until the first numbers arrive. A model with a weekly limit of its own (Fable) is shown after them everywhere (`· Fable 50%`, a third pill, a second number on the compact chip); it comes from the usage API only, shows whichever windows are chosen, and can be turned off in the settings (แสดง limit ของ Fable). Settings choose bar and numbers, bar only, or numbers only; the 5-hour window, the week, or both; the bar's size (small, medium or large); and the bar's outline on or off. They can also show them all the time, or only under Angeling. Shows used or remaining. Angeling makes the `/omg` face once per cycle at 90%. Numbers come from Claude's usage API every 5 minutes (the same numbers as `/usage`, using Claude Code's login token read from the Keychain, an approach adapted from CodexBar), so they work from the Claude desktop app too. Claude Code also gives them to the status line, so turning this on wraps your status line (yours still runs) and turning it off puts it back (the last numbers are kept). See [Claude usage limits](docs/Usage-Limits.md).
- **Click to jump**:
  - Click a row to open that session.
  - Click Angeling to open the latest active session.
  - Works for the Claude desktop app (via deep link), Terminal and iTerm2 (selects the right tab), kitty (selects the right window), [herdr](https://herdr.dev) (switches to the pane, then raises the terminal showing it), the Herdr desktop app (shows the session's space, tab and pane), and VS Code, Cursor and Windsurf (focuses the window that holds the session, then its tab in Claude's extension; never opens a new window).
- **Hide**:
  - Hover Angeling to reveal a button that hides or shows the bubble. A red badge shows the number of active sessions while it is hidden.
  - Hide Angeling itself with ⌥⌘A or from the menu bar icon.
  - Pops back out when a session needs you (can be turned off).
- **Themes**: Classic (the pink bubble), Minimal light, Minimal dark, Liquid Glass (macOS 26+), Tokyo Night, Ragnarok (a Ragnarok Online window: blue title bar, grey frame, white list, flat rows), or follow macOS light / dark. Pick one in ตั้งค่า… → หน้าตา.
- **Characters**: swap Angeling for Bee Husky (a chibi husky puppy), Banana Dog (a dog with a banana body), Dino (a cartoon green T-rex), Business Unicorn (a chubby unicorn in a suit), Smug Husky (a smug husky with a tongue-out grin and an orange scarf), Banana Twins (two banana twins in blue striped pyjamas) or one of 18 Bomber characters (Thunder, Bomber Cat, Chick Squad, Tommy Shelby and more) from ตั้งค่า… → หน้าตา. Each one walks, waves and blinks when hurt in place of Angeling's animations. See [Use a different pet](docs/Custom-Pet.md).
- **Ragnarok cursor**: hovering Angeling turns the pointer into the Ragnarok Online cursor, a blue and white arrowhead that spins like the one in the game. In the Ragnarok theme the bubble's rows and button use it too. The cursor is drawn by the app, so it needs no extra artwork.
- **Answer permission prompts from the pet**: when Claude Code asks to run a command, edit a file or open a page, a red 🔐 row shows what it wants with อนุญาต (allow), ไม่ต้องถามอีก (allow and don't ask again, when Claude Code offers it) and ปฏิเสธ (deny) buttons. File edits show a diff preview (+/− counts and up to 10 changed lines). When Claude asks multiple-choice questions, they come one at a time (with back, next and a summary before sending) and their options are buttons too. While a request waits, ⌥⌘Y allows (or sends the answers), ⌥⌘N denies and ⌥⌘1–4 pick an option. Claude Code's own prompt still shows; whichever you answer first wins. Answering in Claude Code clears the row within about a second. Needs the `permit.sh` hook the installer adds; turn it off in ตั้งค่า… → ทั่วไป, where you can also keep the permission buttons but leave Claude's questions to Claude Code. See [Permission buttons](docs/Permission-Buttons.md).
- **Message a session from the bubble**: every session row has a 💬 button. Click it, type under the row and press Return: the message reaches that session's Claude at once, without switching windows or bringing another app forward. An idle session wakes up and starts on it; a busy one gets the first message mid-task and later ones when it finishes (the row says a message is waiting, and right-click cancels it). It works for sessions in the Claude desktop app, an IDE or any terminal, because a Claude Code hook (`inbox.sh`, `asyncRewake`) delivers the text rather than keystrokes, so no Accessibility permission is needed. Needs Claude Code 2.1.345 or later; turn it off in ตั้งค่า… → ทั่วไป. See [Message a session](docs/Session-Chat.md).
- **Needs you now**: when Claude asks for permission or asks you something, the row turns red with a slow pulse and moves to the top. Angeling gets a red "!" badge and plays a short sound (can be muted).
- **Choose what the bubble shows**: right-click a row, or open ตั้งค่า… → ทั่วไป, to turn the prompt, the latest message and the task list on or off.
- **Reminders**: press ⌥⌘R, type what to do and pick a date and time, or type both as one phrase (`พรุ่งนี้ 10 โมง ส่งรายงาน`, `อีก 15 นาที โทรหาแม่`, `tomorrow 3pm call John`): the time words set the date picker as you type and are left out of the title. Angeling adds a 30-minute event to your Calendar, then at that time pops out (even when hidden), plays the Ragnarok level-up sound and keeps an orange alert row until you click it or snooze it. Moving or deleting the event in Calendar moves or cancels the reminder. Adding it to Calendar needs Calendar access. See [Reminders](docs/Reminders.md).
- **Next meeting**: 15 minutes before a Calendar event starts (5 to 60, your choice), a 📅 row shows its name, its time and a countdown. Click it to open the event's Zoom, Google Meet, Teams or other meeting link (found in the event's URL, location or notes), or Calendar when it has none. A minute before the start the row turns orange and Angeling pops out and chimes once; the row stays for 10 minutes after the start for joining late. The menu lists the events up to the end of tomorrow. All-day, cancelled and declined events are left out. It only reads Calendar, with the access reminders already use; turn it off in ตั้งค่า… → แจ้งเตือน, where a short guide also shows how to add a Microsoft 365 account to macOS so that Teams and Outlook meetings appear. See [Next meeting from Calendar](docs/Meetings.md).
- **Quiet mode** (automatic part off by default, ตั้งค่า… → แจ้งเตือน → โหมดเงียบ): while an app has the microphone open (a call), during a Calendar meeting, or while the screen is mirrored, Angeling makes no sound, doesn't pop out, and hides the bubble and the LINE / Discord counts, leaving the pet and its badge; optionally it hides entirely. When that ends it calls once if a reminder is still ringing or a session is waiting. The 🤫 item in the menu turns it on or off by hand. The call check asks CoreAudio whether a process is recording, so it needs no microphone permission and hears nothing. See [Quiet mode](docs/Quiet-Mode.md).
- **Break and water nudges** (both off by default, ตั้งค่า… → แจ้งเตือน → พักและดื่มน้ำ): after 50 minutes at the Mac without a 5-minute pause (both adjustable), Angeling pops out, chimes once and keeps a ☕ row until you click it, snooze it or step away long enough. A 💧 row reminds you to drink every 60 minutes, without a sound, and counts the glasses you click off each day. Time is counted from keyboard and mouse idle time, so no permission is needed, and neither nudges during a Calendar meeting. See [Break and water nudges](docs/Breaks.md).
- **Discord**: a purple Discord row shows how many DMs and @mentions are unread. The number is Discord's own Dock badge count, so no permission is needed and no message is read. Click it to open Discord. See [Discord notifications](docs/Discord-Notifications.md).
- **Update notices**: when a new release is out, a 🎁 row shows the new version and up to four lines of what is new in it (from the release notes). Click it to update in place. Right-click it to open the release page or skip that version. After an update, a ✨ row lists what the new version brought until you click it.
- **LINE**: a green LINE row shows how many LINE messages are unread. The number is LINE's own Dock badge count, so no permission is needed and no message is read. Click it to open LINE. Right-click it to hide it until the count rises. See [LINE notifications](docs/LINE-Notifications.md).
- **Animations**: idle, running, reading, waiting, failed and waving, from the Codex pet sprite format. Drag Angeling and it runs along.
- **Ragnarok emotes** (`/heh` `/lv` `/wah` `/omg` `/swt` `/slur`):

  | Emote | When |
  |---|---|
  | `/heh` | A session gets a new task |
  | `/lv` | A task finishes |
  | `/wah` | A session needs your input (stays until you answer) |
  | `/omg` | A tool fails |
  | `/swt` | A session has been working for more than 5 minutes |
  | `/slur` | Nothing to do for 10 minutes |

## Requirements

| Need | For | Notes |
|---|---|---|
| macOS 13 or later | everything | Apple silicon or Intel |
| [Claude Code](https://claude.com/claude-code) | session reports (optional) | Install it before Angeling, or run the installer again afterwards |
| `jq` | session reports (optional) | Built into macOS 15+. On macOS 13–14: `brew install jq` |
| LINE / Discord for Mac | unread counts (optional) | Must be running; no permission needed |
| Xcode Command Line Tools | building from source only | `xcode-select --install` |

## Install

The installer does the following. It is safe to run again.

1. Installs `~/Applications/Angeling.app`: the prebuilt universal app from the release, or a local build when run from a git clone.
2. Copies the artwork, sounds and hook to `~/.claude/angeling-pet/`.
3. If Claude Code is installed, adds the hook to `~/.claude/settings.json`, keeping your other hooks. It saves a backup to `settings.json.angeling-backup` first.
4. Sets Angeling to start at login. Pass `--no-login` to skip this (`… | bash -s -- --no-login`).

### From source

```bash
git clone https://github.com/mobbenxd/angeling-pet.git ~/apps/angeling-pet
cd ~/apps/angeling-pet
./install.sh
```

This builds the app with `swiftc` and takes the artwork from the latest release. If you have the Codex `angeling` pet, it uses that instead; `ANGELING_CODEX_PET=<name>` picks another Codex pet. If something goes wrong, see [Troubleshooting](docs/Troubleshooting.md).

## Update

Angeling checks GitHub for a new release at launch and every 6 hours. When one is out, a 🎁 row appears in the bubble: click it and Angeling updates itself, then reopens. You can also run the Quick start command again. From a git clone, use `git pull && ./install.sh`.

## Uninstall

```bash
~/.claude/angeling-pet/uninstall.sh           # remove app, login item and hooks; restore your status line
~/.claude/angeling-pet/uninstall.sh --purge   # also delete ~/.claude/angeling-pet, reminders and preferences
```

## How it works

```
Claude Code hooks ──► hooks/angeling-hook.sh ──► ~/.claude/angeling-pet/state/<session>.json
                                                              │  (polled every 0.5 s)
                                                              ▼
                                                   Angeling.app (src/main.swift)
```

- **The hook** runs for `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `Notification`, `PermissionRequest`, `Stop`, `StopFailure`, `SubagentStop` and `SessionEnd`. It writes one small JSON file per session, recording:
  - the state, the current activity and the prompt;
  - the task list, read from the Claude desktop task list tool;
  - where the session lives (desktop session id, terminal app, tty, iTerm session id, kitty window id, herdr pane id, or the Herdr app's terminal id).
  
  Writes are locked per session, so parallel tool calls can't corrupt a file. It takes about 50–80 ms per event.
- **Messages typed on the pet** go through a second hook, `inbox.sh`, registered for `SessionStart` and `Stop` with `asyncRewake`. It waits in the background of each session for a file in `~/.claude/angeling-pet/inbox/` (the app pokes a named pipe, so nothing polls), then exits with code 2 and the text, which Claude Code hands to Claude, waking the session if it was idle.
- **Reminders** are stored in `~/.claude/angeling-pet/reminders.json` and linked to their Calendar events through EventKit.
- **Discord** is polled every 3 s: only its Dock badge, through `lsappinfo`.
- **LINE** is polled every 3 s: only its Dock badge, through `lsappinfo`.
- **Usage limits** (when turned on): every 5 minutes the app reads Claude Code's OAuth token (`security find-generic-password -s "Claude Code-credentials"`, or `~/.claude/.credentials.json`), calls `https://api.anthropic.com/api/oauth/usage`, and saves the result as `limits-api.json`. The token is cached until it expires or gets a 401. Once it has expired, the app renews it the way Claude Code does (`POST https://platform.claude.com/v1/oauth/token` with the refresh token) and writes the new tokens back into the same Keychain item through `security -i`, keeping every other field, because the Claude desktop app signs in on its own and never renews the CLI's token. Also, `statusLine` in `~/.claude/settings.json` runs `~/.claude/angeling-pet/statusline.sh`, which saves Claude Code's status JSON to `limits.json` and then runs your own status line. The app reads both every 3 s and uses the API's numbers while they are under 15 minutes old, otherwise the newer of the two. Numbers older than 30 minutes show their time (`ข้อมูล พฤ. 17:54`). Codex's limits come from `https://chatgpt.com/backend-api/wham/usage` with the unexpired token in `~/.codex/auth.json` (`limits-codex.json`), or else from the `rate_limits` line in the newest `~/.codex/sessions` log, whichever is newer. AGY's come from `agy usage --json`, AGY's own quota report (`~/.local/bin/agy`, or Homebrew's), run with `--log-file /dev/null` every 5 minutes while an `agy` process runs and every 15 otherwise, so a change in Google's quota API is AGY's to follow; it is skipped while AGY has no saved login, since it could open a browser to log in. Without `agy`, or when it fails, the app falls back to `https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary` (`cloudcode-pa.googleapis.com` is tried when that one has no windows), which answers other clients for the Claude and GPT models only, plus the Gemini models' shared quota from `fetchAvailableModels` on the same host (counted as the 5-hour window when it resets within five hours, else as the week's) with `agy`'s unexpired token from the Keychain (`security find-generic-password -s gemini -a antigravity`). Either way the result is saved as `limits-agy.json`. The token is cached until it expires or the Keychain item (or token file) changes, so logging in to another account takes effect at the next fetch; like Claude's, they show their time once older than 30 minutes. The app never refreshes the Codex or AGY token itself (`agy usage` may renew AGY's, as any `agy` run does).
- **The app** is a single-file AppKit program. Its network calls are the update check against GitHub's latest-release page (falling back to the releases API), which can be turned off in the settings (ตั้งค่า… → อัปเดต → ตรวจอัตโนมัติ), and, while usage limits are on, a request every 5 minutes to `api.anthropic.com` that carries your Claude Code OAuth token, plus one to `platform.claude.com` with its refresh token whenever it has expired (and, for Codex and AGY when they are on, to `chatgpt.com` with Codex's token, and for AGY through `agy usage` itself, or, without it, to `daily-cloudcode-pa.googleapis.com` / `cloudcode-pa.googleapis.com` with its token). It has no dependencies and runs as an accessory app, so it has no Dock icon.

## Artwork

Ragnarok Online, Angeling, the emotes and the level-up sound are © Gravity Co., Ltd. They are **not** covered by the MIT license and are not in the git history. They are published as assets of each [GitHub Release](https://github.com/mobbenxd/angeling-pet/releases) so that installs work out of the box, and they will be removed if the rights holder asks.

`scripts/fetch-assets.sh` fills `assets/` from, in order:

- **Sprite sheet**: your Codex pet `~/.codex/pets/${ANGELING_CODEX_PET:-angeling}`, if present; otherwise the release. You can also drop any Codex v2 sheet at `assets/spritesheet.webp`. See [Use a different pet](docs/Custom-Pet.md).
- **Emotes**: the release; otherwise the [iRO Wiki emote list](https://irowiki.org/wiki/Emotes).
- **Reminder chime**: the release; otherwise [MyInstants](https://www.myinstants.com/en/instant/level-up-ragnarok/). If neither works, reminders use a macOS sound.
- **Bomber characters**: the release's `characters.zip`. The sheets come from the Bomber game; like the rest of the artwork they are not covered by the MIT license and are not in the git history. `scripts/import-characters.py <pack.zip>` rebuilds `assets/characters/` from the original pack.
- **Extra pets** (Bee Husky, Banana Dog, Dino, Business Unicorn, Smug Husky, Banana Twins): the release's `pets.zip`, one Codex v2 pet per folder. `swift scripts/import-pet.swift <sheet> <id> "<Name>"` adds a pet to `assets/pets/`, fitting a generated sheet onto the exact 192×208 grid. It cuts apart frames drawn touching, and a row up to two frames short repeats its last frame. A pet's `pet.json` can also set `animations` (`{"idle": {"frames": 16, "ms": 90}}`) for up to 16 frames per animation on a sheet up to 16 cells wide.

## Development

```bash
./scripts/build.sh                        # rebuild ~/Applications/Angeling.app
pkill -x Angeling; open ~/Applications/Angeling.app
cp hooks/angeling-hook.sh ~/.claude/angeling-pet/hook.sh   # after editing the hook
./scripts/package.sh 1.2.3                # release files into dist/
```

Snapshot testing, the debug environment variables, hook tests and the release steps are covered in the [Development](docs/Development.md) guide.

## Contributing

`main` is protected, so all changes go through pull requests. Fork the repository or create a branch, then open a PR. Documentation lives in `docs/` and changes the same way.

## License

The code is released under the [MIT](LICENSE) license. The artwork is not covered by it; see [Artwork](#artwork).
