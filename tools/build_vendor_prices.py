#!/usr/bin/env python3
"""Build VendorPriceData.lua: what a vendor charges for each profession
material that vendors sell on Forever, from ForeverChanges.

Craft Profit prices a recipe's materials at the auction house, except the
ones a vendor sells (thread, vials, flux, dyes): nobody buys those at
auction. The client can only tell what a vendor charges while you stand at
one, so the list comes from here.

Forever sources only (Jonatan, 06.11.2026). The items looked up are the
keys of UlRemedy.ReagentProfessions in ReagentData.lua (built from the
Forever client's own tables). Source pages:

    https://foreverchanges.pro/item/<itemID>

one per item, allowed by the site's robots.txt (only /api/, /search and
/spell/ are disallowed). Fetched with a 0.7 s pause between pages, about
seven minutes for the whole list. Pass --cache DIR to read pages saved
there instead of fetching (and to save fetched pages there).

Usage:
    python3 tools/build_vendor_prices.py -o VendorPriceData.lua
    python3 tools/build_vendor_prices.py --cache /tmp/fc-items -o VendorPriceData.lua

Page structure read (as of 2026-12-16): <section class="it-from"> holds
one <div class="it-from-group"> per kind of source, each with an <h3>.
The group "Sold by a vendor" has one <li> per vendor:
<b>name</b><span>zone (x, y)</span><em>price</em>, the price written as
"1g 20s 50c" with the zero parts left out. The item's name is the page's
<h1>. The page build is read from "Build x.y.z.nnnnn".

What the pages do not say: whether a vendor has the item in limited
supply. The addon learns that at the vendor and prices those items at
auction instead (see CraftProfit.lua).

The pages also list the odd vendor that has one Black Lotus or a few
herbs on the shelf. An item counts as a vendor material only when at
least --min-vendors vendors sell it (default 15). Seen 2026-12-16: real
supplies start at 18 vendors (poison reagents) and run into the hundreds
(thread, vials), while herbs, leather, enchanting dust and potions sit at
1 to 14. What is left out is listed on stderr.

When vendors disagree on the price, the price most of them charge is
used, and the item is listed on stderr.
"""

import argparse
import collections
import datetime
import html
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

URL = "https://foreverchanges.pro/item/{item}"
USER_AGENT = "UlRemedyForever build_vendor_prices (addon data build, 0.7 s pause)"
PAUSE = 0.7

ITEM_KEY_RE = re.compile(r"^\s*\[(\d+)\]\s*=")
SECTION_RE = re.compile(r'<section class="it-from".*?</section>', re.S)
GROUP_SPLIT_RE = re.compile(r'<div class="it-from-group">')
H3_RE = re.compile(r"<h3[^>]*>(.*?)</h3>", re.S)
LI_RE = re.compile(r"<li>(.*?)</li>", re.S)
EM_RE = re.compile(r"<em[^>]*>(.*?)</em>", re.S)
H1_RE = re.compile(r"<h1[^>]*>(.*?)</h1>", re.S)
BUILD_RE = re.compile(r"Build\s*(?:<!-- -->)?\s*(\d+\.\d+\.\d+\.\d+)")
MONEY_RE = re.compile(r"^\s*(?:(\d+)\s*g)?\s*(?:(\d+)\s*s)?\s*(?:(\d+)\s*c)?\s*$")


def reagent_items(path):
    """The item IDs in UlRemedy.ReagentProfessions, in file order."""
    items = []
    inside = False
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("UlRemedy.ReagentProfessions ="):
            inside = True
        elif inside and line.startswith("}"):
            break
        elif inside:
            m = ITEM_KEY_RE.match(line)
            if m:
                items.append(int(m.group(1)))
    return items


