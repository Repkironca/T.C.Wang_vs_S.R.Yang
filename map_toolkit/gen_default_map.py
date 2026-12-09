#!/usr/bin/env python3
"""
gen_default_map.py  --  產生「預設地圖」：moba_tiles.png / moba_tiles.tsx / moba_map.tmx

平常你不需要執行這支。你是用 Tiled 開 moba_map.tmx 來改地圖。
只有在「想把地圖整個還原成預設」或「想用程式（數學公式）重畫整張地圖」時才跑它：
    python gen_default_map.py
注意：會覆蓋掉現有的 moba_map.tmx / moba_tiles.png / moba_tiles.tsx。
需要 Pillow：pip install pillow
"""
import math
from PIL import Image, ImageDraw

W, H, T = 64, 96, 16           # 地圖 64x96 格，每格 16x16 px  => 1024 x 1536 px

# ---- tile ID（改這裡要同步改 TILES 表與 README）----
VOID, LANE_L, LANE_R, MID, BASE, SPRING, STONE, BUSH = range(8)

# id: (name, color, blocked, bullet_block, bush, heal)
TILES = {
    VOID:   ("VOID",   (27, 36, 51),    1, 1, 0, 0),
    LANE_L: ("LANE_L", (188, 215, 245), 0, 0, 0, 0),
    LANE_R: ("LANE_R", (191, 230, 220), 0, 0, 0, 0),
    MID:    ("MID",    (205, 234, 242), 0, 0, 0, 0),
    BASE:   ("BASE",   (230, 220, 195), 0, 0, 0, 0),
    SPRING: ("SPRING", (127, 214, 232), 0, 0, 0, 1),
    STONE:  ("STONE",  (107, 118, 134), 1, 1, 0, 0),
    BUSH:   ("BUSH",   (63, 174, 90),   0, 0, 1, 0),
}

# ------------------------------------------------------------------ 地圖幾何
def lane_r_x0(y):                      # 右側彎道（凱薩路）在第 y 列的最左格
    yy = min(y, H - 1 - y)
    t = max(0.0, min(1.0, (yy - 10) / (47.5 - 10)))
    xc = 44 + 10 * math.sin(math.pi / 2 * t)   # 上半部 44 -> 54
    return int(round(xc - 4))

def build_grid():
    g = [[VOID] * W for _ in range(H)]
    def inside(x, y):
        return 0 <= x < W and 0 <= y < H
    for y in range(H):
        yy = min(y, H - 1 - y)               # 上下鏡像：只算上半部
        for x in range(W):
            # 魔龍路（左，直）
            if 6 <= x <= 13 and 6 <= yy:
                g[y][x] = LANE_L
            # 凱薩路（右，彎）
            x0 = lane_r_x0(y)
            if yy >= 8 and x0 <= x < x0 + 8:
                g[y][x] = LANE_R
            # dyy 的坑
            if (x + .5 - 59) ** 2 + (y + .5 - 48) ** 2 <= 16:
                g[y][x] = LANE_R
            # 中段連通走廊（沙漏形）
            h = 4 + 4 * abs(x + .5 - 32) / 18
            if 14 <= x <= 49 and abs(y + .5 - 48) <= h:
                g[y][x] = MID
            # 主堡（橢圓）
            if ((x + .5 - 32) / 27) ** 2 + ((yy + .5 - 6.5) / 6.5) ** 2 <= 1:
                g[y][x] = BASE
            # 溫泉
            if ((x + .5 - 32) / 15) ** 2 + ((yy + .5 - 6.5) / 3.5) ** 2 <= 1:
                g[y][x] = SPRING
    # 石塊：中空區域「貼著地板」的那一圈
    base = [row[:] for row in g]
    for y in range(H):
        yy = min(y, H - 1 - y)
        x0 = lane_r_x0(y)
        for x in range(14, x0):
            if base[y][x] != VOID or yy < 7:
                continue
            near = any(inside(x + dx, y + dy) and base[y + dy][x + dx] != VOID
                       for dx in (-1, 0, 1) for dy in (-1, 0, 1))
            if near:
                g[y][x] = STONE
    # 中段兩個弧形石塊
    left = [(20, 44), (21, 45), (21, 46), (22, 47), (22, 48), (21, 49), (21, 50), (20, 51)]
    for x, y in left:
        g[y][x] = STONE
        g[y][63 - x] = STONE
    # 草叢（共 7 處）
    def fill(x0, x1, y0, y1, t):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                if g[y][x] not in (VOID, STONE):
                    g[y][x] = t
    fill(6, 7, 41, 44, BUSH); fill(6, 7, 51, 54, BUSH)         # 魔龍路外側 x2
    fill(56, 57, 40, 43, BUSH); fill(56, 57, 52, 55, BUSH)     # dyy 旁 x2
    fill(31, 32, 45, 50, BUSH)                                 # 走廊中央
    fill(26, 27, 46, 49, BUSH); fill(36, 37, 46, 49, BUSH)     # 走廊左右
    return g

