# NAVYA Browser — branding kit

This directory turns a stock Chromium checkout into **NAVYA Browser**: the
executable, app icon, taskbar icon, window icon, installer icon, shortcuts,
About page, New Tab styling and product metadata all say NAVYA, and the
artifact is a real `mini_installer` — not a rename, not a mockup.

It is applied **in CI, on top of a clean Chromium tree, every build**. Nothing
here is ever pushed to `chromium/chromium` or any other upstream repository.

```
navya-branding-kit/
├─ apply-branding.py                  anchored, idempotent source patcher
├─ assets/
│  ├─ navya.ico                       16/24/32/48/64/128/256 multi-resolution icon
│  └─ navya-{16,24,32,64,128,256}.png product logos consumed by the resource chain
├─ build/
│  ├─ build-windows.ps1               fetch → brand → gn gen → autoninja → mini_installer
│  └─ verify-install.ps1              install → inspect → launch → shortcut → uninstall
├─ .github/workflows/
│  └─ build-navya-windows.yml         build + verify + draft-then-publish release
└─ docs/
   ├─ BUILD-RUNBOOK.md                provision the runner, run the build
   └─ PLATFORM-ROADMAP.md             what ships per platform, and what it costs
```

## What the patch actually changes

| Surface | File | Effect |
| --- | --- | --- |
| Product / company / installer names | `chrome/app/theme/chromium/BRANDING` | exe metadata, installer title, uninstall entry, WebView strings |
| Install folder, Start Menu folder, `navya://`, ProgIDs | `chrome/install_static/chromium_install_modes.h` | `NAVYA Browser\Application`, `NAVYA` Start Menu folder, own URI scheme and file associations |
| Window title, About page, app menu, first-run, profile strings | `chrome/app/chromium_strings.grd` | 13 user-visible strings |
| Toolbar / tab / frame / NTP palette | `chrome/browser/themes/theme_properties.cc` | Premium Black `#0B0D12`, Dark Surface `#121722`, Electric Blue `#2678FF`, white text |
| Theme cache invalidation | `chrome/browser/themes/browser_theme_pack.cc` | `kThemePackVersion` 106 → 107 so the new defaults actually load |
| exe / window / taskbar / app-list / installer icons | `chrome/app/theme/chromium/win/*.ico`, `product_logo_*.png` | the NAVYA mark at every size Windows asks for |

Every edit is anchored on an exact upstream literal and asserted to match
**exactly once**. If Chromium drifts, the script stops with a named error and
writes nothing — a build can never silently ship unbranded or half-branded.

## Run it

```powershell
# On the Windows build machine, after depot_tools is on PATH:
powershell -ExecutionPolicy Bypass -File build\build-windows.ps1 -WorkRoot D:\navya-build
```

Dry-run the branding only, against any Chromium tree:

```powershell
python navya-branding-kit\apply-branding.py --chromium-root C:\path\to\chromium\src --check
```

## Regenerate the icons

The icon set is generated from the official logo, never hand-drawn:

```bash
python3 navya-website/scripts/make-icons.py     # writes design-assets/icons/*
cp navya-website/design-assets/icons/navya.ico navya-branding-kit/assets/
```

Sizes ≤ 24 px use a tighter frame so the mark stays legible in the taskbar.

## Verify an already-built installer

```powershell
powershell -ExecutionPolicy Bypass -File build\verify-install.ps1 `
  -Installer D:\navya-build\artifacts\NAVYA-Browser-Setup-x64.exe
```

Exit code 0 means: silent install succeeded, the PE metadata says NAVYA, the
icon is embedded, the browser rendered a page headlessly, shortcuts exist, and
silent uninstall removed the install. The release workflow refuses to publish
on a non-zero exit.
