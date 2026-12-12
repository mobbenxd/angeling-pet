# การพัฒนาและร่วมพัฒนา

## โครงสร้าง repo

| Path | คืออะไร |
|---|---|
| `src/main.swift` | ตัวแอปทั้งหมด |
| `hooks/angeling-hook.sh` | hook ของ Claude Code |
| `scripts/build.sh` | build `.app` (ทำไอคอนแอปจาก `spritesheet.webp` ให้ด้วยถ้ามีไฟล์) |
| `scripts/make-icon.swift` | สร้างไอคอนแอป `.icns` จากเฟรมแรกของท่า idle (ไอคอนไม่ถูก commit เพราะภาพเป็นลิขสิทธิ์ Gravity) |
| `scripts/fetch-assets.sh` | ดึง sprite และ emote |
| `install.sh`, `uninstall.sh` | ติดตั้งและถอนการติดตั้ง |
| `get.sh` | ตัวติดตั้งแบบคำสั่งเดียว (ดาวน์โหลด `Angeling.zip` จาก Release ล่าสุด) |
| `scripts/sign.sh` | เซ็นแอป: ใช้ใบรับรอง "Angeling Pet Signing" ใน Keychain ถ้ามี ไม่มีก็เซ็นแบบ ad-hoc (`build.sh` เรียกให้เอง) |
| `scripts/package.sh` | สร้างไฟล์สำหรับ Release (ต้องมีใบรับรองข้างบน ไม่งั้นหยุด) |
| `docs/` | คู่มือนี้ |

## Build และรัน

```bash
./scripts/build.sh                   # → ~/Applications/Angeling.app
pkill -x Angeling; open ~/Applications/Angeling.app
```

แก้ hook แล้วต้องคัดลอกไปวางที่เดิม:

```bash
cp hooks/angeling-hook.sh ~/.claude/angeling-pet/hook.sh
```

## ทดสอบหน้าตาโดยไม่ต้องจับภาพจอ

```bash
ANGELING_SNAPSHOT=/tmp/a.png ~/Applications/Angeling.app/Contents/MacOS/Angeling
```

