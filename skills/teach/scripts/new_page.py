#!/usr/bin/env python3
"""Create a self-contained teach page, or check and preview the themes.

  new_page.py OUT.html --title "How X works"   new page, themed differently from the last one
  new_page.py OUT.html --title ... --theme NAME
  new_page.py --gallery OUT.html [--theme NAME] the component gallery, as a markup reference
  new_page.py --preview DIR                    the gallery in every theme, for comparing them
  new_page.py --list                           theme names and moods
  new_page.py --check                          verify every theme's colour contrast

The page inlines the theme, the shared CSS and the shared JS, so it opens anywhere
without network access. Only the standard library is used.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import random
import re
import sys
from pathlib import Path

ASSETS = Path(__file__).resolve().parent.parent / "assets"
STATE = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local" / "state")) / "teach" / "last-theme"
COLOUR_KEYS = (
    "bg", "surface", "surface-2", "border", "text", "muted", "faint", "accent",
    "c1", "c2", "c3", "c4", "ok", "no", "warn",
)
SHADOW = {
    "light": "0 1px 0 rgba(60, 40, 20, .04), 0 10px 30px -12px rgba(60, 40, 20, .18)",
    "dark": "0 1px 0 rgba(255, 255, 255, .02) inset, 0 14px 36px -16px rgba(0, 0, 0, .6)",
}


class ThemeError(Exception):
    pass


def load_themes() -> tuple[dict[str, str], list[dict]]:
    data = json.loads((ASSETS / "themes.json").read_text())
    fonts, themes = data["fonts"], data["themes"]
    names = [t["name"] for t in themes]
    if len(set(names)) != len(names):
        raise ThemeError(f"duplicate theme names in {names}")
    for t in themes:
        for role in ("display", "body"):
            if t[role] not in fonts:
                raise ThemeError(f"{t['name']}: unknown {role} font {t[role]!r}")
        for scheme in ("light", "dark"):
            keys = set(t[scheme])
            if keys != set(COLOUR_KEYS):
                raise ThemeError(
                    f"{t['name']} {scheme}: missing {sorted(set(COLOUR_KEYS) - keys)}, "
                    f"unexpected {sorted(keys - set(COLOUR_KEYS))}"
                )
            for k, v in t[scheme].items():
                if not re.fullmatch(r"#[0-9a-fA-F]{6}", v):
                    raise ThemeError(f"{t['name']} {scheme}.{k}: {v!r} is not #rrggbb")
    return fonts, themes


# ---------- Contrast ----------

def rgb(hex_colour: str) -> tuple[float, float, float]:
    h = hex_colour.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))  # type: ignore[return-value]


def mix(a: str, b: str, weight_a: float) -> str:
    """Match CSS color-mix(in srgb, a weight_a, b)."""
    ca, cb = rgb(a), rgb(b)
    return "#" + "".join(f"{round((x * weight_a + y * (1 - weight_a)) * 255):02x}" for x, y in zip(ca, cb))


def luminance(hex_colour: str) -> float:
    def channel(c: float) -> float:
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (channel(c) for c in rgb(hex_colour))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a: str, b: str) -> float:
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def contrast_failures(theme: dict) -> list[str]:
    """Pairs each theme must satisfy. 4.5 is WCAG AA for body text; the faint colour is only
    used for small secondary labels and captions, so it gets a lower bar of 3.5."""
    failures = []
    for scheme in ("light", "dark"):
        c = theme[scheme]
        soft = {k: mix(c[k], c["surface"], 0.14) for k in ("c1", "c2", "c3", "c4", "ok", "no")}
        soft["warn"] = mix(c["warn"], c["surface"], 0.12)
        accent_soft = mix(c["accent"], c["surface"], 0.13)
        checks = [
            ("text", "bg", 7), ("text", "surface", 7), ("text", "surface-2", 7),
            ("muted", "bg", 4.5), ("muted", "surface", 4.5), ("muted", "surface-2", 4.5),
            ("faint", "bg", 3.5), ("faint", "surface", 3.5), ("faint", "surface-2", 3.5),
            ("accent", "bg", 4.5), ("accent", "surface", 4.5),
        ]
        pairs = [(f, b, c[f], c[b], need) for f, b, need in checks]
        pairs.append(("text", "accent-soft", c["text"], accent_soft, 7))
        for k in ("c1", "c2", "c3", "c4", "ok", "no", "warn"):
            pairs.append((k, "surface", c[k], c["surface"], 4.5))
            pairs.append((k, f"{k}-soft", c[k], soft[k], 4.5))
            pairs.append(("text", f"{k}-soft", c["text"], soft[k], 7))
        for f, b, fc, bc, need in pairs:
            ratio = contrast(fc, bc)
            if ratio < need:
                failures.append(f"{theme['name']} {scheme}: {f} on {b} is {ratio:.2f}, needs {need}")
    return failures


# ---------- Building ----------

def theme_css(theme: dict, fonts: dict[str, str]) -> str:
    def block(scheme: str, indent: str) -> str:
        lines = [f"{indent}--{k}: {v};" for k, v in theme[scheme].items()]
        lines.append(f"{indent}--shadow: {SHADOW[scheme]};")
        return "\n".join(lines)

    return (
        f"/* Theme: {theme['name']}. {theme['mood']} */\n"
        ":root {\n"
        f"  --font-display: {fonts[theme['display']]};\n"
        f"  --font-body: {fonts[theme['body']]};\n"
        f"{block('light', '  ')}\n"
        "}\n"
        "@media (prefers-color-scheme: dark) {\n"
        "  :root {\n"
        f"{block('dark', '    ')}\n"
        "  }\n"
        "}"
    )


def build(body_file: str, theme: dict, fonts: dict[str, str], title: str) -> str:
    replacements = {
        "{{THEME_CSS}}": theme_css(theme, fonts),
        "{{SHARED_CSS}}": (ASSETS / "teach.css").read_text().rstrip(),
        "{{SHARED_JS}}": (ASSETS / "teach.js").read_text().rstrip(),
        "{{BODY}}": (ASSETS / body_file).read_text().rstrip(),
    }
    page = (ASSETS / "template.html").read_text()
    for key, value in replacements.items():
        if key not in page:
            raise ThemeError(f"template.html has no {key} placeholder")
        page = page.replace(key, value)
    page = page.replace("{{TITLE}}", html.escape(title)).replace("{{THEME_NAME}}", theme["name"])
    leftover = re.findall(r"\{\{[A-Z_]+\}\}", page)
    if leftover:
        raise ThemeError(f"unfilled placeholders: {sorted(set(leftover))}")
    return page


def pick_theme(themes: list[dict], requested: str | None) -> dict:
    by_name = {t["name"]: t for t in themes}
    if requested:
        if requested not in by_name:
            raise ThemeError(f"unknown theme {requested!r}; choose from {', '.join(by_name)}")
        return by_name[requested]
    last = STATE.read_text().strip() if STATE.exists() else None
    candidates = [t for t in themes if t["name"] != last] or themes
    return random.choice(candidates)


def remember(theme: dict) -> None:
    STATE.parent.mkdir(parents=True, exist_ok=True)
    STATE.write_text(theme["name"] + "\n")


def write(path: Path, content: str, force: bool) -> None:
    if path.exists() and not force:
        raise ThemeError(f"{path} already exists; pass --force to overwrite it")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("out", nargs="?", type=Path, help="page to create")
    ap.add_argument("--title", help="page title, also used as the initial heading")
    ap.add_argument("--theme", help="theme name (default: random, never the same as last time)")
    ap.add_argument("--gallery", action="store_true", help="write the component gallery instead of a blank page")
    ap.add_argument("--preview", type=Path, metavar="DIR", help="write the gallery in every theme into DIR")
    ap.add_argument("--list", action="store_true", help="list themes")
    ap.add_argument("--check", action="store_true", help="check every theme's contrast")
    ap.add_argument("--force", action="store_true", help="overwrite an existing file")
    args = ap.parse_args()

    try:
        fonts, themes = load_themes()

        if args.list:
            for t in themes:
                print(f"{t['name']:<18} {t['mood']}")
            return 0

        if args.check:
            failures = [f for t in themes for f in contrast_failures(t)]
            for f in failures:
                print(f, file=sys.stderr)
            if failures:
                return 1
            print(f"All {len(themes)} themes pass, in light and dark.")
            return 0

        if args.preview:
            for t in themes:
                out = args.preview / f"{t['name']}.html"
                write(out, build("components.html", t, fonts, f"Teach gallery: {t['name']}"), True)
                print(out)
            return 0

        if not args.out:
            ap.error("give an output path, or one of --list, --check or --preview")
        if not args.gallery and not args.title:
            ap.error("--title is required for a new page")

        theme = pick_theme(themes, args.theme)
        failures = contrast_failures(theme)
        if failures:
            raise ThemeError("theme fails contrast checks:\n  " + "\n  ".join(failures))
        body = "components.html" if args.gallery else "skeleton.html"
        write(args.out, build(body, theme, fonts, args.title or "Teach component gallery"), args.force)
        if not args.gallery and not args.theme:
            remember(theme)
        print(f"{args.out} (theme: {theme['name']})")
        return 0
    except ThemeError as e:
        print(f"new_page.py: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
