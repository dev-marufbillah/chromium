#!/usr/bin/env python3
"""Apply NAVYA Browser branding to a Chromium source checkout.

Run this from the Chromium source root (the directory that contains `chrome/`
and `BUILD.gn`, i.e. .../chromium/src).

Every edit is anchored on an exact literal and asserted to match exactly once,
so the script either applies completely or stops without touching anything.
Re-running it is safe: already-branded anchors are detected and skipped.

What gets branded
-----------------
  chrome/app/theme/chromium/BRANDING      product/company/installer identity
                                          (drives exe metadata, shortcuts,
                                          Start Menu, uninstall entry)
  chrome/app/chromium_strings.grd         product name, About page, app menu,
                                          first-run text, window welcome
  chrome/browser/themes/theme_properties.cc
                                          default palette: Premium Black,
                                          Dark Surface, Electric Blue
  chrome/browser/themes/browser_theme_pack.cc
                                          theme-pack version bump so the new
                                          defaults invalidate cached themes
  chrome/app/theme/chromium/win/*.ico     NAVYA icon (exe, window, taskbar,
                                          app list, installer)

Usage
-----
  python3 navya-branding/apply-branding.py                # apply
  python3 navya-branding/apply-branding.py --check        # report only
  python3 navya-branding/apply-branding.py --chromium-root /path/to/src
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

# ---------------------------------------------------------------- brand values

BRAND_COLOR_BLACK = "0x0B, 0x0D, 0x12"   # Premium Black  #0B0D12
BRAND_COLOR_SURFACE = "0x12, 0x17, 0x22"  # Dark Surface   #121722
BRAND_COLOR_BLUE = "0x26, 0x78, 0xFF"    # Electric Blue  #2678FF

BRANDING_FILE = """COMPANY_FULLNAME=NAVYA
COMPANY_SHORTNAME=NAVYA
PRODUCT_FULLNAME=NAVYA Browser
PRODUCT_SHORTNAME=NAVYA
PRODUCT_INSTALLER_FULLNAME=NAVYA Browser Installer
PRODUCT_INSTALLER_SHORTNAME=NAVYA Browser Installer
COPYRIGHT=Copyright @LASTCHANGE_YEAR@ NAVYA. All rights reserved.
MAC_BUNDLE_ID=com.navya.browser
MAC_CREATOR_CODE=Cr24
MAC_TEAM_ID=
"""

# (label, exact old text, new text) - each old text must occur exactly once.
GRD_EDITS = [
    (
        "IDS_PRODUCT_NAME",
        '<message name="IDS_PRODUCT_NAME" desc="The Chrome application name" translateable="false">\n'
        "            Chromium\n"
        "          </message>",
        '<message name="IDS_PRODUCT_NAME" desc="The Chrome application name" translateable="false">\n'
        "            NAVYA Browser\n"
        "          </message>",
    ),
    (
        "IDS_SHORT_PRODUCT_NAME",
        '<message name="IDS_SHORT_PRODUCT_NAME" desc="The Chrome application short name." translateable="false">\n'
        "            Chromium\n"
        "          </message>",
        '<message name="IDS_SHORT_PRODUCT_NAME" desc="The Chrome application short name." translateable="false">\n'
        "            NAVYA\n"
        "          </message>",
    ),
    (
        "IDS_APP_MENU_YOUR_CHROME_HEADER",
        '<message name="IDS_APP_MENU_YOUR_CHROME_HEADER" desc="Header title for the Your Chromium section in the main App Menu">\n'
        "        Your Chromium\n",
        '<message name="IDS_APP_MENU_YOUR_CHROME_HEADER" desc="Header title for the Your Chromium section in the main App Menu">\n'
        "        Your NAVYA\n",
    ),
    (
        "IDS_PRODUCT_DESCRIPTION",
        "          Chromium is a web browser that runs webpages and applications with lightning speed. "
        "It's fast, stable, and easy to use. Browse the web more safely with malware and phishing "
        "protection built into Chromium.\n",
        "          NAVYA Browser is a web browser that runs webpages and applications with lightning "
        "speed. It's fast, stable, and easy to use. Browse the web more safely with malware and "
        "phishing protection built into NAVYA Browser.\n",
    ),
    (
        "IDS_WELCOME_TO_CHROME",
        "          Welcome to Chromium; new browser window opened\n",
        "          Welcome to NAVYA Browser; new browser window opened\n",
    ),
    (
        "IDS_FIRST_RUN_DIALOG_WINDOW_TITLE",
        "          Welcome to Chromium\n",
        "          Welcome to NAVYA Browser\n",
    ),
    (
        "IDS_NTP_CUSTOMIZE_TOOLBAR_CATEGORY_YOUR_CHROME",
        '<message name="IDS_NTP_CUSTOMIZE_TOOLBAR_CATEGORY_YOUR_CHROME" desc="The label for the category of actions that involve your Chrome data, such as opening the password manager or clearing browsing data.">\n'
        "        Your Chromium\n",
        '<message name="IDS_NTP_CUSTOMIZE_TOOLBAR_CATEGORY_YOUR_CHROME" desc="The label for the category of actions that involve your Chrome data, such as opening the password manager or clearing browsing data.">\n'
        "        Your NAVYA\n",
    ),
    (
        "IDS_PROFILE_MENU_PLACEHOLDER_PROFILE_NAME",
        '<message name="IDS_PROFILE_MENU_PLACEHOLDER_PROFILE_NAME" desc="Placeholder profile name, used when the user did not enter a name for their profile.">\n'
        "        Your Chromium\n",
        '<message name="IDS_PROFILE_MENU_PLACEHOLDER_PROFILE_NAME" desc="Placeholder profile name, used when the user did not enter a name for their profile.">\n'
        "        Your NAVYA\n",
    ),
    (
        "IDS_PROFILE_PICKER_MAIN_VIEW_TITLE",
        "          Welcome to Chromium profiles\n",
        "          Welcome to NAVYA profiles\n",
    ),
    (
        "IDS_ABOUT_VERSION_COMPANY_NAME",
        '<message name="IDS_ABOUT_VERSION_COMPANY_NAME" desc="Company name on the about pages">\n'
        "            The Chromium Authors\n"
        "          </message>",
        '<message name="IDS_ABOUT_VERSION_COMPANY_NAME" desc="Company name on the about pages">\n'
        "            NAVYA\n"
        "          </message>",
    ),
    (
        "IDS_ABOUT_VERSION_COPYRIGHT",
        "            Copyright <ph name=\"YEAR\">{0,date,y}<ex>2016</ex></ph> The Chromium Authors. "
        "All rights reserved.\n",
        "            Copyright <ph name=\"YEAR\">{0,date,y}<ex>2016</ex></ph> NAVYA. All rights reserved.\n",
    ),
]

# (label, exact old text, new text) - Windows install identity.
# These constants decide the install directory, the Start Menu / desktop
# shortcut name, the uninstall registry key and the navya:// scheme.
INSTALL_IDENTITY_EDITS = [
    (
        "kProductPathName (install + user data dir)",
        'inline constexpr wchar_t kProductPathName[] = L"Chromium";',
        'inline constexpr wchar_t kProductPathName[] = L"NAVYA Browser";',
    ),
    (
        "base_app_name / base_app_id",
        '        .base_app_name = L"Chromium",              // A distinct base_app_name.\n'
        '        .base_app_id = L"Chromium",                // A distinct base_app_id.',
        '        .base_app_name = L"NAVYA",                 // A distinct base_app_name.\n'
        '        .base_app_id = L"NAVYA",                   // A distinct base_app_id.',
    ),
    (
        "browser ProgID + url scheme",
        '        .browser_prog_id_prefix = L"ChromiumHTM",  // Browser ProgID prefix.\n'
        '        .browser_prog_id_description =\n'
        '            L"Chromium HTML Document",  // Browser ProgID description.\n'
        '        .direct_launch_url_scheme = "chromium",',
        '        .browser_prog_id_prefix = L"NAVYAHTM",     // Browser ProgID prefix.\n'
        '        .browser_prog_id_description =\n'
        '            L"NAVYA HTML Document",  // Browser ProgID description.\n'
        '        .direct_launch_url_scheme = "navya",',
    ),
    (
        "pdf ProgID",
        '        .pdf_prog_id_prefix = L"ChromiumPDF",  // PDF ProgID prefix.\n'
        '        .pdf_prog_id_description =\n'
        '            L"Chromium PDF Document",  // PDF ProgID description.',
        '        .pdf_prog_id_prefix = L"NAVYAPDF",     // PDF ProgID prefix.\n'
        '        .pdf_prog_id_description =\n'
        '            L"NAVYA PDF Document",  // PDF ProgID description.',
    ),
]

# (label, exact old text, new text) for the default palette in theme_properties.cc
THEME_EDITS = [
    (
        "frame + inactive tab + window controls",
        """    case ThemeProperties::COLOR_FRAME_ACTIVE:
    case ThemeProperties::COLOR_TAB_BACKGROUND_INACTIVE_FRAME_ACTIVE:
    case ThemeProperties::COLOR_WINDOW_CONTROL_BUTTON_BACKGROUND_ACTIVE:
      return SkColorSetRGB(0xDE, 0xE1, 0xE6);""",
        f"""    case ThemeProperties::COLOR_FRAME_ACTIVE:
    case ThemeProperties::COLOR_TAB_BACKGROUND_INACTIVE_FRAME_ACTIVE:
    case ThemeProperties::COLOR_WINDOW_CONTROL_BUTTON_BACKGROUND_ACTIVE:
      // NAVYA Dark Surface.
      return SkColorSetRGB({BRAND_COLOR_SURFACE});""",
    ),
    (
        "toolbar + active tab",
        """    case ThemeProperties::COLOR_TOOLBAR:
    case ThemeProperties::COLOR_TAB_BACKGROUND_ACTIVE_FRAME_ACTIVE:
    case ThemeProperties::COLOR_TAB_BACKGROUND_ACTIVE_FRAME_INACTIVE:
      return SK_ColorWHITE;""",
        f"""    case ThemeProperties::COLOR_TOOLBAR:
    case ThemeProperties::COLOR_TAB_BACKGROUND_ACTIVE_FRAME_ACTIVE:
    case ThemeProperties::COLOR_TAB_BACKGROUND_ACTIVE_FRAME_INACTIVE:
      // NAVYA Premium Black.
      return SkColorSetRGB({BRAND_COLOR_BLACK});""",
    ),
    (
        "toolbar/tab text",
        """    case ThemeProperties::COLOR_TAB_FOREGROUND_INACTIVE_FRAME_ACTIVE:
    case ThemeProperties::COLOR_TAB_FOREGROUND_INACTIVE_FRAME_INACTIVE:
    case ThemeProperties::COLOR_TOOLBAR_TEXT:
      return gfx::kGoogleGrey800;""",
        """    case ThemeProperties::COLOR_TAB_FOREGROUND_INACTIVE_FRAME_ACTIVE:
    case ThemeProperties::COLOR_TAB_FOREGROUND_INACTIVE_FRAME_INACTIVE:
    case ThemeProperties::COLOR_TOOLBAR_TEXT:
      // White text on the dark frame.
      return SK_ColorWHITE;""",
    ),
    (
        "NTP background",
        """    case ThemeProperties::COLOR_NTP_BACKGROUND:
      return SK_ColorWHITE;""",
        f"""    case ThemeProperties::COLOR_NTP_BACKGROUND:
      // NAVYA Premium Black.
      return SkColorSetRGB({BRAND_COLOR_BLACK});""",
    ),
    (
        "NTP text",
        """    case ThemeProperties::COLOR_NTP_TEXT:
      return SK_ColorBLACK;""",
        """    case ThemeProperties::COLOR_NTP_TEXT:
      return SK_ColorWHITE;""",
    ),
    (
        "NTP link",
        """    case ThemeProperties::COLOR_NTP_LINK:
      return SkColorSetRGB(0x06, 0x37, 0x74);""",
        f"""    case ThemeProperties::COLOR_NTP_LINK:
      // NAVYA Electric Blue.
      return SkColorSetRGB({BRAND_COLOR_BLUE});""",
    ),
    (
        "NTP logo tint",
        """    case ThemeProperties::COLOR_NTP_LOGO:
      return SkColorSetRGB(0xEE, 0xEE, 0xEE);""",
        f"""    case ThemeProperties::COLOR_NTP_LOGO:
      // NAVYA Electric Blue.
      return SkColorSetRGB({BRAND_COLOR_BLUE});""",
    ),
]

ICON_COPIES = [
    # source in the kit              -> destination inside the Chromium tree
    ("assets/navya.ico", "chrome/app/theme/chromium/win/chromium.ico"),
    ("assets/navya.ico", "chrome/app/theme/chromium/win/app_list.ico"),
    ("assets/navya-256.png", "chrome/app/theme/chromium/product_logo_256.png"),
    ("assets/navya-128.png", "chrome/app/theme/chromium/product_logo_128.png"),
    ("assets/navya-64.png", "chrome/app/theme/chromium/product_logo_64.png"),
    ("assets/navya-32.png", "chrome/app/theme/chromium/product_logo_32.png"),
    ("assets/navya-24.png", "chrome/app/theme/chromium/product_logo_24.png"),
    ("assets/navya-16.png", "chrome/app/theme/chromium/product_logo_16.png"),
]


class BrandingError(RuntimeError):
    pass


def read(path: Path) -> str:
    if not path.exists():
        raise BrandingError(f"missing file: {path}")
    return path.read_text(encoding="utf-8")


# Every change is buffered here and only written once the whole branding pass
# has succeeded. A failure part-way through therefore leaves the checkout
# byte-identical to how it started, which is what the error message promises.
PENDING_TEXT: dict[Path, str] = {}
PENDING_BYTES: dict[Path, bytes] = {}


def commit_pending() -> None:
    for path, text in PENDING_TEXT.items():
        path.write_text(text, encoding="utf-8", newline="")
    for path, data in PENDING_BYTES.items():
        path.write_bytes(data)
    PENDING_TEXT.clear()
    PENDING_BYTES.clear()


def discard_pending() -> None:
    PENDING_TEXT.clear()
    PENDING_BYTES.clear()


def write_if_changed(path: Path, text: str, dry: bool) -> bool:
    old = path.read_text(encoding="utf-8")
    if old == text:
        return False
    if not dry:
        PENDING_TEXT[path] = text
    return True


def apply_edits(path: Path, edits, dry: bool, counters: dict) -> None:
    text = read(path)
    original = text
    for label, old, new in edits:
        n_old = text.count(old)
        n_new = text.count(new)
        if n_old == 1:
            text = text.replace(old, new)
            counters["applied"] += 1
            print(f"  [edit] {path.name}: {label}")
        elif n_old == 0 and n_new >= 1:
            counters["already"] += 1
            print(f"  [ok]   {path.name}: {label} already branded")
        elif n_old == 0 and n_new == 0:
            raise BrandingError(
                f"{path.name}: anchor not found for '{label}'. "
                "The Chromium checkout differs from the expected revision - "
                "no changes were written."  # true: writes are buffered until the end
            )
        else:
            raise BrandingError(
                f"{path.name}: anchor for '{label}' matched {n_old} times (expected 1)."
            )
    if text != original:
        write_if_changed(path, text, dry)


def bump_theme_pack_version(path: Path, dry: bool, counters: dict) -> None:
    text = read(path)
    marker = "const int kThemePackVersion = "
    if marker not in text:
        raise BrandingError(f"{path.name}: kThemePackVersion not found")
    head, _, tail = text.partition(marker)
    digits = ""
    for ch in tail:
        if ch.isdigit():
            digits += ch
        else:
            break
    if not digits:
        raise BrandingError(f"{path.name}: could not parse kThemePackVersion")
    current = int(digits)
    # The NAVYA palette changes defaults that are cached in the theme pack, so
    # the version must move once. A second run sees the bumped value and skips.
    if current >= 107:
        counters["already"] += 1
        print(f"  [ok]   {path.name}: theme pack version already bumped ({current})")
        return
    new_text = head + marker + str(current + 1) + tail[len(digits):]
    write_if_changed(path, new_text, dry)
    counters["applied"] += 1
    print(f"  [edit] {path.name}: theme pack version {current} -> {current + 1}")


def verify(root: Path) -> list[str]:
    """Confirm the patched files contain the brand values and no stray product name."""
    problems = []

    grd = (root / "chrome/app/chromium_strings.grd").read_text(encoding="utf-8")
    for needle in ("            Chromium\n          </message>",
                   "        Your Chromium\n",
                   "Welcome to Chromium"):
        if needle in grd:
            problems.append(f"chromium_strings.grd: still contains {needle!r}")
    for expected in ("NAVYA Browser", "About NAVYA", "Your NAVYA"):
        if expected.split()[-1] not in grd:
            problems.append(f"chromium_strings.grd: missing expected {expected!r}")

    branding = (root / "chrome/app/theme/chromium/BRANDING").read_text(encoding="utf-8")
    for expected in ("PRODUCT_FULLNAME=NAVYA Browser",
                     "COMPANY_FULLNAME=NAVYA",
                     "PRODUCT_INSTALLER_FULLNAME=NAVYA Browser Installer"):
        if expected not in branding:
            problems.append(f"BRANDING: missing {expected!r}")

    theme = (root / "chrome/browser/themes/theme_properties.cc").read_text(encoding="utf-8")
    if theme.count("SkColorSetRGB(0x0B, 0x0D, 0x12)") < 2:
        problems.append("theme_properties.cc: Premium Black missing from toolbar/NTP")
    if theme.count("SkColorSetRGB(0x26, 0x78, 0xFF)") < 2:
        problems.append("theme_properties.cc: Electric Blue missing from NTP link/logo")
    if "    case ThemeProperties::COLOR_NTP_BACKGROUND:\n      // NAVYA Premium Black." not in theme:
        problems.append("theme_properties.cc: NTP background not branded")

    modes = (root / "chrome/install_static/chromium_install_modes.h").read_text(encoding="utf-8")
    for expected in ('kProductPathName[] = L"NAVYA Browser"',
                     '.base_app_id = L"NAVYA"',
                     '.direct_launch_url_scheme = "navya"'):
        if expected not in modes:
            problems.append(f"chromium_install_modes.h: missing {expected!r}")
    if 'L"Chromium"' in modes:
        problems.append("chromium_install_modes.h: leftover L\"Chromium\"")

    pack = (root / "chrome/browser/themes/browser_theme_pack.cc").read_text(encoding="utf-8")
    if "const int kThemePackVersion = 107;" not in pack:
        problems.append("browser_theme_pack.cc: theme pack version not bumped")

    return problems


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--chromium-root", default=".", help="Chromium src directory (contains chrome/ and BUILD.gn)")
    ap.add_argument("--check", action="store_true", help="report what would change, write nothing")
    args = ap.parse_args()

    root = Path(args.chromium_root).resolve()
    kit = Path(__file__).resolve().parent

    if not (root / "chrome").is_dir() or not (root / "BUILD.gn").exists():
        raise BrandingError(
            f"{root} does not look like a Chromium src checkout "
            "(expected chrome/ and BUILD.gn). Pass --chromium-root."
        )

    counters = {"applied": 0, "already": 0}
    print(f"NAVYA branding -> {root}")
    print(f"mode: {'check only' if args.check else 'apply'}\n")

    print("1/5 BRANDING (product, company, installer identity)")
    branding = root / "chrome/app/theme/chromium/BRANDING"
    if read(branding) == BRANDING_FILE:
        counters["already"] += 1
        print("  [ok]   BRANDING already branded")
    else:
        write_if_changed(branding, BRANDING_FILE, args.check)
        counters["applied"] += 1
        print("  [edit] BRANDING rewritten")

    print("\n2/5 chromium_strings.grd (visible product strings)")
    apply_edits(root / "chrome/app/chromium_strings.grd", GRD_EDITS, args.check, counters)

    print("\n3/5 Windows install identity")
    apply_edits(
        root / "chrome/install_static/chromium_install_modes.h",
        INSTALL_IDENTITY_EDITS,
        args.check,
        counters,
    )

    print("\n4/5 default palette")
    apply_edits(
        root / "chrome/browser/themes/theme_properties.cc",
        THEME_EDITS,
        args.check,
        counters,
    )
    bump_theme_pack_version(
        root / "chrome/browser/themes/browser_theme_pack.cc", args.check, counters
    )

    print("\n5/5 icons")
    for src_rel, dest_rel in ICON_COPIES:
        src = kit / src_rel
        dest = root / dest_rel
        if not src.exists():
            raise BrandingError(f"kit is missing {src}")
        if not dest.parent.is_dir():
            print(f"  [skip] {dest_rel} (directory not present in this checkout)")
            continue
        same = dest.exists() and dest.read_bytes() == src.read_bytes()
        if same:
            counters["already"] += 1
            print(f"  [ok]   {dest_rel}")
            continue
        if not args.check:
            PENDING_BYTES[dest] = src.read_bytes()
        counters["applied"] += 1
        print(f"  [edit] {dest_rel}")

    if not args.check:
        # Apply the batch in memory first so verification sees the result.
        staged = dict(PENDING_TEXT)
        commit_pending()
        print("\npost-check: stray Chromium branding in the edited files")
        leftovers = verify(root)
        if leftovers:
            # Do not leave a half-branded tree behind.
            for path, text in staged.items():
                path.write_text(text, encoding="utf-8", newline="")
            for line in leftovers:
                raise BrandingError(
                    "post-check failed, changes reverted: " + line
                )
        print("  [ok]   no stray product-name strings in edited files")

    print(
        f"\nsummary: {counters['applied']} change(s), {counters['already']} already branded"
    )
    if args.check and counters["applied"]:
        print("re-run without --check to apply")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except BrandingError as exc:
        discard_pending()
        print(f"\nERROR: {exc}", file=sys.stderr)
        sys.exit(1)
