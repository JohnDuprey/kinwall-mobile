# Contact sheets: one per widget, a row per state, the sizes side by side, labeled.
import sys, os, re, collections
from PIL import Image, ImageDraw
src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
groups = collections.defaultdict(list)
for f in sorted(os.listdir(src)):
    widget = f.split('-')[0]
    groups[widget].append(f)
order = {'S':0,'M':1,'L':2,'rect':3,'circ':4,'inline':5}
dev = {'phone':0,'phoneMax':1,'pad':2,'lock':3}
for w, files in groups.items():
    rows = collections.defaultdict(list)
    for f in files:
        name = f[:-4]; parts = name.split('-')
        dark = parts[-1] == 'dark'
        if dark: parts = parts[:-1]
        fam, d = parts[-2], parts[-1]
        state = '-'.join(parts[:-2]) + ('-dark' if dark else '')
        rows[state].append((order.get(fam,9), dev.get(d,9), f))
    imgs = []
    for state in sorted(rows):
        cells = [Image.open(os.path.join(src, f)) for _,_,f in sorted(rows[state])]
        h = max(c.height for c in cells) + 30; wsum = sum(c.width for c in cells) + 10*len(cells)
        row = Image.new('RGB', (wsum, h), 'white'); x = 0
        d = ImageDraw.Draw(row)
        for (o,dv,f), c in zip(sorted(rows[state]), cells):
            row.paste(c, (x, 30)); d.text((x+4, 8), f[:-4], fill='black'); x += c.width + 10
        imgs.append(row)
    W = max(i.width for i in imgs); H = sum(i.height for i in imgs)
    sheet = Image.new('RGB', (W, H), 'white'); y = 0
    for i in imgs: sheet.paste(i, (0, y)); y += i.height
    if sheet.width > 2400: sheet = sheet.resize((2400, int(sheet.height * 2400 / sheet.width)))
    sheet.save(os.path.join(out, w + '.png'))
print('\n'.join(sorted(groups)))
