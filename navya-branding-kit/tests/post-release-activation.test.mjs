// Post-release activation test: feed the REAL normalized shape through the
// exact code path the /download page uses, and confirm the UI state flips from
// "Coming Soon" to an active download with version/size/date/SHA-256.
import { normalizeGitHubRelease } from "../../navya-website/src/lib/downloads/github.ts";
import { assetPatterns } from "../../navya-website/src/lib/downloads/config.ts";
import { matchAsset, formatBytes, shortHash } from "../../navya-website/src/lib/downloads/core.ts";

const SHA = "9f2c1d4e6b8a0347f5e2d1c9b8a706f5e4d3c2b1a09f8e7d6c5b4a39281706f5";

// This mirrors a real `gh release create` payload for the built installer.
const apiResponse = {
  tag_name: "v142.0.7444.60",
  name: "NAVYA Browser v142.0.7444.60",
  draft: false,
  prerelease: false,
  published_at: "2026-12-11T09:30:00Z",
  html_url: "https://github.com/dev-marufbillah/chromium/releases/tag/v142.0.7444.60",
  body:
    "# NAVYA Browser v142.0.7444.60\n\nExplore Beyond.\n\n## Download\n\n" +
    "| file | size | SHA-256 |\n| --- | --- | --- |\n" +
    "| `NAVYA-Browser-Setup-x64.exe` | 132.0 MB | `" + SHA + "` |\n\n" +
    "## System requirements\n\n- Windows 10 or Windows 11, x64\n- 4 GB RAM minimum\n",
  assets: [
    {
      name: "NAVYA-Browser-Setup-x64.exe",
      browser_download_url:
        "https://github.com/dev-marufbillah/chromium/releases/download/v142.0.7444.60/NAVYA-Browser-Setup-x64.exe",
      size: 138_412_032,
      digest: "sha256:" + SHA,
      state: "uploaded",
    },
    {
      name: "NAVYA-Browser-Setup-x64.exe.sha256",
      browser_download_url:
        "https://github.com/dev-marufbillah/chromium/releases/download/v142.0.7444.60/NAVYA-Browser-Setup-x64.exe.sha256",
      size: 96,
      state: "uploaded",
    },
  ],
};

const release = normalizeGitHubRelease(apiResponse);
if (!release) throw new Error("release was dropped");

const checks = [];
function check(name, cond, detail = "") {
  checks.push({ name, ok: !!cond, detail });
}

check("channel is stable", release.channel === "stable");
check("version parsed", release.version === "142.0.7444.60", release.version);
check("exactly one installer asset", release.assets.length === 1, `${release.assets.length} assets`);

const asset = release.assets[0];
check("file size present", asset.sizeBytes === 138_412_032, formatBytes(asset.sizeBytes) ?? "null");
check("sha256 parsed from digest", asset.sha256 === SHA);
check("short hash renders", /^9f2c1d4e…1706f5$/.test(shortHash(asset.sha256)), shortHash(asset.sha256));
check("release date present", release.publishedAt.startsWith("2026-12-11"));
check("release notes present", release.notes.includes("System requirements"));

// The download button only renders when hasAssets is true for the platform.
const matched = matchAsset(asset.fileName, assetPatterns());
check("asset maps to windows/x64", matched?.platform === "windows" && matched?.arch === "x64");
check("download URL is https on an allowed host", asset.downloadUrl.startsWith("https://github.com/"));

// The hero copy switches when a stable release with assets exists.
const hasShippedRelease = release.channel === "stable" && release.assets.length > 0;
check("hero switches to the shipped state", hasShippedRelease);

let failed = 0;
for (const c of checks) {
  if (!c.ok) failed++;
  console.log(`${c.ok ? "PASS" : "FAIL"}  ${c.name}${c.detail ? `  (${c.detail})` : ""}`);
}
console.log(`\n${checks.length - failed} passed, ${failed} failed`);
if (failed) process.exit(1);
