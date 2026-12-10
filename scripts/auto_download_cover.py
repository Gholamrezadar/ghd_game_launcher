#!/usr/bin/env python3
"""Prototype cover-art finder for the GHD game launcher.

Queries English Wikipedia for a game, ranks the matching articles, pulls the
box art / poster candidates out of the infobox and the article's image list,
and downloads them under scripts/output/<game-slug>/ so they can be eyeballed
before the logic is ported to C++.

Examples:
    python scripts/auto_download_cover.py "Celeste"
    python scripts/auto_download_cover.py "God of War 2018" "Hades 2"
    python scripts/auto_download_cover.py --file scripts/test_games.txt
    python scripts/auto_download_cover.py --dry-run --verbose "Uncharted"

Needs: requests, beautifulsoup4. Pillow is used to validate downloads when
present. The User-Agent carries no real contact address; set one before any
kind of production use.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import time
import unicodedata
from difflib import SequenceMatcher
from pathlib import Path
from urllib.parse import unquote, urlparse

try:
    import requests
except ImportError:
    sys.exit("This prototype needs requests: pip install requests beautifulsoup4")

try:
    from bs4 import BeautifulSoup
except ImportError:
    BeautifulSoup = None

try:
    from PIL import Image
except ImportError:
    Image = None


SCRIPT_DIR = Path(__file__).resolve().parent
DEFAULT_OUTPUT = SCRIPT_DIR / "output"
DEFAULT_CACHE = SCRIPT_DIR / ".cache" / "wiki"
WIKI_API = "https://en.wikipedia.org/w/api.php"
DEFAULT_UA = "GHD-CoverTool/0.1 (personal game launcher cover-art prototype)"

MIME_EXT = {
    "image/jpeg": ".jpg",
    "image/png": ".png",
    "image/webp": ".webp",
    "image/gif": ".gif",
    "image/svg+xml": ".svg",
    "image/tiff": ".tif",
}

ROMAN_TRAILING = {
    "i": 1, "ii": 2, "iii": 3, "iv": 4, "v": 5, "vi": 6, "vii": 7,
    "viii": 8, "ix": 9, "x": 10, "xi": 11, "xii": 12,
}

NUMBER_WORDS = {
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
    "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11,
    "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
    "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    "twenty": 20, "thirty": 30, "forty": 40,
}

IMAGE_POSITIVE = (
    "cover", "box art", "boxart", "box_art", "poster", "key art", "keyart",
    "artwork", "front", "packag", "sleeve", "jewel", "retail", "promo",
)

IMAGE_NEGATIVE = (
    "gameplay", "screenshot", "screen shot", "concept art", "concept",
    "map", "icon", "symbol", "flag", "banner", "portrait", "photo",
    "wikiquote", "wpvg", "oojs", "edit-ltr", "stub", "portal",
    "commons-logo", "question", "padlock", "crystal", "nuvola",
    "folder", "disambig", "wiktionary", "wikisource", "wikinews",
    "wikibooks", "wikiversity", "wikivoyage", "wikidata", "wikispecies",
    "mediawiki", "wikipedia-logo", "category", "ambox", "pencil",
    "magnify", "support vote", "star", "speaker", "play button",
    "audio", "lock-", "merge", "split", "cleanup", "copyedit",
)

BAD_TITLE_PARTS = (
    "list of", "in video games", "the game awards", "game developers choice",
    "(film)", "(television", "(tv series)", "(novel)", "(soundtrack)",
    "video game characters", "fictional", "disambiguation",
)

STOPWORDS = {
    "the", "of", "and", "a", "an", "in", "to", "for", "with", "on", "at",
    "by", "or", "de", "la", "le", "les", "du", "des", "the",
}


def slugify(value: str, limit: int = 80) -> str:
    value = unicodedata.normalize("NFKD", value)
    value = "".join(c for c in value if not unicodedata.combining(c))
    value = re.sub(r"[^0-9A-Za-z]+", "-", value).strip("-").lower()
    return (value or "untitled")[:limit].strip("-") or "untitled"


def casefold_title(value: str) -> str:
    return value.replace("_", " ").strip().casefold()


def normalize_text(value: str) -> str:
    value = unicodedata.normalize("NFKD", value)
    value = "".join(c for c in value if not unicodedata.combining(c))
    value = value.replace("&", " and ")
    value = re.sub(r"['\u2019`]", "", value)
    value = re.sub(r"[^0-9A-Za-z]+", " ", value).strip().lower()
    tokens = value.split()
    if tokens and tokens[-1] in ROMAN_TRAILING:
        tokens[-1] = str(ROMAN_TRAILING[tokens[-1]])
    return " ".join(str(NUMBER_WORDS.get(t, t)) for t in tokens)


def token_set(value: str) -> set[str]:
    return set(normalize_text(value).split())


def similarity(a: str, b: str) -> float:
    na, nb = normalize_text(a), normalize_text(b)
    if not na or not nb:
        return 0.0
    ta, tb = set(na.split()), set(nb.split())
    jaccard = len(ta & tb) / len(ta | tb) if ta | tb else 0.0
    sequence = SequenceMatcher(None, na, nb).ratio()
    return 0.4 * jaccard + 0.6 * sequence


def split_title(title: str) -> tuple[str, str]:
    m = re.match(r"^(.*?)\s*\(([^()]*)\)\s*$", title)
    if m:
        return m.group(1).strip(), m.group(2).strip()
    return title.strip(), ""


def title_variants(name: str) -> list[str]:
    names = [name]
    m = re.search(r"\b([0-9]{1,2})\s*$", name)
    if m and 1 <= int(m.group(1)) <= 12:
        reverse = {v: k.upper() for k, v in ROMAN_TRAILING.items()}
        roman = reverse.get(int(m.group(1)))
        if roman:
            names.append(name[: m.start(1)].rstrip() + " " + roman)
    m = re.search(r"\b([IVX]{1,4})\s*$", name, re.IGNORECASE)
    if m:
        value = ROMAN_TRAILING.get(m.group(1).lower())
        if value:
            names.append(name[: m.start(1)].rstrip() + " " + str(value))
    return list(dict.fromkeys(names))


def build_queries(name: str) -> list[str]:
    queries = [f"{name} Game", f"{name} video game", name]
    for variant in title_variants(name)[1:]:
        queries.append(f"{variant} Game")
    return list(dict.fromkeys(queries))


def is_bad_title(title: str) -> bool:
    low = title.lower()
    return any(part in low for part in BAD_TITLE_PARTS)


def filename_from_url(src: str) -> str | None:
    if src.startswith("//"):
        src = "https:" + src
    path = urlparse(src).path
    m = re.search(r"/(?:thumb/)?[0-9a-fA-F]/[0-9a-fA-F]{2}/([^/]+)", path)
    if not m:
        return None
    return unquote(m.group(1)).replace("_", " ")


def infobox_image_entries(html: str) -> list[dict]:
    if not BeautifulSoup:
        return []
    soup = BeautifulSoup(html, "html.parser")
    table = soup.find("table", class_=lambda v: v and "infobox" in (
        " ".join(v) if isinstance(v, list) else v
    ).split())
    scope, in_infobox = (table, True) if table else (soup, False)
    entries = []
    for index, img in enumerate(scope.find_all("img")):
        src = img.get("src") or img.get("data-src") or ""
        name = filename_from_url(src)
        if not name:
            continue
        entries.append({
            "file": name,
            "alt": (img.get("alt") or "").strip(),
            "in_infobox": in_infobox,
            "order": index,
        })
    return entries


def image_name_relevant(name: str) -> bool:
    low = name.lower()
    if any(neg in low for neg in IMAGE_NEGATIVE):
        return False
    return any(pos in low for pos in IMAGE_POSITIVE)


class WikiClient:
    def __init__(self, cache_dir: Path | None, delay: float, user_agent: str,
                 verbose: bool = False):
        self.session = requests.Session()
        self.session.headers["User-Agent"] = user_agent
        self.delay = max(0.0, delay)
        self.cache_dir = cache_dir
        self.verbose = verbose
        self.last_request = 0.0
        self.request_count = 0
        if self.cache_dir:
            self.cache_dir.mkdir(parents=True, exist_ok=True)

    def _throttle(self) -> None:
        elapsed = time.monotonic() - self.last_request
        if elapsed < self.delay:
            time.sleep(self.delay - elapsed)
        self.last_request = time.monotonic()

    def _cache_path(self, key: str) -> Path | None:
        if not self.cache_dir:
            return None
        return self.cache_dir / f"{key}.json"

    def get(self, params: dict, retries: int = 6) -> dict:
        params = {**params, "format": "json", "formatversion": 2, "maxlag": 5}
        key = hashlib.sha1(
            json.dumps(params, sort_keys=True).encode("utf-8")
        ).hexdigest()
        cache_path = self._cache_path(key)
        if cache_path and cache_path.exists():
            try:
                return json.loads(cache_path.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                pass
        for attempt in range(retries):
            self._throttle()
            self.request_count += 1
            try:
                response = self.session.get(WIKI_API, params=params, timeout=40)
            except requests.RequestException as exc:
                if self.verbose:
                    print(f"    request error: {exc}", file=sys.stderr)
                time.sleep(2 ** attempt)
                continue
            if response.status_code == 429:
                wait = int(response.headers.get("Retry-After", "3") or 3)
                if self.verbose:
                    print(f"    429, waiting {wait}s", file=sys.stderr)
                time.sleep(wait)
                continue
            if 500 <= response.status_code < 600:
                time.sleep(2 ** attempt)
                continue
            response.raise_for_status()
            data = response.json()
            error = data.get("error", {})
            if error.get("code") == "maxlag":
                if self.verbose:
                    print("    maxlag, backing off", file=sys.stderr)
                time.sleep(3 + attempt)
                continue
            if cache_path:
                try:
                    cache_path.write_text(
                        json.dumps(data), encoding="utf-8"
                    )
                except OSError:
                    pass
            return data
        raise RuntimeError("Wikipedia API kept failing (rate limit / server)")

    def download(self, url: str, dest: Path, force: bool = False) -> str:
        if dest.exists() and not force:
            return "skipped"
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = dest.with_suffix(dest.suffix + ".part")
        try:
            with self.session.get(url, stream=True, timeout=60) as response:
                response.raise_for_status()
                with tmp.open("wb") as handle:
                    for chunk in response.iter_content(65536):
                        handle.write(chunk)
            if Image is not None:
                with Image.open(tmp) as image:
                    image.verify()
            tmp.replace(dest)
            return "downloaded"
        except Exception:
            if tmp.exists():
                try:
                    tmp.unlink()
                except OSError:
                    pass
            raise


def search_titles(client: WikiClient, query: str, limit: int) -> list[str]:
    data = client.get({
        "action": "query",
        "list": "search",
        "srsearch": query,
        "srlimit": limit,
        "srnamespace": 0,
        "srprop": "title",
    })
    return [item["title"] for item in data.get("query", {}).get("search", [])]


def gather_search(client: WikiClient, name: str, limit: int,
                  verbose: bool) -> dict[str, dict]:
    found: dict[str, dict] = {}
    for query in build_queries(name):
        try:
            titles = search_titles(client, query, limit)
        except Exception as exc:
            if verbose:
                print(f"    search failed for {query!r}: {exc}", file=sys.stderr)
            continue
        if verbose:
            print(f"    search {query!r}: {titles}", file=sys.stderr)
        for rank, title in enumerate(titles):
            key = casefold_title(title)
            record = found.setdefault(key, {
                "title": title, "best_rank": rank, "hits": 0, "queries": [],
            })
            record["best_rank"] = min(record["best_rank"], rank)
            record["hits"] += 1
            if query not in record["queries"]:
                record["queries"].append(query)
    return found


def fetch_page_metadata(client: WikiClient, titles: list[str]) -> dict[str, dict]:
    result: dict[str, dict] = {}
    ordered = list(dict.fromkeys(titles))
    for start in range(0, len(ordered), 50):
        batch = ordered[start:start + 50]
        params = {
            "action": "query",
            "titles": "|".join(batch),
            "prop": "pageprops|info|categories",
            "cllimit": "max",
            "redirects": 1,
        }
        for _ in range(50):
            data = client.get(params)
            query = data.get("query", {})
            aliases: dict[str, str] = {}
            for item in query.get("normalized", []):
                aliases[casefold_title(item["to"])] = casefold_title(item["from"])
            for item in query.get("redirects", []):
                aliases.setdefault(casefold_title(item["to"]), casefold_title(item["from"]))
            for page in query.get("pages", []):
                key = casefold_title(page.get("title", ""))
                categories = [
                    c["title"].replace("Category:", "")
                    for c in page.get("categories", [])
                ]
                existing = result.get(key)
                if existing is None:
                    result[key] = {
                        "title": page.get("title", ""),
                        "missing": bool(page.get("missing")),
                        "disambiguation": page.get("pageprops", {}).get("disambiguation") is not None,
                        "categories": categories,
                        "alias": aliases.get(key),
                    }
                else:
                    existing["categories"] = list(dict.fromkeys(
                        existing["categories"] + categories
                    ))
                    if "pageprops" in page:
                        existing["disambiguation"] = (
                            page.get("pageprops", {}).get("disambiguation") is not None
                        )
            continuation = data.get("continue")
            if not continuation:
                break
            params = {**params, **continuation}
    return result


def attach_search_info(pages: dict[str, dict], found: dict[str, dict]) -> None:
    for key, page in pages.items():
        info = found.get(key)
        if info is None and page.get("alias"):
            info = found.get(page["alias"])
        if info is None:
            info = found.get(casefold_title(page["title"]))
        page["best_rank"] = info["best_rank"] if info else 9
        page["hits"] = info["hits"] if info else 0
        page["queries"] = info["queries"] if info else []


def is_video_game_page(page: dict) -> bool:
    joined = " || ".join(page.get("categories", [])).lower()
    return "video games" in joined or "video game" in joined


def page_score(page: dict, name: str) -> tuple[float, list[str]]:
    title = page["title"]
    base, qualifier = split_title(title)
    qualifier_low = qualifier.lower()
    reasons: list[str] = []
    score = 0.0

    base_similarity = similarity(base, name)
    score += base_similarity * 12.0
    if normalize_text(base) == normalize_text(name):
        score += 10.0
        reasons.append("exact title")
    elif re.match(r"^\s*" + re.escape(name) + r"\s*:", title, re.IGNORECASE):
        score += 6.0
        reasons.append("colon subtitle")

    score += max(0, 10 - page.get("best_rank", 9)) * 0.7
    score += min(page.get("hits", 0), 4) * 0.5

    if "video game" in qualifier_low:
        score += 3.0
        reasons.append("video-game qualifier")
    if any(word in qualifier_low for word in (
        "franchise", "series", "list of", "character", "film",
        "television", "novel", "soundtrack",
    )):
        score -= 8.0
        reasons.append(f"bad qualifier: {qualifier}")

    years = set(re.findall(r"\b(?:19|20)\d{2}\b", name))
    title_years = set(re.findall(r"\b(?:19|20)\d{2}\b", title))
    if years:
        if title_years & years:
            score += 4.0
            reasons.append("year match")
        elif title_years:
            score -= 12.0
            reasons.append("year mismatch")
        else:
            score -= 4.0
            reasons.append("no year in title")

    categories = " || ".join(page.get("categories", [])).lower()
    if re.search(r"\b(19|20)\d{2} video games\b", categories):
        score += 6.0
        reasons.append("installment category")
    if is_video_game_page(page):
        score += 2.0
    if "video game franchises" in categories or "video game series" in categories:
        score -= 5.0
        reasons.append("franchise category")
    if "lists of video games" in categories or "video game characters" in categories:
        score -= 8.0

    input_tokens = token_set(name)
    page_tokens = token_set(base)
    input_numbers = {t for t in input_tokens if t.isdigit()}
    page_numbers = {t for t in page_tokens if t.isdigit()}
    if input_numbers and page_numbers and input_numbers == page_numbers:
        score += 3.0
        reasons.append("installment number match")
    elif input_numbers == {"1"} and not page_numbers:
        score += 2.0
        reasons.append("first installment")

    missing_tokens = {
        t for t in input_tokens - page_tokens
        if t not in STOPWORDS and not t.isdigit()
    }
    extra_tokens = {
        t for t in page_tokens - input_tokens
        if t not in STOPWORDS and not t.isdigit()
    }
    if missing_tokens:
        score -= min(len(missing_tokens), 3) * 4.0
        reasons.append("missing: " + ", ".join(sorted(missing_tokens)))
    if extra_tokens:
        score -= min(len(extra_tokens), 3) * 2.0
        reasons.append("extra: " + ", ".join(sorted(extra_tokens)))

    if len(page_tokens) > len(input_tokens) + 3:
        score -= 2.0
        reasons.append("title much longer")

    if is_bad_title(title):
        score -= 10.0
        reasons.append("bad title pattern")
    return score, reasons


def expand_disambiguation(client: WikiClient, pages: dict[str, dict],
                          name: str, verbose: bool) -> list[str]:
    additions: list[str] = []
    for page in pages.values():
        if not page.get("disambiguation"):
            continue
        try:
            data = client.get({
                "action": "query",
                "titles": page["title"],
                "prop": "links",
                "pllimit": "max",
                "plnamespace": 0,
            })
        except Exception:
            continue
        for item in data.get("query", {}).get("pages", []):
            for link in item.get("links", []):
                title = link.get("title", "")
                if not title or is_bad_title(title):
                    continue
                base, _ = split_title(title)
                if "video game" in title.lower() or similarity(base, name) >= 0.5:
                    additions.append(title)
    if verbose and additions:
        print(f"    disambiguation links: {list(dict.fromkeys(additions))[:20]}",
              file=sys.stderr)
    return list(dict.fromkeys(additions))[:25]


def collect_page_images(client: WikiClient, page: dict,
                        include_all: bool) -> list[dict]:
    entries: list[dict] = []
    try:
        parsed = client.get({
            "action": "parse",
            "page": page["title"],
            "prop": "text",
            "section": 0,
            "redirects": 1,
        })
        html = parsed.get("parse", {}).get("text", "")
        if isinstance(html, dict):
            html = html.get("*", "")
        for item in infobox_image_entries(html):
            entries.append(item)
    except Exception:
        pass

    try:
        data = client.get({
            "action": "query",
            "titles": page["title"],
            "prop": "images",
            "imlimit": "max",
            "redirects": 1,
        })
        for item in data.get("query", {}).get("pages", []):
            for image in item.get("images", []):
                file_title = image.get("title", "")
                name = file_title[5:] if file_title.lower().startswith("file:") else file_title
                if not name:
                    continue
                if not include_all and not image_name_relevant(name):
                    continue
                if any(casefold_title(e["file"]) == casefold_title(name) for e in entries):
                    continue
                entries.append({
                    "file": name,
                    "alt": "",
                    "in_infobox": False,
                    "order": 999,
                })
    except Exception:
        pass
    return entries


def fetch_image_info(client: WikiClient, files: list[str]) -> dict[str, dict]:
    result: dict[str, dict] = {}
    ordered = list(dict.fromkeys(files))
    for start in range(0, len(ordered), 50):
        batch = ordered[start:start + 50]
        titles = [f"File:{name}" for name in batch]
        data = client.get({
            "action": "query",
            "titles": "|".join(titles),
            "prop": "imageinfo",
            "iiprop": "url|size|mime",
            "iiurlwidth": 1200,
        })
        for page in data.get("query", {}).get("pages", []):
            key = casefold_title(page.get("title", "").replace("File:", "", 1))
            info = (page.get("imageinfo") or [None])[0]
            if info:
                result[key] = info
    return result


def image_score(entry: dict, info: dict, page: dict) -> tuple[float, list[str]]:
    name_low = entry["file"].lower()
    alt_low = entry.get("alt", "").lower()
    reasons: list[str] = []
    score = 0.0

    if entry.get("in_infobox"):
        score += 10.0
        reasons.append("infobox")
        if entry.get("order", 99) == 0:
            score += 3.0
            reasons.append("first infobox image")
    if any(pos in name_low for pos in IMAGE_POSITIVE):
        score += 6.0
        reasons.append("cover keyword")
    if any(pos in alt_low for pos in IMAGE_POSITIVE):
        score += 4.0
        reasons.append("cover alt text")
    if any(neg in name_low for neg in IMAGE_NEGATIVE):
        penalty = 6.0 if entry.get("in_infobox") else 12.0
        score -= penalty
        reasons.append("icon/screenshot keyword")

    url = info.get("url", "") or ""
    if "/wikipedia/en/" in url:
        score += 2.0
        reasons.append("local non-free image")

    width, height = info.get("width"), info.get("height")
    if width and height:
        aspect = width / height
        if 0.5 <= aspect <= 0.9:
            score += 4.0
            reasons.append("portrait")
        elif 0.9 < aspect <= 1.15:
            score += 1.0
        elif aspect > 1.15:
            score -= 4.0
            reasons.append("landscape")
        elif aspect < 0.5:
            score -= 2.0
            reasons.append("very tall")
        if min(width, height) >= 500:
            score += 1.0
            reasons.append("high resolution")

    score += page.get("score", 0.0) * 0.02
    return score, reasons


def choose_pages(pages: dict[str, dict], name: str, max_pages: int,
                 min_similarity: float = 0.25) -> list[dict]:
    scored = []
    for page in pages.values():
        if page.get("missing") or page.get("disambiguation"):
            continue
        if not is_video_game_page(page):
            continue
        base, _ = split_title(page["title"])
        base_similarity = similarity(base, name)
        if base_similarity < min_similarity:
            continue
        score, reasons = page_score(page, name)
        scored.append({
            **page,
            "score": score,
            "reasons": reasons,
            "base_similarity": base_similarity,
        })
    scored.sort(key=lambda item: item["score"], reverse=True)
    if not scored:
        return []
    floor = max(6.0, scored[0]["score"] * 0.55)
    return [item for item in scored if item["score"] >= floor][:max_pages]


def process_game(client: WikiClient, name: str, args: argparse.Namespace) -> dict:
    verbose = args.verbose
    if verbose:
        print(f"\n== {name}", file=sys.stderr)
    meta: dict = {
        "input": name,
        "slug": slugify(name),
        "queries": build_queries(name),
        "pages": [],
        "page_candidates": [],
        "images": [],
        "errors": [],
    }

    found = gather_search(client, name, args.search_limit, verbose)
    if not found:
        meta["errors"].append("no search results")
        return meta

    pages = fetch_page_metadata(client, [item["title"] for item in found.values()])
    attach_search_info(pages, found)

    additions = []
    best_similarity = max((
        similarity(split_title(page["title"])[0], name)
        for page in pages.values()
        if not page.get("missing") and not page.get("disambiguation")
    ), default=0.0)
    if best_similarity < 0.6:
        additions = expand_disambiguation(client, pages, name, verbose)
    if additions:
        extra = fetch_page_metadata(client, additions)
        attach_search_info(extra, found)
        for key, page in extra.items():
            pages.setdefault(key, page)

    candidates = choose_pages(pages, name, args.pages, args.min_page_similarity)
    if not candidates:
        meta["errors"].append("no video-game article matched")
        return meta
    meta["pages"] = [{
        "title": page["title"],
        "score": round(page["score"], 2),
        "reasons": page["reasons"],
        "url": "https://en.wikipedia.org/wiki/" + page["title"].replace(" ", "_"),
        "categories": page["categories"][:10],
    } for page in candidates]

    all_scored = []
    for page in pages.values():
        if page.get("missing") or page.get("disambiguation"):
            continue
        score, reasons = page_score(page, name)
        all_scored.append({
            "title": page["title"],
            "score": round(score, 2),
            "reasons": reasons,
            "is_video_game": is_video_game_page(page),
        })
    all_scored.sort(key=lambda item: item["score"], reverse=True)
    meta["page_candidates"] = all_scored[:12]

    image_rows: list[dict] = []
    seen_files: set[str] = set()
    for page_rank, page in enumerate(candidates):
        entries = collect_page_images(client, page, args.all)
        if not entries:
            continue
        info_map = fetch_image_info(client, [entry["file"] for entry in entries])
        for entry in entries:
            key = casefold_title(entry["file"])
            info = info_map.get(key)
            if not info:
                continue
            mime = info.get("mime", "")
            if not args.all and mime not in ("image/jpeg", "image/png", "image/webp"):
                continue
            width, height = info.get("width", 0), info.get("height", 0)
            if not width or not height or min(width, height) < args.min_side:
                continue
            if not args.all and not entry.get("in_infobox") and width / height > 1.15:
                continue
            score, reasons = image_score(entry, info, page)
            if not args.all and score <= 0:
                continue
            dedupe = key
            if dedupe in seen_files:
                continue
            seen_files.add(dedupe)
            image_rows.append({
                "file": entry["file"],
                "page": page["title"],
                "page_rank": page_rank,
                "page_score": round(page["score"], 2),
                "image_title": "File:" + entry["file"],
                "source_url": "https://en.wikipedia.org/wiki/File:" + entry["file"].replace(" ", "_"),
                "download_url": info.get("thumburl") or info.get("url"),
                "original_url": info.get("url"),
                "width": width,
                "height": height,
                "mime": mime,
                "score": round(score, 2),
                "reasons": reasons,
                "in_infobox": entry.get("in_infobox", False),
            })

    image_rows.sort(key=lambda item: (item["page_rank"], -item["score"]))
    per_page_count: dict[str, int] = {}
    selected: list[dict] = []
    for row in image_rows:
        if per_page_count.get(row["page"], 0) >= args.per_page:
            continue
        per_page_count[row["page"]] = per_page_count.get(row["page"], 0) + 1
        selected.append(row)
        if len(selected) >= args.limit:
            break

    game_dir = Path(args.output) / meta["slug"]
    for index, row in enumerate(selected, start=1):
        stem = (
            f"{index:02d}__{slugify(row['page'], 45)}__"
            f"{slugify(Path(row['file']).stem, 55)}"
        )
        ext = MIME_EXT.get(row["mime"], "") or Path(row["file"]).suffix or ".img"
        dest = game_dir / (stem + ext)
        row["filename"] = dest.name
        row["dest"] = str(dest)
        if args.dry_run:
            continue
        try:
            status = client.download(row["download_url"], dest, args.force)
            row["status"] = status
        except Exception as exc:
            row["status"] = "failed"
            meta["errors"].append(f"download failed: {row['file']}: {exc}")

    meta["images"] = selected
    if not args.dry_run:
        game_dir.mkdir(parents=True, exist_ok=True)
        (game_dir / "meta.json").write_text(
            json.dumps(meta, indent=2, ensure_ascii=False), encoding="utf-8"
        )
    return meta


def read_games_from_file(path: Path) -> list[str]:
    games = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            games.append(line)
    return games


def print_summary(meta: dict) -> None:
    print(f"\n{meta['input']}  ->  {len(meta['images'])} candidate(s)")
    for page in meta["pages"]:
        print(f"  page {page['score']:6.2f}  {page['title']}")
    for image in meta["images"]:
        status = image.get("status", "dry-run")
        print(
            f"  img  {image['score']:6.2f}  {image['width']}x{image['height']}"
            f"  {status:10s} {image['filename']}"
        )
        print(f"              {image['image_title']}  [{image['page']}]")
    for error in meta["errors"]:
        print(f"  ! {error}")


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Find and download Wikipedia cover-art candidates for games."
    )
    parser.add_argument("names", nargs="*", help="game name(s)")
    parser.add_argument("--file", type=Path, help="file with one game name per line")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT,
                        help=f"output directory (default: {DEFAULT_OUTPUT})")
    parser.add_argument("--cache-dir", type=Path, default=DEFAULT_CACHE)
    parser.add_argument("--no-cache", action="store_true")
    parser.add_argument("--limit", type=int, default=6,
                        help="max images to download per game (default: 6)")
    parser.add_argument("--per-page", type=int, default=3,
                        help="max images per article (default: 3)")
    parser.add_argument("--pages", type=int, default=3,
                        help="max article candidates to pull images from (default: 3)")
    parser.add_argument("--search-limit", type=int, default=10)
    parser.add_argument("--min-side", type=int, default=200,
                        help="minimum image width and height (default: 200)")
    parser.add_argument("--min-page-similarity", type=float, default=0.25,
                        help="minimum title/name similarity for a candidate page")
    parser.add_argument("--delay", type=float, default=0.9,
                        help="seconds between API requests (default: 0.9)")
    parser.add_argument("--user-agent", default=DEFAULT_UA)
    parser.add_argument("--all", action="store_true",
                        help="also keep screenshots, logos, SVG and GIF")
    parser.add_argument("--force", action="store_true", help="overwrite existing files")
    parser.add_argument("--dry-run", action="store_true",
                        help="rank and list candidates without downloading")
    parser.add_argument("--verbose", action="store_true")
    parser.add_argument("--json", action="store_true",
                        help="print collected metadata as JSON")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    args = parse_args(argv)

    games = list(args.names)
    if args.file:
        games.extend(read_games_from_file(args.file))
    games = list(dict.fromkeys(g for g in games if g.strip()))
    if not games:
        print("Give at least one game name or --file.", file=sys.stderr)
        return 2

    cache_dir = None if args.no_cache else args.cache_dir
    client = WikiClient(cache_dir, args.delay, args.user_agent, args.verbose)
    results = []
    failed = 0
    for name in games:
        try:
            meta = process_game(client, name, args)
        except Exception as exc:
            meta = {"input": name, "images": [], "pages": [], "errors": [str(exc)]}
        if not meta.get("images"):
            failed += 1
        results.append(meta)
        if not args.json:
            print_summary(meta)

    if args.json:
        print(json.dumps(results, indent=2, ensure_ascii=False))
    if args.verbose:
        print(f"\nAPI requests: {client.request_count}", file=sys.stderr)
    return 1 if failed == len(games) else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
