/**
 * Release-contract test for the NAVYA Browser pipeline.
 *
 * This does NOT need GitHub. It feeds a realistic release payload - exactly the
 * shape `gh release create` + GitHub's API produce for a Chrome mini_installer
 * release - through the SAME functions the live site uses, and asserts that the
 * download button would light up correctly.
 *
 * It also asserts the guard conditions the CI workflow relies on:
 *   - the asset name the build produces matches the site's Windows pattern
 *   - a source archive can never be selected as the installer
 *   - a draft or a missing digest does not produce a broken UI
 *
 * Run: npx -y tsx navya-branding-kit/tests/release-contract.test.ts
 */
import assert from "node:assert/strict";
import { assetPatterns } from "../../navya-website/src/lib/downloads/config";
import {
  formatBytes,
  isSourceArchive,
  matchAsset,
  normalizeSha256,
  shortHash,
} from "../../navya-website/src/lib/downloads/core";
import { normalizeGitHubRelease } from "../../navya-website/src/lib/downloads/github";

let passed = 0;
const failures: string[] = [];

function test(name: string, fn: () => void) {
  try {
    fn();
    passed++;
    console.log(`  PASS  ${name}`);
  } catch (err) {
    failures.push(name);
    console.log(`  FAIL  ${name}\n        ${(err as Error).message}`);
  }
}

const ASSET = "NAVYA-Browser-Setup-x64.exe";
const DIGEST =
  "sha256:3f0c9a5e77b1d4c2a8e6f1093b57c4d2e8a1f6b3c9d05e7a2b4c6d8e0f1a3b5c";

console.log("release contract\n");

test("build output name matches the site's Windows x64 pattern", () => {
  const m = matchAsset(ASSET, assetPatterns());
  assert.ok(m, `${ASSET} did not match any asset pattern`);
  assert.equal(m.platform, "windows");
  assert.equal(m.arch, "x64");
  assert.match(m.label, /Windows x64/);
});

test("the .sha256 sidecar is not mistaken for an installer", () => {
  const m = matchAsset(`${ASSET}.sha256`, assetPatterns());
  assert.equal(m, null);
});

test("a source zip can never be selected as the installer", () => {
  for (const name of ["chromium-main.zip", "Source code (zip)", "navya-src.tar.gz"]) {
    assert.equal(isSourceArchive(name) || matchAsset(name, assetPatterns()) === null, true);
  }
});

test("release payload normalizes to stable Windows x64 with size + sha256", () => {
  const release = normalizeGitHubRelease({
    tag_name: "v142.0.7444.60",
    name: "NAVYA Browser v142.0.7444.60",
    draft: false,
    prerelease: false,
    published_at: "2026-12-10T18:00:00Z",
    html_url: "https://github.com/dev-marufbillah/chromium/releases/tag/v142.0.7444.60",
    body: "Explore Beyond.",
    assets: [
      { name: "chromium-142.zip", browser_download_url: "https://github.com/x/y/archive.zip", size: 900 },
      {
        name: ASSET,
        browser_download_url: `https://github.com/dev-marufbillah/chromium/releases/download/v142.0.7444.60/${ASSET}`,
        size: 138_412_032,
        digest: DIGEST,
      },
      {
        name: `${ASSET}.sha256`,
        browser_download_url: `https://github.com/dev-marufbillah/chromium/releases/download/v142.0.7444.60/${ASSET}.sha256`,
        size: 96,
      },
    ],
  });
  assert.ok(release, "release dropped");
  assert.equal(release.channel, "stable");
  assert.equal(release.version, "142.0.7444.60");
  assert.equal(release.assets.length, 1, "exactly one installer asset expected");
  const a = release.assets[0];
  assert.equal(a.fileName, ASSET);
  assert.equal(a.sizeBytes, 138_412_032);
  assert.equal(a.sha256, DIGEST.replace("sha256:", ""));
  assert.equal(formatBytes(a.sizeBytes), "132.0 MB");
  assert.match(shortHash(a.sha256!), /^3f0c9a5e…1a3b5c$/);
});

test("draft releases are never surfaced to customers", () => {
  const release = normalizeGitHubRelease({
    tag_name: "v142.0.7444.60",
    draft: true,
    prerelease: false,
    html_url: "https://example.invalid",
    assets: [],
  });
  assert.equal(release, null);
});

test("setup.exe named without navya is rejected (no stray Chrome installers)", () => {
  assert.equal(matchAsset("chrome_installer.exe", assetPatterns()), null);
});

test("installer without a digest is still usable, with sha256 null", () => {
  const release = normalizeGitHubRelease({
    tag_name: "v142.0.7444.60",
    draft: false,
    prerelease: false,
    html_url: "https://github.com/dev-marufbillah/chromium/releases/tag/v142",
    assets: [
      {
        name: ASSET,
        browser_download_url: "https://github.com/dev-marufbillah/chromium/releases/download/v142/" + ASSET,
        size: 100_000_000,
      },
    ],
  });
  assert.ok(release);
  assert.equal(release.assets[0].sha256, null);
  assert.equal(normalizeSha256(undefined), null);
});

console.log(`\n${passed} passed, ${failures.length} failed`);
if (failures.length > 0) {
  console.error("failed:", failures.join(", "));
  process.exit(1);
}
