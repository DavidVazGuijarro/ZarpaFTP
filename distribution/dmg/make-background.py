#!/usr/bin/env python3
"""Genera dmg/background.png y dmg/background@2x.png (necesita Pillow y las fuentes Inter y Noto Sans CJK)."""
from PIL import Image, ImageDraw, ImageFont
NAME = "ZarpaFTP"
LINES = [
    ["Arrossega %s a Aplicacions", "Trascina %s in Applicazioni", "Sleep %s naar Programma’s", "%s’yı Uygulamalar’a sürükleyin"],
    ["%s in den Ordner „Programme“ ziehen", "Arrastra %s a Aplicacións", "Przeciągnij %s do folderu Aplikacje", "%s を「アプリケーション」へドラッグ"],
    ["Faites glisser %s dans Applications", "Arraste o %s para Aplicações", "Перетащите %s в «Программы»", "将 %s 拖到“应用程序”"],
]
INTER = "/usr/share/fonts/opentype/inter/Inter-%s.otf"
CJK = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
S = 2
W, H = 660 * S, 400 * S
img = Image.new("RGB", (W, H))
px = img.load()
top, bot = (38, 24, 92), (11, 10, 40)
for y in range(H):
    t = y / (H - 1)
    c = tuple(round(top[i] + (bot[i] - top[i]) * t) for i in range(3))
    for x in range(W): px[x, y] = c
d = ImageDraw.Draw(img)
def font(kind, size):
    return ImageFont.truetype(INTER % kind, size)
def centered(text, cx, cy, f, fill):
    try: w = d.textlength(text, font=f)
    except Exception: w = 0
    d.text((cx - w / 2, cy), text, font=f, fill=fill, anchor="lm")
centered("Drag %s to Applications" % NAME, W / 2, 80, font("Bold", 46), (255, 255, 255))
centered("Arrastra %s a Aplicaciones" % NAME, W / 2, 135, font("Regular", 30), (205, 195, 240))
# Flecha
d.rectangle([524, 395, 752, 407], fill=(125, 226, 255))
d.polygon([(752, 370), (797, 401), (752, 431)], fill=(125, 226, 255))
def fit(text, size):
    f = ImageFont.truetype(CJK, size) if any(ord(ch) > 0x2E80 for ch in text) else font("Regular", size)
    return f
size = 23   # un solo tamaño para todas las líneas: el mayor con el que la más larga cabe en su columna
while any(d.textlength(t % NAME, font=fit(t % NAME, size)) > 400 for col in LINES for t in col) and size > 14: size -= 1
for col, cx in zip(LINES, (220, 660, 1100)):
    for i, line in enumerate(col):
        text = line % NAME
        centered(text, cx, 625 + i * 32, fit(text, size), (190, 182, 225))
img.save("dmg/background@2x.png", dpi=(144, 144))
img.resize((660, 400), Image.LANCZOS).save("dmg/background.png", dpi=(72, 72))
