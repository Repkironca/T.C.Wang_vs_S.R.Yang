#!/usr/bin/env python3
"""
mapkit.py  --  把 Tiled 畫好的地圖 (.tmx) 轉成 FPGA 用的檔案

用法（在這個資料夾下）：
    python mapkit.py                      # 轉 moba_map.tmx，輸出到 generated/
    python mapkit.py other.tmx            # 轉別的地圖
    python mapkit.py --grid               # 預覽圖加上格線
    python mapkit.py --out my_dir         # 改輸出資料夾

輸出（generated/）：
    map_tiles.mem / .coe   地圖：每格 1 個 4-bit tile ID，位址 = {列, 欄}
    tile_rom.mem  / .coe   圖塊畫素：每個畫素 12-bit RGB(4-4-4)，位址 = {tile ID, y, x}
    map_params.svh         SystemVerilog 常數：地圖大小、tile ID、tile 屬性、物件座標
    map_preview.png        預覽圖（含物件位置）
只用到 Python 標準函式庫；tile_rom 與預覽圖需要 Pillow (pip install pillow)。
"""
import argparse, base64, gzip, math, os, re, sys, zlib
import xml.etree.ElementTree as ET

SCREEN_W, SCREEN_H = 640, 480


def die(msg):
    print("\n[錯誤] " + msg + "\n", file=sys.stderr)
    sys.exit(1)


# ------------------------------------------------------------------ 讀 tileset
def parse_tileset(elem, base_dir):
    if "source" in elem.attrib:
        path = os.path.join(base_dir, elem.attrib["source"])
        if not os.path.exists(path):
            die(f"找不到 tileset 檔：{path}\n請確認 .tsx 與 .tmx 在同一個資料夾。")
        root = ET.parse(path).getroot()
        base_dir = os.path.dirname(path)
    else:
        root = elem
    ts = {
        "name": root.attrib.get("name", "tileset"),
        "tw": int(root.attrib["tilewidth"]),
        "th": int(root.attrib["tileheight"]),
        "count": int(root.attrib.get("tilecount", 0)),
        "cols": int(root.attrib.get("columns", 0)),
        "image": None,
        "props": {},
    }
    img = root.find("image")
    if img is not None:
        ts["image"] = os.path.normpath(os.path.join(base_dir, img.attrib["source"]))
    for t in root.findall("tile"):
        tid = int(t.attrib["id"])
        d = {}
        pr = t.find("properties")
        if pr is not None:
            for p in pr.findall("property"):
                typ, val = p.attrib.get("type", "string"), p.attrib.get("value", p.text or "")
                if typ == "bool":
                    val = (val.strip().lower() == "true")
                elif typ == "int":
                    val = int(val)
                d[p.attrib["name"]] = val
        ts["props"][tid] = d
    return ts


# ------------------------------------------------------------------ 讀 tmx
def decode_layer(layer, w, h):
    data = layer.find("data")
    enc, comp = data.attrib.get("encoding"), data.attrib.get("compression")
    if enc == "csv":
        vals = [int(v) for v in re.split(r"[,\s]+", data.text.strip()) if v != ""]
    elif enc == "base64":
        raw = base64.b64decode(data.text.strip())
        if comp == "zlib":
            raw = zlib.decompress(raw)
        elif comp == "gzip":
            raw = gzip.decompress(raw)
        elif comp:
            die(f"不支援的壓縮格式 {comp}。請在 Tiled：地圖 → 地圖屬性 → Tile Layer Format 改成 CSV。")
        vals = [int.from_bytes(raw[i:i + 4], "little") for i in range(0, len(raw), 4)]
    else:
        die("圖層格式不是 CSV。請在 Tiled：地圖 → 地圖屬性 → Tile Layer Format 改成 CSV，再存檔。")
    if len(vals) != w * h:
        die(f"圖層資料數量 {len(vals)} 與地圖大小 {w}x{h} 不符。")
    return [v & 0x0FFFFFFF for v in vals]          # 去掉翻轉旗標


def parse_map(path):
    root = ET.parse(path).getroot()
    base = os.path.dirname(os.path.abspath(path))
    w, h = int(root.attrib["width"]), int(root.attrib["height"])
    tw, th = int(root.attrib["tilewidth"]), int(root.attrib["tileheight"])
    tsel = root.find("tileset")
    if tsel is None:
        die("地圖裡沒有 tileset。")
    firstgid = int(tsel.attrib.get("firstgid", 1))
    ts = parse_tileset(tsel, base)
    layers = root.findall("layer")
    if not layers:
        die("地圖裡沒有圖塊圖層 (Tile Layer)。")
    layer = next((l for l in layers if l.attrib.get("name") == "Tiles"), layers[0])
    if layer.attrib.get("name") != "Tiles":
        print(f"[提醒] 找不到名為 Tiles 的圖層，改用第一層「{layer.attrib.get('name')}」。")
    gids = decode_layer(layer, w, h)
    objs = []
    for og in root.findall("objectgroup"):
        for o in og.findall("object"):
            x, y = float(o.attrib.get("x", 0)), float(o.attrib.get("y", 0))
            ow, oh = float(o.attrib.get("width", 0)), float(o.attrib.get("height", 0))
            if o.find("point") is None and (ow or oh):
                x, y = x + ow / 2, y + oh / 2          # 矩形物件 -> 取中心
            objs.append((o.attrib.get("name", "").strip(), int(round(x)), int(round(y))))
    return {"w": w, "h": h, "tw": tw, "th": th, "firstgid": firstgid, "ts": ts, "gids": gids, "objs": objs}