| ตัวแปร | ผล |
|---|---|
| `ANGELING_EXPANDED=1` | แบบขยาย (ไม่ใส่ = แบบย่อ ไม่ว่าจะเลือกอะไรไว้) |
| `ANGELING_LIMITS=62,40` | จำลอง limit สัปดาห์,5 ชม. (`62,40,50` = มี limit ของ Fable 50% ด้วย, `71` = มีแค่สัปดาห์, `none` = ยังไม่มีตัวเลข limit, `wait` = ยังไม่มีข้อมูล) และเปิดการแสดง limit |
| `ANGELING_LIMIT_AGE=900` | ให้ limit จำลองของ Claude และ AGY เป็นข้อมูลเก่ากี่นาที (เกิน 30 นาทีจะขึ้นเวลาของข้อมูล) |
| `ANGELING_CODEX_LIMITS=12,88`, `ANGELING_AGY_LIMITS=71` | จำลอง limit ของ Codex และ AGY แบบเดียวกับ `ANGELING_LIMITS` และเปิดการแสดง |
| `ANGELING_LIMIT_MODE=left` | แสดง limit เป็น % ที่เหลือ |
| `ANGELING_LIMIT_PLACE=both` | ที่แสดง limit (`auto`, `both`, `bar`) |
| `ANGELING_LIMIT_STYLE=bar` | ใต้ Angeling แสดงอะไร (`both` = หลอดพลังและตัวเลข, `bar`, `text`, `chip` = ไอคอนและตัวเลข) |
| `ANGELING_LIMIT_WINDOWS=five` | limit ที่แสดง (`both`, `five`, `week`) |
| `ANGELING_LIMIT_SIZE=large` | ขนาดหลอดพลัง (`small`, `medium`, `large`) |
| `ANGELING_LIMIT_MODELS=0` | ซ่อน limit ของ Fable (`1` = แสดง) |
| `ANGELING_LIMIT_OUTLINE=0` | ปิดขอบหลอดพลัง (`1` = เปิด) |
| `ANGELING_HIDE_ACTIVITY=1` | ซ่อนบับเบิล (เห็นป้ายตัวเลข) |
| `ANGELING_HOVER=1` | แสดงปุ่มซ่อนหรือแสดง |
| `ANGELING_EMOTE=lv` | บังคับให้แสดง emote |
| `ANGELING_LINE_UNREAD=5` | จำลองจำนวน LINE ที่ยังไม่อ่าน |
| `ANGELING_DISCORD_UNREAD=4` | จำลองจำนวน Discord ที่ยังไม่อ่าน |
| `ANGELING_FAKE_VERSION=1.0.0` | ทำเหมือนแอปเป็นเวอร์ชันนี้ (และเช็คอัปเดตทันทีตอน snapshot) |
| `ANGELING_LATEST_VERSION=9.9.9` | ทำเหมือน GitHub มีเวอร์ชันนี้ (ไม่ต่อเน็ต) |
| `ANGELING_RELEASE_NOTES=$'## มีอะไรใหม่\n- ข้อแรก\n- ข้อสอง'` | ใช้ข้อความนี้เป็น release notes ของทุกเวอร์ชัน (ไม่ต่อเน็ต) |
| `ANGELING_WHATS_NEW=1` | แสดงแถว ✨ "อัปเดตแล้ว มีอะไรใหม่" ของเวอร์ชันปัจจุบันใน snapshot |
| `ANGELING_UPDATE_NOW=1` | เริ่มอัปเดตทันทีที่เปิดแอป |
| `ANGELING_UPDATE_CMD="…"` | คำสั่งที่ใช้แทน `get.sh` ตอนอัปเดต |
| `ANGELING_REMINDERS=/path.json` | ใช้ไฟล์การเตือนจำลอง (snapshot จะไม่ส่งเสียง) |
| `ANGELING_MEETINGS="ประชุมทีม\|8\|https://meet.google.com/abc;Standup\|-3\|"` | จำลองนัดในปฏิทิน: `ชื่อ\|อีกกี่นาที\|ลิงก์` คั่นแต่ละนัดด้วย `;` (snapshot จะไม่อ่านปฏิทินจริง) |
| `ANGELING_TEAMS_GUIDE=1` | เปิดไกด์ "นัด MS Teams / Outlook ไม่ขึ้น?" ในหน้าตั้งค่าหมวด `alerts` ไว้ |
| `ANGELING_SETTINGS_HEIGHT=900` | ทำให้หน้าต่างตั้งค่าสูงเท่านี้ เพื่อจับภาพส่วนที่ต้องเลื่อนลงไปดู |
| `ANGELING_QUIET=call` | ทำเหมือนอยู่ในโหมดเงียบ (`call`, `meeting`, `mirror` หรือ `manual` สำหรับเปิดเอง) |
| `ANGELING_BREAK=55` | แสดงแถวเตือนให้พัก เหมือนทำงานมา 55 นาที |
| `ANGELING_WATER=1` | แสดงแถวเตือนให้ดื่มน้ำ |
| `ANGELING_FORM=1` | จับภาพหน้าต่างตั้งเตือนแทนตัว Angeling (ใส่ข้อความแทน `1` เพื่อใช้เป็นสิ่งที่พิมพ์ในช่อง เช่น `ANGELING_FORM="พรุ่งนี้ 10 โมง ส่งรายงาน"`) |
| `ANGELING_PARSE="พรุ่งนี้ 10 โมง ส่งรายงาน;บ่ายสาม ประชุม"` | พิมพ์ว่าแต่ละประโยค (คั่นด้วย `;`) ถูกอ่านเป็นวันเวลาและชื่อการเตือนอย่างไร แล้วปิด |
| `ANGELING_MENU=1` | จับภาพรายการในเมนูของไอคอนแถบเมนู (วาดเป็นรายการธรรมดา เพราะวาด NSMenu จริงนอกจอไม่ได้) |
| `ANGELING_SETTINGS=look` | จับภาพหน้าต่างตั้งค่าหมวดนี้แทนตัว Angeling (`general`, `look`, `alerts`, `limits`, `updates`) |
| `ANGELING_CHARACTER=thunder` | ใช้ตัวละครนี้ (`angeling`, `id` ของเพ็ตใน `pets/` หรือ `id` ใน `characters.json`) |
| `ANGELING_ANIM=failed` | เล่นท่านี้ (`idle`, `running`, `review`, `waiting`, `failed`, `waving`, `jumping`, `running-left`, `running-right`) |
| `ANGELING_THEME=dark` | ใช้ธีมนี้ (`classic`, `light`, `dark`, `glass`, `tokyo`, `ragnarok`, `auto`) |
| `ANGELING_STATE_DIR=/path` | อ่านไฟล์ session จำลองจากโฟลเดอร์นี้แทนของจริง |
| `ANGELING_PERMIT_DIR=/path` | อ่านคำขออนุญาตจำลอง (`<id>.json` แบบใน[ตอบคำขออนุญาต](Permission-Buttons.md#หลักการทำงาน)) ใส่ `"pid": 0` เพื่อข้ามการเช็กว่า hook ยังอยู่ |
| `ANGELING_PERMIT_STEP=2` | ให้คำถามจำลองอยู่ที่ข้อนี้ (นับจาก 0; เท่ากับจำนวนข้อคือหน้าสรุป) ข้อก่อนหน้าตอบตัวเลือกแรกไว้ |
| `ANGELING_CHAT=1` | ให้ทุก session มีปุ่ม 💬 เหมือน hook `inbox.sh` รออยู่ (ดู[พิมพ์ข้อความถึง session](Session-Chat.md#หลักการทำงาน)) |
| `ANGELING_CHAT_OPEN=<session>` | เปิดช่องพิมพ์ใต้แถวของ session นี้ และพิมพ์ลง stderr ว่าหน้าต่างรับคีย์บอร์ดได้หรือไม่ |
| `ANGELING_CHAT_TEXT="ข้อความ"` | ใส่ข้อความนี้ในช่องพิมพ์ที่เปิดด้วย `ANGELING_CHAT_OPEN` |
| `ANGELING_CHAT_SEND=1` | ส่งข้อความใน `ANGELING_CHAT_TEXT` จริง (เขียนลง inbox) ใช้คู่กับ `ANGELING_INBOX_DIR` |
| `ANGELING_INBOX_DIR=/path` | ใช้โฟลเดอร์ inbox นี้แทนของจริง |

## ทดสอบ hook

```bash
printf '%s' '{"hook_event_name":"UserPromptSubmit","session_id":"test","cwd":"/tmp/demo","prompt":"ลองดู"}' \
  | bash hooks/angeling-hook.sh
cat ~/.claude/angeling-pet/state/test.json
rm ~/.claude/angeling-pet/state/test.json
```

## ออก Release

ผู้ใช้ทั่วไปติดตั้งจาก Release ล่าสุด จึงต้องออก Release ใหม่ทุกครั้งที่อยากให้คนอื่นได้ของใหม่

```bash
git switch main && git pull
./scripts/package.sh 1.2.3                       # → dist/
gh release create v1.2.3 dist/* --title "Angeling 1.2.3" --notes "…"
```

`dist/` มี:

| ไฟล์ | ใช้ทำอะไร |
|---|---|
| `Angeling.zip` | ชุดติดตั้งที่ `get.sh` ดาวน์โหลด: แอป universal (Apple silicon + Intel) ภาพ เสียง และสคริปต์ |
| `spritesheet.webp`, `emote-*.gif`, `levelup.mp3`, `characters.zip`, `pets.zip` | ภาพและเสียงแยกไฟล์ สำหรับคนที่ติดตั้งจาก git clone |

`package.sh` เซ็นแอปด้วยใบรับรอง self-signed ชื่อ **Angeling Pet Signing** จาก login keychain ของเครื่องที่ออก Release macOS จำสิทธิ์ปฏิทินจาก bundle id คู่กับใบรับรองนี้ ผู้ใช้จึงไม่ต้องอนุญาตใหม่หลังอัปเดต ถ้าเครื่องไม่มีใบรับรอง `package.sh` จะหยุด (ตั้ง `ANGELING_SIGN_ID=-` เพื่อเซ็นแบบ ad-hoc ทั้งที่รู้ว่าทุกคนจะโดนถามสิทธิ์ใหม่) เก็บสำเนา `.p12` ของใบรับรองไว้ให้ดี ถ้า private key หาย Release ถัดไปจะทำให้ทุกคนต้องอนุญาตปฏิทินใหม่หนึ่งครั้ง

`package.sh` ต้องมี `assets/characters/` และ `assets/pets/` ก่อน ถ้ายังไม่มีให้สร้างจากไฟล์ต้นฉบับ:

```bash
python3 -I scripts/import-characters.py ~/Downloads/bomber-all-18-characters.zip
```

```bash
swift scripts/import-pet.swift ~/Downloads/huskey.png bee-husky "Bee Husky"
```

```bash
swift scripts/import-pet.swift ~/Downloads/banana-dog.webp banana-dog "Banana Dog" "A pixel-art yellow dog with a banana body."
```

```bash
swift scripts/import-pet.swift ~/Downloads/dino.webp dino "Dino" "A cute cartoon green T-rex with a cream belly and a big toothy grin."
```

```bash
swift scripts/import-pet.swift ~/Downloads/unicorn-sheet-fixed.png business-unicorn "Business Unicorn" "A chubby chibi unicorn with a rainbow mane in a navy business suit."
```

ไฟล์ `unicorn-sheet-fixed.png` คือชีตที่ AI วาดมาแล้วแก้ให้ตรงตาราง: เติมแถว running ที่ขาดด้วยท่ากระโดด ตัดเฟรมที่เกิน และกลับด้านแถวเดินขวา

```bash
swift scripts/import-pet.swift ~/Downloads/banana-twins.png banana-twins "Banana Twins" "Two pixel-art banana twins in blue striped pyjamas."
```

ไฟล์ `banana-twins.png` ตัดค่า alpha ให้เป็น 0 หรือ 255 ที่จุด 128 ก่อน เพราะชีตต้นฉบับมีพิกเซลจาง ๆ สีแดงเหลืองเหลือจากการลบพื้นหลัง ซึ่งจะเห็นเป็นขอบเลอะบนพื้นมืด

ทุก Release ต้องแนบไฟล์ครบทุกตัว เพราะ `get.sh` และ `fetch-assets.sh` ดึงจาก `releases/latest`

ทดสอบตัวติดตั้งกับไฟล์ในเครื่อง โดยไม่ยุ่งกับการติดตั้งจริง:

```bash
env -i HOME=/tmp/fakehome PATH=/usr/bin:/bin:/usr/sbin:/sbin ANGELING_NO_LAUNCH=1 \
  ANGELING_BUNDLE_URL="file://$PWD/dist/Angeling.zip" bash get.sh --no-login
```

(คำสั่งนี้จะปิด Angeling ตัวจริงที่เปิดอยู่ด้วย ทดสอบเสร็จแล้วต้องเปิดใหม่)

| ตัวแปร | ผล |
|---|---|
| `ANGELING_BUNDLE_URL` | ที่อยู่ของ `Angeling.zip` สำหรับ `get.sh` |
| `ANGELING_RELEASE_URL` | ที่อยู่ของไฟล์ภาพและเสียงสำหรับ `fetch-assets.sh` |
| `ANGELING_NO_LAUNCH=1` | ติดตั้งโดยไม่เปิดแอป |

## ร่วมพัฒนา

`main` ถูกป้องกันไว้ ต้องแก้ผ่าน Pull Request เท่านั้น

1. Fork repo (หรือสร้าง branch ถ้ามีสิทธิ์)
2. `git switch -c feat/<ชื่อ>`
3. แก้โค้ด แล้วทดสอบด้วย snapshot
4. เปิด PR เข้า `main` พร้อมบอกว่าทดสอบอะไรไปแล้ว

## แก้คู่มือ

คู่มืออยู่ใน `docs/` ให้แก้แล้วเปิด PR เหมือนโค้ด ลิงก์ระหว่างหน้าให้ใช้ชื่อไฟล์แบบมี `.md` เช่น `[การติดตั้ง](Installation.md)` และถ้าเพิ่มหน้าใหม่ ให้เพิ่มลิงก์ใน `docs/README.md` ด้วย

## ทดสอบขนาดตัวละคร

รัน `python3 tests/run-character-size.py` เพื่อตรวจค่าเริ่มต้น ขอบเขต 100–250% การจำค่าแยกตัวละคร และการคืนค่า โดยใช้ preferences สำหรับทดสอบแยกจากแอปจริง

ใช้ `ANGELING_CHARACTER_SCALE=2.5` ร่วมกับโหมด snapshot เพื่อตรวจภาพขนาด 250% โดยไม่เปลี่ยนค่าที่บันทึกไว้

---
[← สารบัญคู่มือ](README.md)
