#!/usr/bin/env python3
"""Optional phone-sized PDF of the actual Android View renders from VisualTest."""
from pathlib import Path
from sys import argv
from reportlab.lib.colors import HexColor
from reportlab.lib.utils import ImageReader, simpleSplit
from reportlab.pdfgen.canvas import Canvas

if len(argv) != 3:
    raise SystemExit("Use review_pdf.py previews-folder new-review.pdf")
source, output = map(Path, argv[1:])
if output.exists():
    raise SystemExit("Choose a fresh output file")

W, H = 440, 784
ink, muted, green, mint = "#102D28", "#3D6059", "#006856", "#E3F3ED"
pdf = Canvas(str(output), pagesize=(W, H), pageCompression=True)
pdf.setTitle("MBoard for Android | Visual review")
pdf.setAuthor("MBoard")
pdf.setCreator("MBoard Android visual review")
pdf.setSubject("Keyboard, voice notes and offline translation in MBoard 0.9.0")
page = 0
seen = set()


def rect(x, y, w, h, color, radius=0):
    pdf.setFillColor(HexColor(color))
    pdf.roundRect(x, H-y-h, w, h, radius, fill=1, stroke=0)


def label(value, y, size=15, x=24, color=ink, bold=False, right=False):
    face = "Helvetica-Bold" if bold else "Helvetica"
    pdf.setFont(face, size)
    pdf.setFillColor(HexColor(color))
    width = pdf.stringWidth(value, face, size)
    if width > (x if right else W-x)-14:
        raise ValueError(f"Label too wide on page {page}: {value}")
    (pdf.drawRightString if right else pdf.drawString)(x, H-y, value)


def paragraph(value, y, size=15, x=24, w=392, color=muted, lead=20):
    for line in simpleSplit(value, "Helvetica", size, w):
        label(line, y, size, x, color)
        y += lead
    return y


def check_bottom(bottom, limit):
    if bottom > limit:
        raise ValueError(f"Text exceeds its area on page {page}")


def link(n, x, y, width, height):
    pdf.linkRect("", str(n), (x, H-y-height, x+width, H-y), relative=0, thickness=0)


def view(name, y, width, height):
    asset = ImageReader(str(source / (name+".png")))
    a, b = asset.getSize()
    scale = min(width/a, height/b)
    w, h = a*scale, b*scale
    x, top = (W-w)/2, y+(height-h)/2
    rect(x-1, top-1, w+2, h+2, "#CDDFD9")
    pdf.drawImage(asset, x, H-top-h, w, h, mask="auto")
    seen.add(name)


def start(section, title):
    global page
    page += 1
    pdf.bookmarkPage(str(page))
    pdf.addOutlineEntry(title, str(page))
    rect(0, 0, W, H, "#FFFFFF")
    label("MBOARD    /    "+section.upper(), 34, 11, color=green, bold=True)
    label(f"{page:02d}   /   17", 34, 11, 416, muted, True, True)
    label(title, 79, 29, bold=True)


def finish():
    rect(24, 739, 392, 1, "#C7DDD6")
    if page > 1:
        label("Contents", 765, 13, color=green, bold=True)
        link(1, 16, 742, 88, 42)
    else:
        label("Android 8+    /    ARM64 and x86_64", 765, 12, color=green, bold=True)
    label("Android 15  •  Simulated views", 765, 12, 416, muted, right=True)
    pdf.showPage()


def phone(section, title, name, intro):
    start(section, title)
    check_bottom(paragraph(intro, 112), 174)
    rect(24, 176, 392, 540, mint, 15)
    view(name, 188, 350, 516)
    finish()


def keys(title, name, intro, action, expectation):
    start("Typing", title)
    check_bottom(paragraph(intro, 112), 174)
    view(name, 174, 392, 402)
    label("TRY IT", 606, 12, color=green, bold=True)
    pos = paragraph(action, 630, color=ink)
    check_bottom(paragraph(expectation, pos+5), 747)
    finish()


