#!/bin/sh
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)"
SRC_CLI="$REPO_ROOT/Resources/sutto-cli"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

FAKE_APP="$TMP_ROOT/Sutto.app"
mkdir -p "$FAKE_APP/Contents/MacOS" "$FAKE_APP/Contents/Resources"
cat > "$FAKE_APP/Contents/MacOS/Sutto" <<'SH'
#!/bin/sh
exit 0
SH
chmod +x "$FAKE_APP/Contents/MacOS/Sutto"

FAKE_OPEN="$TMP_ROOT/fake-open.sh"
LOG_FILE="$TMP_ROOT/open.log"
FAIL_OPEN_FLAG="$TMP_ROOT/fail-open"
cat > "$FAKE_OPEN" <<EOF
#!/bin/sh
if [ -f "$FAIL_OPEN_FLAG" ]; then
  exit 1
fi
for a in "\$@"; do
  printf '%s\n' "\$a" >> "$LOG_FILE"
done
EOF
chmod +x "$FAKE_OPEN"

TEST_CLI="$FAKE_APP/Contents/Resources/sutto-cli"
/usr/bin/sed "s|/usr/bin/open|$FAKE_OPEN|g" "$SRC_CLI" > "$TEST_CLI"
chmod +x "$TEST_CLI"

export HOME="$TMP_ROOT/home"
mkdir -p "$HOME"

fail() {
  echo "CLI_TEST_FAIL: $1" >&2
  exit 1
}

STAGE_DIR="$HOME/Library/Caches/io.github.satoooh.Sutto/cli-stdin"

# 1. Piped stdin without '-' (the `git diff | sutto` case), byte-exact cmp
: > "$LOG_FILE"
EXPECTED_1="$TMP_ROOT/expected1.txt"
printf 'diff --git a/README.md b/README.md\n+hello\n\n' > "$EXPECTED_1"
cat "$EXPECTED_1" | "$TEST_CLI"
STAGED_PATH="$(tail -n 1 "$LOG_FILE")"
case "$STAGED_PATH" in
  "$STAGE_DIR"/stdin-*) ;;
  *) fail "piped stdin did not stage file; got: $(cat "$LOG_FILE")" ;;
esac
[ -f "$STAGED_PATH" ] || fail "staged file missing: $STAGED_PATH"
cmp -s "$EXPECTED_1" "$STAGED_PATH" || fail "piped content byte mismatch"
rm -f "$STAGED_PATH"

# 2. Explicit '-' argument with piped stdin
: > "$LOG_FILE"
EXPECTED_2="$TMP_ROOT/expected2.txt"
printf 'explicit dash\n' > "$EXPECTED_2"
cat "$EXPECTED_2" | "$TEST_CLI" -
STAGED_PATH="$(tail -n 1 "$LOG_FILE")"
cmp -s "$EXPECTED_2" "$STAGED_PATH" || fail "explicit '-' byte mismatch"
rm -f "$STAGED_PATH"

# 3. Empty piped stdin stages 0-byte file cleanly
: > "$LOG_FILE"
printf '' | "$TEST_CLI"
STAGED_PATH="$(tail -n 1 "$LOG_FILE")"
[ "$(wc -c < "$STAGED_PATH" | tr -d '[:space:]')" -eq 0 ] || fail "empty pipe not 0 bytes"
rm -f "$STAGED_PATH"

# 4. `sutto < /dev/null` (non-TTY character device, not pipe/file) opens blank app without staging
: > "$LOG_FILE"
"$TEST_CLI" < /dev/null
if grep -q "cli-stdin" "$LOG_FILE"; then
  fail "sutto < /dev/null should open blank app without staging; got: $(cat "$LOG_FILE")"
fi
[ "$(find "$STAGE_DIR" -maxdepth 1 -name 'stdin-*' | wc -l | tr -d '[:space:]')" -eq 0 ] || fail "leftover file after /dev/null"

