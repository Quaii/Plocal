"""Writes the app icon in every color as Icon Composer documents. iOS 26 makes the default, dark, clear and tinted looks from them.
Older versions need finished pictures. Xcode adds six of up to 1 MB to every icon, so flat ones of a few KB are written here too,
and tools/small_icons.sh swaps them in after every build. Needs ImageMagick. Run from the project folder: python3 tools/make_icons.py"""
import json, os, shutil, subprocess

PAPER, INK = '#F6F4F2', '#141414'
# The color of the sound bars on the light and on the dark icon.
COLORS = {
    'Coral': ('#FF4F38', '#FF5F4A'), 'Mono': ('#8E8E93', '#8E8E93'),
    'Blue': ('#007AFF', '#0A84FF'), 'Indigo': ('#5856D6', '#7D7AFF'), 'Purple': ('#AF52DE', '#BF5AF2'), 'Pink': ('#FF2D55', '#FF375F'), 'Red': ('#FF3B30', '#FF453A'),
    'Orange': ('#FF9500', '#FF9F0A'), 'Yellow': ('#F5B800', '#FFD60A'), 'Green': ('#34C759', '#30D158'), 'Teal': ('#30B0C7', '#40C8E0'),
}
# On a square of 100. The app draws the same shapes in AppMark.
LETTER = 'M39.5 80V42A23.5 23.5 0 1 1 63 65.5H60A4.5 4.5 0 0 1 60 56.5H63A14.5 14.5 0 1 0 48.5 42V80A4.5 4.5 0 0 1 39.5 80Z'
SOUND = 'M14 45A4 4 0 0 1 22 45V53A4 4 0 0 1 14 53ZM27 35A4 4 0 0 1 35 35V63A4 4 0 0 1 27 63Z'
SCALE, MIDDLE = 0.94, (50.25, 51.5)

def color(hex): return 'srgb:' + ','.join(f'{int(hex[i:i + 2], 16) / 255:.5f}' for i in (1, 3, 5)) + ',1.00000'
def fill(light, dark, gray=None):
    looks = [{'value': {'solid': color(light)}}, {'appearance': 'dark', 'value': {'solid': color(dark)}}]
    # In the clear and tinted looks brightness decides how much is seen. A black letter would be gone.
    return looks + ([{'appearance': 'tinted', 'value': {'solid': f'gray:{gray:.5f},1.00000'}}] if gray else [])
def svg(path):
    move = f'translate(512 512) scale({SCALE * 10.24:.4f}) translate({-MIDDLE[0]} {-MIDDLE[1]})'
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><g transform="{move}"><path d="{path}" fill="#000000"/></g></svg>\n'

def picture(file, paper, sound, letter):
    parts = ''.join(svg(path).split('>', 1)[1].rsplit('</svg>', 1)[0].replace('#000000', tone) for path, tone in ((LETTER, letter), (SOUND, sound)))
    drawing = f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><rect width="1024" height="1024" fill="{paper}"/>{parts}</svg>'
    # Few colors and no transparency: the App Store refuses it, and the file stays small.
    subprocess.run(['magick', 'svg:-', '-alpha', 'off', '-colors', '64', '-strip', 'PNG24:' + file], input=drawing.encode(), check=True)

OLDER = 'tools/OlderIcons.xcassets'
shutil.rmtree(OLDER, ignore_errors=True)
os.makedirs(OLDER)
INFO = {'info': {'author': 'xcode', 'version': 1}}
json.dump(INFO, open(OLDER + '/Contents.json', 'w'))

for name, (light, dark) in COLORS.items():
    folder = 'AppIcons/' + ('AppIcon' if name == 'Coral' else 'Icon' + name) + '.icon'
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder + '/Assets')
    for part, path in (('letter', LETTER), ('sound', SOUND)): open(f'{folder}/Assets/{part}.svg', 'w').write(svg(path))
    layer = lambda part, *looks: {'name': part, 'image-name': part + '.svg', 'fill-specializations': fill(*looks)}
    document = {
        'fill-specializations': fill(PAPER, INK),
        'groups': [{'layers': [layer('sound', light, dark, 0.62), layer('letter', INK, PAPER, 1)], 'shadow': {'kind': 'neutral', 'opacity': 0.4}, 'translucency': {'enabled': False, 'value': 0.5}}],
        'supported-platforms': {'squares': 'shared'},
    }
    json.dump(document, open(folder + '/icon.json', 'w'), indent=2)

    flat = f"{OLDER}/{os.path.basename(folder)[:-5]}.appiconset"
    os.makedirs(flat)
    images = []
    for look, tones in ((None, (PAPER, light, INK)), ('dark', (INK, dark, PAPER)), ('tinted', ('#000000', '#9E9E9E', '#FFFFFF'))):
        file = f"{os.path.basename(folder)[:-5]}-{look or 'light'}.png"
        picture(f'{flat}/{file}', *tones)
        images.append({'filename': file, 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024', **({'appearances': [{'appearance': 'luminosity', 'value': look}]} if look else {})})
    json.dump({'images': images, **INFO}, open(flat + '/Contents.json', 'w'), indent=1)
