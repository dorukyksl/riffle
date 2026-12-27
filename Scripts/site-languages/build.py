#!/usr/bin/env python3
"""The site in other languages: website/ja.html (appriffle.com/ja), website/ja/alttab-alternative.html and so on.

  python3 Scripts/site-languages/build.py new ja       starts words/ja.json, or brings it up to date: adds the texts it
                                                       lacks, empty, and prints and drops the ones the site no longer has
  python3 Scripts/site-languages/build.py check ja     what words/ja.json lacks or gets wrong; writes nothing
  python3 Scripts/site-languages/build.py preview ja FOLDER   a copy of the site in FOLDER with that language in it, even
                                                       half translated, to look at. "pseudo" and "pseudo-rtl" are made-up
                                                       languages with long words, for finding where room is tight
  python3 Scripts/site-languages/build.py build        writes every page, the language links on the English ones and the
                                                       sitemap, from the words/*.json there are
  python3 Scripts/site-languages/build.py check        everything: every language's words and pages, hreflang and links
  python3 Scripts/site-languages/build.py words        after a change to the English site: brings words/en.json up to date

A language can lack a guide (the pages after the first two in PAGES): while words/<language>.json has none of the texts
only that page has, the language simply doesn't get the page, a line for it in hreflang or a link to it in the footer.
From the first one on, the page's other texts are asked for too.

There is no second template. A page is the English page itself with each text looked up in words/<language>.json, English
to translated, the way Localization/*.json does it for the app. So a change to an English page reaches the others with a
build, and a changed text has no translation until somebody writes one: check and build say so and stop.

words/en.json lists the texts, each with a note for the translator, and "max" where room is tight: about how many
letters fit (a Chinese, Japanese or Korean one counts as two). In a translation:

- tags stay, each as often as in the English, wherever the sentence wants them. A tag with attributes on the page has a
  number here: <a1>open source</a1>
- <kbd>⌥</kbd>, what's inside <b>, and {places} in braces stay as they are
- &nbsp; is a space that doesn't break: ⌘&nbsp;Tab
- a text that really is the same as the English goes in the list "_same", so check knows it wasn't forgotten

Python's standard library only.
"""
import functools
import html
import json
import os
import re
import sys
import unicodedata
from html.parser import HTMLParser
from pathlib import Path

HERE = Path(__file__).resolve().parent
WORDS = HERE / "words"
SITE = HERE.parent.parent / "website"
URL = "https://appriffle.com/"

# The English pages that are translated. help.html can join: add it here, put the two "languages" marks in it (see the
# others), then run "words". Every language has the first two; the guides only where somebody has translated them.
ALWAYS = ["index.html", "alttab-alternative.html"]
PAGES = ALWAYS + ["alt-tab-on-mac.html", "switch-windows-same-app-mac.html", "cmd-tab-minimized-windows-mac.html",
                  "best-window-switchers-mac.html"]

# The language's address: lang and hreflang, og:locale, its own name.
LANGS = {
    "ar": ("ar", "ar_AR", "العربية"),
    "de": ("de", "de_DE", "Deutsch"),
    "es": ("es", "es_ES", "Español"),
    "fr": ("fr", "fr_FR", "Français"),
    "he": ("he", "he_IL", "עברית"),
    "id": ("id", "id_ID", "Bahasa Indonesia"),
    "it": ("it", "it_IT", "Italiano"),
    "ja": ("ja", "ja_JP", "日本語"),
    "ko": ("ko", "ko_KR", "한국어"),
    "nl": ("nl", "nl_NL", "Nederlands"),
    "pl": ("pl", "pl_PL", "Polski"),
    "pt-br": ("pt-BR", "pt_BR", "Português (Brasil)"),
    "ru": ("ru", "ru_RU", "Русский"),
    "sv": ("sv", "sv_SE", "Svenska"),
    "th": ("th", "th_TH", "ไทย"),
    "tr": ("tr", "tr_TR", "Türkçe"),
    "vi": ("vi", "vi_VN", "Tiếng Việt"),
    "zh-hans": ("zh-Hans", "zh_CN", "简体中文"),
    "zh-hant": ("zh-Hant", "zh_TW", "繁體中文（台灣）"),
    "zh-hk": ("zh-HK", "zh_HK", "繁體中文（香港）"),
}
ENGLISH = ("en", "en_US", "English")
PSEUDO = {"pseudo": ("en-XA", "en_US", "Pseudo"), "pseudo-rtl": ("ar-XB", "ar_AR", "Pseudo RTL")}
RTL = {"ar", "he", "pseudo-rtl"}

