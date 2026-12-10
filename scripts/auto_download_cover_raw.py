#!/usr/bin/env python3
"""Minimal TV/Movie-style cover grabber: names in, Wikipedia cover images out.

    python scripts/auto_download_cover_raw.py "Celeste" "Hades 2"

Only requests + Pillow are external. The infobox is read with plain regex so
the same approach can be ported to Qt/C++ without BeautifulSoup.

Images land in scripts/output_raw/<game>/.
"""

import re
import sys
import time
import unicodedata
from pathlib import Path
from urllib.parse import unquote, urlparse

import requests

try:
    from PIL import Image
except ImportError:
    Image = None


SCRIPT_DIR = Path(__file__).resolve().parent
OUTPUT = SCRIPT_DIR / "output_raw"
WIKI_API = "https://en.wikipedia.org/w/api.php"
USER_AGENT = "GHD-CoverTool/0.1 (personal game launcher cover-art prototype)"

MIME_EXT = {
    "image/jpeg": ".jpg",
    "image/png": ".png",
    "image/webp": ".webp",
}

ROMAN = {
    "i": 1, "ii": 2, "iii": 3, "iv": 4, "v": 5, "vi": 6,
    "vii": 7, "viii": 8, "ix": 9, "x": 10, "xi": 11, "xii": 12,
}

NUMBER_WORDS = {
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
    "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11,
    "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
    "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    "twenty": 20,
}

BAD_TITLES = (
    "list of", "in video games", "the game awards", "game developers choice",
    "(film)", "(television", "(tv series)", "(novel)", "(soundtrack)",
    "video game characters", "fictional", "disambiguation", "community",
    "pre-release", "prerelease", "meme", "leak", "rumor", "rumour",
)

STOPWORDS = {
    "the", "of", "and", "a", "an", "in", "to", "for", "with", "on", "at",
    "by", "or", "de", "la", "le",
}

BAD_IMAGES = (
    "icon", "symbol", "flag", "wikiquote", "wpvg", "oojs", "edit-ltr",
    "stub", "padlock", "question", "commons-logo", "screenshot",
)


def wiki_get(params):
    query = {**params, "format": "json", "formatversion": 2, "maxlag": 5}
    headers = {"User-Agent": USER_AGENT}
    for attempt in range(6):
        time.sleep(1.0)
        response = requests.get(WIKI_API, params=query, headers=headers, timeout=40)
        if response.status_code == 429:
            wait = max(int(response.headers.get("Retry-After", "5") or 5), 5)
            time.sleep(wait)
            continue
        if 500 <= response.status_code < 600:
            time.sleep(2 ** attempt)
            continue
        response.raise_for_status()
        data = response.json()
        if data.get("error", {}).get("code") == "maxlag":
            time.sleep(3)
            continue
        return data
    raise RuntimeError("Wikipedia API request failed")


def slugify(value, limit=60):
    value = unicodedata.normalize("NFKD", value)
    value = "".join(c for c in value if not unicodedata.combining(c))
    value = re.sub(r"[^0-9A-Za-z]+", "-", value).strip("-").lower()
    return (value or "cover")[:limit].strip("-") or "cover"


def split_title(title):
    match = re.match(r"^(.*?)\s*\(([^()]*)\)\s*$", title)
    if match:
        return match.group(1).strip(), match.group(2).strip()
    return title.strip(), ""


def normalize_tokens(text):
    text = unicodedata.normalize("NFKD", text)
    text = "".join(c for c in text if not unicodedata.combining(c))
    text = text.lower().replace("&", " and ")
    text = re.sub(r"[^0-9a-z]+", " ", text).strip()
    tokens = text.split()
    if tokens and tokens[-1] in ROMAN:
        tokens[-1] = str(ROMAN[tokens[-1]])
    return [str(NUMBER_WORDS.get(token, token)) for token in tokens]


def title_score(title, name, rank):
    base, qualifier = split_title(title)
    wanted = set(normalize_tokens(name))
    have = set(normalize_tokens(base))
    matched = len(wanted & have)
    score = (10 - rank) * 0.5 + matched * 3.0
    if wanted == have:
        score += 6.0
    elif wanted <= have:
        score += 3.0

    legit_subtitle = bool(
        re.match(r"^\s*" + re.escape(name) + r"\s*:", title, re.IGNORECASE)
    )
    if legit_subtitle:
        score += 3.0
    elif wanted != have:
        extras = {
            token for token in have - wanted
            if token not in STOPWORDS and not token.isdigit()
        }
        score -= min(len(extras), 3) * 3.0

    if "video game" in qualifier.lower():
        score += 3.0

    years = set(re.findall(r"\b(?:19|20)\d{2}\b", name))
    title_years = set(re.findall(r"\b(?:19|20)\d{2}\b", title))
    if years:
        if title_years & years:
            score += 4.0
        elif title_years:
            score -= 12.0
        else:
            score -= 4.0

    if any(part in title.lower() for part in BAD_TITLES):
        score -= 10.0
    return score


