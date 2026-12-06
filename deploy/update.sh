#!/usr/bin/env bash
#
# Pull the latest main onto a box ./deploy/setup.sh already put into
# production, and restart it.
#
#   ./deploy/update.sh              # pull, rebuild, migrate, restart
#   ./deploy/update.sh --dry-run    # show what it would do, change nothing
#   ./deploy/update.sh --no-restart # update the checkout, leave the old
#                                    # code running (e.g. to review first)
#
# Run as the user that owns the checkout, not root: the one privileged step —
# restarting the systemd unit — shells out to sudo for that line alone, same
# as a human would type it by hand.
#
# Safe to re-run: every step below is itself idempotent (git pull on a clean
# tree, mix deps.get, mix ecto.migrate, mix assets.deploy), the same property
# install.sh documents for itself.

set -euo pipefail
cd "$(dirname "$0")/.."

SERVICE_NAME="seriouslysimpleanalytics"
DRY_RUN=0
DO_RESTART=1

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)    DRY_RUN=1 ;;
    --no-restart) DO_RESTART=0 ;;
    -h|--help)    sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)            printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

bold=$(tput bold 2>/dev/null || true); dim=$(tput dim 2>/dev/null || true)
red=$(tput setaf 1 2>/dev/null || true); green=$(tput setaf 2 2>/dev/null || true)
yellow=$(tput setaf 3 2>/dev/null || true); cyan=$(tput setaf 6 2>/dev/null || true)
reset=$(tput sgr0 2>/dev/null || true)

say()  { printf '%s==>%s %s\n' "$cyan$bold" "$reset" "$*"; }
ok()   { printf '  %s✓%s %s\n' "$green" "$reset" "$*"; }
warn() { printf '  %s!%s %s\n' "$yellow" "$reset" "$*"; }
die()  { printf '%serror%s %s\n' "$red$bold" "$reset" "$*" >&2; exit 1; }

run() {
  if [ "$DRY_RUN" = "1" ]; then
    printf '  %swould run:%s %s\n' "$dim" "$reset" "$*"
  else
    "$@"
  fi
}

[ -f .env ] || die "No .env here. This isn't an install.sh checkout."
[ -f mix.exs ] || die "Run this from the application checkout (./deploy/update.sh)."

# Same as install.sh: mix.ecto.migrate and mix assets.deploy both compile the
# app, which means config/runtime.exs runs and needs DATABASE_URL (and
# friends) already in the environment — not just present in the file.
set -a
# shellcheck source=/dev/null
. ./.env
set +a

export MIX_ENV=prod

# -- 1. is the tree clean? --------------------------------------------------

# A dirty tree on the server is someone's unfinished edit, not something to
# steamroll. install.sh is safe to re-run because every step checks first;
# this one checks first too.
if [ -n "$(git status --porcelain)" ]; then
  die "Uncommitted changes in the checkout — resolve those first:
      git status"
fi

CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[ "$CURRENT_BRANCH" = "main" ] || warn "On branch '$CURRENT_BRANCH', not main."

# -- 2. pull -----------------------------------------------------------------

say "Pulling latest $CURRENT_BRANCH"
BEFORE="$(git rev-parse HEAD)"
run git fetch origin "$CURRENT_BRANCH"
run git merge --ff-only "origin/$CURRENT_BRANCH"
AFTER="$([ "$DRY_RUN" = "1" ] && echo "$BEFORE" || git rev-parse HEAD)"

if [ "$BEFORE" = "$AFTER" ]; then
  ok "Already up to date ($BEFORE)"
else
  ok "$BEFORE -> $AFTER"
fi

# -- 3. dependencies, migrations, assets ------------------------------------

say "Installing dependencies"
run mix deps.get --only prod
ok "Dependencies up to date"

say "Running migrations"
run mix ecto.migrate
ok "Database up to date"

say "Building assets"
run mix assets.deploy
ok "Assets built"

# -- 4. restart ---------------------------------------------------------------

if [ "$DO_RESTART" = "0" ]; then
  warn "Skipped restart (--no-restart). The running process is still on $BEFORE."
  exit 0
fi

say "Restarting $SERVICE_NAME"
run sudo systemctl restart "$SERVICE_NAME"

if [ "$DRY_RUN" = "1" ]; then
  ok "Dry run complete — nothing was changed."
  exit 0
fi

# Give it the same grace period the unit itself allows for GeoIP/boot before
# deciding it failed.
sleep 3
if systemctl is-active --quiet "$SERVICE_NAME"; then
  ok "$SERVICE_NAME is running"
else
  die "$SERVICE_NAME did not come back up. See why with:
      journalctl -u $SERVICE_NAME -n 50 --no-pager"
fi

printf '\n%sDeployed.%s  %s(%s)%s\n\n' "$green$bold" "$reset" "$dim" "$AFTER" "$reset"
printf '  Verify:  ./deploy/verify.sh your-domain.com\n'
printf '  Logs:    journalctl -u %s -f\n' "$SERVICE_NAME"