# The key macOS starts "Move focus to next window" with, where it isn't ⌘ `: charKey 27 in KeyboardSettings.appex's
# DefaultShortcutsTable.xml for that language (macOS 27.3). Used where a table cell holds that shortcut and nothing else.
NEXT_WINDOW = {"de": "´", "it": "&lt;", "ja": "@", "sv": "&lt;", "tr": "&lt;"}

# Never translated, so never asked for.
NAMES = {"Riffle", "AltTab", "BetterCmdTab", "Contexts", "Witch", "Lunille", "GPL-3.0", "© 2026 Riffle", "⌥ Tab", "⌘ Tab",
         "⌥&nbsp;Tab", "⌘&nbsp;Tab"}
# Asked for, and right to leave as they are: what macOS or a keyboard calls something in many languages.
MAY_STAY = {"Safari", "Mail", "Terminal", "Finder", "Preview", "Music", "Messages", "Notes", "option", "command", "tab",
            "Pro", "Lunille", "Featured on TryMacApps", "As seen on Open Source Alternatives"}

START, END = "<!-- languages:start -->", "<!-- languages:end -->"
BLOCK = re.compile(re.escape(START) + ".*?" + re.escape(END), re.S)
GUIDES = re.compile(r"\n[ \t]*<!-- guides:start -->.*?<!-- guides:end -->", re.S)
VOID = {"img", "br", "hr", "meta", "link", "input"}
TAG = re.compile(r"<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:\"[^\"]*\"|[^>\"])*)>")
KEEP = "amp|lt|gt|nbsp"


# ------------------------------------------------------------------ reading a page
class Tree(HTMLParser):
    """The page as nested elements that know where they start and end in the text."""

    def __init__(self, text):
        super().__init__(convert_charrefs=False)
        self.lines = [0] + [m.end() for m in re.finditer("\n", text)]
        self.text = text
        self.root = {"tag": "", "attrs": {}, "raw": "", "kids": [], "start": 0, "in": 0, "out": len(text), "end": len(text), "own": False}
        self.stack = [self.root]
        self.feed(text)
        self.close()
        if len(self.stack) != 1:
            raise SystemExit(f"<{self.stack[-1]['tag']}> is never closed (line {text.count(chr(10), 0, self.stack[-1]['start']) + 1})")

    def at(self):
        line, column = self.getpos()
        return self.lines[line - 1] + column

    def handle_starttag(self, tag, attrs, closed=False):
        start, raw = self.at(), self.get_starttag_text()
        inside = start + len(raw)
        node = {"tag": tag, "attrs": dict(attrs), "raw": raw, "kids": [], "start": start, "in": inside, "out": inside, "end": inside, "own": False}
        self.stack[-1]["kids"].append(node)
        if not closed and tag not in VOID:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs, closed=True)

    def handle_endtag(self, tag):
        node = self.stack.pop()
        if node["tag"] != tag:
            raise SystemExit(f"</{tag}> closes <{node['tag']}> (line {self.getpos()[0]})")
        node["out"] = self.at()
        node["end"] = self.text.index(">", node["out"]) + 1

    def handle_data(self, data):
        if data.strip():
            self.stack[-1]["own"] = True

    def handle_entityref(self, name):
        self.stack[-1]["own"] = True

    handle_charref = handle_entityref


def lettered(text):
    return any(c.isalpha() for c in re.sub(rf"<[^>]*>|&(?:{KEEP});", "", text))


