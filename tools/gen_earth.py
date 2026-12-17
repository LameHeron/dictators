#!/usr/bin/env python3
"""Builds the Earth maps (maps/earth/*.yaml) from open geodata.

Sources (downloaded once into tools/.cache/earth, see SOURCES):
  * relief and sea depth: ETOPO1 (NOAA NCEI, public domain), read through the
    NOAA CoastWatch ERDDAP server at 4 arc-minutes;
  * coastlines, lakes, rivers: Natural Earth 1:10m (public domain);
  * climate: University of Delaware air temperature and precipitation v5.01,
    monthly normals 1981-2010 at 0.5 degrees ("UDel_AirT_Precip data provided
    by the NOAA PSL, Boulder, Colorado, USA, from their website at
    https://psl.noaa.gov").

Curated real-world facts (straits, natural wonders, volcanoes, wetlands,
deposits, historical start positions) live in tools/earth/earth.yaml.

Pipeline per map size:
  1. every raster pixel is assigned to the hex that covers it (odd-r pointy
     hexes, equirectangular, rows from 90N to 90S, columns from lon0 east);
  2. land share, relief (elevation percentiles), sea depth and monthly
     climate are aggregated per hex;
  3. land/water, straits and isthmuses, islands that must survive, lakes;
  4. Koppen climate class + humidity -> base terrain, smooth noise picks
     forests inside a climate, relief -> hills / mountains / snow peaks;
  5. wetlands, oases, canyons, volcanoes, natural wonders, rivers and deltas;
  6. real deposits and crops by region, common ones spread by fixed chance;
  7. historical start positions, base climate per cell; written as YAML.

Usage: tools/gen_earth [--sizes medium,large,very_large,huge] [--preview]
The output is deterministic: the same data gives byte-identical maps.
"""
from __future__ import annotations

import argparse
import heapq
import json
import math
import sys
import urllib.request
from collections import defaultdict
from pathlib import Path

import numpy as np
import yaml
from PIL import Image, ImageDraw
from scipy import ndimage
from scipy.io import netcdf_file
from scipy.spatial import cKDTree

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / "tools" / ".cache" / "earth"
CONFIG = ROOT / "tools" / "earth" / "earth.yaml"
OUT_DIR = ROOT / "maps" / "earth"
OBJECTS = ROOT / "assets" / "objects"

NE = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/"
SOURCES = {
    "etopo_4m.nc": "https://coastwatch.pfeg.noaa.gov/erddap/griddap/etopo180.nc"
                   "?altitude%5B(-90.0):4:(90.0)%5D%5B(-180.0):4:(180.0)%5D",
    "ne_10m_land.geojson": NE + "ne_10m_land.geojson",
    "ne_10m_lakes.geojson": NE + "ne_10m_lakes.geojson",
    "ne_10m_rivers_lake_centerlines.geojson": NE + "ne_10m_rivers_lake_centerlines.geojson",
    "udel_air.nc": "https://downloads.psl.noaa.gov/Datasets/udel.airt.precip/air.mon.v501.ltm.1981-2010.nc",
    "udel_precip.nc": "https://downloads.psl.noaa.gov/Datasets/udel.airt.precip/precip.mon.v501.ltm.1981-2010.nc",
}

SQRT3 = math.sqrt(3.0)
EARTH_KM = 6371.0
WATER = ("ocean", "shallow_sea", "deep_ocean", "lake")
SEA = ("ocean", "shallow_sea", "deep_ocean")
BAD_START = ("mountains", "snow_mountains", "volcano", "arctic", "canyon", "swamp")
LAND_RES = 0.05          # degrees per pixel of the rasterized coastlines
PREFERRED = {            # same symbols as libs/gdcore/map/map_io.gd
    "ocean": "~", "grassland": "g", "plains": "p", "desert": "d", "tundra": "t",
    "arctic": "a", "forest": "f", "jungle": "j", "swamp": "s", "hills": "h", "mountains": "m",
    "shallow_sea": ",", "deep_ocean": "=", "lake": "l", "oasis": "o", "steppe": "e", "taiga": "T",
    "palm_grove": "P", "canyon": "c", "volcano": "v", "snow_mountains": "M",
}
PREVIEW = {
    "ocean": (40, 70, 150), "shallow_sea": (70, 120, 190), "deep_ocean": (20, 40, 110), "lake": (80, 150, 220),
    "grassland": (90, 170, 60), "plains": (180, 170, 80), "desert": (230, 210, 140), "tundra": (150, 160, 140),
    "arctic": (240, 245, 250), "forest": (30, 110, 40), "jungle": (10, 90, 30), "swamp": (70, 110, 90),
    "hills": (150, 120, 70), "mountains": (110, 90, 70), "snow_mountains": (220, 220, 230), "steppe": (190, 190, 110),
    "taiga": (40, 90, 70), "palm_grove": (120, 190, 90), "canyon": (190, 100, 60), "volcano": (160, 40, 30),
    "oasis": (60, 200, 120),
}


# ---------------------------------------------------------------- data

def fetch(name: str) -> Path:
    path = CACHE / name
    if path.exists() and path.stat().st_size > 0:
        return path
    CACHE.mkdir(parents=True, exist_ok=True)
    print(f"  downloading {name} ...", flush=True)
    tmp = path.with_suffix(path.suffix + ".part")
    req = urllib.request.Request(SOURCES[name], headers={"User-Agent": "gen_earth/1.0"})
    with urllib.request.urlopen(req, timeout=600) as r, open(tmp, "wb") as f:
        while chunk := r.read(1 << 20):
            f.write(chunk)
    tmp.rename(path)
    return path


class Raster:
    """A global lat/lon grid: values[row, col], row 0 at lat_top, rows going south."""

    def __init__(self, values: np.ndarray, lat_top: float, lon_left: float, step: float):
        self.values = values
        self.lat_top = lat_top      # latitude of the center of row 0
        self.lon_left = lon_left    # longitude of the center of column 0
        self.step = step

    def centers(self, rows: slice) -> tuple[np.ndarray, np.ndarray]:
        r = np.arange(self.values.shape[0])[rows]
        lat = self.lat_top - r * self.step
        lon = self.lon_left + np.arange(self.values.shape[1]) * self.step
        return lat, lon


def load_etopo() -> Raster:
    nc = netcdf_file(fetch("etopo_4m.nc"), "r", mmap=False)
    alt = np.array(nc.variables["altitude"][:], dtype=np.float32)
    lat = np.array(nc.variables["latitude"][:])
    nc.close()
    if lat[0] < lat[-1]:
        alt = alt[::-1]
    alt = alt[:, :-1]                       # drop the duplicate 180 column
    return Raster(alt, 90.0, -180.0, 1.0 / 15.0)


def load_udel(name: str, var: str) -> Raster:
    nc = netcdf_file(fetch(name), "r", mmap=False)
    a = np.array(nc.variables[var][:], dtype=np.float32)
    nc.close()
    a[a < -1e30] = np.nan
    return Raster(a.transpose(1, 2, 0), 89.75, 0.25, 0.5)   # rows, cols, months


def _rings(geom: dict):
    if geom["type"] == "Polygon":
        yield geom["coordinates"]
    elif geom["type"] == "MultiPolygon":
        yield from geom["coordinates"]