def fetch(item, cache):
    """The item's page, or None when the site has no page for it."""
    path = cache / f"item-{item}.html" if cache else None
    if path and path.exists():
        return path.read_text(encoding="utf-8")
    req = urllib.request.Request(URL.format(item=item), headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            page = resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as err:
        time.sleep(PAUSE)
        if err.code == 404:
            page = ""
        else:
            raise
    else:
        time.sleep(PAUSE)
    if path:
        path.write_text(page, encoding="utf-8")
    return page


def clean(text):
    text = text.replace("<!-- -->", "")
    text = re.sub(r"<[^>]+>", "", text)
    return html.unescape(text).strip()


def copper(text):
    """'1g 20s 50c' -> 12050, or None when the text is not a coin price."""
    m = MONEY_RE.match(text)
    if not m or not any(m.groups()):
        return None
    g, s, c = (int(v) if v else 0 for v in m.groups())
    return g * 10000 + s * 100 + c


def parse(page):
    """(name, build, list of vendor prices in copper) for one item page."""
    name = None
    m = H1_RE.search(page)
    if m:
        name = clean(m.group(1))
    m = BUILD_RE.search(page)
    build = m.group(1) if m else None
    prices = []
    m = SECTION_RE.search(page)
    if m:
        for group in GROUP_SPLIT_RE.split(m.group(0))[1:]:
            h3 = H3_RE.search(group)
            if not h3 or clean(h3.group(1)) != "Sold by a vendor":
                continue
            for li in LI_RE.findall(group):
                em = EM_RE.search(li)
                price = copper(clean(em.group(1))) if em else None
                if price:
                    prices.append(price)
    return name, build, prices


def emit(rows, build, fetched, out, min_vendors):
    lines = [
        "-- Generated by tools/build_vendor_prices.py, do not edit by hand.",
        f"-- Source: ForeverChanges item pages (foreverchanges.pro/item/<id>), build {build or 'unknown'}, fetched {fetched}",
        "-- itemID -> what a vendor charges for one, in copper. Only items that are",
        "-- a material in a profession recipe (the keys of UlRemedy.ReagentProfessions),",
        f"-- and only when at least {min_vendors} vendors sell it: fewer is a shelf with a few in",
        "-- limited supply, not a supply vendor.",
        "-- The comment is the item and how many vendors the source lists.",
        "",
        f'UlRemedy.VendorPriceSource = "ForeverChanges, build {build or "unknown"}, {fetched}"',
        "",
        "UlRemedy.VendorPrices = {",
    ]
    for item, name, price, vendors in rows:
        lines.append(f"    [{item}] = {price}, -- {name or '?'} ({vendors})")
    lines.append("}")
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--reagents", type=Path, default=Path("ReagentData.lua"),
                    help="the file whose reagent items are looked up")
    ap.add_argument("--cache", type=Path, help="directory of saved item-<id>.html pages")
    ap.add_argument("--min-vendors", type=int, default=15,
                    help="how many vendors must sell an item for it to count (default 15)")
    ap.add_argument("-o", "--output", type=Path, required=True)
    args = ap.parse_args()

    items = reagent_items(args.reagents)
    if not items:
        sys.exit(f"no reagent items found in {args.reagents}")
    if args.cache:
        args.cache.mkdir(parents=True, exist_ok=True)

    rows, builds, missing, few = [], collections.Counter(), [], []
    for n, item in enumerate(items, 1):
        page = fetch(item, args.cache)
        if not page:
            missing.append(item)
            continue
        name, build, prices = parse(page)
        if build:
            builds[build] += 1
        if prices:
            counts = collections.Counter(prices)
            price = counts.most_common(1)[0][0]
            if len(counts) > 1:
                print(f"item {item} ({name}): vendors disagree, {dict(counts)}, using {price}", file=sys.stderr)
            if len(prices) >= args.min_vendors:
                rows.append((item, name, price, len(prices)))
            else:
                few.append(f"{name} ({len(prices)})")
        if n % 50 == 0:
            print(f"{n}/{len(items)} pages, {len(rows)} vendor items", file=sys.stderr)

    if not rows:
        sys.exit("no vendor prices found: has the page structure changed?")
    build = builds.most_common(1)[0][0] if builds else None
    emit(rows, build, datetime.date.today().isoformat(), args.output, args.min_vendors)
    if few:
        print(f"left out, fewer than {args.min_vendors} vendors: {', '.join(few)}", file=sys.stderr)
    print(f"{len(rows)} vendor items of {len(items)} reagents written to {args.output}", file=sys.stderr)
    if missing:
        print(f"no page for {len(missing)} items: {missing}", file=sys.stderr)


if __name__ == "__main__":
    main()
