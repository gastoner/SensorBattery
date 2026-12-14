"""Compose the English setup guide from native simulator PNGs (Pillow)."""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
INK = "#15342F"
TEXT = "#304E47"
ACCENT = "#006E61"
PAPER = "#FAFAF5"
RULE = "#B9CAC3"
WIDTH = 1200
COLUMNS = (54, 459, 864)
SCREEN_WIDTH = 282

canvas = Image.new("RGB", (WIDTH, 1259), PAPER)
draw = ImageDraw.Draw(canvas)


def font(size, bold=False):
    names = ("Arial Bold.ttf", "DejaVuSans-Bold.ttf") if bold else ("Arial.ttf", "DejaVuSans.ttf")
    for name in names:
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    raise RuntimeError("Install Arial or DejaVu Sans to render the guide.")


def label(x, y, text, size, *, bold=False, fill=INK):
    draw.text((x, y), text, font=font(size, bold), fill=fill, anchor="lt")


def lines(x, y, content, size=20, spacing=26):
    for i, line in enumerate(content):
        label(x, y + i * spacing, line, size, fill=TEXT)


def screen(x, y, name, top=0, bottom=470):
    with Image.open(HERE / "captures" / (name + ".png")) as capture:
        if capture.size != (SCREEN_WIDTH, 470):
            raise ValueError(f"{name} must be an Edge 1040 screen capture (282 × 470)")
        canvas.paste(capture.crop((0, top, SCREEN_WIDTH, bottom)), (x, y))
    draw.rectangle((x - 1, y - 1, x + SCREEN_WIDTH, y + bottom - top), outline=RULE)


def arrow(x1, x2, y):
    draw.line((x1, y, x2 - 2, y), fill=ACCENT, width=3)
    draw.line([(x2 - 10, y - 9), (x2, y), (x2 - 10, y + 9)], fill=ACCENT, width=3)


def step(x, number, title):
    label(x, 182, number, 18, bold=True, fill=ACCENT)
    label(x, 210, title, 30, bold=True)


label(54, 39, "Sensor Battery", 60, bold=True)
label(54, 120, "Add Sensors Battery to a data screen in your activity profile, then open the field’s settings.", 23)
draw.line((54, 171, 1146, 171), fill=RULE, width=1)

a, b, c = COLUMNS
step(a, "01", "Scan for sensors")
step(b, "02", "Select a sensor")
step(c, "03", "Check the battery")
lines(a, 257, ["Wake the sensor. Select Scan all sensors.", "Wait about 10 seconds, then select OK."], 18)
lines(b, 257, ["Open HRM, PM or Di2. Select a result", "to save it. This example uses HRM-Dual."], 18)
lines(c, 257, ["Return to the activity. The strap’s", "BLE reading appears in its own row."], 18)

for x, name in zip(COLUMNS, ("settings", "selection", "before-link")):
    screen(x, 330, name)
arrow(a + SCREEN_WIDTH + 20, a + 383, 408)
arrow(b + SCREEN_WIDTH + 20, b + 383, 548)

# A guide annotation points to the unnamed result without covering the device UI.
draw.rounded_rectangle((b, 817, 1080, 922), radius=14, fill=INK)
draw.polygon([(b + 58, 818), (b + 42, 793), (b + 93, 818)], fill=INK)
label(b + 20, 831, "Why “Unnamed HRM #2”?", 20, bold=True, fill="white")
label(b + 20, 862, "The sensor may omit its name from its Bluetooth broadcast,", 18, fill="white")
label(b + 20, 887, "or Garmin’s API may return the scan result without a name.", 18, fill="white")

# Route the optional branch from the actual Link ANT+ sensor row on the HRM screen.
for x in range(b - 41, b, 10):
    draw.line((x, 475, min(x + 5, b - 1), 475), fill=ACCENT, width=2)
for y in range(475, 934, 12):
    draw.line((b - 41, y, b - 41, y + 6), fill=ACCENT, width=2)
draw.polygon([(b - 48, 931), (b - 34, 931), (b - 41, 940)], fill=ACCENT)

draw.rectangle((0, 943, WIDTH, 1258), fill="#E5F0E9")
label(a, 964, "OPTIONAL", 17, bold=True, fill=ACCENT)
label(a, 994, "Use the Garmin name for your sensor", 32, bold=True)
label(a, 1039, "In HRM or PM, open Link ANT+ sensor and select the matching sensor already paired with your Garmin.", 20)
for x, title in zip(COLUMNS, ("Select the paired sensor", "Check the link in settings", "Return to the activity")):
    label(x, 1086, title, 20, bold=True)
screen(a, 1123, "ant-sensor", 116, 180)
screen(b, 1123, "linked-settings", 116, 180)
screen(c, 1123, "after-link", 186, 250)
for x in (a, b):
    arrow(x + SCREEN_WIDTH + 20, x + 383, 1155)
label(a, 1214, "The scrolling row reads “Custom HRM name: 84%”. The battery reading still comes from BLE.", 21, fill=TEXT)
canvas.save(HERE.parent / "images" / "sensor-battery-guide.png", optimize=True)
