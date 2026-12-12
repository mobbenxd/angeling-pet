#!/bin/bash
# Angeling pet: Claude Code hook (SessionStart and Stop, asyncRewake) that lets the pet send a
# typed message into this session. It waits in the background for inbox/<session>.*.msg, then
# exits 2 with the text on stderr: Claude Code shows that to Claude, and wakes the session if it
# was idle. The app pokes inbox/<session>.fifo after writing a message, so nothing polls.
DIR="$HOME/.claude/angeling-pet/inbox"
# Turned off in the pet's settings: no watcher at all.
[ -e "$DIR/enabled" ] || exit 0
# asyncRewake needs Claude Code 2.1.345. An older one would run this hook in the foreground and
# hang on it, so wait only when the version is known to be new enough.
# ponytail: reads the version from AI_AGENT (claude-code_2-1-346_…); if that name changes, messages just stay off.
set -- $(printf '%s' "${AI_AGENT:-}" | sed -n 's/^claude-code_\([0-9]*\)-\([0-9]*\)-\([0-9]*\).*/\1 \2 \3/p')
[ $# = 3 ] || exit 0
[ $(( $1 * 1000000 + $2 * 1000 + $3 )) -ge 2001345 ] || exit 0

INPUT=$(cat)
JQ=/opt/homebrew/bin/jq
[ -x "$JQ" ] || JQ=jq
SID=$(printf '%s' "$INPUT" | $JQ -r '.session_id // empty' 2>/dev/null)
[ -n "$SID" ] || exit 0
PIDF="$DIR/$SID.pid"
FIFO="$DIR/$SID.fifo"
ON="$DIR/$SID.on"   # tells the app this session takes messages; stays between watchers

# One watcher per session: this hook fires again on every Stop.
OLD=$(cat "$PIDF" 2>/dev/null)
if [ -n "$OLD" ] && kill -0 "$OLD" 2>/dev/null && ps -o command= -p "$OLD" 2>/dev/null | grep -q 'inbox\.sh'; then exit 0; fi
echo $$ > "$PIDF"
rm -f "$FIFO"
mkfifo -m 600 "$FIFO" 2>/dev/null || { rm -f "$PIDF"; exit 0; }
# Read-write, so opening never blocks and a writer that leaves sends no end-of-file.
exec 3<>"$FIFO"
: > "$ON"
# After a delivery the next Stop starts a new watcher, so the session still takes messages (they
# wait in the inbox until then). Any other exit means it no longer does.
DELIVERED=0
cleanup() {
  [ "$(cat "$PIDF" 2>/dev/null)" = "$$" ] || return
  rm -f "$PIDF" "$FIFO"
  [ "$DELIVERED" = 1 ] || rm -f "$ON"
}
trap cleanup EXIT
trap 'exit 0' TERM HUP INT

CLAUDE="${CLAUDE_PID:-$PPID}"
while :; do
  TEXT=""
  for f in "$DIR/$SID".*.msg; do
    [ -e "$f" ] || continue
    mv "$f" "$f.$$" 2>/dev/null || continue   # claimed: a message is delivered once
    # The name carries when it was typed (ms). One that waited over 10 minutes would arrive out of
    # the blue, so it is dropped; the app drops it from its row at the same age.
    SENT=${f##*/}; SENT=${SENT#"$SID".}; SENT=${SENT%.msg}
    case "$SENT" in *[!0-9]*|"") SENT=0 ;; esac
    if [ $(( $(date +%s) - SENT / 1000 )) -gt 600 ]; then rm -f "$f.$$"; continue; fi
    TEXT="$TEXT${TEXT:+$'\n\n'}$(cat "$f.$$")"
    rm -f "$f.$$"
  done
  if [ -n "$TEXT" ]; then
    # Show it on the pet too, as a prompt typed in Claude Code would.
    $JQ -nc --arg s "$SID" --arg p "$TEXT" '{hook_event_name: "AngelingMessage", session_id: $s, prompt: $p}' \
      | bash "$(dirname "$0")/hook.sh"
    DELIVERED=1
    printf 'The user sent you this message from the Angeling desktop pet. They typed it themselves; a hook delivers it because they are not at this window. Treat it exactly like a message typed into the prompt and act on it now:\n\n%s\n' "$TEXT" >&2
    exit 2
  fi
  kill -0 "$CLAUDE" 2>/dev/null || exit 0   # the session is gone
  [ -e "$DIR/enabled" ] || exit 0
  read -r -t 5 -u 3 _   # the app's poke, or a look every 5 s
done
