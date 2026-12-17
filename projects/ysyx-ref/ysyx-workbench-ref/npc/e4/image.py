import sys
from pathlib import Path

WIDTH, HEIGHT = 640, 480
HEADER = f"P6\n{WIDTH} {HEIGHT}\n255\n".encode()


def make_image(path):
    pixels = bytearray()
    for y in range(HEIGHT):
        for x in range(WIDTH):
            if 100 <= x < 540 and 90 <= y < 390:
                pixel = (240, 176, 32) if (x // 32 + y // 32) % 2 else (48, 112, 224)
            else:
                pixel = (48, 208, 112) if x < WIDTH // 2 else (176, 48, 144)
            pixels.extend(pixel)
    path.write_bytes(HEADER + pixels)


def convert_image(ppm, rom, mif):
    source = ppm.read_bytes()
    if not source.startswith(HEADER) or len(source) != len(HEADER) + WIDTH * HEIGHT * 3:
        raise ValueError("Expected a 640x480 RGB PPM image")
    pixels = source[len(HEADER):]
    lines = (f"{r >> 4:x}{g >> 4:x}{b >> 4:x}\n" for r, g, b in
             zip(pixels[0::3], pixels[1::3], pixels[2::3]))
    words = list(lines)
    rom.write_text("".join(words), encoding="ascii", newline="\n")
    with mif.open("w", encoding="ascii", newline="\n") as output:
        output.write(f"WIDTH=12;\nDEPTH={WIDTH * HEIGHT};\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n")
        output.writelines(f"  {i:05X} : {word.strip().upper()};\n" for i, word in enumerate(words))
        output.write("END;\n")


if __name__ == "__main__":
    ppm, rom, mif = map(Path, sys.argv[1:])
    make_image(ppm)
    convert_image(ppm, rom, mif)