def rasterize(names: list[str], scalerank_max: float = 99) -> Raster:
    w, h = int(360 / LAND_RES), int(180 / LAND_RES)
    img = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(img)

    def pts(ring: list) -> list[tuple[float, float]]:
        return [((lon + 180.0) / LAND_RES, (90.0 - lat) / LAND_RES) for lon, lat in ring]

    for name in names:
        data = json.loads(fetch(name).read_text())
        for feat in data["features"]:
            if float(feat["properties"].get("scalerank") or 0) > scalerank_max:
                continue
            for poly in _rings(feat["geometry"]):
                draw.polygon(pts(poly[0]), fill=1)
                for hole in poly[1:]:
                    draw.polygon(pts(hole), fill=0)
    return Raster(np.array(img, dtype=np.uint8), 90.0 - LAND_RES / 2, -180.0 + LAND_RES / 2, LAND_RES)


def load_rivers(scalerank_max: float) -> list[list[tuple[float, float]]]:
    data = json.loads(fetch("ne_10m_rivers_lake_centerlines.geojson").read_text())
    out = []
    for feat in data["features"]:
        p = feat["properties"]
        if float(p.get("scalerank") or 99) > scalerank_max:
            continue
        g = feat["geometry"]
        lines = g["coordinates"] if g["type"] == "MultiLineString" else [g["coordinates"]]
        for line in lines:
            out.append([(lat, lon) for lon, lat in line])
    return out


# ---------------------------------------------------------------- hex grid