start("Android   /   0.9.0", "Burmese and English")
paragraph("A visual guide to the MBoard keyboard, voice notes and offline translator.", 112, size=17, lead=22)
view("Myanmar", 166, 392, 339)
label("Open a section", 541, 18, bold=True)
for i, (n, name) in enumerate([(2, "Setup"), (3, "Typing"), (7, "Preferences"), (11, "Voice notes"),
                                (12, "Translation"), (14, "Screen sizes")]):
    x, y = 24+(i % 2)*199, 555+(i//2)*44
    rect(x, y, 193, 38, mint, 10)
    label(f"{n:02d}", y+24, 12, x+13, green, True)
    label(name, y+25, 15, x+43, ink, True)
    link(n, x, y, 193, 38)
rect(24, 688, 392, 38, green, 10)
label("17     What to verify on a phone", 713, 15, 37, "#FFFFFF", True)
link(17, 24, 688, 392, 38)
finish()

phone("Setup", "Enable and choose", "Practice",
      "Install the debug APK on a test profile. Enable MBoard in Android settings, return to the app and choose the keyboard. Keep a second keyboard available.")
keys("Switch languages", "English",
     "Hold the globe to choose a layout. Swipe Space left for next or right for previous. Hold Space before dragging to move the cursor.",
     "Type helo and tap hello. Then type world.",
     "The correction should leave Undo hidden. The keyboard should add a space before world.")
keys("Burmese alternates", "Shift",
     "Shift opens the second Burmese layer. Hold a key for its alternate. Keep holding for more choices where available, slide, then release.",
     "Switch back to the first layer. Tap the preposed vowel and then a consonant in the practice field.",
     "The consonant should appear before the vowel. Dotted circles on the key faces are visual guides only.")
keys("Amounts and actions", "Digits",
     "A decimal field gets a dedicated number pad. Signed fields also have a minus key. The bottom action comes from the editor.",
     "In a signed decimal field, type -12.3 and tap Delete.",
     "Only the last digit should disappear. Check that the decimal separator follows the device locale.")
keys("Password fields", "Password",
     "Password fields start in English and accept manual language switching. MBoard relies on the editor to identify a sensitive field.",
     "Use an invented password in a marked test field.",
     "Check for literal key order and a disabled microphone. Suggestions, emoji and translation should be absent. No input should become a learned word.")
phone("Preferences", "Choose typing behavior", "Preferences",
      "Adjust keyboard height and the Burmese and English key labels separately. Try a taller keyboard, then check the label sizes available for each language.")
phone("Preferences", "Feedback and Quick Paste", "Feedback",
      "Choose Every tap, Alternates or Off for vibration. Quick Paste offers recently copied text for one minute. Tap Paste to insert it. You can turn it off here.")
start("Typing", "Keyboard tools")
paragraph("Open the logo menu to translate, resize the keyboard or choose Saved Text.", 112)
view("Tools", 156, 392, 228)
label("Saved Text", 417, 19, bold=True)
paragraph("Tap Manage to write a reply or Paste to review copied text before saving. Tap a saved card to insert it. Hold to preview.", 445)
view("EmptySavedText", 495, 392, 220)
finish()
phone("Preferences", "Colors and photos", "Themes",
      "Follow the system, choose a fixed palette or select one photo. MBoard stores a resized copy without the original metadata. You can remove the copy.")
phone("Speech", "MSpeech Lite", "SpeechTab",
      "Tap the speaker to listen, the microphone for a quick note or the infinity button to keep recording through pauses. Tap Stop to save the note in history.")
keys("Review before editing", "WorkspaceTranslated",
     "Open Language Tools at the end of your draft, then tap the translate icon. Tap Paste first to translate copied text without editing the draft.",
     "Tap Copy, then close the panel.",
     "The original draft stays in place. The translation is on the clipboard.")
phone("Translation", "Download the model", "Models",
      "Tap Download Model (266 MB). MBoard verifies the download before use. Test both directions in airplane mode and review meaning with a fluent reader.")

start("Layout", "Wide and compact")
paragraph("The keyboard adjusts to available space. These tests exercise a dark tablet and a short search keyboard.", 112)
view("TabletKeys", 174, 392, 178)
label("Tablet", 387, 19, bold=True)
paragraph("Each key in this 800 dp test layout has at least a 48 dp touch target in both dimensions.", 413)
view("LandscapeSearch", 484, 392, 102)
label("Compact height", 624, 19, bold=True)
paragraph("At 640 × 320 dp, search omits the optional number row to keep more space for letter keys. Check accuracy in landscape.", 650)
finish()
start("Layout", "Night mode on a tablet")
paragraph("The setup and practice screen uses the system palette. The content stays centered on a wide display.", 112)
view("TabletNight", 167, 386, 538)
finish()

phone("Layout", "Larger text", "LargeText",
      "A narrow 320 dp screen with text scaled to 145%. Check that you can scroll to all actions and return to the practice field.")

start("Device review", "Next checks")
paragraph("Use an authorized ARM64 test phone and invented text. Start with Android 15 or newer. Keep a second keyboard enabled.", 112)
for i, (heading, detail) in enumerate([
    ("Installation and recovery", "Enable, switch, reboot and return to MBoard. Load both models offline. Include a 16 KiB page device."),
    ("Editor safety", "Move the caret during an edit or review. Try a browser, Compose, messaging drafts and masked fields."),
    ("Microphone lifecycle", "Lock the screen. Quick notes should end and continuous notes should keep recording. Pause, resume and stop. Check one saved note."),
    ("Offline translation", "Download, pause, resume, verify and remove the model. Try a damaged file. Check Replace, Add below, Copy and Undo."),
    ("Language and accessibility", "Check Burmese stacks, alternate keys, TalkBack, small screens and speech quality with fluent users.")]):
    y = 207 + i*97
    label(f"{i+1:02d}", y, 15, color=green, bold=True)
    label(heading, y, 18, 58, ink, True)
    check_bottom(paragraph(detail, y+23, 14, 58, 356, lead=18), y+82)
paragraph("The images come from Android Views rendered by Robolectric. See DEVICE_CHECKLIST.md for the full device pass.", 695, 13, lead=17)
finish()
# VisualTest also renders intermediate states for regression checks.
# ImageReader above requires every selected guide image to exist.
if len(seen) != 18 or page != 17:
    raise ValueError("Check preview list and page count")
pdf.save()
print(f"Wrote {page} pages with {len(seen)} native Android View renders")
