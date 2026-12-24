"""Copies the artwork the app uses from the asset folder into the project.
Usage: python3 tools/import_assets.py <asset folder>. Private build only: the artwork is Plaud's."""
import json, pathlib, re, shutil, sys

SRC = pathlib.Path(sys.argv[1])
ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG, VIDEOS = ROOT / "Assets.xcassets", ROOT / "Resources" / "Videos"
INFO = {"info": {"author": "xcode", "version": 1}}

ICONS = {
    "home": 165, "library": 124, "chat": 453, "tasks": 464, "mic": 406, "import": 276, "newchat": 348, "settings": 433, "more": 316,
    "add": 6, "close": 604, "file": 112, "txt": 121, "pdf": 116, "photo": 380, "select": 309, "addfolder": 264, "sort": 310,
    "trash": 586, "move": 317, "rename": 417, "restore": 419, "search": 425, "clear": 427, "folder": 129, "calendar": 33, "people": 596,
    "waveform": 599, "back": 46, "checked": 39, "unchecked": 40,
    "note": 64, "notepin": 65, "notepins": 66, "notepro": 67,
}
GRAPHICS = {"transcript": 227, "summary": 224, "tasks": 490}
DEVICES = {
    "note-black": 92, "note-blue": 93, "note-rose": 94, "note-silver": 95, "notepin-black": 96, "notepin-rose": 97, "notepin-silver": 98,
    "notepins-black": 99, "notepins-rose": 100, "notepins-silver": 101, "notepro-black": 102, "notepro-silver": 103,
}
CLIPS = {
    "charge-note": 29, "charge-notepro": 30, "charge-notepin": 31, "charge-notepins": 32,
    "start-note": 47, "start-notepro": 43, "start-notepin": 51, "start-notepins": 55,
    "stop-note": 48, "stop-notepro": 44, "stop-notepin": 52, "stop-notepins": 56, "call-notepro": 26,
}

def find(folder, number):
    found = list((SRC / folder).glob(f"{number:03d}_*"))
    assert len(found) == 1, (folder, number, found)
    return found[0]

def add(name, source, vector=False, size=None, catalog=CATALOG):
    out = catalog / f"{name}.imageset"
    out.mkdir(parents=True)
    file = f"{name}{source.suffix}"
    if vector:
        head, rest = source.read_text().split(">", 1)
        head = re.sub(r'(?<=\s)(width|height)="[^"]*"', rf'\1="{size}"', head)
        (out / file).write_text(f"{head}>{rest}")
        extra = {"properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"}}
    else:
        shutil.copy(source, out / file)
        extra = {}
    (out / "Contents.json").write_text(json.dumps({"images": [{"filename": file, "idiom": "universal"}], **INFO, **extra}, indent=1))

WIDGETS = ROOT / "Widgets" / "Assets.xcassets"
ISLAND = {
    "note-black": 6, "note-rose": 7, "note-silver": 8, "notepin-black": 11, "notepin-rose": 12, "notepin-silver": 16,
    "notepins-black": 13, "notepins-rose": 14, "notepins-silver": 15, "notepro-black": 17, "notepro-silver": 18,
}

for folder in (CATALOG, VIDEOS, WIDGETS):
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
(CATALOG / "Contents.json").write_text(json.dumps(INFO))
for name, number in ICONS.items(): add(f"ic-{name}", find("03_UI_Icons_SVG", number), True, 24)
for name, number in GRAPHICS.items(): add(f"graph-{name}", find("03_UI_Icons_SVG", number), True, 72)
for name, number in DEVICES.items(): add(f"device-{name}", find("02_App_Images", number))
add("ask-ai", find("03_UI_Icons_SVG", 331))
(WIDGETS / "Contents.json").write_text(json.dumps(INFO))
for name, number in ISLAND.items(): add(f"island-{name}", find("08_Dynamic_Island", number), catalog=WIDGETS)
add("welcome", find("02_App_Images", 143))
for name, number in CLIPS.items():
    source = find("11_Videos", number)
    shutil.copy(source, VIDEOS / f"{name}{source.suffix}")
print(len(list(CATALOG.glob("*.imageset"))), "images,", len(list(VIDEOS.iterdir())), "videos")
