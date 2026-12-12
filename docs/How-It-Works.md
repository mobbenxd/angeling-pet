# หลักการทำงาน

```
Claude Code ──hook──► ~/.claude/angeling-pet/hook.sh ──► state/<session>.json
                                                              │ อ่านทุก 0.5 วินาที
LINE (Dock badge + Notification Center) ── ทุก 3 วินาที ──►    ▼
                                                     Angeling.app (src/main.swift)
```

## ไฟล์ในเครื่อง

| ที่อยู่ | คืออะไร |
|---|---|
| `~/Applications/Angeling.app` | ตัวแอป |
| `~/.claude/angeling-pet/hook.sh` | hook ที่ Claude Code เรียก |
| `~/.claude/angeling-pet/permit.sh`, `permits/` | hook `PermissionRequest` ที่รอปุ่มบน Angeling และไฟล์คำขอ / คำตอบ ดู[ตอบคำขออนุญาต](Permission-Buttons.md) |
| `~/.claude/angeling-pet/inbox.sh`, `inbox/` | hook ที่รอข้อความที่พิมพ์จากบับเบิล และไฟล์ข้อความ ดู[พิมพ์ข้อความถึง session](Session-Chat.md) |
| `~/.claude/angeling-pet/state/*.json` | สถานะของแต่ละ session |
| `~/.claude/angeling-pet/reminders.json` | การเตือนที่ตั้งไว้ |
| `~/.claude/angeling-pet/spritesheet.webp`, `emotes/`, `sounds/` | ภาพและเสียงเตือน |
| `~/.claude/angeling-pet/characters/` | ภาพตัวละคร Bomber และตารางเฟรม `characters.json` |
| `~/.claude/angeling-pet/pets/<id>/` | เพ็ตแบบ Codex เพิ่มเติม เช่น Bee Husky, Banana Dog, Dino, Business Unicorn, Smug Husky และ Banana Twins (`pet.json` และ sprite sheet) |
| `~/.claude/settings.json` | ลงทะเบียน hook |
| `~/Library/LaunchAgents/local.angeling.pet.plist` | เปิดเองตอน login |
| `defaults read local.angeling.pet` | การตั้งค่า (ตำแหน่ง, ตัวเลือก) |

## Hook