def simple(fragment):
    """An element's inside as the words files have it, and the tags its numbers stand for."""
    tags, open_, count = {}, [], {}

    def swap(m):
        closing, name, attrs = m[1], m[2], m[3]
        if closing:
            return f"</{open_.pop()}>"
        if attrs.strip():
            count[name] = count.get(name, 0) + 1
            short = f"{name}{count[name]}"
            tags[short] = (m[0], f"</{name}>")
        else:
            short = name
        if name not in VOID:
            open_.append(short)
        return f"<{short}>"

    text = TAG.sub(swap, fragment)
    text = re.sub(rf"&(?!(?:{KEEP});)#?\w+;", lambda m: html.unescape(m[0]), text)
    return re.sub(r"[ \t\r\n]+", " ", text).strip(" "), tags


def whole(words, tags):
    """The other way: a translation as it goes into the page."""
    words = re.sub(rf"&(?!(?:{KEEP});)", "&amp;", words)
    for short, (opening, closing) in tags.items():
        words = words.replace(f"<{short}>", opening).replace(f"</{short}>", closing)
    return words


HEAD = {"description", "og:title", "og:description"}


def texts(page):
    """Every text of a page: (start, end, English, its tags or None for an attribute's text, where it stands)."""
    found = []

    def attribute(node, name, where):
        value = re.search(rf'\s{name}="([^"]*)"', node["raw"])
        if value and lettered(value[1]):
            found.append((node["start"] + value.start(1), node["start"] + value.end(1), html.unescape(value[1]), None, where))

    def look(node, where):
        a, tag = node["attrs"], node["tag"]
        if tag in ("script", "style", "svg"):
            return
        if tag == "meta" and (a.get("name") or a.get("property")) in HEAD:
            attribute(node, "content", a.get("name") or a.get("property"))
        if tag in ("section", "header", "footer"):
            where = a.get("id") or (a.get("class") or tag).split()[0]
        for name in ("aria-label", "alt", "title", "placeholder"):
            attribute(node, name, f"{where}, {name}")
        if node["own"]:
            start, end = node["in"], node["out"]
            for kid in node["kids"]:  # an icon or a key's symbol before the words isn't part of them
                if page[start:kid["start"]].strip() or kid["tag"] not in ("svg", "img", "small") or lettered(page[kid["in"]:kid["out"]]):
                    break
                start = kid["end"]
            words, tags = simple(page[start:end])
            if lettered(words):
                inside = page[start:end]
                start += len(inside) - len(inside.lstrip())
                end -= len(inside) - len(inside.rstrip())
                found.append((start, end, words, tags, f"{where}, <{tag}>"))
            return
        for kid in node["kids"]:
            look(kid, where)

    look(Tree(page).root, "")
    return [text for text in found if text[2] not in NAMES]


SPOKEN = re.compile(r"\bL\('((?:[^'\\]|\\.)*)'")


def script_texts():
    """What site.js says: the English of every L('...') in it."""
    code = (SITE / "site.js").read_text(encoding="utf-8")
    if len(re.findall(r"(?<!function )\bL\((?!')", code)):
        raise SystemExit("site.js: L() takes the English as one plain '...' string, or this build can't find it")
    return list(dict.fromkeys(re.sub(r"\\(.)", r"\1", words) for words in SPOKEN.findall(code)))


def english_page(name):
    """An English page without the language links a build put in it."""
    page = (SITE / name).read_text(encoding="utf-8")
    if len(BLOCK.findall(page)) != 2:
        raise SystemExit(f"{name}: needs two {START}{END}, one in the head and one in the footer")
    return page


def bare(page):
    return BLOCK.sub(START + END, page)


def with_guides(page, pages):
    """The footer's group of guides with only the ones in `pages`; without any, the whole group goes."""
    def swap(m):
        group = re.sub(r'<a href="([^"]+)"[^>]*>.*?</a>', lambda a: a[0] if a[1] in pages else "", m[0])
        return group if "<a " in group else ""

    return GUIDES.sub(swap, page)


