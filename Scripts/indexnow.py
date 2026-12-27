#!/usr/bin/env python3
"""Tells IndexNow (Bing, Yandex, Seznam, Naver and the other engines that share it) which appriffle.com pages are new or
changed. No account: the key is the 32-character file at the site's root (website/<key>.txt, whose text is the key).

  python3 -I Scripts/indexnow.py --dry-run     what would be sent
  python3 -I Scripts/indexnow.py               every address in sitemap.xml, after a deploy
"""
import json
import pathlib
import re
import sys
import urllib.request

SITE = pathlib.Path(__file__).resolve().parent.parent / "website"
AGENT = {"User-Agent": "riffle-indexnow/1.0"}

key = [p.stem for p in SITE.glob("*.txt") if re.fullmatch(r"[0-9a-f]{32}", p.stem) and p.read_text().strip() == p.stem]
if len(key) != 1:
    sys.exit(f"Expected one IndexNow key file in website/, found {len(key)}")
urls = re.findall(r"<loc>([^<]+)</loc>", (SITE / "sitemap.xml").read_text())
print(f"{len(urls)} addresses")
if "--dry-run" in sys.argv:
    sys.exit("\n".join(urls))
where = f"https://appriffle.com/{key[0]}.txt"
with urllib.request.urlopen(urllib.request.Request(where, headers=AGENT)) as r:
    if r.read().decode().strip() != key[0]:
        sys.exit("The site doesn't serve the key yet; deploy first")
body = json.dumps({"host": "appriffle.com", "key": key[0], "keyLocation": where, "urlList": urls}).encode()
request = urllib.request.Request("https://api.indexnow.org/indexnow", body, {**AGENT, "Content-Type": "application/json; charset=utf-8"})
with urllib.request.urlopen(request) as r:
    print("answered", r.status)
