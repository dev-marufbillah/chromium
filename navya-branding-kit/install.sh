#!/usr/bin/env bash
# Install the NAVYA branding kit into the Chromium-repo checkout.
#
#   bash navya-branding-kit/install.sh /path/to/dev-marufbillah/chromium
#
# Idempotent: re-running replaces the kit and leaves everything else alone.
# Never touches upstream chromium/chromium - it only writes inside the
# destination repository you pass in.
set -euo pipefail

DEST="${1:-}"
if [ -z "$DEST" ]; then
  echo "usage: bash navya-branding-kit/install.sh /path/to/chromium-repo" >&2
  exit 2
fi

KIT="$(cd "$(dirname "$0")" && pwd)"
if [ ! -d "$DEST/.git" ]; then
  echo "error: $DEST is not a git checkout" >&2
  exit 2
fi

ORIGIN="$(git -C "$DEST" remote get-url origin 2>/dev/null || echo "")"
case "$ORIGIN" in
  *dev-marufbillah/chromium*) ;;
  *) echo "error: origin is '$ORIGIN' - refusing to install into a repository that is not dev-marufbillah/chromium" >&2; exit 2 ;;
esac

echo "installing kit into $DEST"
if [ "$KIT" = "$DEST/navya-branding-kit" ]; then
  # Already in place (running from inside the repository) - only the workflows
  # may need to move to the repository root.
  echo "kit already present at $KIT"
else
  rm -rf "$DEST/navya-branding-kit"
  mkdir -p "$DEST/navya-branding-kit"
  cp -R "$KIT/." "$DEST/navya-branding-kit/"
fi
# The workflows belong at the repository root, not inside the kit. Depending on
# how the tree was laid out they sit one level up, inside the kit, or already at
# the destination.
mkdir -p "$DEST/.github/workflows"
DEST_WF="$(cd "$DEST/.github/workflows" && pwd -P)"
for dir in "$KIT/.github/workflows" "$KIT/../.github/workflows" "$DEST/.github/workflows"; do
  [ -d "$dir" ] || continue
  SRC_WF="$(cd "$dir" && pwd -P)"
  for wf in "$dir"/*.yml; do
    [ -e "$wf" ] || continue
    name="$(basename "$wf")"
    if [ "$SRC_WF/$name" = "$DEST_WF/$name" ]; then
      continue            # already in place; copying would be a self-copy
    fi
    cp "$wf" "$DEST/.github/workflows/$name"
  done
done
rm -rf "$DEST/navya-branding-kit/.github"

shopt -s nullglob
set -- "$DEST"/.github/workflows/*.yml
shopt -u nullglob
if [ "$#" -eq 0 ]; then
  echo "error: no workflow files found next to the kit - the kit is incomplete" >&2
  exit 2
fi

echo
echo "installed:"
find "$DEST/navya-branding-kit" "$DEST/.github/workflows" -type f | sed "s|$DEST/|  |"
echo
echo "next:"
echo "  cd $DEST"
echo "  git add navya-branding-kit .github/workflows"
echo "  git commit -m \"Add NAVYA Browser branding kit and Windows build workflow\""
echo "  git push origin main"