def wanted(pages=PAGES):
    """Every English text of these pages and the demo once: {English: where it stands}."""
    out = {}
    for name in pages:
        for _, _, words, _, where in texts(with_guides(bare(english_page(name)), pages)):
            out.setdefault(words, f"{name}: {where}")
    for words in script_texts():
        out.setdefault(words, "site.js: the demo")
    return out


@functools.cache
def own_texts():
    """What only that page says, for each guide: {page: its texts}."""
    said = {name: {words for _, _, words, _, _ in texts(bare(english_page(name)))} for name in PAGES}
    return {name: said[name].difference(*(said[other] for other in PAGES if other != name)) for name in PAGES if name not in ALWAYS}


def pages_of(words):
    """The pages a language has: a guide counts from the first of its own texts that's translated."""
    return ALWAYS + [name for name, own in own_texts().items() if any(words.get(each) for each in own)]


# ------------------------------------------------------------------ making the pages
def place(name, code):
    """Where a page lives: ja.html for the home page, ja/<name> for the others, so the addresses are /ja and /ja/<name>."""
    if not code:
        return name
    return f"{code}.html" if name == "index.html" else f"{code}/{name}"


def address(name, code):
    path = place(name, code)[: -len(".html")]
    return URL + ("" if path == "index" else path)


def lang(code):
    return (LANGS.get(code) or PSEUDO[code]) if code else ENGLISH


def head_links(name, code, codes):
    rows = [f'<meta property="og:locale" content="{lang(code)[1]}">']
    rows += [f'<link rel="alternate" hreflang="{lang(c)[0]}" href="{address(name, c)}">' for c in ["", *codes]]
    rows.append(f'<link rel="alternate" hreflang="x-default" href="{address(name, "")}">')
    return "\n".join([START, *rows, END])


def foot_links(name, code, codes):
    root = "../" * place(name, code).count("/")
    links = []
    for c in ["", *codes]:
        here = ' aria-current="page"' if c == code else ""
        links.append(f'<a href="{root}{place(name, c)}" hreflang="{lang(c)[0]}" lang="{lang(c)[0]}"{here}>{lang(c)[2]}</a>')
    return START + "".join(links) + END


def with_links(page, name, code, codes):
    blocks = iter([head_links(name, code, codes), foot_links(name, code, codes)])
    return BLOCK.sub(lambda m: next(blocks), page)


def readdressed(page, name, code, pages):
    """The page's own links from where it lives now: to the same language where there is a page, else to the English one."""
    root = "../" * place(name, code).count("/")

    def swap(m):
        tag = m[0]
        link = re.search(r'\s(href|src)="([^"#:]+)((?:#[^"]*)?)"', tag)
        if not link or link[2].startswith("/"):
            return tag
        target = link[2]
        path = place(target, code) if target in pages else target
        if target == name:
            new = place(name, code).split("/")[-1]
        else:
            new = root + path
        out = tag[: link.start(2)] + new + tag[link.end(2):]
        if m[2] == "a" and target.endswith(".html") and target not in pages:
            out = out[:-1] + ' hreflang="en">'
        return out

    return TAG.sub(swap, page)


