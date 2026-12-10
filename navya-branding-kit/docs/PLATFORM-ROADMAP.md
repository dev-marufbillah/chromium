# Platform roadmap — what exists, what it costs, what ships next

Rule enforced across the site and this repo: **a download button exists only
for a platform with a real, tested, published installer.** Today that is
Windows x64 only. Everything else below is either "needs work we can do" or
"needs an account/credential only the owner can obtain".

## Shipped

| Platform | Artifact | Status |
| --- | --- | --- |
| Windows x64 | `NAVYA-Browser-Setup-x64.exe` (Chromium `mini_installer`) | pipeline ready; builds on free GitHub-hosted `windows-latest` runners (see BUILD-RUNBOOK.md). Not yet run. |

## Next, in this order

### 1. Windows x64 — first real release

- Blocker: none. The build runs on free GitHub-hosted `windows-latest` runners
  (public repo: 4 vCPU / 16 GB / ~147 GB on `D:`), chained into resumable
  stages to stay under the 6-hour job limit.
- Work remaining: none in code. Push the workflows and run the workflow.
- Output feeds the live download button with no site changes.

### 2. Windows ARM64

- Same Chromium tree, `target_cpu = "arm64"`.
- Note: the hosted Windows runners are x64; Chromium cannot cross-compile to
  arm64 from x64 Windows without an arm64 toolchain, so this target needs a
  Windows-on-ARM machine as a runner.
- Asset name must be `NAVYA-Browser-Setup-arm64.exe` for the site pattern to
  match it.
- Status: **not built**. No button exists, correctly.

### 3. Linux x64 — `.deb`, `.rpm`, AppImage

- Chromium builds natively on Ubuntu runners; this is the cheapest next target.
- Needs its own branding pass: `BRANDING` (Linux fields are already honoured),
  `chrome/installer/linux/common/*` packaging templates, desktop entry, and
  `product_logo_*.png` (already in the kit).
- Disk: ~70 GB cold. Hosted `ubuntu-latest` offers ~65 GB usable on `/mnt`
  (redirect the workspace there) — workable, and the same staged approach from
  the Windows workflow applies.
- Status: **not built**. Requires a Linux packaging pass before any button.

### 4. macOS Apple silicon (and Intel if supported)

- Chromium builds on macOS but **distribution requires, from the owner**:
  - an Apple Developer Program membership (USD 99/yr) for a *Developer ID
    Application* certificate,
  - notarization credentials (App Store Connect API key or app-specific password),
  - a macOS build machine (Apple silicon, 16 GB+ RAM, 100 GB+ free).
- Without notarization, Gatekeeper blocks the `.dmg` on every customer machine,
  so publishing one would be a broken download. **No button until this exists.**
- Status: **blocked on external account**.

### 5. Android

- Chromium for Android builds (`target_os = "android"`), but a distributable
  app needs:
  - a release signing keystore (owner-generated, kept secret),
  - a Google Play Developer account (USD 25 one-time) for any store listing.
- A sideloaded `.apk` is possible before Play, but only with the keystore, and it
  carries an "unknown sources" warning. **No button until a signed APK exists.**
- Status: **blocked on external account + keystore**.

### 6. iOS

- Apple requires all iOS browsers on the system WebKit engine (EU DMA
  alternative engines need separate Apple entitlement approval), plus an Apple
  Developer Program membership and a Mac with Xcode.
- This is not a Chromium-content-shell port; it is a WebKit-based browser with a
  NAVYA front end, and it can only ship through the App Store or TestFlight.
- Status: **blocked on external account**; also the largest engineering effort
  on this list.

## Site behaviour while platforms are pending

`src/lib/downloads/types.ts` models each platform separately, and the download
centre renders per-platform cards from real releases only. A platform with no
matching asset shows its honest "not available yet" state — it never shows a
dead button or a source archive. Publishing an asset whose name matches the
patterns in `src/lib/downloads/config.ts` is the *only* way to light up a card.

## Naming contract (do not break this)

The site's matcher is order-sensitive; these names are load-bearing:

| Platform | Required asset name pattern |
| --- | --- |
| Windows x64 | `navya…setup-x64….exe` → **`NAVYA-Browser-Setup-x64.exe`** |
| Windows ARM64 | `navya…arm64….exe` |
| macOS Apple silicon | `navya…(arm64\|apple-silicon)….dmg` |
| Linux .deb x64 | `navya…(amd64\|x64)….deb` |
| Linux AppImage | `navya….AppImage` |
| Android | `navya….apk` (or `.aab`) |

Source archives (`.zip`, `.tar.gz`) are explicitly rejected by
`isSourceArchive()` and can never be shown as an installer.
