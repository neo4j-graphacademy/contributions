#!/usr/bin/env bash
# Tests merge-approved.sh with a stub gh on PATH. Run: bash .github/scripts/merge-approved.test.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="$here/merge-approved.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"

# Stub gh: serves fixtures from $FX and records merges to $FX/merged.
cat > "$work/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [[ "$1" == "api" ]]; then
  shift
  [[ "$1" == "--paginate" ]] && shift
  path="$1"
  case "$path" in
    repos/o/r/pulls/*/reviews) cat "$FX/reviews.json" ;;
    repos/o/r/pulls/*) cat "$FX/pr.json" ;;
    repos/o/r/collaborators/*/permission)
      user="${path#repos/o/r/collaborators/}"; user="${user%/permission}"
      f="$FX/perm_$user.json"
      if [[ -f "$f" ]]; then cat "$f"; else echo '{"permission":"none"}'; fi ;;
    *) echo "unexpected: $path" >&2; exit 1 ;;
  esac
elif [[ "$1" == "pr" && "$2" == "merge" ]]; then
  echo "$*" > "$FX/merged"
else
  echo "unexpected: $*" >&2; exit 1
fi
STUB
chmod +x "$work/bin/gh"

pass=0
fail=0

# setup <state> <draft> <base> <review_state> <review_commit> <reviewer_perm>
setup() {
  export FX="$work/fx"
  rm -rf "$FX"; mkdir -p "$FX"
  cat > "$FX/pr.json" <<JSON
{"state":"$1","draft":$2,"base":{"ref":"$3"},"head":{"sha":"headsha1234567","repo":{"fork":true}}}
JSON
  cat > "$FX/reviews.json" <<JSON
[{"state":"$4","commit_id":"$5","user":{"login":"alice"}}]
JSON
  echo "{\"permission\":\"$6\"}" > "$FX/perm_alice.json"
}

# check <name> <expected merge|skip> <pr arg> [extra args]
check() {
  local name="$1" expect="$2" arg="$3"; shift 3
  local out rc actual
  rm -f "$FX/merged"
  out="$(PATH="$work/bin:$PATH" GITHUB_REPOSITORY=o/r bash "$script" "$arg" "$@" 2>&1)"; rc=$?
  if [[ -f "$FX/merged" ]]; then actual=merge; else actual=skip; fi
  if [[ "$expect" == "merge" && "$*" == *--dry-run* ]]; then
    [[ "$out" == DRY\ RUN* ]] && actual=merge || actual=skip
  fi
  if [[ $rc -eq 0 && "$actual" == "$expect" ]]; then
    pass=$((pass + 1)); echo "ok   - $name"
  else
    fail=$((fail + 1)); echo "FAIL - $name (rc=$rc actual=$actual): $out"
  fi
}

H=headsha1234567

setup open false main COMMENTED $H write
check "not approved (comment only)" skip 5

setup open false main CHANGES_REQUESTED $H write
check "changes requested" skip 5

setup open false main APPROVED oldsha999 write
check "approved an older commit" skip 5

setup open false main APPROVED $H read
check "reviewer without write access" skip 5

setup open false main APPROVED $H none
check "reviewer is not a collaborator" skip 5

setup closed false main APPROVED $H write
check "PR closed" skip 5

setup open true main APPROVED $H write
check "draft" skip 5

setup open false development APPROVED $H write
check "base not main" skip 5

setup open false main APPROVED $H write
check "non-numeric PR number" skip '5; rm -rf /'
check "empty PR number" skip ''

setup open false main APPROVED $H write
check "fork PR approved by maintainer on current head merges" merge 5
grep -q -- "--auto --squash" "$FX/merged" && echo "ok   - merge uses --auto --squash" && pass=$((pass + 1)) \
  || { echo "FAIL - merge flags"; fail=$((fail + 1)); }
grep -q -- "--admin" "$FX/merged" && { echo "FAIL - must not use --admin"; fail=$((fail + 1)); } \
  || { echo "ok   - no --admin"; pass=$((pass + 1)); }

setup open false main APPROVED $H admin
check "admin approver happy path" merge 5

setup open false main APPROVED $H maintain
check "dry run decides merge without merging" merge 5 --dry-run
[[ ! -f "$FX/merged" ]] && { echo "ok   - dry run did not merge"; pass=$((pass + 1)); } \
  || { echo "FAIL - dry run merged"; fail=$((fail + 1)); }

echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
