#!/usr/bin/env bash
# Tests dispatch-sync.sh with a stub curl on PATH. No network calls are made.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="$here/dispatch-sync.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"

# Stub curl: writes STUB_BODY to the --output file, prints STUB_STATUS, records args and stdin.
cat > "$tmp/bin/curl" <<'STUB'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    --output) out="$2"; shift ;;
  esac
  printf '%s\n' "$1" >> "$STUB_LOG"
  shift
done
cat >> "$STUB_LOG"
[ -n "$out" ] && printf '%s' "${STUB_BODY:-}" > "$out"
printf '%s' "${STUB_STATUS:-204}"
STUB
chmod +x "$tmp/bin/curl"

SHA=0123456789abcdef0123456789abcdef01234567
fail=0
pass() { echo "ok   - $1"; }
bad() { echo "FAIL - $1"; fail=1; }

# run <name> <expected-exit> [env assignments...] -- [script args...]
run() {
  local name="$1" want="$2"; shift 2
  local envs=() args=()
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ "${1:-}" = "--" ] && shift
  args=("$@")
  : > "$tmp/log"
  out=$(env -i PATH="$tmp/bin:$PATH" STUB_LOG="$tmp/log" GITHUB_SHA="$SHA" ${envs[@]+"${envs[@]}"} bash "$script" ${args[@]+"${args[@]}"} 2>&1)
  code=$?
  if [ "$code" -eq "$want" ]; then pass "$name"; else bad "$name (exit $code, wanted $want): $out"; fi
}

# Unhappy paths first.
run "missing token fails" 1 SYNC_ENVIRONMENT=development STUB_STATUS=204
echo "$out" | grep -q MONOREPO_DISPATCH_TOKEN && pass "missing token message names the secret" || bad "missing token message"
[ ! -s "$tmp/log" ] && pass "missing token makes no request" || bad "missing token made a request"

run "invalid environment fails" 1 MONOREPO_DISPATCH_TOKEN=tok SYNC_ENVIRONMENT=staging
[ ! -s "$tmp/log" ] && pass "invalid environment makes no request" || bad "invalid environment made a request"
run "environment with different case fails" 1 MONOREPO_DISPATCH_TOKEN=tok SYNC_ENVIRONMENT=Production
run "malformed sha fails" 1 MONOREPO_DISPATCH_TOKEN=tok GITHUB_SHA=abc123
run "unknown argument fails" 2 MONOREPO_DISPATCH_TOKEN=tok -- --nope

run "non-204 fails" 1 MONOREPO_DISPATCH_TOKEN=tok STUB_STATUS=401 'STUB_BODY={"message":"Bad credentials"}'
echo "$out" | grep -q "Bad credentials" && echo "$out" | grep -q "401" && pass "non-204 prints status and body" || bad "non-204 output"
run "404 fails" 1 MONOREPO_DISPATCH_TOKEN=tok STUB_STATUS=404

# Happy paths.
run "204 succeeds" 0 MONOREPO_DISPATCH_TOKEN=SECRETTOKEN123 STUB_STATUS=204
echo "$out" | grep -q SECRETTOKEN123 && bad "token leaked to output" || pass "token never printed"

run "empty variable defaults to development" 0 SYNC_ENVIRONMENT= -- --dry-run
echo "$out" | grep -q "^environment: development" && pass "empty defaults to development" || bad "empty default: $out"
run "unset variable defaults to development" 0 -- --dry-run
echo "$out" | grep -q "^environment: development" && pass "unset defaults to development" || bad "unset default: $out"
run "production accepted" 0 SYNC_ENVIRONMENT=production -- --dry-run
echo "$out" | grep -q "^environment: production" && pass "production selected" || bad "production: $out"

run "dry run prints url and payload" 0 -- --dry-run
echo "$out" | grep -q "^url: https://api.github.com/repos/neo4j-graphacademy/monorepo/dispatches$" && pass "dry-run url" || bad "dry-run url"
payload=$(echo "$out" | sed -n 's/^payload: //p')
want=$(jq -cn --arg s "$SHA" '{event_type:"contributions-merged",client_payload:{sha:$s,environment:"development"}}')
[ "$(echo "$payload" | jq -cS .)" = "$(echo "$want" | jq -cS .)" ] && pass "payload matches contract exactly" || bad "payload: $payload"
[ "$(echo "$payload" | jq -r '.client_payload.sha | test("^[0-9a-f]{40}$")')" = true ] && pass "payload sha is 40-hex" || bad "sha format"

run "real send posts the same payload" 0 MONOREPO_DISPATCH_TOKEN=tok SYNC_ENVIRONMENT=production
grep -qF '"environment":"production"' "$tmp/log" && grep -q '"event_type":"contributions-merged"' "$tmp/log" && pass "curl received the payload" || bad "curl payload"
grep -q "^--request$" "$tmp/log" && grep -q "^POST$" "$tmp/log" && pass "uses POST" || bad "method"

exit $fail