def translated(name, code, codes, words):
    """One page in a language; `codes` are the languages that have this page."""
    pages = pages_of(words)
    page = with_guides(bare(english_page(name)), pages)
    say = lambda english: words.get(english) or english
    for start, end, english, tags, _ in reversed(texts(page)):
        new = html.escape(say(english)) if tags is None else whole(say(english), tags)
        page = page[:start] + new + page[end:]
    if code in NEXT_WINDOW:
        page = re.sub(r'(<t[dh][^>]*><kbd>⌘&nbsp;)`(</kbd></t[dh]>)', rf"\g<1>{NEXT_WINDOW[code]}\g<2>", page)
    page = readdressed(page, name, code, pages)

    def once(old, new):
        nonlocal page
        if page.count(old) != 1:
            raise SystemExit(f"{name}: expected {old} once")
        page = page.replace(old, new)

    direction = ' dir="rtl"' if code in RTL else ""
    root = "../" * place(name, code).count("/")
    once('<html lang="en">', f'<!-- Made by Scripts/site-languages/build.py from {name} and words/{code}.json: change those, not this. -->\n'
                             f'<html lang="{lang(code)[0]}"{direction}>')
    once(f'<link rel="canonical" href="{address(name, "")}">', f'<link rel="canonical" href="{address(name, code)}">')
    once(f'<meta property="og:url" content="{address(name, "")}">', f'<meta property="og:url" content="{address(name, code)}">')
    once(f'<link rel="stylesheet" href="{root}styles.css">', f'<link rel="stylesheet" href="{root}styles.css">\n<link rel="stylesheet" href="{root}languages.css">')
    if code in RTL:  # a shortcut reads left to right inside a sentence that doesn't
        head, body = page.split("<body>", 1)
        body = re.sub(r">[^<]*<", lambda m: re.sub(r"[⌥⌘](?:&nbsp;| )Tab", r'<bdi dir="ltr">\g<0></bdi>', m[0]), body)
        page = head + "<body>" + body
    if "data-mac" in page:  # only the page with the demo needs the demo's words
        table = {w: words[w] for w in script_texts() if words.get(w) and words[w] != w}
        data = json.dumps(table, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")
        once(f'<script src="{root}site.js"></script>', f'<script>window.RIFFLE_WORDS={data}</script>\n<script src="{root}site.js"></script>')
    return with_links(page, name, code, codes)


def sitemap(codes):
    """The sitemap's own English addresses and any page of PAGES it lacks, each followed by the same page in the languages
    that have it (`codes`: {page: languages})."""
    old = (SITE / "sitemap.xml").read_text(encoding="utf-8")
    names = {address(name, ""): name for name in PAGES}
    made = {address(name, c) for name in PAGES for c in LANGS}
    rows = []
    for url in re.findall(r"<loc>(.*?)</loc>", old):
        if url in made:
            continue
        rows.append(url)
        if url in names:
            rows += [address(names[url], c) for c in codes[names[url]]]
    for url, name in names.items():
        if url not in rows:
            rows += [url, *(address(name, c) for c in codes[name])]
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
            + "".join(f"  <url><loc>{url}</loc></url>\n" for url in rows) + "</urlset>\n")


def everything(tables):
    """Every file a build writes: {path in website/: text}."""
    codes = {name: [code for code, words in tables.items() if name in pages_of(words)] for name in PAGES}
    out = {name: with_links(english_page(name), name, "", codes[name]) for name in PAGES}
    for name in PAGES:
        for code in codes[name]:
            out[place(name, code)] = translated(name, code, codes[name], tables[code])
    out["sitemap.xml"] = sitemap(codes)
    return out


# ------------------------------------------------------------------ the words
def notes():
    return read(WORDS / "en.json")


def read(file):
    def pairs(items):
        seen = set()
        for key, _ in items:
            if key in seen:
                raise SystemExit(f"{file.name}: twice in the file: {key}")
            seen.add(key)
        return dict(items)

    try:
        return json.loads(file.read_text(encoding="utf-8"), object_pairs_hook=pairs)
    except json.JSONDecodeError as error:
        raise SystemExit(f"{file.name}: not valid JSON: {error}")


def write(file, data):
    file.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def marks(words):
    """What a translation has to keep: tags, what's inside <b>, places, keys and symbols, macOS versions."""
    return {
        "tags": sorted(re.findall(r"</?[a-zA-Z][a-zA-Z0-9]*>", words)),
        "words in <b>": sorted(re.findall(r"<b>(.*?)</b>", words)),
        "letter keys": sorted(re.findall(r"<kbd>(?:(?:[⌃⌥⇧⌘]|&nbsp;| )*)([A-Z])</kbd>", words)),
        "{places}": sorted(re.findall(r"\{\w*\}", words)),
        "key symbols": sorted(set(re.findall(r"[⌃⌥⌘⇥⇧↑↓]", words))),
        "macOS versions": sorted(set(re.findall(r"macOS\D{0,3}(\d+)", words))),
    }


