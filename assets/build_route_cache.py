#!/usr/bin/env python3
"""Precompute road routes between bus stops and bundle them with the app.

Reads the bundled terminal coordinates and the bundled schedule snapshot,
collects every terminal-to-terminal leg that the app can draw, asks OSRM for
the driving polyline, and writes assets/data/route_cache.json.

Legs are stored once, keyed "lat,lng;lat,lng" with coordinates rounded to 3
decimals (the same key the Dart side builds). The app reverses a leg when it
needs the opposite direction.

Usage:  python assets/build_route_cache.py [--limit N]
"""
import argparse
import json
import os
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
LOCATIONS = os.path.join(ROOT, "assets", "data", "bus_locations.json")
SCHEDULES = os.path.join(ROOT, "assets", "data", "bus_schedules.json")
OUT = os.path.join(ROOT, "assets", "data", "route_cache.json")

OSRM = "https://router.project-osrm.org/route/v1/driving"


def key(lat1, lon1, lat2, lon2):
    return f"{lat1:.3f},{lon1:.3f};{lat2:.3f},{lon2:.3f}"


def load_locations():
    with open(LOCATIONS, encoding="utf-8") as f:
        data = json.load(f)
    lookup = {}
    for loc in data:
        for name in [loc.get("name", "")] + list(loc.get("aliases") or []):
            n = normalize(name)
            if n and n not in lookup:
                lookup[n] = (loc["lat"], loc["lon"])
    return lookup


def normalize(value):
    import re
    import unicodedata

    s = unicodedata.normalize("NFKD", (value or "").lower())
    s = "".join(c for c in s if not unicodedata.combining(c))
    return re.sub(r"[^a-z0-9]+", " ", s).strip()


def collect_pairs(lookup):
    """Every ordered pair of stops that appear together in a route."""
    with open(SCHEDULES, encoding="utf-8") as f:
        routes = json.load(f)
    pairs = set()
    for r in routes:
        stops = [s.get("location") for s in (r.get("stops_data") or [])]
        if not stops:
            stops = [r.get("origin"), r.get("destination")]
        coords = [lookup[normalize(s)] for s in stops if normalize(s) in lookup]
        for i in range(len(coords) - 1):
            pairs.add((coords[i], coords[i + 1]))
    return pairs


def fetch(origin, dest, retries=3):
    url = (f"{OSRM}/{origin[1]},{origin[0]};{dest[1]},{dest[0]}"
           "?overview=full&geometries=geojson")
    for attempt in range(retries):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "buckme-route-cache/1.0"})
            with urllib.request.urlopen(req, timeout=25) as res:
                data = json.load(res)
            routes = data.get("routes") or []
            if not routes:
                return []
            coords = routes[0]["geometry"]["coordinates"]
            return [[round(c[1], 6), round(c[0], 6)] for c in coords]
        except Exception as exc:  # noqa: BLE001 - network errors are expected
            if attempt == retries - 1:
                print("  failed:", origin, "->", dest, exc)
                return []
            time.sleep(2 * (attempt + 1))
    return []


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--limit", type=int, default=0, help="only the first N legs")
    args = parser.parse_args()

    lookup = load_locations()
    pairs = sorted(collect_pairs(lookup))
    if args.limit:
        pairs = pairs[: args.limit]
    print(f"{len(pairs)} legs to fetch")

    cache = {}
    if os.path.exists(OUT):
        with open(OUT, encoding="utf-8") as f:
            cache = json.load(f)

    for i, (origin, dest) in enumerate(pairs, 1):
        k = key(origin[0], origin[1], dest[0], dest[1])
        rk = key(dest[0], dest[1], origin[0], origin[1])
        if k in cache or rk in cache:
            continue
        path = fetch(origin, dest)
        if len(path) > 1:
            cache[k] = path
        if i % 20 == 0:
            print(f"  {i}/{len(pairs)} done, {len(cache)} legs cached")
            with open(OUT, "w", encoding="utf-8") as f:
                json.dump(cache, f, separators=(",", ":"))
        time.sleep(0.4)  # be polite to the public OSRM server

    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(cache, f, separators=(",", ":"))
    size = os.path.getsize(OUT)
    print(f"wrote {OUT}: {len(cache)} legs, {size / 1024:.0f} KB")


if __name__ == "__main__":
    main()