def search_titles(name):
    for query in (f"{name} Game", f"{name} video game"):
        data = wiki_get({
            "action": "query",
            "list": "search",
            "srsearch": query,
            "srlimit": 10,
            "srnamespace": 0,
            "srprop": "title",
        })
        titles = [item["title"] for item in data.get("query", {}).get("search", [])]
        if titles:
            return titles
    return []


def filename_from_url(url):
    path = urlparse(url).path
    match = re.search(r"/(?:thumb/)?[0-9a-fA-F]/[0-9a-fA-F]{2}/([^/]+)", path)
    if not match:
        return None
    return unquote(match.group(1)).replace("_", " ")


def extract_infobox(html):
    start = re.search(r'<table[^>]*class="[^"]*infobox[^"]*"[^>]*>', html, re.IGNORECASE)
    if not start:
        return ""
    depth = 0
    for tag in re.finditer(r"<table\b[^>]*>|</table\s*>", html, re.IGNORECASE):
        if tag.start() < start.start():
            continue
        if tag.group(0).lower().startswith("</"):
            depth -= 1
        else:
            depth += 1
        if depth == 0:
            return html[start.start():tag.end()]
    return html[start.start():]


def attr_value(tag, name):
    match = re.search(r'\b' + name + r'\s*=\s*"([^"]*)"', tag, re.IGNORECASE)
    if not match:
        match = re.search(r"\b" + name + r"\s*=\s*'([^']*)'", tag, re.IGNORECASE)
    return match.group(1) if match else ""


def first_infobox_image(html):
    box = extract_infobox(html)
    if not box:
        return None
    for tag in re.finditer(r"<img\b[^>]*>", box, re.IGNORECASE):
        raw = tag.group(0)
        src = attr_value(raw, "src")
        if not src:
            continue
        name = filename_from_url(src)
        if not name:
            continue
        lower = name.lower()
        if lower.endswith(".svg") or any(bad in lower for bad in BAD_IMAGES):
            continue
        width = attr_value(raw, "width")
        height = attr_value(raw, "height")
        if width.isdigit() and height.isdigit() and min(int(width), int(height)) < 80:
            continue
        return name
    return None


def page_cover(page_title):
    data = wiki_get({
        "action": "parse",
        "page": page_title,
        "prop": "text",
        "section": 0,
        "redirects": 1,
    })
    html = data.get("parse", {}).get("text", "")
    if isinstance(html, dict):
        html = html.get("*", "")
    filename = first_infobox_image(html)
    if not filename:
        return None

    data = wiki_get({
        "action": "query",
        "titles": "File:" + filename,
        "prop": "imageinfo",
        "iiprop": "url|size|mime",
        "iiurlwidth": 1200,
    })
    pages = data.get("query", {}).get("pages", [])
    info = (pages[0].get("imageinfo") or [None])[0] if pages else None
    if not info:
        return None
    mime = info.get("mime", "")
    if mime not in MIME_EXT:
        return None
    width, height = info.get("width", 0), info.get("height", 0)
    if not width or not height or min(width, height) < 150:
        return None
    url = info.get("thumburl") or info.get("url")
    if not url:
        return None
    return filename, mime, url


def download(url, dest):
    dest.parent.mkdir(parents=True, exist_ok=True)
    with requests.get(url, headers={"User-Agent": USER_AGENT},
                      stream=True, timeout=60) as response:
        response.raise_for_status()
        with open(dest, "wb") as handle:
            for chunk in response.iter_content(65536):
                handle.write(chunk)
    if Image is not None:
        with Image.open(dest) as image:
            image.verify()


def process(name):
    titles = search_titles(name)
    ranked = []
    for rank, title in enumerate(titles):
        if any(part in title.lower() for part in BAD_TITLES):
            continue
        ranked.append((title_score(title, name, rank), rank, title))
    ranked.sort(reverse=True)
    if not ranked:
        print(f"{name}: no search results")
        return 0

    cutoff = max(6.0, ranked[0][0] * 0.6)
    game_dir = OUTPUT / slugify(name)
    saved = 0
    attempts = 0
    for score, rank, title in ranked:
        if score < cutoff or saved >= 3 or attempts >= 6:
            break
        attempts += 1
        cover = page_cover(title)
        if not cover:
            continue
        filename, mime, url = cover
        dest = game_dir / (
            f"{saved + 1:02d}__{slugify(title, 40)}__"
            f"{slugify(Path(filename).stem, 50)}{MIME_EXT[mime]}"
        )
        try:
            download(url, dest)
        except Exception as exc:
            print(f"{name}: download failed for {title}: {exc}")
            continue
        saved += 1
        print(f"{name}: {dest.relative_to(SCRIPT_DIR)}  [{title}]")

    if not saved:
        print(f"{name}: no cover found")
    return saved


def main(argv):
    if not argv:
        print("usage: python auto_download_cover_raw.py GAME [GAME ...]")
        return 2
    for name in argv:
        process(name)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
