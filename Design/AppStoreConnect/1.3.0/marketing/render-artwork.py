"""Render the README and social layouts from the included simulator captures."""
from base64 import b64encode
from pathlib import Path
import subprocess
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent
INK = "#211A40"
BRAND = "#443499"
LOGO_YELLOW = "#F1D89C"


def label(value, x, y, size, color=INK, weight=400, tracking=0):
    return (
        f'<text x="{x}" y="{y}" font-family="Atkinson Hyperlegible, sans-serif" '
        f'font-size="{size}" font-weight="{weight}" fill="{color}" '
        f'letter-spacing="{tracking}">{escape(value)}</text>'
    )


def screenshot(filename, key, x, y, width):
    height = round(width * 2.17)
    uri = b64encode((ROOT / "screenshots" / filename).read_bytes()).decode("ascii")
    return f"""
        <rect x="{x + 5}" y="{y + 12}" width="{width + 16}" height="{height + 16}"
          rx="34" fill="#4B3216" opacity=".20"/>
        <rect x="{x - 8}" y="{y - 8}" width="{width + 16}" height="{height + 16}"
          rx="33" fill="#19152A" stroke="#A98B53" stroke-width="2"/>
        <clipPath id="{key}"><rect x="{x}" y="{y}" width="{width}" height="{height}" rx="25"/></clipPath>
        <image x="{x}" y="{y}" width="{width}" height="{height}" xlink:href="data:image/png;base64,{uri}"
          clip-path="url(#{key})" preserveAspectRatio="xMidYMid slice"/>
    """


def layout(social):
    w, h, split = (1200, 630, 720) if social else (1440, 660, 800)
    line1 = "A private log for"
    line2 = "as-needed" if social else "as-needed medication."
    lines = [
        label(line1, 74, 265, 66, weight=700),
        label(line2, 74, 335, 66, weight=700),
    ]
    if social:
        lines.append(label("medication.", 74, 405, 66, weight=700))
    top = 462 if social else 401
    icon = b64encode((ROOT / "as-needed-app-icon.png").read_bytes()).decode("ascii")
    return f"""<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"
      width="{w}" height="{h}" viewBox="0 0 {w} {h}">
        <defs>
          <linearGradient id="paper" x2="1" y2="1"><stop stop-color="#FFFCF4"/><stop offset="1" stop-color="#FCF4E4"/></linearGradient>
          <pattern id="dots" width="22" height="22" patternUnits="userSpaceOnUse">
            <circle cx="3" cy="3" r="1.5" fill="#916B30" opacity=".22"/>
          </pattern>
        </defs>
        <rect width="{w}" height="{h}" fill="url(#paper)"/>
        <path d="M {split+93} 0 H {w} V {h} H {split} Z" fill="{LOGO_YELLOW}"/>
        <path d="M {split+93} 0 H {w} V {h} H {split} Z" fill="url(#dots)" opacity=".36"/>
        <circle cx="{w-102}" cy="157" r="116" fill="none" stroke="#9D7838" opacity=".35" stroke-width="2"/>
        <circle cx="{w-102}" cy="157" r="156" fill="none" stroke="#9D7838" opacity=".22" stroke-width="2"/>
        <clipPath id="app-icon"><rect x="75" y="78" width="50" height="50" rx="12"/></clipPath>
        <image x="75" y="78" width="50" height="50" clip-path="url(#app-icon)"
          xlink:href="data:image/png;base64,{icon}"/>
        {label("As Needed", 142, 114, 36, weight=700)}
        <rect x="75" y="162" width="56" height="5" rx="2.5" fill="{LOGO_YELLOW}"/>
        {''.join(lines)}
        {label("Log doses. Look back. Keep track of what’s left.", 76, top, 25, "#4C4267")}
        {label("FREE  ·  OPEN SOURCE  ·  NO ACCOUNT", 76, h-81, 19, BRAND, 700, 1.2)}
        {screenshot("medication-list.png", "light", 851 if social else 922, 58 if social else 50, 230)}
        {"" if social else screenshot("medication-list-dark.png", "dark", 1169, 101, 206)}
    </svg>"""


for name, social in (("readme-hero.png", False), ("social-card.png", True)):
    subprocess.run(
        ["rsvg-convert", "--format", "png", "--output", str(ROOT / name)],
        input=layout(social).encode("utf-8"),
        check=True,
    )