# 5. Multiple file arguments including leading-hyphen filename preserve exact arg boundaries
: > "$LOG_FILE"
"$TEST_CLI" "my notes.md" "-weird.md" < /dev/null
LINE_COUNT="$(wc -l < "$LOG_FILE" | tr -d '[:space:]')"
[ "$LINE_COUNT" -eq 5 ] || fail "expected 5 open args (-a APP -- f1 f2), got $LINE_COUNT"
[ "$(sed -n '4p' "$LOG_FILE")" = "my notes.md" ] || fail "space arg corrupted"
[ "$(sed -n '5p' "$LOG_FILE")" = "./-weird.md" ] || fail "leading-hyphen arg not prefixed"

# 6. Exactly 10 MiB succeeds; 10 MiB + 1 byte is rejected and leaves 0 temp files
: > "$LOG_FILE"
dd if=/dev/zero bs=1048576 count=10 2>/dev/null | tr '\0' 'a' | "$TEST_CLI"
STAGED_PATH="$(tail -n 1 "$LOG_FILE")"
[ "$(wc -c < "$STAGED_PATH" | tr -d '[:space:]')" -eq 10485760 ] || fail "10 MiB boundary failed"
rm -f "$STAGED_PATH"

: > "$LOG_FILE"
if dd if=/dev/zero bs=10485761 count=1 2>/dev/null | tr '\0' 'a' | "$TEST_CLI" 2>/dev/null; then
  fail "10 MiB + 1 byte should have failed"
fi
[ ! -s "$LOG_FILE" ] || fail "oversized pipe should not invoke open"
[ "$(find "$STAGE_DIR" -maxdepth 1 -name 'stdin-*' | wc -l | tr -d '[:space:]')" -eq 0 ] || fail "oversized pipe leaked temp file"

# 7. Failed `open` removes staged temp file
: > "$LOG_FILE"
touch "$FAIL_OPEN_FLAG"
if printf 'fail open\n' | "$TEST_CLI" 2>/dev/null; then
  fail "failed open should return non-zero"
fi
rm -f "$FAIL_OPEN_FLAG"
[ "$(find "$STAGE_DIR" -maxdepth 1 -name 'stdin-*' | wc -l | tr -d '[:space:]')" -eq 0 ] || fail "failed open leaked temp file"

# 8. Symlinked staging dir AND symlinked parent cache dir are both rejected with stderr message & outside stays empty
OUTSIDE_DIR="$TMP_ROOT/outside"
mkdir -p "$OUTSIDE_DIR"
rm -rf "$STAGE_DIR"
ln -s "$OUTSIDE_DIR" "$STAGE_DIR"
ERR_OUT="$TMP_ROOT/symlink.err"
if printf 'nope\n' | "$TEST_CLI" 2>"$ERR_OUT"; then
  fail "symlinked cli-stdin should have been rejected"
fi
grep -qi "symlink" "$ERR_OUT" || fail "missing symlink refusal message: $(cat "$ERR_OUT")"
[ -z "$(ls -A "$OUTSIDE_DIR")" ] || fail "symlinked cli-stdin wrote into outside dir"

rm -rf "$HOME/Library/Caches/io.github.satoooh.Sutto"
ln -s "$OUTSIDE_DIR" "$HOME/Library/Caches/io.github.satoooh.Sutto"
if printf 'nope2\n' | "$TEST_CLI" 2>"$ERR_OUT"; then
  fail "symlinked app cache parent should have been rejected"
fi
grep -qi "symlink" "$ERR_OUT" || fail "missing parent symlink refusal message: $(cat "$ERR_OUT")"
[ -z "$(ls -A "$OUTSIDE_DIR")" ] || fail "symlinked parent wrote into outside dir"

# 9. --help works without crashing
"$TEST_CLI" --help | grep -q "Usage: sutto" || fail "--help output unexpected"

echo "CLI_TEST_PASS: all 9 shell assertions passed"
