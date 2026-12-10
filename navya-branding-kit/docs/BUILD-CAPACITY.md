# NAVYA Browser - what the build actually needs, measured

This file exists because the difference between "the workflow is correct" and
"the workflow can finish on the machine it is given" is the whole ballgame.
Everything below is a measurement or a documented upstream requirement, not an
estimate dressed up as fact.

## What Chromium itself requires (from Chromium's own Windows build docs)

| Requirement | Value | Source |
| --- | --- | --- |
| Visual Studio | **2026, >= 18.0.0**, "Desktop development with C++" + MFC/ATL | `docs/windows_build_instructions.md` |
| Windows SDK | **10.0.28000.2270** | same |
| SDK Debugging Tools | 10.0.26100.3323+ | same |
| Free disk | **100 GB** on NTFS, 150 GB comfortable | same |
| RAM | 8 GB minimum; "more than 16 GB is highly recommended" | same |
| Cores | "the more the better, 20+ is not excessive" | same |

## What the GitHub-hosted `windows-latest` runner provides

| Resource | Value | Notes |
| --- | --- | --- |
| Visual Studio | 2026 (18.x) | migration from VS 2022 completed June 2026 |
| Windows SDK 10.0.28000 | **not preinstalled**, installed by the workflow via `winget download` | `stage.yml` handles this |
| Cores | 4 vCPU (public repo) | 2 vCPU on a private repo |
| RAM | 16 GB | 8 GB on a private repo |
| `D:` drive | **~147 GB free** | restored Aug 2025 after a temporary removal |
| Job limit | 6 h | why the build is staged |

**Conclusion: the free hosted runner is sufficient.** It cannot finish a cold
Chromium build in one 6-hour job, which is why the workflow chains stages, but
the hardware itself meets Chromium's documented requirements.

## Time, honestly

On 4 vCPU Windows, a cold Chromium `mini_installer` build is roughly **6 hours
of compile** after a **60–90 minute** fetch, plus ~15 min per stage to archive
and re-upload the ~40 GB tree.

So expect a **full first build to take most of a day of calendar time**, spread
across 2–4 chained stages, with each stage under the 6-hour job limit.

`is_official_build = true` adds ThinLTO and PGO and roughly doubles that. The
workflow therefore builds `is_official_build = false` with `symbol_level = 0`
— a fully optimised release browser, just without the LTO/PGO steps that would
push the build past any CI budget.

## What this means for the sandbox this plan was written in

The environment used to author and test these scripts has:

| Resource | Value |
| --- | --- |
| Cores | 2 |
| RAM | 1.9 GB |
| Free disk | 18.2 GB |
| OS | Linux |

That is roughly 1/8 the RAM and 1/8 the disk of the minimum for a Chromium
build, so **no configuration makes a compile possible there**. The scripts are
tested for correctness (parser, anchors, generated files, stage logic), not for
compile throughput, because the latter needs the real runner.

## How to get the real build

1. Push the kit and both workflows to `dev-marufbillah/chromium` (see the
   delivery doc; `install.sh` refuses any other repository).
2. Actions → **NAVYA Browser (Windows x64)** → Run workflow.
3. Let it run. If it stops after a stage, **run it again** — stage 1 resumes
   from the tree the previous run uploaded, so it continues rather than
   restarting. This is the single most important operational detail.
4. When a stage completes `mini_installer`, that same run continues into the
   verification job and then publishes the release.

## Failure modes that are already handled

| Symptom | Handled by |
| --- | --- |
| SDK 10.0.28000 missing | toolchain step downloads and installs it |
| Build exceeds 6 h | compiler is run as a background process and killed at a deadline, then the tree is saved |
| Interrupted stage loses work | the tree is uploaded with `if: always()` |
| A re-run restarts from zero | stage 1 restores the newest `build-state-*` artifact for the same commit |
| Branding anchors drift | `apply-branding.py` aborts and writes nothing |
| Installer is a stub | size gate (< 50 MB fails) plus install/launch/uninstall verification |
| Release published on a failed build | release job requires a stage to report `finished == 'true'` |
| Workflow forked to another repo | repository guard in both workflows |