ลงทะเบียนไว้ 11 event: `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `Notification`, `PermissionRequest`, `Stop`, `StopFailure`, `SubagentStop`, `SessionEnd`

| Event | สถานะที่เขียน |
|---|---|
| `UserPromptSubmit` | กำลังทำ, บันทึก prompt |
| `PreToolUse` | กำลังทำ หรือตรวจดู (Read/Grep/Glob/Web) พร้อมบอกว่าทำอะไร; อ่าน task list จากเครื่องมือของ Claude desktop |
| `PermissionRequest`, `Notification` | ต้องดูตอนนี้ |
| `PostToolUseFailure`, `StopFailure` | ติดปัญหา |
| `Stop` | เสร็จแล้ว พร้อมข้อความสุดท้ายของ Claude |
| `SessionEnd` | ลบไฟล์ |

กติกาสำคัญ:
- ล็อกต่อ session (`mkdir` lock + เขียนไฟล์ชั่วคราวแล้ว `mv`) เพราะ tool ที่รันพร้อมกันเรียก hook พร้อมกัน
- ไม่ให้ `SubagentStop` หรือแจ้งเตือน idle ที่มาทีหลังเปิด session ที่เสร็จแล้วขึ้นมาใหม่
- `SessionStart` ตอน resume หรือ compact ไม่ล้างสถานะเดิม
- ใช้เวลาประมาณ 50–80 ms ต่อ event

`permit.sh` เป็น hook แยกสำหรับ `PermissionRequest` อย่างเดียว (timeout 600 วินาที) มันรอให้กดปุ่มบน Angeling ขณะที่กล่องถามของ Claude Code ขึ้นไปพร้อมกัน ตอบฝั่งไหนก่อนฝั่งนั้นชนะ ดู[ตอบคำขออนุญาต](Permission-Buttons.md#หลักการทำงาน)

`inbox.sh` เป็น hook แยกสำหรับ `SessionStart` และ `Stop` แบบ `asyncRewake` (timeout 86400 วินาที) มันรออยู่เบื้องหลังในแต่ละ session จนมีข้อความที่พิมพ์จากบับเบิล แล้วส่งให้ Claude และปลุก session ถ้ามันว่างอยู่ ตอนส่ง มันเรียก `hook.sh` ด้วย event `AngelingMessage` (event ของ Angeling เอง ไม่ใช่ของ Claude Code) เพื่ออัปเดตแถวของ session ดู[พิมพ์ข้อความถึง session](Session-Chat.md#หลักการทำงาน)

## ไฟล์ state

```json
{
  "session": "2c86…",            "cwd": "/path/to/project",  "project": "project",
  "state": "running",            "text": "รัน: npm test",      "task": "prompt ที่สั่ง",
  "plan": [{"c": "ขั้นที่ 1", "s": "completed"}],
  "updated": 1793259079,
  "host": "local_…",  "app": "com.apple.Terminal",  "term": "Apple_Terminal",
  "tty": "/dev/ttys022",  "iterm": null
}
```

`host`, `app`, `term`, `tty` และ `iterm` ใช้หาหน้าต่างตอนคลิก (ดู [วิธีใช้งาน](Usage.md#เปิด-session-ไปที่ไหน))

## ตัวแอป

- เขียนด้วย Swift + AppKit ในไฟล์เดียว ไม่มี dependency และไม่ใช้เน็ต
- เป็นหน้าต่างลอยที่ไม่แย่งโฟกัส อยู่ทุก Space และไม่มีไอคอนใน Dock
- คีย์ลัด ⌥⌘A ใช้ Carbon hotkey จึงไม่ต้องขอสิทธิ์ Accessibility

## การเตือน

- เก็บใน `reminders.json` (ชื่อ, เวลา, `eventId` ของ event ในปฏิทิน, เวลาเลื่อน, เวลาที่เริ่มเตือน)
- สร้าง event ผ่าน EventKit ต้องได้สิทธิ์ Full Access เพื่ออ่าน event กลับมาได้
- ซิงก์กับปฏิทินเมื่อ EventKit แจ้งว่ามีการเปลี่ยนแปลง และทุก 60 วินาที: ถ้า event ถูกย้าย เวลาเตือนจะย้ายตาม ถ้าถูกลบ การเตือนจะถูกยกเลิก (เฉพาะการเตือนที่ยังไม่ดัง)
- ตรวจทุก 0.5 วินาทีพร้อมกับ state ของ session

## Discord

- จำนวนที่ยังไม่อ่าน: `lsappinfo info -only StatusLabel -app com.hnc.Discord` (ป้ายบนไอคอนใน Dock) ไม่ได้อ่านข้อความ

## การอัปเดต

- ตอนเปิดแอปและทุก 6 ชั่วโมง ดูว่า `https://github.com/mobbenxd/angeling-pet/releases/latest` พาไปที่ tag ไหน (ไม่ติดโควตา 60 ครั้งต่อชั่วโมงของ GitHub API) ถ้าไม่ได้จึงถาม `https://api.github.com/repos/mobbenxd/angeling-pet/releases/latest` แล้วเทียบเลขเวอร์ชันกับของแอป (build จากซอร์สใช้ git tag ล่าสุด, ถ้าไม่มีจะเป็น `dev` ซึ่งไม่เตือน)
- อัปเดตโดยรัน `get.sh` เบื้องหลัง เก็บ log ที่ `~/.claude/angeling-pet/update.log` ตัวติดตั้งจะปิดแอปตัวเก่าแล้วเปิดตัวใหม่

## LINE

- จำนวนที่ยังไม่อ่าน: `lsappinfo info -only StatusLabel -app jp.naver.line.mac` (ป้ายบนไอคอนใน Dock) ไม่ได้อ่านข้อความ

---
[← สารบัญคู่มือ](README.md)
