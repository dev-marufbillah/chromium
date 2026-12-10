#!/usr/bin/env bash
# Run every test in the branding kit from the workspace root.
set -euo pipefail
cd "$(dirname "$0")/../.."
echo "== release contract =="
npx -y tsx navya-branding-kit/tests/release-contract.test.ts
echo
echo "== post-release activation =="
npx -y tsx navya-branding-kit/tests/post-release-activation.test.mjs
echo
echo "== site regression suite =="
(cd navya-website && npx -y tsx scripts/tests/download-tests.ts | tail -2)
