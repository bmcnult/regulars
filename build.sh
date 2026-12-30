#!/usr/bin/env bash
# Runs the build unattended: one fresh Claude Code session per phase, plus a
# separate verifier session. Stops on the first failure or block.
#
# Usage: bash scripts/build.sh [FIRST_PHASE] [LAST_PHASE]   (defaults: 1 6)
set -uo pipefail

FIRST="${1:-1}"
LAST="${2:-6}"

# Phase 7 (deploy prep) is manual by design.
if [ "$LAST" -gt 6 ]; then
  echo "Phase 7 is manual and is not run by this script. Capping at phase 6."
  LAST=6
fi

# Override if your CLI version needs different flags (check: claude --help)
CLAUDE_FLAGS="${CLAUDE_FLAGS:---permission-mode acceptEdits --allowedTools Read Write Edit Bash}"

REQUIRED_VARS=(APP_NAME APP_URL DATABASE_URL TEST_DATABASE_URL AUTH_SECRET OWNER_EMAIL RESEND_API_KEY EMAIL_FROM)

die() { echo "ERROR: $*" >&2; exit 1; }

# ---------- preflight ----------
command -v claude >/dev/null || die "claude CLI not found"
command -v git    >/dev/null || die "git not found"
command -v node   >/dev/null || die "node not found"
[ -f BUILD.md ]  || die "BUILD.md not found (run from the project root)"
[ -f CLAUDE.md ] || die "CLAUDE.md not found"
[ -f .env ]      || die ".env not found. Complete PREFLIGHT.md first."

git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repo. Run: git init"
BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")"
case "$BRANCH" in
  main|master|"") die "refusing to run on '${BRANCH:-no commits yet}'. Make a first commit, then: git checkout -b build" ;;
esac

# Load .env for the checks only (Claude sessions read it themselves)
set -a; . ./.env; set +a
for v in "${REQUIRED_VARS[@]}"; do
  [ -n "${!v:-}" ] || die "$v is empty in .env"
done
[ "$DATABASE_URL" != "$TEST_DATABASE_URL" ] || die "DATABASE_URL and TEST_DATABASE_URL must be different databases"
grep -qE '^\.env$' .gitignore 2>/dev/null || { echo ".env" >> .gitignore; echo "Added .env to .gitignore"; }

# Count invitees: owner + ALLOWED_EMAILS must be <= 5
INVITEES=0
if [ -n "${ALLOWED_EMAILS:-}" ]; then
  INVITEES=$(echo "$ALLOWED_EMAILS" | tr ',' '\n' | sed 's/ //g' | grep -c .)
fi
[ $((INVITEES + 1)) -le 5 ] || die "owner + ALLOWED_EMAILS is more than 5 people"

touch PROGRESS.md
echo "Branch: $BRANCH | phases $FIRST to $LAST"
echo

status_of() { grep -E "^$1 $2:" PROGRESS.md | tail -1 | sed -E "s/^$1 $2: *//"; }

show_failure() {
  echo
  echo "---- last notes in PROGRESS.md ----"
  tail -n 40 PROGRESS.md
  echo "-----------------------------------"
}

run_claude() {
  # $1 = prompt, $2 = log file
  # shellcheck disable=SC2086
  claude -p "$1" $CLAUDE_FLAGS 2>&1 | tee "$2"
  return "${PIPESTATUS[0]}"
}

mkdir -p .build-logs

for N in $(seq "$FIRST" "$LAST"); do
  if [ "$(status_of PHASE "$N")" = "DONE" ] && [ "$(status_of VERIFY "$N")" = "PASS" ]; then
    echo "Phase $N already done and verified. Skipping."
    continue
  fi

  # ----- builder session (skipped if the builder already finished and only verification is outstanding) -----
  if [ "$(status_of PHASE "$N")" != "DONE" ]; then
    echo "=== Phase $N: building ==="
    BUILD_PROMPT="You are running unattended. Read CLAUDE.md, BUILD.md and PROGRESS.md. Build ONLY phase $N from BUILD.md section 6, following the 'How to work through this spec' rules exactly: write your plan into PROGRESS.md, build, run the phase's VERIFIER checks, fix at most twice, then write the line 'PHASE $N: DONE' (or 'PHASE $N: FAILED' / 'PHASE $N: BLOCKED' with the reason) in PROGRESS.md, and commit. Do not start any other phase. Do not ask questions."
    run_claude "$BUILD_PROMPT" ".build-logs/phase-$N-build.log" || echo "(claude exited non-zero; checking PROGRESS.md)"
    S="$(status_of PHASE "$N")"
    if [ "$S" != "DONE" ]; then
      echo; echo "STOPPED: phase $N status is '${S:-no status written}'."
      show_failure; exit 1
    fi
  fi

  # ----- independent verifier session -----
  echo "=== Phase $N: verifying ==="
  VERIFY_PROMPT="You are an independent verifier running unattended. You did not write this code. Read CLAUDE.md, BUILD.md and PROGRESS.md. Re-run phase $N's VERIFIER checks from scratch (fresh test run, not the earlier results), and review the git diff for phase $N against BUILD.md for anything missing, wrong or out of scope (including anything in CLAUDE.md's 'Do not' list). You may fix small defects and commit as 'phase $N: verifier fixes', but do not add features. Then write 'VERIFY $N: PASS' or 'VERIFY $N: FAIL' plus your findings in PROGRESS.md and commit. Do not ask questions."
  run_claude "$VERIFY_PROMPT" ".build-logs/phase-$N-verify.log" || echo "(claude exited non-zero; checking PROGRESS.md)"
  V="$(status_of VERIFY "$N")"
  if [ "$V" != "PASS" ]; then
    echo; echo "STOPPED: verifier result for phase $N is '${V:-none}'."
    show_failure; exit 1
  fi
  echo "Phase $N: done and verified."
  echo
done

echo "Finished phases $FIRST to $LAST. Review PROGRESS.md, then try the app locally: npm run dev"