def nested(words):
    open_ = []
    for closing, name in re.findall(r"<(/?)([a-zA-Z][a-zA-Z0-9]*)>", words):
        if name in VOID:
            continue
        if not closing:
            open_.append(name)
        elif not open_ or open_.pop() != name:
            return False
    return not open_ and "<" not in re.sub(r"</?[a-zA-Z][a-zA-Z0-9]*>", "", words)


def width(words):
    plain = html.unescape(re.sub(r"<[^>]*>", "", words))
    return sum(0 if unicodedata.category(c) in ("Mn", "Me", "Cf") else 2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in plain)


def judge(code, words):
    """What's wrong with a language's words, and what's only worth a look."""
    need, every = wanted(pages_of(words)), wanted()
    wrong, look = [], []
    listed, spoken = notes(), set(script_texts())
    same = set(words.get("_same", []))
    for english in need:
        said = words.get(english)
        if said is None:
            wrong.append(f"missing: {english}")
            continue
        if not isinstance(said, str) or not said.strip():
            wrong.append(f"empty: {english}")
            continue
        if said == english:
            if english not in MAY_STAY and english not in same:
                wrong.append(f'not translated (if it really is the same, add it to "_same"): {english}')
            continue
        ours, theirs = marks(english), marks(said)
        for what in ours:
            if ours[what] != theirs[what]:
                wrong.append(f"other {what} than the English: {english} → {said}")
        if not nested(said):
            wrong.append(f"a tag is open, crossed or unfinished: {said}")
        if english in spoken and re.search(r"&\w+;", said):
            wrong.append(f"the demo's texts take plain characters, not &…; : {said}")
        if said != said.strip():
            wrong.append(f"a space at the start or end: {english}")
        for name in ("Riffle", "AltTab", "BetterCmdTab", "Contexts", "Witch", "Lunille", "Liquid Glass", "VoiceOver"):
            if re.search(name + "(?! through)", english) and name not in said:
                look.append(f"{name} isn't in: {said}")
        room = listed.get(english, {}).get("max")
        if room and width(said) > room:
            look.append(f"long, {width(said)} letters where about {room} fit: {said}")
    wrong += [f"not on the site any more: {key}" for key in words if key not in every and key != "_same"]
    wrong += [f'in "_same" but translated, or not on the site: {key}' for key in same if words.get(key) != key]
    return wrong, look


def judge_english(need):
    listed, wrong = notes(), []
    wrong += [f'words/en.json lacks (run "words"): {key}' for key in need if key not in listed]
    wrong += [f'words/en.json has, the site doesn\'t (run "words"): {key}' for key in listed if key not in need]
    wrong += [f"words/en.json needs a note for the translator: {key}" for key, entry in listed.items() if not entry.get("note") or entry["note"].startswith("TODO")]
    return wrong


# ------------------------------------------------------------------ checking the pages
def judge_links(site, paths):
    """Broken links inside the site, from the pages as they are on the disk."""
    wrong, ids = [], {}

    def anchors(file):
        if file not in ids:
            ids[file] = set(re.findall(r'\sid="([^"]+)"', file.read_text(encoding="utf-8")))
        return ids[file]

    for path in paths:
        file = site / path
        for link in re.findall(r'\s(?:href|src)="([^"]*)"', re.sub(r"<script>.*?</script>", "", file.read_text(encoding="utf-8"), flags=re.S)):
            if link.startswith(URL):
                rest = link[len(URL):]
                target, anchor = site / (rest if Path(rest).suffix else (rest or "index") + ".html"), ""
            elif re.match(r"[a-z]+:", link):
                continue
            else:
                rest, _, anchor = link.partition("#")
                target = (site / rest.lstrip("/") if rest.startswith("/") else file.parent / rest) if rest else file
            target = Path(os.path.normpath(target))
            if not target.is_file():
                wrong.append(f"{path}: leads nowhere: {link}")
            elif anchor and target.suffix == ".html" and anchor not in anchors(target):
                wrong.append(f"{path}: no such place on the page: {link}")
    return wrong


