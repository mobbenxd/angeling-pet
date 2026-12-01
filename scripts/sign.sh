#!/bin/bash
# Sign an app so macOS privacy grants (Calendar) survive updates.
# Uses the self-signed "Angeling Pet Signing" certificate from the keychain when present: the app's
# designated requirement is then bundle id + certificate, the same for every build. Without the
# certificate it signs ad-hoc, which ties grants to the exact build.
#   ANGELING_SIGN_ID   identity to use instead (a name or SHA-1; "-" forces ad-hoc)
#   --require-cert     fail rather than fall back to ad-hoc (releases)
set -euo pipefail
APP="${1:?usage: scripts/sign.sh <app> [--require-cert]}"
REQUIRE="${2:-}"
NAME="Angeling Pet Signing"
ID="${ANGELING_SIGN_ID:-}"
if [ -z "$ID" ]; then
  # Not "find-identity -v": a self-signed certificate is listed as untrusted, yet signs fine.
  ID=$(security find-identity -p codesigning 2>/dev/null | awk -v n="\"$NAME\"" 'index($0, n) { print $2; exit }')
fi
if [ -n "$ID" ] && [ "$ID" != "-" ]; then
  if codesign --force --sign "$ID" "$APP" >/dev/null 2>&1; then
    echo "Signed with ${ANGELING_SIGN_ID:-$NAME}"
    exit 0
  fi
  echo "warning: signing with \"$ID\" failed (is the keychain locked?)" >&2
fi
if [ "$REQUIRE" = "--require-cert" ] && [ "$ID" != "-" ]; then
  echo "error: the \"$NAME\" certificate is needed to sign a release; an ad-hoc release makes every user re-allow Calendar. Set ANGELING_SIGN_ID=- to sign ad-hoc anyway." >&2
  exit 1
fi
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Signed ad-hoc"
