"""Writes a pretend Codex pet: an 8 x 9 spritesheet (half size) with a coloured blob per row,
bobbing from frame to frame, so each state is easy to tell apart in a screenshot."""
import json, os, struct, sys, zlib

folder = sys.argv[1]
os.makedirs(folder, exist_ok=True)
W, H = 96, 104
counts = [6, 8, 8, 4, 5, 8, 6, 6, 6]
colors = [(170, 170, 170), (0, 0, 0), (0, 0, 0), (0, 0, 0), (230, 60, 220),
          (200, 40, 40), (255, 190, 40), (60, 210, 90), (70, 140, 255)]
width, height = W * 8, H * 9
rows = []
for y in range(height):
    row, cy = bytearray([0]), y // H
    for x in range(width):
        cx = x // W
        px, py = x - cx * W, y - cy * H
        pixel = (0, 0, 0, 0)
        if cx < counts[cy]:
            bob = (cx % 3) * 6
            dx, dy = px - 48, py - (60 - bob)
            if dx * dx + dy * dy <= 34 * 34:
                pixel = colors[cy] + (255,)
                for ex in (-12, 12):
                    if (px - 48 - ex) ** 2 + (py - (52 - bob)) ** 2 <= 25:
                        pixel = (0, 0, 0, 255)
        row += bytes(pixel)
    rows.append(bytes(row))

def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(b"".join(rows), 6)) + chunk(b"IEND", b"")
open(os.path.join(folder, "spritesheet.png"), "wb").write(png)
json.dump({"id": "testpet", "displayName": "Test Pet", "description": "A blob.", "spritesheetPath": "spritesheet.png"},
          open(os.path.join(folder, "pet.json"), "w"))
print("pet written to", folder)
