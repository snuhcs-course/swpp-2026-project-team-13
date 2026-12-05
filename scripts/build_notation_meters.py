"""Freeze actual Leland time signatures for the editable minigame staves."""
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET
from build_rhythm_engraving import commands

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / 'frontend/IPadApp/IPadApp/Resources'


def extract(path):
    svg = ET.parse(path).getroot()
    lines = [n for n in svg if n.get('class') == 'StaffLines'][:5]
    ys = sorted(float(n.get('points').split()[0].split(',')[1]) for n in lines)
    unit = 8 / (ys[1] - ys[0])
    combined = []
    for node in svg:
        if node.get('class') != 'TimeSig':
            continue
        ops = commands(node.get('d'))
        matrix = [1,0,0,1,0,0]
        if node.get('transform'):
            matrix = list(map(float,re.findall(r'[-+\d.eE]+',node.get('transform').split('(',1)[1])))
        for op in ops:
            v = op['values']
            for i in range(0,len(v),2):
                x,y = v[i:i+2]
                v[i:i+2] = [matrix[0]*x+matrix[2]*y+matrix[4],matrix[1]*x+matrix[3]*y+matrix[5]]
        combined.extend(ops)
    assert combined, path
    xs = [op['values'][i] for op in combined for i in range(0,len(op['values']),2)]
    center = (min(xs)+max(xs))/2
    for op in combined:
        v = op['values']
        for i in range(0,len(v),2):
            v[i:i+2] = [round((v[i]-center)*unit,4),round((v[i+1]-ys[2])*unit,4)]
    return {'commands':combined,'fill':True,'stroke':0}


def build():
    # Reviewed SVG geometry is frozen so builds need neither MuseScore nor fonts.
    value = json.loads((ROOT/'scripts/engraving/leland-meters-source-v1.json').read_text(encoding='utf-8'))
    data = (json.dumps(value, sort_keys=True, separators=(',', ':'))+'\n').encode()
    destination = RES/'notation-meters-v1.json'
    if destination.exists() and destination.read_bytes() != data:
        raise ValueError('Published notation glyphs are immutable')
    destination.write_bytes(data)
    print(f"{len(value['glyphs'])} MuseScore time signatures, {len(data)} bytes")


if __name__ == '__main__':
    build()
