#!/usr/bin/env python3
"""Генерирует иконку ChikiBam: Resources/AppIcon.icns и Resources/icon/icon-1024.png.

Белый призрак на тёмном скруглённом квадрате — как у эталонного EasySobes.
Запуск: python3 scripts/make-icon.py (нужен Pillow).
"""
import os
import shutil
import subprocess

from PIL import Image, ImageDraw

S = 1024
SS = 4  # supersampling для гладких краёв
N = S * SS
img = Image.new("RGBA", (N, N), (0, 0, 0, 0))
d = ImageDraw.Draw(img)

# Скруглённый квадрат в стиле сетки иконок macOS (отступ ~9%)
pad = int(N * 0.09)
d.rounded_rectangle([pad, pad, N - pad, N - pad], radius=int(N * 0.18), fill=(22, 24, 34, 255))

# Тело призрака: купол + прямоугольник + волнистый низ
white = (236, 240, 255, 255)
cx = N // 2
w = int(N * 0.44)
left, right = cx - w // 2, cx + w // 2
top = int(N * 0.24)
bottom = int(N * 0.74)
d.ellipse([left, top, right, top + w], fill=white)
d.rectangle([left, top + w // 2, right, bottom], fill=white)
bumps = 4
bw = w / bumps
r = bw / 2
for i in range(bumps):
    x0 = left + i * bw
    d.ellipse([x0, bottom - r, x0 + bw, bottom + r], fill=white)

# Глаза
bg = (22, 24, 34, 255)
ey = top + int(w * 0.45)
er_w, er_h = int(w * 0.09), int(w * 0.14)
for ex in (cx - int(w * 0.17), cx + int(w * 0.17)):
    d.ellipse([ex - er_w, ey - er_h, ex + er_w, ey + er_h], fill=bg)

img = img.resize((S, S), Image.LANCZOS)

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
resources = os.path.join(root, "Resources")
icon_dir = os.path.join(resources, "icon")
iconset = os.path.join(icon_dir, "AppIcon.iconset")
os.makedirs(iconset, exist_ok=True)

png = os.path.join(icon_dir, "icon-1024.png")
img.save(png)
print("wrote", png)

for size in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        px = size * scale
        suffix = "@2x" if scale == 2 else ""
        img.resize((px, px), Image.LANCZOS).save(os.path.join(iconset, f"icon_{size}x{size}{suffix}.png"))

icns = os.path.join(resources, "AppIcon.icns")
subprocess.run(["iconutil", "-c", "icns", iconset, "-o", icns], check=True)
shutil.rmtree(iconset)
print("wrote", icns)