class Grid:
    """Odd-r pointy hex grid over the globe, wrapping east-west."""

    def __init__(self, width: int, height: int, lon0: float):
        self.w, self.h, self.lon0 = width, height, lon0
        self.n = width * height

    def latlon(self, x: int, y: int) -> tuple[float, float]:
        lon = self.lon0 + (x + 0.5 * (y & 1) + 0.5) * 360.0 / self.w
        lat = 90.0 - 180.0 * y / (self.h - 1)
        return lat, (lon + 180.0) % 360.0 - 180.0

    def cells_of(self, lat: np.ndarray, lon: np.ndarray) -> np.ndarray:
        """Cell index of every point (vectorized hex rounding)."""
        px = ((lon - self.lon0) % 360.0) / 360.0 * self.w * SQRT3 - SQRT3 * 0.5
        py = (90.0 - lat) / 180.0 * (self.h - 1) * 1.5
        q = SQRT3 / 3.0 * px - py / 3.0
        r = 2.0 / 3.0 * py
        s = -q - r
        rq, rr, rs = np.round(q), np.round(r), np.round(s)
        dq, dr, ds = np.abs(rq - q), np.abs(rr - r), np.abs(rs - s)
        fix_q = (dq > dr) & (dq > ds)
        fix_r = ~fix_q & (dr > ds)
        rq = np.where(fix_q, -rr - rs, rq)
        rr = np.where(fix_r, -rq - rs, rr)
        row = np.clip(rr.astype(np.int64), 0, self.h - 1)
        col = (rq.astype(np.int64) + ((rr.astype(np.int64) - (rr.astype(np.int64) & 1)) >> 1)) % self.w
        return row * self.w + col

    def cell(self, lat: float, lon: float) -> int:
        return int(self.cells_of(np.array([lat]), np.array([lon]))[0])

    def xy(self, i: int) -> tuple[int, int]:
        return i % self.w, i // self.w

    def neighbors(self, i: int) -> list[int]:
        x, y = self.xy(i)
        q, r = x - ((y - (y & 1)) >> 1), y
        out = []
        for dq, dr in ((1, 0), (0, 1), (-1, 1), (-1, 0), (0, -1), (1, -1)):
            ny = r + dr
            if 0 <= ny < self.h:
                nx = (q + dq + ((ny - (ny & 1)) >> 1)) % self.w
                out.append(ny * self.w + nx)
        return out

    def distance(self, a: int, b: int) -> int:
        ax, ay = self.xy(a)
        bx, by = self.xy(b)
        best = 1 << 30
        for shift in (-self.w, 0, self.w):
            aq, ar = ax - ((ay - (ay & 1)) >> 1), ay
            bq, br = bx + shift - ((by - (by & 1)) >> 1), by
            dq, dr = aq - bq, ar - br
            best = min(best, (abs(dq) + abs(dq + dr) + abs(dr)) // 2)
        return best

    def line(self, a: int, b: int) -> list[int]:
        """Cells from a to b, each next to the previous one (greedy walk)."""
        out = [a]
        cur = a
        while cur != b and len(out) < 4 * (self.w + self.h):
            cur = min(self.neighbors(cur), key=lambda n: (self.distance(n, b), n))
            out.append(cur)
        return out

    def ring(self, i: int, radius: int) -> list[int]:
        """Cells within radius, by breadth-first search."""
        seen = {i}
        frontier = [i]
        for _ in range(radius):
            nxt = []
            for c in frontier:
                for n in self.neighbors(c):
                    if n not in seen:
                        seen.add(n)
                        nxt.append(n)
            frontier = nxt
        return sorted(seen)


def km_between(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * EARTH_KM * math.asin(min(1.0, math.sqrt(a)))


def hash01(*parts) -> float:
    """Deterministic pseudo-random number in [0, 1) from any values."""
    h = 2166136261
    for ch in repr(parts).encode():
        h = ((h ^ ch) * 16777619) & 0xFFFFFFFF
    h ^= h >> 15
    h = (h * 2246822519) & 0xFFFFFFFF
    h ^= h >> 13
    return h / 4294967296.0


def value_noise(lat: float, lon: float, freq: float, seed: int) -> float:
    """Smooth noise on the sphere (0..1), the same for every map size."""
    la, lo = math.radians(lat), math.radians(lon)
    p = (math.cos(la) * math.cos(lo) * freq, math.cos(la) * math.sin(lo) * freq, math.sin(la) * freq)
    i0 = [math.floor(v) for v in p]
    f = [v - math.floor(v) for v in p]
    f = [t * t * (3 - 2 * t) for t in f]
    total = 0.0
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                wgt = (f[0] if dx else 1 - f[0]) * (f[1] if dy else 1 - f[1]) * (f[2] if dz else 1 - f[2])
                total += wgt * hash01(seed, i0[0] + dx, i0[1] + dy, i0[2] + dz)
    return total


def noise2(lat: float, lon: float, seed: int) -> float:
    return 0.65 * value_noise(lat, lon, 9.0, seed) + 0.35 * value_noise(lat, lon, 23.0, seed + 1)


# ---------------------------------------------------------------- aggregation

def assign(grid: Grid, r: Raster, chunk: int = 400):
    """Yields (row slice, cell index per pixel) for a raster, in row chunks."""
    rows = r.values.shape[0]
    for r0 in range(0, rows, chunk):
        sl = slice(r0, min(rows, r0 + chunk))
        lat, lon = r.centers(sl)
        la = np.repeat(lat[:, None], lon.size, axis=1)
        lo = np.repeat(lon[None, :], lat.size, axis=0)
        yield sl, grid.cells_of(la, lo)


def land_share(grid: Grid, land: Raster) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Share of land pixels per cell, plus each pixel's cell (for islands)."""
    total = np.zeros(grid.n)
    count = np.zeros(grid.n)
    cells = np.zeros(land.values.shape, dtype=np.int32)
    for sl, c in assign(grid, land):
        cells[sl] = c
        weight = np.cos(np.radians(land.centers(sl)[0]))[:, None] * np.ones_like(c, dtype=float)
        total += np.bincount(c.ravel(), weights=weight.ravel(), minlength=grid.n)
        count += np.bincount(c.ravel(), weights=(weight * land.values[sl]).ravel(), minlength=grid.n)
    return count / np.maximum(total, 1e-9), cells, total


def relief_stats(grid: Grid, etopo: Raster) -> dict[str, np.ndarray]:
    """Per cell: land elevation mean / p10 / p50 / p90, water depth median, land pixel share."""
    cells_all = []
    vals_all = []
    for sl, c in assign(grid, etopo):
        cells_all.append(c.ravel())
        vals_all.append(etopo.values[sl].ravel())
    cells = np.concatenate(cells_all)
    vals = np.concatenate(vals_all)
    out = {}
    land = vals > 0
    for key, mask in (("land", land), ("water", ~land)):
        c, v = cells[mask], vals[mask]
        order = np.lexsort((v, c))
        c, v = c[order], v[order]
        cnt = np.bincount(c, minlength=grid.n)
        start = np.concatenate(([0], np.cumsum(cnt)[:-1]))
        has = cnt > 0

        def pct(p: float) -> np.ndarray:
            idx = start + np.floor(p * np.maximum(cnt - 1, 0)).astype(np.int64)
            res = np.full(grid.n, np.nan)
            res[has] = v[np.minimum(idx[has], v.size - 1)]
            return res

        if key == "land":
            out["mean"] = np.where(has, np.bincount(c, weights=v, minlength=grid.n) / np.maximum(cnt, 1), np.nan)
            out["p10"], out["p50"], out["p90"], out["p98"] = pct(0.1), pct(0.5), pct(0.9), pct(0.98)
            out["land_px"] = cnt
        else:
            out["depth"] = pct(0.5)
            out["water_px"] = cnt
    return out


def climate_stats(grid: Grid, air: Raster, pre: Raster) -> tuple[np.ndarray, np.ndarray]:
    """Monthly temperature (deg C) and precipitation (mm) per cell; NaN where no land data."""
    t_sum = np.zeros((grid.n, 12))
    p_sum = np.zeros((grid.n, 12))
    cnt = np.zeros(grid.n)
    for sl, c in assign(grid, air):
        t = air.values[sl].reshape(-1, 12)
        p = pre.values[sl].reshape(-1, 12) * 10.0     # cm -> mm
        ok = ~np.isnan(t).any(axis=1) & ~np.isnan(p).any(axis=1)
        cc = c.ravel()[ok]
        cnt += np.bincount(cc, minlength=grid.n)
        for m in range(12):
            t_sum[:, m] += np.bincount(cc, weights=t[ok, m], minlength=grid.n)
            p_sum[:, m] += np.bincount(cc, weights=p[ok, m], minlength=grid.n)
    with np.errstate(invalid="ignore", divide="ignore"):
        t = t_sum / cnt[:, None]
        p = p_sum / cnt[:, None]
    t[cnt == 0] = np.nan
    p[cnt == 0] = np.nan
    return t, p


def fill_nearest(grid: Grid, values: np.ndarray, want: np.ndarray) -> np.ndarray:
    """Copies the nearest known value (by great-circle distance) into wanted cells without one."""
    known = ~np.isnan(values.reshape(grid.n, -1)).any(axis=1)
    xyz = np.zeros((grid.n, 3))
    for i in range(grid.n):
        lat, lon = grid.latlon(*grid.xy(i))
        la, lo = math.radians(lat), math.radians(lon)
        xyz[i] = (math.cos(la) * math.cos(lo), math.cos(la) * math.sin(lo), math.sin(la))
    out = values.copy()
    missing = np.where(want & ~known)[0]
    if missing.size and known.any():
        tree = cKDTree(xyz[known])
        _, idx = tree.query(xyz[missing])
        out[missing] = values[np.where(known)[0][idx]]
    return out


# ---------------------------------------------------------------- climate

def koppen(t: np.ndarray, p: np.ndarray, lat: float) -> str:
    """Koppen-Geiger class (Peel et al. 2007) from 12 monthly means."""
    mat, map_ = float(t.mean()), float(p.sum())
    tw, tc = float(t.max()), float(t.min())
    summer = slice(3, 9) if lat >= 0 else None
    if summer is not None:
        ps, pw = p[3:9], np.concatenate([p[:3], p[9:]])
    else:
        ps, pw = np.concatenate([p[:3], p[9:]]), p[3:9]
    if tw < 10:
        return "EF" if tw < 0 else "ET"
    frac = ps.sum() / max(map_, 1e-6)
    pth = 20 * mat + (280 if frac >= 0.7 else 0 if frac < 0.3 else 140)
    if map_ < pth:
        return ("BW" if map_ < pth / 2 else "BS") + ("h" if mat >= 18 else "k")
    if tc >= 18:
        pdry = float(p.min())
        if pdry >= 60:
            return "Af"
        return "Am" if pdry >= 100 - map_ / 25 else "Aw"
    if float(ps.min()) < 40 and float(ps.min()) < float(pw.max()) / 3:
        second = "s"
    elif float(pw.min()) < float(ps.max()) / 10:
        second = "w"
    else:
        second = "f"
    warm_months = int((t >= 10).sum())
    third = "a" if tw >= 22 else "b" if warm_months >= 4 else "d" if tc < -38 else "c"
    return ("C" if tc > 0 else "D") + second + third


def humidity_of(mat: float, map_: float) -> float:
    """Humidity 0..100 from the aridity ratio precipitation / Koppen dryness threshold."""
    ratio = map_ / max(20.0 * max(mat, 0.0) + 140.0, 60.0)
    return float(np.clip(100.0 * (1.0 - math.exp(-0.6 * ratio)), 0, 100))


def sea_temp(lat: float) -> float:
    return max(-2.0, 28.0 - 0.0072 * lat * lat - 0.0000018 * lat ** 4)


def base_terrain(k: str, mat: float, hum: float, prec: float, lat: float, lon: float) -> str:
    n = noise2(lat, lon, 11)
    if k == "EF":
        return "arctic"
    if k == "ET":
        return "tundra"
    if k.startswith("BW"):
        return "desert" if mat >= 3 else "steppe"
    if k.startswith("BS"):
        return "steppe" if mat < 18 or hum < 32 else "plains"
    if k in ("Af", "Am"):
        if mat < 20:
            return "forest"
        return "jungle" if n < (0.92 if k == "Af" else 0.78) else "grassland"
    if k.startswith("A"):          # savanna
        if prec >= 1400 and n < 0.35:
            return "jungle"
        return "grassland" if hum >= 58 else "plains"
    open_land = "grassland" if hum >= 55 else "plains" if hum >= 36 else "steppe"
    if k[0] == "D" and k[2] in "cd":
        if n < 0.85:
            return "taiga"
        return "tundra" if mat < -8 else "forest"
    if k[0] == "D":
        if n < float(np.clip((hum - 45) / 45, 0, 0.6)):
            return "taiga" if mat < -1 else "forest"
        return open_land
    if k[1] == "s":                # mediterranean
        return "forest" if n < 0.15 else ("plains" if hum < 62 else "grassland")
    if n < float(np.clip((hum - 52) / 40, 0, 0.55)):
        return "jungle" if mat >= 20 and hum >= 75 else "forest"
    return open_land


# ---------------------------------------------------------------- the map

class EarthMap:
    def __init__(self, size_id: str, cfg: dict, sources: dict):
        s = cfg["sizes"][size_id]
        self.size_id = size_id
        self.cfg = cfg
        self.size = s
        self.g = Grid(int(s["width"]), int(s["height"]), float(cfg["lon0"]))
        self.src = sources
        self.terrain = [""] * self.g.n
        self.resources: dict[int, str] = {}
        self.wonders: dict[int, str] = {}
        self.volcanoes: dict[int, dict] = {}
        self.down: dict[int, int] = {}       # river cell -> downstream cell (itself at an inland end)
        self.deltas: set[int] = set()
        self.starts: list[dict] = []
        self.notes: list[str] = []
        self.terrain_defs = {p.parent.name: yaml.safe_load(p.read_text())
                             for p in (OBJECTS / "terrain").glob("*/info.yaml")}
        self.resource_defs = {p.parent.name: yaml.safe_load(p.read_text())
                              for p in (OBJECTS / "resources").glob("*/info.yaml")}
        self.wonder_defs = {p.parent.name: yaml.safe_load(p.read_text())
                            for p in (OBJECTS / "natural_wonders").glob("*/info.yaml")}

    # -- helpers
    def ll(self, i: int) -> tuple[float, float]:
        return self.g.latlon(*self.g.xy(i))

    def is_land(self, i: int) -> bool:
        return self.terrain[i] not in WATER

    def near(self, lat: float, lon: float, ok, radius: int = 3) -> int:
        """Nearest cell to a point (in km) among cells within radius that pass ok, or -1."""
        c = self.g.cell(lat, lon)
        best, best_d = -1, 1e18
        for i in self.g.ring(c, radius):
            if ok(i):
                d = km_between(lat, lon, *self.ll(i))
                if d < best_d:
                    best, best_d = i, d
        return best

    def note(self, text: str) -> None:
        self.notes.append(text)
        print(f"    note: {text}")

    # -- 1..3 land and water
    def build_land(self) -> None:
        g = self.g
        share, pix_cells, _ = land_share(g, self.src["land"])
        lake_share, _, _ = land_share(g, self.src["lakes"])
        rel = self.src["relief"][self.size_id]
        land = (share >= 0.5) & (lake_share < 0.5)      # Natural Earth land includes its lakes
        bridges = {c for line in self.cfg.get("land_bridges", {}).values() for c in self._polyline(line)}
        straits = {c for line in self.cfg.get("straits", {}).values() for c in self._polyline(line)} - bridges
        land[list(straits)] = False
        land[list(bridges)] = True
        # Islands large enough must keep land cells (about one per cell of area);
        # cells on a strait line are used only when an island has no other.
        lab, nlab = ndimage.label(self.src["land"].values, structure=np.ones((3, 3)))
        px_km2 = (LAND_RES * 111.32) ** 2 * np.cos(np.radians(self.src["land"].centers(slice(None))[0]))
        area = ndimage.sum(np.broadcast_to(px_km2[:, None], lab.shape), lab, index=np.arange(1, nlab + 1))
        # Continents keep the cells that are mostly land; islands up to the size of New Guinea are checked.
        big = np.where((area >= float(self.size["island_km2"])) & (area <= 1.0e6))[0] + 1
        px_per_cell = np.bincount(pix_cells.ravel(), minlength=g.n)
        mask = np.isin(lab, big)
        key = lab[mask].astype(np.int64) * g.n + pix_cells[mask]
        uniq, counts = np.unique(key, return_counts=True)
        per_comp: dict[int, list[tuple[int, int]]] = defaultdict(list)
        for k, cnt in zip(uniq.tolist(), counts.tolist()):
            per_comp[k // g.n].append((cnt, k % g.n))
        added = 0
        for comp, lst in sorted(per_comp.items()):
            lst.sort(key=lambda e: (e[1] in straits, -e[0], e[1]))
            want = max(1, int(round(sum(cnt / max(1, px_per_cell[c]) for cnt, c in lst) * 0.9)))
            have = sum(1 for _, c in lst if land[c])
            for _, c in lst:
                if have >= want:
                    break
                if not land[c] and lake_share[c] < 0.5 and (c not in straits or have == 0):
                    land[c] = True
                    have += 1
                    added += 1
        self.land_share = share
        for i in range(g.n):
            self.terrain[i] = "grassland" if land[i] else "ocean"
        # Water: lakes (Natural Earth lakes, or water cut off from the world ocean), sea depth.
        keep = {self.g.cell(float(a), float(b)) for a, b in self.cfg.get("lakes", {}).values()}
        for _ in range(20):
            comp = self._components(lambda i: self.terrain[i] == "ocean")
            sizes = defaultdict(int)
            for c in comp.values():
                sizes[c] += 1
            ocean_comp = max(sizes, key=sizes.get)
            ocean = [i for i, k in comp.items() if k == ocean_comp]
            groups = defaultdict(list)
            for i, k in comp.items():
                if k != ocean_comp:
                    groups[k].append(i)
            dug = False
            for k, cells in sorted(groups.items()):
                if any(c in keep or any(n in keep for n in g.neighbors(c)) for c in cells):
                    continue
                if float(np.mean([lake_share[c] for c in cells])) >= 0.5:
                    continue
                pairs = [(g.distance(a, b), a, b) for a in cells for b in ocean if abs(a // g.w - b // g.w) <= 2]
                pairs = [p for p in pairs if p[0] <= 2]
                if not pairs:
                    continue
                _, a, b = min(pairs)
                for c in g.line(a, b):
                    if self.terrain[c] != "ocean" and c not in bridges:
                        self.terrain[c] = "ocean"
                        dug = True
            if not dug:
                break
        depth = rel["depth"]
        kept_lakes = {comp[c] for k in keep for c in [k] + g.neighbors(k) if c in comp}
        for i in range(g.n):
            if self.terrain[i] != "ocean":
                continue
            lat, _ = self.ll(i)
            if lake_share[i] >= 0.5 or (comp[i] != ocean_comp and comp[i] in kept_lakes):
                self.terrain[i] = "lake"
            elif abs(lat) >= 87.0:
                self.terrain[i] = "arctic"           # the polar ice cap
            else:
                coast = any(self.is_land(n) for n in g.neighbors(i))
                d = depth[i] if not math.isnan(depth[i]) else -50.0
                if d > -200 or (coast and d > -1500):
                    self.terrain[i] = "shallow_sea"
                elif d < -3800 and not any(self.is_land(n) for n in g.ring(i, 2)):
                    self.terrain[i] = "deep_ocean"
        lakes = self._components(lambda i: self.terrain[i] == "lake")
        groups = defaultdict(list)
        for c, k in lakes.items():
            groups[k].append(c)
        big = sorted((len(v), self.ll(v[0])) for v in groups.values() if len(v) >= 3 or lake_share[v[0]] < 0.5)
        print(f"    land cells {sum(self.is_land(i) for i in range(g.n))}, islands kept {added}, "
              f"lakes (big or not in Natural Earth): " + "; ".join(f"{n} at {la:.0f},{lo:.0f}" for n, (la, lo) in big))

    def _polyline(self, line: list) -> list[int]:
        cells = [self.g.cell(float(a), float(b)) for a, b in line]
        out = [cells[0]]
        for a, b in zip(cells, cells[1:]):
            out.extend(self.g.line(a, b)[1:])
        return out

    def _components(self, ok) -> dict[int, int]:
        comp: dict[int, int] = {}
        nxt = 0
        for i in range(self.g.n):
            if i in comp or not ok(i):
                continue
            stack = [i]
            comp[i] = nxt
            while stack:
                c = stack.pop()
                for n in self.g.neighbors(c):
                    if n not in comp and ok(n):
                        comp[n] = nxt
                        stack.append(n)
            nxt += 1
        return comp

    # -- 4 terrain from climate and relief
    def build_terrain(self) -> None:
        g = self.g
        t, p = self.src["climate"][self.size_id]
        land = np.array([self.is_land(i) for i in range(g.n)])
        t = fill_nearest(g, t, land | np.isnan(t).any(axis=1))
        p = fill_nearest(g, p, land | np.isnan(p).any(axis=1))
        rel = self.src["relief"][self.size_id]
        mean = np.nan_to_num(rel["mean"], nan=0.0)
        p10 = np.nan_to_num(rel["p10"], nan=0.0)
        p90 = np.nan_to_num(rel["p90"], nan=0.0)
        p98 = np.nan_to_num(rel["p98"], nan=0.0)
        self.elev = mean
        self.temp = np.zeros(g.n)
        self.hum = np.zeros(g.n)
        self.koppen = [""] * g.n
        # The relief score: local relief plus a bonus for high plateaus, in metres.
        score = (p90 - p10) + 0.35 * np.maximum(mean - 600.0, 0.0)
        land_idx = [i for i in range(g.n) if land[i]]
        land_scores = np.array([score[i] for i in land_idx])
        cell_deg = 360.0 / g.w
        # Thresholds grow with the hex size (bigger cells hold more relief).
        k = (cell_deg / 3.6) ** 0.5
        mount_t = max(float(np.quantile(land_scores, 0.92)), 1350.0 * k)
        hill_t = max(float(np.quantile(land_scores, 0.78)), 550.0 * k)
        for i in range(g.n):
            lat, lon = self.ll(i)
            if not land[i]:
                near_land = [n for n in g.ring(i, 2) if land[n]]
                st = sea_temp(lat)
                if near_land:
                    st = 0.5 * st + 0.5 * float(np.mean([t[n].mean() for n in near_land]))
                self.temp[i] = st if self.terrain[i] != "lake" else float(t[i].mean())
                self.hum[i] = 100.0
                continue
            mat, prec = float(t[i].mean()), float(p[i].sum())
            kc = koppen(t[i], p[i], lat)
            self.koppen[i] = kc
            hum = humidity_of(mat, prec)
            self.temp[i], self.hum[i] = mat, hum
            if self.terrain[i] == "arctic":
                continue
            base = base_terrain(kc, mat, hum, prec, lat, lon)
            if lat < -60 or kc == "EF":
                base = "arctic"
            elif score[i] >= mount_t:
                # Snow peaks (impassable) only on the steep ranges, not on high plateaus like Tibet.
                steep = (p90[i] - p10[i]) / k
                snowy = (p98[i] >= 5600 and steep >= 1900) or (p98[i] >= 4200 and mat < -6 and steep >= 1300) \
                    or (p98[i] >= 3000 and mat < -12 and steep >= 1100)
                base = "snow_mountains" if snowy else "mountains"
            elif score[i] >= hill_t:
                base = "hills"
            self.terrain[i] = base
        # Palm groves on warm humid coasts.
        for i in range(g.n):
            if self.terrain[i] in ("grassland", "plains") and self.temp[i] >= 22 and 35 <= self.hum[i] <= 80:
                if any(self.terrain[n] in SEA for n in g.neighbors(i)) and hash01("palm", *self.ll(i)) < 0.3:
                    self.terrain[i] = "palm_grove"
        self.t_month, self.p_month = t, p

    # -- 5 special places
    def build_places(self) -> None:
        g = self.g
        for sw in self.cfg.get("swamps", []):
            lat, lon = sw["at"]
            hit = [i for i in g.ring(g.cell(lat, lon), 4)
                   if self.terrain[i] in ("grassland", "plains", "forest", "jungle", "taiga", "tundra", "steppe", "palm_grove")
                   and km_between(lat, lon, *self.ll(i)) <= float(sw["km"])]
            if not hit:
                c = self.near(lat, lon, lambda i: self.is_land(i) and self.terrain[i] not in ("mountains", "snow_mountains", "hills"))
                hit = [c] if c >= 0 else []
            for c in hit:
                self.terrain[c] = "swamp"
        for oa in self.cfg.get("oases", []):
            c = self.near(*oa["at"], lambda i: self.terrain[i] == "desert", 1)
            if c >= 0 and not any(self.terrain[n] == "oasis" for n in g.ring(c, 2)):
                self.terrain[c] = "oasis"
        for ca in self.cfg.get("canyons", []):
            c = self.near(*ca["at"], lambda i: self.is_land(i) and self.temp[i] >= 5 and self.hum[i] <= 45, 1)
            if c >= 0:
                self.terrain[c] = "canyon"
        for v in self.cfg.get("volcanoes", []):
            c = self.near(*v["at"], lambda i: True, 0)
            if c in self.volcanoes:
                continue
            if self.is_land(c) and self.terrain[c] != "arctic":
                self.terrain[c] = "volcano"
            self.volcanoes[c] = {"freq": v["freq"], "power": v["power"], "name": v["name"]}
        self._wonders()

    def _wonders(self) -> None:
        g = self.g
        for wid, points in self.cfg.get("natural_wonders", {}).items():
            wd = self.wonder_defs[wid]
            allowed = wd["terrain"]
            size = int(wd.get("size", 1))
            water = allowed[0] in WATER
            chain: list[int] = []
            for lat, lon in points:
                if len(chain) >= size:
                    break
                c = self.near(lat, lon, lambda i: i not in chain and i not in self.wonders
                              and (self.terrain[i] in WATER) == water
                              and (not chain or any(n in chain for n in g.neighbors(i))), 2)
                if c < 0:
                    c = self.near(lat, lon, lambda i: i not in chain and i not in self.wonders
                                  and (not chain or any(n in chain for n in g.neighbors(i))), 2)
                if c >= 0:
                    chain.append(c)
            while len(chain) < size:
                cand = [n for c in chain for n in g.neighbors(c) if n not in chain and n not in self.wonders
                        and (self.terrain[n] in WATER) == water]
                if not cand:
                    break
                chain.append(min(cand, key=lambda n: (0 if self.terrain[n] in allowed else 1, n)))
            for c in chain:
                if self.terrain[c] not in allowed:
                    self.terrain[c] = allowed[0]
                self.wonders[c] = wid
            near = wd.get("near_terrain", [])
            if near and chain and not any(self.terrain[n] in near for n in g.neighbors(chain[0])):
                land_n = [n for n in g.neighbors(chain[0]) if self.is_land(n) and n not in self.wonders]
                if land_n:
                    self.terrain[land_n[0]] = near[0]
            if wd.get("coastal") and chain and not any(self.terrain[n] in SEA for n in g.neighbors(chain[0])):
                self.note(f"{wid} is not on the coast")
            if len(chain) < size:
                self.note(f"{wid}: only {len(chain)} of {size} tiles")

    # -- rivers
    def build_rivers(self) -> None:
        g = self.g
        lines = self.src["rivers"](float(self.size["rivers"]))
        edges: dict[int, set[int]] = defaultdict(set)
        ends: set[int] = set()
        line_ends: list[tuple[int, int]] = []
        on_cell: dict[int, float] = defaultdict(float)
        cell_km = 360.0 / g.w * 111.32
        for line in lines:
            pts = []
            for (la1, lo1), (la2, lo2) in zip(line, line[1:]):
                d = km_between(la1, lo1, la2, lo2)
                steps = max(1, int(d / (cell_km / 8)))
                for s in range(steps):
                    f = s / steps
                    dlon = (lo2 - lo1 + 540) % 360 - 180
                    pts.append((la1 + (la2 - la1) * f, lo1 + dlon * f, d / steps))
            pts.append((line[-1][0], line[-1][1], 0.0))
            cells = []
            for la, lo, dk in pts:
                c = g.cell(la, lo)
                on_cell[c] += dk
                if not cells or cells[-1] != c:
                    cells.append(c)
            ends.add(cells[0])
            ends.add(cells[-1])
            line_ends.append((cells[0], cells[-1]))
            for a, b in zip(cells, cells[1:]):
                path = g.line(a, b)
                for u, v in zip(path, path[1:]):
                    edges[u].add(v)
                    edges[v].add(u)
        river = {c for c in edges if self.is_land(c) and self.terrain[c] not in ("snow_mountains", "arctic")
                 and on_cell[c] >= cell_km * 0.15}
        # A river whose lower end stops a tile or two short of the sea (the grid cut its
        # delta off) is led on to the water.
        for first, last in line_ends:
            if first not in river or last not in river:
                continue
            low = first if self.elev[first] < self.elev[last] else last
            if self.elev[low] > 400 or any(self.terrain[n] in WATER for n in g.neighbors(low)):
                continue
            water = [w for w in g.ring(low, 2) if self.terrain[w] in WATER]
            if not water:
                continue
            w = min(water, key=lambda w: (g.distance(low, w), self.terrain[w] not in SEA, w))
            path = g.line(low, w)
            for u, v in zip(path, path[1:]):
                edges[u].add(v)
                edges[v].add(u)
                if self.is_land(v):
                    river.add(v)
            ends.add(path[-2] if len(path) > 1 else low)
        # Outlets: river cells touching water at a line end (or along a lake shore).
        dist: dict[int, float] = {}
        mouth_of: dict[int, int] = {}
        heap = []
        for c in river:
            water = [n for n in g.neighbors(c) if self.terrain[n] in WATER and (n in edges or n in ends or c in ends)]
            if water:
                w = min(water, key=lambda n: (0 if self.terrain[n] in SEA else 1, n))
                mouth_of[c] = w
                dist[c] = 0.0
                heapq.heappush(heap, (0.0, c))
        # Inland basins (Okavango, Tarim, Amu Darya ...): the lowest cell of a river system ends it.
        comp = {}
        for c in sorted(river):
            if c in comp:
                continue
            stack, members = [c], [c]
            comp[c] = c
            while stack:
                u = stack.pop()
                for v in edges[u]:
                    if v in river and v not in comp:
                        comp[v] = c
                        stack.append(v)
                        members.append(v)
            if not any(m in mouth_of for m in members) and len(members) >= 3:
                low = min(members, key=lambda m: (self.elev[m], m))
                dist[low] = 0.0
                heapq.heappush(heap, (0.0, low))
        parent: dict[int, int] = {}
        while heap:
            d, u = heapq.heappop(heap)
            if d > dist.get(u, 1e18):
                continue
            for v in edges[u]:
                if v not in river:
                    continue
                uphill = max(0.0, self.elev[u] - self.elev[v])      # water climbing from v down to u
                nd = d + 1.0 + uphill / 60.0
                if nd < dist.get(v, 1e18):
                    dist[v] = nd
                    parent[v] = u
                    heapq.heappush(heap, (nd, v))
        for c in river:
            if c in parent:
                self.down[c] = parent[c]
            elif c in mouth_of:
                self.down[c] = mouth_of[c]
            elif c in dist:
                self.down[c] = c
        # Drop one-cell rivers that only graze a coast.
        inflow = defaultdict(int)
        for c, d in self.down.items():
            if d != c:
                inflow[d] += 1
        for c in list(self.down):
            if self.down[c] not in self.down and inflow[c] == 0 and c in mouth_of:
                del self.down[c]
        for de in self.cfg.get("deltas", []):
            lat, lon = de["at"]
            c = self.near(lat, lon, lambda i: i in self.down and self.terrain[self.down[i]] in WATER, 3)
            if c >= 0:
                self.deltas.add(c)
                if self.terrain[c] not in ("hills", "mountains", "arctic", "tundra", "volcano") and c not in self.wonders:
                    self.terrain[c] = "grassland"
            else:
                self.note(f"no river mouth for the {de['name']} delta")
        # Victoria Falls needs its river.
        for c, wid in self.wonders.items():
            if self.wonder_defs[wid].get("river") and c not in self.down:
                self.note(f"{wid} has no river")

    def river_paths(self) -> list[list[list[int]]]:
        inflow = set(d for c, d in self.down.items() if d != c)
        used: set[int] = set()
        out = []
        for c in sorted(self.down):
            if c in inflow:
                continue
            path, cur = [], c
            while True:
                path.append(cur)
                used.add(cur)
                nxt = self.down.get(cur)
                if nxt is None or nxt == cur:
                    break
                if nxt in used or nxt not in self.down:
                    path.append(nxt)
                    break
                cur = nxt
            if len(path) == 1:
                path.append(path[0])
            out.append([list(self.g.xy(p)) for p in path])
        for c in sorted(self.down):        # loops without a source
            if c not in used:
                out.append([list(self.g.xy(c)), list(self.g.xy(self.down[c]))])
                used.add(c)
        return out

    # -- 6 resources
    def build_resources(self) -> None:
        g = self.g
        scale = float(self.size["resource_scale"])
        missing = []
        converted = 0
        for rid, regions in self.cfg.get("resources", {}).items():
            allowed = self.resource_defs[rid]["terrain"]
            for reg in regions:
                lat, lon = reg["at"]
                want = max(1, int(round(float(reg["n"]) * scale)))
                placed = 0
                cell_km = 360.0 / g.w * 111.32 * max(0.3, math.cos(math.radians(lat)))
                for factor in (1.0, 1.6, 2.5):
                    km = max(float(reg["km"]), 0.8 * cell_km) * factor
                    radius = int(km / (360.0 / g.w * 111.32 * max(0.25, math.cos(math.radians(lat))))) + 2
                    cand = []
                    for i in g.ring(g.cell(lat, lon), min(radius, g.w // 4)):
                        if self.terrain[i] in allowed and i not in self.resources and i not in self.wonders:
                            d = km_between(lat, lon, *self.ll(i))
                            if d <= km:
                                cand.append((d * (0.75 + 0.5 * hash01(rid, reg["name"], i)), i))
                    cand.sort()
                    for _, i in cand:
                        if placed >= want:
                            break
                        if any(self.resources.get(n) == rid for n in g.neighbors(i)):
                            continue
                        self.resources[i] = rid
                        placed += 1
                    if placed:
                        break
                if not placed:
                    c = self._convert_for(rid, allowed, lat, lon, float(reg["km"]) * 1.6)
                    if c >= 0:
                        self.resources[c] = rid
                        converted += 1
                    else:
                        missing.append(f"{rid}/{reg['name']}")
        if missing:
            self.note("no fitting tile for " + ", ".join(missing))
        print(f"    deposits placed by adjusting the terrain of a tile: {converted}")
        for rid, rule in self.cfg.get("fill", {}).items():
            allowed = rule["terrain"]
            for i in range(g.n):
                if self.terrain[i] not in allowed or i in self.resources or i in self.wonders:
                    continue
                lat, lon = self.ll(i)
                if "temp" in rule and not rule["temp"][0] <= self.temp[i] <= rule["temp"][1]:
                    continue
                if "humidity" in rule and self.is_land(i) and not rule["humidity"][0] <= self.hum[i] <= rule["humidity"][1]:
                    continue
                if rule.get("near_land") and not any(self.is_land(n) for n in g.neighbors(i)):
                    continue
                if "regions" in rule and not any(r[0] <= lat <= r[1] and r[2] <= lon <= r[3] for r in rule["regions"]):
                    continue
                if any(n in self.resources for n in g.neighbors(i)):
                    continue
                if hash01("fill", rid, round(lat, 2), round(lon, 2)) < float(rule["chance"]):
                    self.resources[i] = rid

    FLAT = ("grassland", "plains", "steppe", "desert", "forest", "jungle", "taiga", "tundra", "palm_grove")

    def _convert_for(self, rid: str, allowed: list, lat: float, lon: float, km: float) -> int:
        """A real deposit with no fitting tile nearby: the nearest plausible tile takes
        the allowed terrain that suits its climate best (relief only next to relief)."""
        g = self.g
        water = all(t in WATER for t in allowed)
        best, best_d = -1, 1e18
        cell_km = 360.0 / g.w * 111.32 * max(0.3, math.cos(math.radians(lat)))
        for i in g.ring(g.cell(lat, lon), 3):
            if i in self.resources or i in self.wonders or (self.terrain[i] in WATER) != water:
                continue
            if not water and self.terrain[i] not in self.FLAT + ("hills",):
                continue
            d = km_between(lat, lon, *self.ll(i))
            if d <= max(km, 1.5 * cell_km) and d < best_d:
                best, best_d = i, d
        if best < 0:
            return -1
        flat = [t for t in allowed if t in self.FLAT]
        if flat:
            def misfit(t: str) -> float:
                env = (self.terrain_defs[t].get("climate") or {})
                tr, hr = env.get("temp", [-99, 99]), env.get("humidity", [0, 100])
                return (max(0, tr[0] - self.temp[best]) + max(0, self.temp[best] - tr[1])
                        + 0.3 * (max(0, hr[0] - self.hum[best]) + max(0, self.hum[best] - hr[1])))
            new = min(flat, key=lambda t: (misfit(t), allowed.index(t)))
            if misfit(new) > 3 and "hills" in allowed:
                new = "hills"
        elif "hills" in allowed:
            new = "hills"
        elif "mountains" in allowed and (self.terrain[best] == "hills"
                                         or any(self.terrain[n] in ("hills", "mountains", "snow_mountains") for n in g.neighbors(best))):
            new = "mountains"
        else:
            return -1
        if self.terrain[best] != new and not (self.terrain[best] == "hills" and new not in ("mountains",) and not flat):
            self.terrain[best] = new
        return best if self.terrain[best] in allowed else -1

    # -- 7 starts
    def build_starts(self) -> None:
        g = self.g
        land_comp = self._components(self.is_land)
        min_d = int(self.size["start_distance"])
        placed: list[int] = []

        def good(i: int, home: int) -> bool:
            return (self.is_land(i) and self.terrain[i] not in BAD_START and i not in self.wonders
                    and land_comp.get(i) == home and all(g.distance(i, w) >= 2 for w in self.wonders))

        for civ, sites in self.cfg["civilizations"].items():
            chosen, why = -1, ""
            primary = None
            for lat, lon, name in sites:
                anchor = self.near(lat, lon, lambda i: self.is_land(i), 3)
                if anchor < 0:
                    continue
                home = land_comp[anchor]
                if primary is None:
                    primary = (lat, lon, name, home)
                c = self.near(lat, lon, lambda i: good(i, home), 2)
                if c < 0:      # the nearest land is unusable (a volcano islet): another island nearby
                    c = self.near(lat, lon, lambda i: good(i, land_comp.get(i)), 1)
                if c >= 0 and all(g.distance(c, p) >= min_d for p in placed):
                    chosen, why = c, name
                    break
            if chosen < 0 and primary is not None:
                lat, lon, name, home = primary
                cand = [i for i in g.ring(g.cell(lat, lon), 8) if good(i, home)]
                ok = [i for i in cand if all(g.distance(i, p) >= min_d for p in placed)]
                pool = ok or cand
                if pool:
                    chosen = min(pool, key=lambda i: (km_between(lat, lon, *self.ll(i)), i))
                    why = f"near {name}"
            if chosen < 0:
                self.note(f"no start for {civ}")
                continue
            placed.append(chosen)
            x, y = g.xy(chosen)
            self.starts.append({"x": x, "y": y, "civ": civ, "site": why})
            self.resources.pop(chosen, None)

    # -- output
    def terrain_ok_for_resources(self) -> None:
        for i, rid in list(self.resources.items()):
            if self.terrain[i] not in self.resource_defs[rid]["terrain"] or i in self.wonders:
                del self.resources[i]

    def to_yaml(self) -> str:
        g = self.g
        used = sorted(set(self.terrain))
        legend = {t: PREFERRED[t] for t in used}
        title = {"medium": "medium", "large": "large", "very_large": "very large", "huge": "giant"}[self.size_id]
        lines = [
            f"# Earth ({title}, {g.w}x{g.h}): generated by tools/gen_earth.py from open geodata",
            "# (ETOPO1 relief, Natural Earth 1:10m coastlines/lakes/rivers, UDel v5.01 climate",
            "# normals 1981-2010 provided by NOAA PSL) and the curated facts in tools/earth/earth.yaml.",
            "# Regenerate with tools/gen_earth instead of editing by hand when possible.",
            f"# Projection: equirectangular, row 0 = 90N, row {g.h - 1} = 90S, column 0 starts at {g.lon0} E.",
            f'name: "Earth ({title})"',
            f"width: {g.w}",
            f"height: {g.h}",
            "grid: hex",
            "wrap_x: true",
            "legend:",
        ]
        for t in used:
            lines.append(f'  "{legend[t]}": {t}')
        lines.append("rows:")
        for y in range(g.h):
            lines.append('  - "' + "".join(legend[self.terrain[y * g.w + x]] for x in range(g.w)) + '"')
        if self.resources:
            lines.append("resources:")
            for i in sorted(self.resources, key=lambda i: (i // g.w, i % g.w)):
                x, y = g.xy(i)
                lines.append(f"  - {{ x: {x}, y: {y}, id: {self.resources[i]} }}")
        paths = self.river_paths()
        if paths:
            lines.append("rivers:")
            for path in paths:
                lines.append("  - [" + ", ".join(f"[{x}, {y}]" for x, y in path) + "]")
        if self.deltas:
            lines.append("deltas:")
            for i in sorted(self.deltas):
                x, y = g.xy(i)
                lines.append(f"  - [{x}, {y}]")
        lines.append("starts:")
        for s in self.starts:
            lines.append(f"  - {{ x: {s['x']}, y: {s['y']}, civ: {s['civ']} }}   # {s['site']}")
        lines.append("natural_wonders:")
        for i in sorted(self.wonders, key=lambda i: (self.wonders[i], i)):
            x, y = g.xy(i)
            lines.append(f"  - {{ x: {x}, y: {y}, id: {self.wonders[i]} }}")
        lines.append("volcanoes:")
        for i in sorted(self.volcanoes):
            v = self.volcanoes[i]
            x, y = g.xy(i)
            lines.append(f"  - {{ x: {x}, y: {y}, freq: {v['freq']}, power: {v['power']} }}   # {v['name']}")
        for key, arr in (("temperature", self.temp), ("humidity", self.hum)):
            lines.append(f"{key}: [   # per cell, row by row")
            for y in range(g.h):
                cells = ", ".join(_num(float(arr[y * g.w + x])) for x in range(g.w))
                lines.append(f"  {cells}{',' if y < g.h - 1 else ']'}")
        return "\n".join(lines) + "\n"

    def preview(self, path: Path, scale: int = 14) -> None:
        g = self.g
        img = Image.new("RGB", (int((g.w + 0.5) * scale), int(g.h * scale * 0.866) + scale), (0, 0, 0))
        d = ImageDraw.Draw(img)
        for i in range(g.n):
            x, y = g.xy(i)
            cx = (x + 0.5 * (y & 1) + 0.5) * scale
            cy = (y * 0.866 + 0.5) * scale
            col = PREVIEW.get(self.terrain[i], (255, 0, 255))
            pts = [(cx + scale * 0.58 * math.cos(math.radians(60 * k - 30)), cy + scale * 0.58 * math.sin(math.radians(60 * k - 30)))
                   for k in range(6)]
            d.polygon(pts, fill=col)
        land = self.src["land"].values[::4, ::4]
        edge = (land != np.roll(land, 1, axis=0)) | (land != np.roll(land, 1, axis=1))
        ys, xs = np.nonzero(edge)
        lat = 90.0 - (ys * 4 + 2) * LAND_RES
        lon = -180.0 + (xs * 4 + 2) * LAND_RES
        px = ((lon - g.lon0) % 360.0) / 360.0 * g.w * scale
        py = (90.0 - lat) / 180.0 * (g.h - 1) * 0.866 * scale + 0.5 * scale
        for a, b in zip(px.tolist(), py.tolist()):
            d.point((a, b), fill=(0, 0, 0))
        for c, dn in self.down.items():
            x1, y1 = g.xy(c)
            x2, y2 = g.xy(dn)
            if abs(x1 - x2) > 2:
                continue
            d.line([((x1 + 0.5 * (y1 & 1) + 0.5) * scale, (y1 * 0.866 + 0.5) * scale),
                    ((x2 + 0.5 * (y2 & 1) + 0.5) * scale, (y2 * 0.866 + 0.5) * scale)], fill=(30, 90, 230), width=2)
        for i in self.resources:
            x, y = g.xy(i)
            cx, cy = (x + 0.5 * (y & 1) + 0.5) * scale, (y * 0.866 + 0.5) * scale
            d.ellipse([cx - 1, cy - 1, cx + 1, cy + 1], fill=(255, 255, 0))
        for i in self.wonders:
            x, y = g.xy(i)
            cx, cy = (x + 0.5 * (y & 1) + 0.5) * scale, (y * 0.866 + 0.5) * scale
            d.rectangle([cx - 2, cy - 2, cx + 2, cy + 2], outline=(255, 0, 255))
        for s in self.starts:
            cx, cy = (s["x"] + 0.5 * (s["y"] & 1) + 0.5) * scale, (s["y"] * 0.866 + 0.5) * scale
            d.ellipse([cx - 3, cy - 3, cx + 3, cy + 3], outline=(255, 0, 0), width=2)
        img.save(path)


def _num(v: float) -> str:
    r = round(v, 1)
    return str(int(r)) if r == int(r) else f"{r:.1f}"


# ---------------------------------------------------------------- main

def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sizes", default="medium,large,very_large,huge")
    ap.add_argument("--preview", action="store_true", help="also write PNG previews to tools/.cache/earth")
    args = ap.parse_args()
    cfg = yaml.safe_load(CONFIG.read_text())
    sizes = [s for s in args.sizes.split(",") if s]
    for s in sizes:
        if s not in cfg["sizes"]:
            print(f"unknown size {s}; known: {', '.join(cfg['sizes'])}", file=sys.stderr)
            return 1
    print("Loading geodata ...", flush=True)
    land = rasterize(["ne_10m_land.geojson"])
    lakes = rasterize(["ne_10m_lakes.geojson"], scalerank_max=6)
    etopo = load_etopo()
    air, pre = load_udel("udel_air.nc", "air"), load_udel("udel_precip.nc", "precip")
    river_cache: dict[float, list] = {}

    def rivers(rank: float) -> list:
        if rank not in river_cache:
            river_cache[rank] = load_rivers(rank)
        return river_cache[rank]

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for size_id in sizes:
        s = cfg["sizes"][size_id]
        print(f"Earth {size_id} ({s['width']}x{s['height']})", flush=True)
        grid = Grid(int(s["width"]), int(s["height"]), float(cfg["lon0"]))
        sources = {
            "land": land, "lakes": lakes, "rivers": rivers,
            "relief": {size_id: relief_stats(grid, etopo)},
            "climate": {size_id: climate_stats(grid, air, pre)},
        }
        m = EarthMap(size_id, cfg, sources)
        m.build_land()
        m.build_terrain()
        m.build_places()
        m.build_rivers()
        m.build_resources()
        m.build_starts()
        m.terrain_ok_for_resources()
        out = OUT_DIR / f"{size_id}.yaml"
        out.write_text(m.to_yaml())
        counts = defaultdict(int)
        for t in m.terrain:
            counts[t] += 1
        print("    " + ", ".join(f"{k} {v}" for k, v in sorted(counts.items(), key=lambda kv: -kv[1])))
        print(f"    resources {len(m.resources)}, river cells {len(m.down)}, wonders {len(set(m.wonders.values()))}, "
              f"starts {len(m.starts)} -> {out.relative_to(ROOT)}")
        if args.preview:
            m.preview(CACHE / f"preview_{size_id}.png")
    return 0


if __name__ == "__main__":
    sys.exit(main())