def judge_hreflang(site, paths):
    """Each page names itself and all its versions, and each of those names it back."""
    wrong, sets = [], {}
    for path in paths:
        page = (site / path).read_text(encoding="utf-8")
        rows = re.findall(r'<link rel="alternate" hreflang="([^"]+)" href="([^"]+)">', page)
        me = re.search(r'<link rel="canonical" href="([^"]+)">', page)[1]
        spoken = re.search(r'<html lang="([^"]+)"', page)[1]
        if len(dict(rows)) != len(rows):
            wrong.append(f"{path}: a language is named twice in hreflang")
        sets[me] = dict(rows)
        if dict(rows).get(spoken) != me:
            wrong.append(f"{path}: hreflang doesn't name the page itself ({spoken}, {me})")
        if dict(rows).get("x-default") != dict(rows).get("en"):
            wrong.append(f"{path}: x-default isn't the English page")
    for me, rows in sets.items():
        for url in set(rows.values()):
            if url not in sets:
                wrong.append(f"{me}: hreflang names {url}, which isn't there")
            elif sets[url] != rows:
                wrong.append(f"{me} and {url} don't name the same versions in hreflang")
    return wrong


def on_disk():
    """The translated pages there are, whatever made them."""
    return [place(name, code) for code in LANGS for name in PAGES if (SITE / place(name, code)).is_file()]


# ------------------------------------------------------------------ commands
def tables():
    return {code: read(WORDS / f"{code}.json") for code in LANGS if (WORDS / f"{code}.json").is_file()}


def report(title, wrong, look=()):
    print(f"{title}: {'fine' if not wrong else f'{len(wrong)} to fix'}{f', {len(look)} to look at' if look else ''}")
    for line in wrong:
        print(f"  ✗ {line}")
    for line in look:
        print(f"  · {line}")
    return len(wrong)


def untranslated(found):
    """Says which guides which languages don't have yet: nothing is wrong with that."""
    for name in own_texts():
        lacking = [code for code, words in found.items() if name not in pages_of(words)]
        if lacking:
            print(f"Not translated yet, so not on the site: {name} ({' '.join(lacking)})")


def check(code=None):
    need = wanted()
    bad = report("English", judge_english(need))
    found = tables()
    if code:
        if code not in found:
            raise SystemExit(f'words/{code}.json isn\'t there: start it with "new {code}"')
        bad += report(code, *judge(code, found[code]))
        untranslated({code: found[code]})
        return bad
    words_fine = not bad
    for each in LANGS:
        if each not in found:
            bad += report(each, [f"no words/{each}.json, so no page"])
            continue
        wrong, look = judge(each, found[each])
        words_fine = words_fine and not wrong
        wrong += [f"no page: website/{place(name, each)} (run build)" for name in pages_of(found[each]) if not (SITE / place(name, each)).is_file()]
        wrong += [f"left over, without words: website/{place(name, each)} (delete it)" for name in PAGES
                  if name not in pages_of(found[each]) and (SITE / place(name, each)).is_file()]
        bad += report(each, wrong, look)
    stale = []
    if words_fine:
        stale = [f"website/{path} isn't what a build makes now (run build)" for path, text in everything(found).items()
                 if not (SITE / path).is_file() or (SITE / path).read_text(encoding="utf-8") != text]
    elif found:
        stale = ["not compared with a fresh build: the words come first"]
    paths = PAGES + on_disk()
    bad += report("Pages", stale + judge_hreflang(SITE, paths) + judge_links(SITE, paths + ["help.html"]))
    untranslated(found)
    return bad


def build():
    need, found = wanted(), tables()
    bad = report("English", judge_english(need))
    for code, words in found.items():
        wrong, look = judge(code, words)
        if wrong or look:
            bad += report(code, wrong, look)
    if bad:
        raise SystemExit("Nothing written.")
    for path, text in everything(found).items():
        (SITE / path).parent.mkdir(exist_ok=True)
        (SITE / path).write_text(text, encoding="utf-8")
    left = [code for code in LANGS if code not in found]
    print(f"Built {len(found)} of {len(LANGS)} languages: {' '.join(found)}" + (f"\nNo words yet: {' '.join(left)}" if left else ""))
    untranslated(found)