# ------------------------------------------------------------------ 輸出檔
def write_mem(path, values, digits):
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(f"{v:0{digits}X}" for v in values) + "\n")


def write_coe(path, values, digits):
    body = ",\n".join(f"{v:0{digits}X}" for v in values)
    with open(path, "w", encoding="utf-8") as f:
        f.write("memory_initialization_radix=16;\nmemory_initialization_vector=\n" + body + ";\n")


def ident(s):
    s = re.sub(r"[^0-9A-Za-z_]", "_", s).upper()
    return ("_" + s) if s and s[0].isdigit() else s


def main():
    ap = argparse.ArgumentParser(description="Tiled .tmx -> FPGA memory files")
    ap.add_argument("tmx", nargs="?", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "moba_map.tmx"))
    ap.add_argument("--out", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "generated"))
    ap.add_argument("--grid", action="store_true", help="預覽圖畫格線")
    a = ap.parse_args()
    if not os.path.exists(a.tmx):
        die(f"找不到地圖檔：{a.tmx}")
    m = parse_map(a.tmx)
    W, H, ts = m["w"], m["h"], m["ts"]
    if (m["tw"], m["th"]) != (16, 16) or (ts["tw"], ts["th"]) != (16, 16):
        die("tile 大小必須是 16x16（Tiled 的地圖與 tileset 都要是 16x16）。")
    if W & (W - 1):
        die(f"地圖寬度 {W} 不是 2 的次方。硬體用 {{列,欄}} 直接當位址，寬度請用 32 或 64。\n"
            "Tiled：地圖 → 調整地圖大小 (Resize Map)。")
    if ts["count"] != 16:
        die(f"tileset 要剛好 16 個圖塊（目前 {ts['count']}）。圖片請維持 4x4 排列、64x64 px。")
    w_log2 = int(math.log2(W))
    h_log2 = max(1, math.ceil(math.log2(H)))
    if H > 128:
        die("地圖高度最多 128 格。")
    depth = (1 << h_log2) << w_log2

    # ---- 地圖：gid -> tile id
    ids, warn_unknown, empty = [], set(), 0
    for g in m["gids"]:
        if g == 0:
            ids.append(0); empty += 1
        else:
            t = g - m["firstgid"]
            if not 0 <= t < 16:
                warn_unknown.add(g); t = 0
            ids.append(t)
    if empty:
        print(f"[提醒] 有 {empty} 格是空的（沒畫圖塊），已當作 tile 0。")
    if warn_unknown:
        print(f"[警告] 有不認得的 gid {sorted(warn_unknown)}，已當作 tile 0。")
    mem = ids + [0] * (depth - len(ids))          # 補到 2^h_log2 列

    os.makedirs(a.out, exist_ok=True)
    write_mem(os.path.join(a.out, "map_tiles.mem"), mem, 1)
    write_coe(os.path.join(a.out, "map_tiles.coe"), mem, 1)

    # ---- tile 畫素 ROM
    try:
        from PIL import Image, ImageDraw
        have_pil = True
    except ImportError:
        have_pil = False
    tile_img = None
    if have_pil and ts["image"] and os.path.exists(ts["image"]):
        tile_img = Image.open(ts["image"]).convert("RGBA")
        if tile_img.size != (64, 64):
            die(f"tileset 圖片必須是 64x64 px（4x4 個 16x16 圖塊），目前 {tile_img.size}。")
        px = tile_img.load()
        rom = [0] * 4096
        q = lambda c: min(15, int(round(c / 17)))
        for tid in range(16):
            ox, oy = (tid % 4) * 16, (tid // 4) * 16
            for y in range(16):
                for x in range(16):
                    r, g, b, al = px[ox + x, oy + y]
                    rom[(tid << 8) | (y << 4) | x] = 0 if al < 128 else (q(r) << 8) | (q(g) << 4) | q(b)
        write_mem(os.path.join(a.out, "tile_rom.mem"), rom, 3)
        write_coe(os.path.join(a.out, "tile_rom.coe"), rom, 3)
    else:
        print("[提醒] 沒有 Pillow 或找不到 tileset 圖片，略過 tile_rom 與預覽圖。 (pip install pillow)")

    # ---- map_params.svh
    names = {t: str(ts["props"].get(t, {}).get("name", f"TILE{t}")) for t in range(16)}
    boolprops = sorted({k for d in ts["props"].values() for k, v in d.items() if isinstance(v, bool)})
    L = ["// ===== 由 mapkit.py 自動產生，請勿手改（改 Tiled 後重新執行 mapkit.py）=====",
         "// 用法：在每個需要的 module 內 `include \"map_params.svh\" 一次（放在 port 宣告之後）。",
         f"localparam MAP_W_TILES = {W};",
         f"localparam MAP_H_TILES = {H};",
         f"localparam MAP_W_LOG2  = {w_log2};   // 欄位址位元數",
         f"localparam MAP_H_LOG2  = {h_log2};   // 列位址位元數（儲存列數 = 2**MAP_H_LOG2）",
         f"localparam MAP_W_PX    = {W * 16};",
         f"localparam MAP_H_PX    = {H * 16};",
         f"localparam CAM_X_MAX   = {max(0, W * 16 - SCREEN_W)};   // 鏡頭左上角 x 的最大值",
         f"localparam CAM_Y_MAX   = {max(0, H * 16 - SCREEN_H)};   // 鏡頭左上角 y 的最大值",
         "", "// ---- tile ID ----"]
    seen = set()
    for t in range(16):
        n = ident(names[t])
        if n in seen:
            n = f"{n}_{t}"
        seen.add(n)
        L.append(f"localparam [3:0] T_{n} = 4'd{t};")
    L += ["", "// ---- tile 屬性：bit i = tile ID i 是否具有該屬性，用法 TILE_BLOCKED[tile_id] ----"]
    for k in boolprops:
        bits = "".join("1" if ts["props"].get(t, {}).get(k) else "0" for t in range(16))
        L.append(f"localparam [15:0] TILE_{ident(k)} = 16'b{bits[::-1]};")
    L += ["", "// ---- 物件座標（世界座標，單位 px，點的位置）----"]
    used = set()
    for n, x, y in m["objs"]:
        if not n:
            print("[提醒] 有物件沒有名字，已略過（在 Tiled 屬性欄填 Name）。"); continue
        base = ident(n); nm = base; k = 2
        while nm in used:
            nm = f"{base}_{k}"; k += 1
        used.add(nm)
        if not (0 <= x < W * 16 and 0 <= y < H * 16):
            print(f"[警告] 物件 {n} 在地圖外 ({x},{y})。")
        L.append(f"localparam [{max(10, w_log2 + 3)}:0] {nm}_X = {x};")
        L.append(f"localparam [{max(10, h_log2 + 3)}:0] {nm}_Y = {y};")
    open(os.path.join(a.out, "map_params.svh"), "w", encoding="utf-8").write("\n".join(L) + "\n")

    # ---- 預覽圖
    if tile_img is not None:
        full = Image.new("RGBA", (W * 16, H * 16))
        for i, t in enumerate(ids):
            ox, oy = (t % 4) * 16, (t // 4) * 16
            full.paste(tile_img.crop((ox, oy, ox + 16, oy + 16)), ((i % W) * 16, (i // W) * 16))
        d = ImageDraw.Draw(full)
        if a.grid:
            for x in range(0, W * 16, 16):
                d.line([x, 0, x, H * 16], fill=(0, 0, 0, 60))
            for y in range(0, H * 16, 16):
                d.line([0, y, W * 16, y], fill=(0, 0, 0, 60))
        for n, x, y in m["objs"]:
            col = (230, 30, 60) if "2p" in n.lower() else (30, 90, 240) if "1p" in n.lower() else (170, 60, 220)
            d.ellipse([x - 6, y - 6, x + 6, y + 6], fill=col, outline=(255, 255, 255))
            d.text((x + 9, y - 5), n, fill=(255, 255, 255), stroke_width=2, stroke_fill=(0, 0, 0))
        # 640x480 螢幕大小示意框（放在地圖中央）
        cx, cy = (W * 16 - SCREEN_W) // 2, (H * 16 - SCREEN_H) // 2
        d.rectangle([cx, cy, cx + SCREEN_W - 1, cy + SCREEN_H - 1], outline=(255, 220, 0), width=3)
        d.text((cx + 8, cy + 6), "640x480 screen (camera size)", fill=(255, 220, 0), stroke_width=2, stroke_fill=(0, 0, 0))
        full.convert("RGB").save(os.path.join(a.out, "map_preview.png"))

    # ---- 摘要
    print(f"\n完成：{os.path.basename(a.tmx)} -> {a.out}")
    print(f"  地圖 {W}x{H} 格 = {W*16}x{H*16} px；儲存深度 {depth}（位址 {w_log2 + h_log2} 位元）")
    cnt = {}
    for t in ids:
        cnt[t] = cnt.get(t, 0) + 1
    print("  圖塊使用量：" + "，".join(f"{names[t]}={c}" for t, c in sorted(cnt.items())))
    print(f"  物件 {len(used)} 個：" + ", ".join(sorted(used)))
    bits = depth * 4
    print(f"  地圖 ROM 約 {bits/1024:.1f} Kb；tile ROM 48 Kb（Basys 3 共 1800 Kb Block RAM）")


if __name__ == "__main__":
    main()
