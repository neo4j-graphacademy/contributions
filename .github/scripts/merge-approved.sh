#!/usr/bin/env bash
# Decide whether a PR may be queued for squash auto-merge, and queue it.
#
# Usage: merge-approved.sh <pr-number> [--dry-run]
# Env:   GITHUB_REPOSITORY (owner/name), GH_TOKEN, GITHUB_STEP_SUMMARY (optional)
#
# Always exits 0 on a refusal (with a notice) so the workflow does not go red
# for ordinary "not ready" states. Never bypasses branch protection.
set -euo pipefail

pr="${1:-}"
dry_run=0
[[ "${2:-}" == "--dry-run" ]] && dry_run=1
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
default_branch="main"

say() {
  echo "$1"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    echo "$1" >> "$GITHUB_STEP_SUMMARY"
  fi
}

skip() {
  say "SKIP: $1"
  exit 0
}

if [[ ! "$pr" =~ ^[0-9]+$ ]]; then
  skip "PR number is not numeric, refusing to continue"
fi

pr_json="$(gh api "repos/$repo/pulls/$pr")" || skip "could not load PR #$pr"

state="$(jq -r '.state' <<<"$pr_json")"
draft="$(jq -r '.draft' <<<"$pr_json")"
base="$(jq -r '.base.ref' <<<"$pr_json")"
head_sha="$(jq -r '.head.sha' <<<"$pr_json")"

[[ "$state" == "open" ]] || skip "PR #$pr is not open (state: $state)"
[[ "$draft" == "false" ]] || skip "PR #$pr is a draft"
[[ "$base" == "$default_branch" ]] || skip "PR #$pr targets '$base', not '$default_branch'"
[[ -n "$head_sha" && "$head_sha" != "null" ]] || skip "PR #$pr has no head sha"

reviews="$(gh api --paginate "repos/$repo/pulls/$pr/reviews" | jq -s 'add // []')" \
  || skip "could not load reviews for PR #$pr"

# Distinct approvers of the CURRENT head commit.
approvers="$(jq -r --arg sha "$head_sha" \
  '[.[] | select(.state == "APPROVED" and .commit_id == $sha) | .user.login] | unique | .[]' \
  <<<"$reviews")"

[[ -n "$approvers" ]] || skip "no approval on the current head commit ${head_sha:0:7} of PR #$pr"

approved_by=""
while IFS= read -r user; do
  [[ "$user" =~ ^[A-Za-z0-9-]+(\[bot\])?$ ]] || continue
  perm="$(gh api "repos/$repo/collaborators/$user/permission" 2>/dev/null | jq -r '.permission // "none"')" || perm="none"
  case "$perm" in
    admin | maintain | write)
      approved_by="$user"
      break
      ;;
  esac
done <<<"$approvers"

[[ -n "$approved_by" ]] || skip "approvers of ${head_sha:0:7} lack write access: $(tr '\n' ' ' <<<"$approvers")"

if [[ $dry_run -eq 1 ]]; then
  say "DRY RUN: would merge PR #$pr (approved by $approved_by on ${head_sha:0:7})"
  exit 0
fi

say "MERGE: enabling squash auto-merge for PR #$pr (approved by $approved_by on ${head_sha:0:7})"
gh pr merge "$pr" --repo "$repo" --auto --squash --match-head-commit "$head_sha"
