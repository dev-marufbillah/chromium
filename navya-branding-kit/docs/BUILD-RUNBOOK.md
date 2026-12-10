# NAVYA Browser — build runbook

## The short version

You do not need to buy, rent, or register a machine. The build runs on
GitHub-hosted `windows-latest` runners, which are free and unmetered for this
repository because it is **public**.

Two facts decided this, both of which are easy to get wrong:

| Requirement | Chromium needs | `windows-latest` (public repo) | Verdict |
| --- | --- | --- | --- |
| Free disk for the build | ~100 GB (150 GB comfortable) | **~147 GB on `D:`** | ✓ |
| Visual Studio | 2026, ≥ 18.0.0 | **VS 2026** | ✓ |
| Windows SDK | 10.0.28000.2270 | not preinstalled — installed by the workflow | ✓ |
| Cores / RAM | 8 GB+ RAM; 4+ cores is workable | 4 vCPU / 16 GB | ✓ |
| Job length | 6–8 h cold build | 6 h limit | ✗ → **the build is staged** |

So the only real problem was never hardware — it was the **6-hour job limit**.
The workflow solves that by splitting the compile into resumable stages. Each
stage builds for ~4 hours, then saves the whole tree (sources + `out/`) as an
artifact for the next stage to continue from. It is a continuation, not a restart.

> An earlier version of this runbook claimed a self-hosted runner was mandatory
> because the runner had only 14 GB of disk. That was wrong: the `D:` drive was
> restored in August 2025 and provides ~147 GB. The claim is retracted.

## Why the source is fetched from googlesource, not cloned from the fork

`dev-marufbillah/chromium` is a fork of `chromium/chromium` and carries the full
upstream history — its `.git` alone is tens of GB. Cloning it inside a CI job
would burn the entire stage budget on a checkout.

The workflow therefore does a **shallow fetch of the pinned commit** from
`chromium.googlesource.com`, which is both fast and reproducible:

```
835957c06b5fd5c17108958559cd91114085f2f4      # navya-branding-kit/CHROMIUM-PIN.json
```

The NAVYA work lives as a patch layer applied on top (`apply-branding.py`, 32
fail-closed anchored edits), so the build is exactly upstream Chromium at the
pinned revision plus the NAVYA branding. Nothing is ever pushed upstream.

## What runs

```
.github/workflows/build-navya-windows.yml   # dispatcher, chains 8 stages, then releases
.github/workflows/build-stage.yml           # one resumable compile slice
navya-branding-kit/apply-branding.py        # 32 anchored branding edits, fail-closed
navya-branding-kit/build/verify-install.ps1 # install / launch / uninstall proof
```

Each stage:

1. checks VS 2026 (≥ 18.0.0) and installs Windows SDK 10.0.28000 if missing;
2. restores the newest `build-state-*` artifact for the same commit, if any;
3. applies the branding and verifies `PRODUCT_FULLNAME=NAVYA Browser`;
4. `gn gen` + `autoninja ... mini_installer` inside a time budget, run as a
   background process so it can be killed cleanly at the deadline;
5. when `mini_installer` completes: collects the installer, checks it is a real
   binary over 50 MB, writes SHA-256 + `build-info.json`, runs
   `verify-install.ps1`, and only then uploads it;
6. always archives the tree back up, so nothing is lost either way.

The final `release` job refuses to run unless some stage actually reported
`finished == 'true'`, re-checks the size and the SHA-256 of the uploaded file,
creates a **draft** release, confirms the asset landed intact, and only then
flips it to published + latest.

## Running it

Actions → **NAVYA Browser (Windows x64)** → *Run workflow*.

Leave `chromium_revision` blank to use the verified pin.

### The one operational detail that matters

If a run ends after a stage with the build **not** finished, **run the workflow
again**. Stage 1 restores the tree the previous run uploaded and continues from
the existing `.ninja_log`. Do not expect one click to finish a cold Chromium
build — expect two to four.

Cold build: roughly 60–90 min fetch + ~6 h of compile, so most of a calendar
day end to end. Warm rebuilds (only branding changed) are dramatically faster.

## Build profile

```
is_debug = false                 is_official_build = false
is_component_build = false       use_thin_lto = false
symbol_level = 0                 chrome_pgo_phase = 0
target_cpu = "x64"               is_chrome_branded = false
```

This produces a fully optimised release browser. `is_official_build = true`
would add ThinLTO and PGO — roughly double the build time — and is what pushes
a Chromium build past any CI budget. Use the official profile only on hardware
you control.

## Failure modes and what they mean

| Symptom | Cause | Action |
| --- | --- | --- |
| `Visual Studio 2026 ... this runner has 17` | runner image regressed to VS 2022 | re-run; if it persists, pin `windows-2025-vs2026` |
| `Windows SDK 10.0.28000.0 is not installed` | SDK install failed | the step prints `D:\sdk\install.log`; re-run |
| `branding patch failed` | an anchor line moved under the pin | inspect the reported file; the script wrote nothing |
| `only N MB` | `mini_installer` did not finish linking | look at `build-log-*` |
| verification failed | the browser did not launch or uninstall | **do not publish**; the workflow already blocks it |
| release job skipped | no stage finished | run again to continue |
| `asset missing or truncated` | release upload was cut short | delete the draft, re-run |

## Determinism notes

- The Chromium revision is pinned; the workflow builds that commit, not `main`.
- `apply-branding.py` is idempotent: a re-apply reports 0 changes, and a
  tampered file makes it exit non-zero rather than silently proceeding.
- The installer's SHA-256 is recorded in `build-info.json` and re-verified in
  the release job against the file actually uploaded.