def words():
    need = wanted()
    old = notes() if (WORDS / "en.json").is_file() else {}
    for key in old:
        if key not in need:
            print(f"gone: {key}")
    for key in need:
        if key not in old:
            print(f"new:  {key}")
    write(WORDS / "en.json", {key: old.get(key) or {"note": f"TODO {where}"} for key, where in need.items()})
    total = sum(len(re.sub(r"<[^>]*>|&nbsp;", " ", key).split()) for key in need)
    print(f"{len(need)} texts, about {total} words")


def new(code):
    if code not in LANGS:
        raise SystemExit(f"{code} isn't one of the site's languages: {' '.join(LANGS)}")
    file = WORDS / f"{code}.json"
    old = read(file) if file.is_file() else {}
    need = wanted()
    for key, said in old.items():
        if key not in need and key != "_same" and said:
            print(f"dropped, the site no longer has it:\n  {key}\n  {said}")
    fresh = {"_same": [key for key in old.get("_same", []) if key in need]}
    fresh.update({key: old.get(key, "") for key in need})
    write(file, fresh)
    print(f"{file}: {sum(not said for key, said in fresh.items() if key != '_same')} of {len(need)} to translate. The notes are in {WORDS / 'en.json'}")


def pseudo(need, rtl):
    """Every text a third longer, with accents or as made-up Arabic."""
    latin = str.maketrans("aceinouyACEINOUY", "áçéíñöüýÁÇÉÎÑÖÛÝ")
    arabic = str.maketrans("abcdefghijklmnopqrstuvwxyz", "ابثدهفغحيجكلمنوپقرسطعضظشىز")
    spoken = set(script_texts())

    def turn(english):
        parts = re.split(r"(<b>.*?</b>|<[^>]+>|\{\w+\}|&\w+;|Riffle|AltTab|BetterCmdTab|Contexts|Witch|macOS \d+)", english)
        out = "".join(p if i % 2 else (p.lower().translate(arabic) if rtl else p.translate(latin)) for i, p in enumerate(parts))
        plain = re.sub(r"<[^>]*>|&\w+;", "", english)
        extra = max(1, round(len(plain) * 0.35)) if len(plain) > 3 else 0
        filler = ("وكلام " if rtl else "löng ") * (extra // 5 + 1)
        return (out + " " + filler[:extra]).strip() if extra else out

    return {english: turn(english) for english in need}


def preview(code, folder):
    """The site in another folder: its files linked, the built pages on top."""
    need = wanted()
    if code in PSEUDO:
        LANGS[code] = PSEUDO[code]
        said = pseudo(need, code in RTL)
    elif code in LANGS and (WORDS / f"{code}.json").is_file():
        said = read(WORDS / f"{code}.json")
        report(code, *judge(code, said))
    else:
        raise SystemExit(f'words/{code}.json isn\'t there: start it with "new {code}"')
    out = Path(folder).resolve()
    if out == SITE or SITE in out.parents:
        raise SystemExit("Pick a folder outside website/: a preview never goes on the site.")
    out.mkdir(parents=True, exist_ok=True)
    made = everything({code: said})
    for item in SITE.iterdir():
        link = out / item.name
        if item.name in made or item.name in LANGS or link.exists() or link.is_symlink():
            continue
        link.symlink_to(item)
    for path, text in made.items():
        file = out / path
        file.parent.mkdir(exist_ok=True)
        file.write_text(text, encoding="utf-8")
    report("Links", judge_links(out, [p for p in made if p.endswith(".html")]))
    print(f"python3 -m http.server -d '{out}' 8000   then http://localhost:8000/{place('index.html', code)}")


def main(args):
    command, rest = (args[0] if args else ""), args[1:]
    if command == "check" and len(rest) < 2:
        sys.exit(1 if check(*rest) else 0)
    elif command == "build" and not rest:
        build()
    elif command == "words" and not rest:
        words()
    elif command == "new" and len(rest) == 1:
        new(rest[0])
    elif command == "preview" and len(rest) == 2:
        preview(*rest)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
