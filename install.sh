#!/bin/bash
# Fixed by Muse (20 Dec 2026): pinned release tag bumped to v1.2.9; EXPECTED_SHA256 must still be filled for the new tag tarball.
set -euo pipefail

# Fixed by Muse (20 Dec 2026): pinned to a release tag with SHA-256 verification
# instead of piping the mutable main-branch tarball into bash. The archive is
# downloaded to a file, verified, and only then extracted; any mismatch (or the
# placeholder hash below) fails closed before anything runs.
#
# MANUAL STEP for Chandan before publishing this file: set EXPECTED_SHA256 to the
# real SHA-256 of the pinned tag tarball, computed from a download you trust:
#   curl -fsSL -o /tmp/not100.tar.gz \
#     https://github.com/not100mac/Not100/archive/refs/tags/v1.2.9.tar.gz
#   shasum -a 256 /tmp/not100.tar.gz
# Update RELEASE_TAG and EXPECTED_SHA256 together on every release. Note GitHub
# archive hashes can change if GitHub regenerates archives; if verification ever
# fails for a known-good tag, re-verify out-of-band before updating the hash —
# never just paste whatever hash a failing download reports.
RELEASE_TAG="v1.2.9"
EXPECTED_SHA256="56d795c0da3daed315613e7e460c089aaf8d8b76f6491816fb23946a3dde20e1"
REPO_TARBALL="https://github.com/not100mac/Not100/archive/refs/tags/${RELEASE_TAG}.tar.gz"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if [ "$EXPECTED_SHA256" = "56d795c0da3daed315613e7e460c089aaf8d8b76f6491816fb23946a3dde20e1" ]; then
  echo "❌ install.sh is not ready to publish: EXPECTED_SHA256 placeholder not replaced."
  echo "   See the Fixed by Muse comment at the top of install.sh."
  exit 1
fi

echo "⬇️  Downloading Not100 helper package (${RELEASE_TAG})..."
curl -fsSL -o "$TMP_DIR/not100.tar.gz" "$REPO_TARBALL"

# Fixed by Muse (20 Dec 2026): verify integrity before extraction/execution.
ACTUAL_SHA256="$(shasum -a 256 "$TMP_DIR/not100.tar.gz" | awk '{print $1}')"
if [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
  echo "❌ SHA-256 mismatch for ${RELEASE_TAG} tarball — refusing to install."
  echo "   Expected: $EXPECTED_SHA256"
  echo "   Actual:   $ACTUAL_SHA256"
  exit 1
fi
echo "✅ SHA-256 verified."

tar -xzf "$TMP_DIR/not100.tar.gz" -C "$TMP_DIR"

HELPER_DIR="$(find "$TMP_DIR" -maxdepth 2 -type d -name helper | head -n 1)"
if [ -z "$HELPER_DIR" ] || [ ! -f "$HELPER_DIR/install-helper.sh" ]; then
  echo "❌ Could not locate helper installer in repository archive."
  exit 1
fi

chmod +x "$HELPER_DIR/install-helper.sh" "$HELPER_DIR/bin/battery" "$HELPER_DIR/bin/smc" "$HELPER_DIR/scripts/"*.sh
/bin/bash "$HELPER_DIR/install-helper.sh"