def objects():
    px = lambda t: int(round(t * T))
    o = []
    o += [("nexus_2p", px(32), px(6.5)), ("nexus_1p", px(32), px(96 - 6.5))]
    o += [("spawn_2p", px(32), px(10.5)), ("spawn_1p", px(32), px(96 - 10.5))]
    x0 = lane_r_x0(34)
    for side, ty in (("2p", 34.5), ("1p", 96 - 34.5)):
        o.append((f"tower_{side}_L", px(10), px(ty)))
        o.append((f"tower_{side}_R", px(x0 + 4), px(ty)))
    o.append(("dyy", px(59), px(48)))
    return o

# ------------------------------------------------------------------ 輸出
def draw_tile(d, ox, oy, tid):
    name, col, *_ = TILES[tid]
    d.rectangle([ox, oy, ox + 15, oy + 15], fill=col)
    dark = tuple(int(c * .88) for c in col)
    light = tuple(min(255, int(c * 1.08) + 6) for c in col)
    if tid in (LANE_L, LANE_R, MID, BASE):
        for (a, b) in ((3, 4), (11, 9), (6, 13), (13, 2)):
            d.point((ox + a, oy + b), fill=dark)
        d.line([ox, oy + 15, ox + 15, oy + 15], fill=dark)       # 微弱格線，方便看格子
        d.line([ox + 15, oy, ox + 15, oy + 15], fill=dark)
    elif tid == VOID:
        for k in range(-16, 16, 6):
            d.line([ox + k, oy + 15, ox + k + 15, oy], fill=(42, 53, 72))
    elif tid == SPRING:
        for yy in (4, 10):
            for xx in range(0, 16, 4):
                d.line([ox + xx, oy + yy, ox + xx + 1, oy + yy - 1], fill=(235, 250, 255))
                d.line([ox + xx + 2, oy + yy, ox + xx + 3, oy + yy + 1], fill=(235, 250, 255))
    elif tid == STONE:
        edge = (66, 75, 89)
        d.rectangle([ox, oy, ox + 15, oy + 15], outline=edge)
        d.line([ox, oy + 7, ox + 15, oy + 7], fill=edge)
        d.line([ox + 5, oy, ox + 5, oy + 7], fill=edge)
        d.line([ox + 11, oy + 7, ox + 11, oy + 15], fill=edge)
        d.line([ox + 1, oy + 1, ox + 4, oy + 1], fill=(140, 150, 165))
    elif tid == BUSH:
        for (a, b, r) in ((4, 4, 3), (11, 5, 3), (7, 11, 4), (13, 12, 2)):
            d.ellipse([ox + a - r, oy + b - r, ox + a + r, oy + b + r], fill=(42, 125, 65))
        for (a, b) in ((3, 3), (10, 4), (6, 10)):
            d.point((ox + a, oy + b), fill=(120, 220, 140))

def write_all():
    img = Image.new("RGBA", (64, 64), (255, 0, 255, 255))
    d = ImageDraw.Draw(img)
    for tid in range(16):
        ox, oy = (tid % 4) * T, (tid // 4) * T
        if tid in TILES:
            draw_tile(d, ox, oy, tid)
        else:                                   # 保留位（8~15）：洋紅色
            d.rectangle([ox, oy, ox + 15, oy + 15], fill=(255, 0, 255), outline=(120, 0, 120))
    img.save("moba_tiles.png")

    props = ["name", "blocked", "bullet_block", "bush", "heal"]
    s = ['<?xml version="1.0" encoding="UTF-8"?>',
         '<tileset version="1.10" tiledversion="1.10.2" name="moba_tiles" tilewidth="16" tileheight="16" tilecount="16" columns="4">',
         ' <image source="moba_tiles.png" width="64" height="64"/>']
    for tid, (name, _c, bl, bb, bu, he) in TILES.items():
        s.append(f' <tile id="{tid}">\n  <properties>')
        s.append(f'   <property name="name" value="{name}"/>')
        for k, v in zip(props[1:], (bl, bb, bu, he)):
            s.append(f'   <property name="{k}" type="bool" value="{"true" if v else "false"}"/>')
        s.append('  </properties>\n </tile>')
    s.append('</tileset>')
    open("moba_tiles.tsx", "w", encoding="utf-8").write("\n".join(s) + "\n")

    g = build_grid()
    obj = objects()
    rows = [",".join(str(v + 1) for v in r) for r in g]      # Tiled 的 gid = tile id + 1（0 代表空）
    s = ['<?xml version="1.0" encoding="UTF-8"?>',
         f'<map version="1.10" tiledversion="1.10.2" orientation="orthogonal" renderorder="right-down" width="{W}" height="{H}" tilewidth="16" tileheight="16" infinite="0" nextlayerid="3" nextobjectid="{len(obj) + 1}">',
         ' <tileset firstgid="1" source="moba_tiles.tsx"/>',
         f' <layer id="1" name="Tiles" width="{W}" height="{H}">',
         '  <data encoding="csv">',
         ",\n".join(rows),
         '</data>', ' </layer>', ' <objectgroup id="2" name="Objects">']
    for i, (n, x, y) in enumerate(obj, 1):
        s.append(f'  <object id="{i}" name="{n}" x="{x}" y="{y}">\n   <point/>\n  </object>')
    s += [' </objectgroup>', '</map>']
    open("moba_map.tmx", "w", encoding="utf-8").write("\n".join(s) + "\n")
    print("已產生 moba_tiles.png / moba_tiles.tsx / moba_map.tmx")

if __name__ == "__main__":
    write_all()
