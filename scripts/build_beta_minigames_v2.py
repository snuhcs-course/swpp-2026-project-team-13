"""Publish the beta's curated fixed stages without rewriting any older pack.

The complete source catalogs stay on the server. Only the fixed course's
dependency closure is installed. Re-running must reproduce identical bytes.
"""
from copy import deepcopy
from fractions import Fraction as F
import hashlib
import json
from pathlib import Path
import sys
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / 'frontend/IPadApp/IPadApp/Resources'
CONTENT = ROOT / 'backend/content'
sys.path.insert(0, str(ROOT / 'backend'))
from solfege.rhythm import current_sources

VERSION = 'drill-stage-sets-4'
FIRST_MEMORY = [
    ('67dc7c81-cb27-5af6-ba8b-79741c476889', 1, -2),
    ('0b353d96-a50d-5cb6-8a83-655526a4f616', 1, -3),
    ('9e600680-6511-5dd0-b8cc-6102621f66a3', 1, -2),
    ('83cc55f0-40de-5300-ae74-d8392ed14e0c', 5, -2),
]
FIRST_RHYTHM = [
    '42892d126b9c364c96b362ae6c97ee4e65d605ed924aeb140dc7d43b8b13808e',
    '896619dfb004983016d42905fa6de7fab0a2229a357b5bb543137c6b13f0f2e2',
    '88a70fd63845cf99c768b654f640377dc3920a24802495d25ed34f959e01627c',
    '097cd0cc16f2ca4401cba596602ab768a67be6b1b872b49046b5cd0d509d7d23',
    'a4a7e6eb05c48d4a9e8e37a256042ec044fa2dc28accf38746631ab1110f2217',
]
G2_ROUND = '6086bce2af62c197541d94a78855f194e10f7290792f5e49a6e44d50a2634e64'


def read(name):
    return json.loads((RES / name).read_text(encoding='utf-8'))


def encoded(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':')) + '\n').encode('utf-8')


def sha(data):
    return hashlib.sha256(data).hexdigest()


def transpose(data, semitones):
    root = ET.fromstring(data)
    natural = dict(C=0, D=2, E=4, F=5, G=7, A=9, B=11)
    names = [('C',0),('C',1),('D',0),('E',-1),('E',0),('F',0),
             ('F',1),('G',0),('A',-1),('A',0),('B',-1),('B',0)]
    for key in root.findall('.//key'):
        key.find('fifths').text = '0'
    for note in root.findall('.//note'):
        pitch = note.find('pitch')
        if pitch is None:
            continue
        midi = (int(pitch.findtext('octave'))+1)*12 + natural[pitch.findtext('step')] + int(pitch.findtext('alter','0')) + semitones
        step, alter = names[midi % 12]
        pitch.find('step').text = step
        pitch.find('octave').text = str(midi//12-1)
        for old in list(pitch.findall('alter')):
            pitch.remove(old)
        if alter:
            accidental=ET.Element('alter');accidental.text=str(alter)
            pitch.insert(1,accidental)
        for old in list(note.findall('accidental')):
            note.remove(old)
    return ET.tostring(root, encoding='utf-8', xml_declaration=True) + b'\n'


def build():
    course = deepcopy(read('drill-stage-sets-v3.json'))
    course['version'] = VERSION
    course['intro_policy'] = 'beta-musical-first-three-v1'
    memory = deepcopy(read('memory-run-v3.json'))
    sources = {s['id']:s for s in memory['sources']}
    extras = {}
    intro = []
    for original_id, first, shift in FIRST_MEMORY:
        original = sources[original_id]
        new_id = str(uuid.uuid5(uuid.NAMESPACE_URL, original_id + ':minigame-c-major-v1'))
        filename = 'memory-c-major-' + new_id + '-v1.xml'
        data = transpose((RES / original['file']).read_bytes(), shift)
        extras[filename] = data
        source = deepcopy(original)
        source.update(id=new_id, file=filename, key='C major', fifths=0, version=1,
                      lowestMidi=original['lowestMidi']+shift, highestMidi=original['highestMidi']+shift,
                      sha256=sha(data), analysisKey=sha(('minigame-transposition-v1:'+original['analysisKey']+sha(data)).encode()),
                      originalSourceId=original_id, transpositionSemitones=shift)
        source['sourceLabel'] = original['sourceLabel'].removesuffix(' \u4e2d') + ' \u00b7 \ub2e4\uc7a5\uc870 \u4e2d'
        memory['sources'].append(source)
        excerpt = deepcopy(next(e for e in memory['excerpts'] if e['sourceId']==original_id and e['first']==first and e['bars']==2))
        excerpt.update(id=f'{new_id}:v1:{first}:2', sourceId=new_id,
                       lowestMidi=excerpt['lowestMidi']+shift, highestMidi=excerpt['highestMidi']+shift,
                       beginnerEligible=True)
        memory['excerpts'].append(excerpt)
        intro.append(dict(catalog_id=excerpt['id'], source_id=new_id, question_id=new_id,
                          source_sha256=source['sha256'], source_file='drills/'+filename,
                          collection='classical', title=source['title'], first_measure=first,
                          bpm=source['quarterBpm'], key_fifths=0, difficulty_score=excerpt['raw'],
                          performance=excerpt['performance'], fingerprint=excerpt['fingerprint']))
    next(s for s in course['stages'] if s['number']==2)['questions'] = intro

    rhythm = deepcopy(read('rhythm-puzzle-v4.json'))
    rounds = {r['id']:r for r in rhythm['rounds']}
    tiles = {t['id']:t for t in rhythm['tiles']}
    rows = {(r['metadata']['id'], r['metadata']['version']):r for r in current_sources(CONTENT, include_classical=True)}
    def rhythm_question(r):
        return dict(catalog_id=r['id'],question_id=r['question_id'],question_version=r['question_version'],
                    source_file=rows[(r['question_id'],r['question_version'])]['main_path'],
                    source_sha256=r['source_xml_sha256'],collection=r.get('collection','dictation'),
                    title=r['title'],first_measure=r['first_measure'],bpm=r['tempo_bpm'],
                    difficulty_score=r['difficulty']['raw'],performance=r['difficulty']['performance'])
    # Keep every later stage unique if an introductory phrase used to occur there.
    used = {q['catalog_id'] for s in course['stages'] if s['game']=='rhythmPuzzle' for q in s['questions']}
    used.update(FIRST_RHYTHM)
    for stage in course['stages']:
        if stage['game']!='rhythmPuzzle' or stage['number']==3:
            continue
        for index, question in enumerate(stage['questions']):
            if question['catalog_id'] in FIRST_RHYTHM:
                old = rounds[question['catalog_id']]
                candidates = [r for r in rounds.values() if r['id'] not in used and r['meter']==old['meter']]
                replacement = min(candidates, key=lambda r:(abs(r['difficulty']['raw']-old['difficulty']['raw']),r['id']))
                stage['questions'][index] = rhythm_question(replacement)
                used.add(replacement['id'])
    next(s for s in course['stages'] if s['number']==3)['questions'] = [rhythm_question(rounds[i]) for i in FIRST_RHYTHM]

    variant = deepcopy(rounds[G2_ROUND])
    dotted = next(t for t in tiles.values() if t['duration']=='3/2' and len(t['symbols'])==1
                  and t['symbols'][0]['type']=='quarter' and t['symbols'][0]['dots']==1 and not t['symbols'][0]['rest'])
    variant['id'] = sha((G2_ROUND+':dotted-quarter-tie-v1').encode())
    variant['source_round_id'] = G2_ROUND
    variant['solution'] = [p for p in variant['solution'] if F(p['start'])<3] + [
        dict(tile_id=dotted['id'],start='3'),dict(tile_id=dotted['id'],start='9/2')]
    variant['solution_ties'] = ['9/2']
    if dotted['id'] not in variant['choices']:
        required = {p['tile_id'] for p in variant['solution']}
        i = next(i for i in reversed(range(12)) if variant['choices'][i] not in required)
        variant['choices'][i] = dotted['id']
    rhythm['rounds'].append(variant)
    q = next(s for s in course['stages'] if s['number']==12)['questions'][2]
    assert q['catalog_id']==G2_ROUND
    q['catalog_id']=variant['id']
    for stage in course['stages']:
        for index, question in enumerate(stage['questions'],1):
            question.update(id=f'{VERSION}-S{stage["number"]:02d}-Q{index:02d}',bars=2)

    memory_ids={q['catalog_id'] for s in course['stages'] if s['game']=='memoryRun' for q in s['questions']}
    rhythm_ids={q['catalog_id'] for s in course['stages'] if s['game']=='rhythmPuzzle' for q in s['questions']}
    memory['excerpts']=[e for e in memory['excerpts'] if e['id'] in memory_ids]
    source_ids={e['sourceId'] for e in memory['excerpts']}
    memory['sources']=[s for s in memory['sources'] if s['id'] in source_ids]
    assert {e['id'] for e in memory['excerpts']}==memory_ids and len(memory_ids)==40
    groove=deepcopy(read('memory-groove-v2.json'))
    groove['catalogSha256']=sha(encoded(memory))
    groove['excludedExcerptIds']=[i for i in groove['excludedExcerptIds'] if i in memory_ids]
    rhythm.update(version='rhythm-puzzle-installed-v2',exceptions=[])
    rhythm['rounds']=[r for r in rhythm['rounds'] if r['id'] in rhythm_ids]
    assert len(rhythm_ids)==50 and {r['id'] for r in rhythm['rounds']}==rhythm_ids
    tile_ids={t for r in rhythm['rounds'] for t in r['choices']} | {p['tile_id'] for r in rhythm['rounds'] for p in r['solution']}
    rhythm['tiles']=[t for t in rhythm['tiles'] if t['id'] in tile_ids]
    engraving=deepcopy(read('rhythm-engraving-v4.json'))
    kinds=json.loads((ROOT/'scripts/engraving/rhythm-path-kinds-v1.json').read_text(encoding='utf-8'))
    engraving.update(catalog_sha256=sha(encoded(rhythm)),geometry_version='symbol-spacing-v1')
    engraving['tiles']={k:v for k,v in engraving['tiles'].items() if k in tile_ids}
    for key,drawing in engraving['tiles'].items():
        path_kinds=kinds[key]['kinds']
        assert len(path_kinds)==len(drawing['paths'])
        for path,kind in zip(drawing['paths'],path_kinds):
            path['kind']=kind
            for op in path['commands']:
                for i in range(0,len(op['values']),2):
                    op['values'][i]=round(op['values'][i]-6,4)
        drawing['symbol_xs']=[round(x-6,4) for x in drawing['symbol_xs']]
        drawing['width']=round(drawing['width']-14,4)

    files={
        'drill-stage-sets-v3.json':('installed-drill-course-v2.json',encoded(course)),
        'memory-run-v3.json':('installed-memory-run-v2.json',encoded(memory)),
        'memory-groove-v2.json':('installed-memory-policy-v2.json',encoded(groove)),
        'rhythm-puzzle-v4.json':('rhythm-puzzle-installed-v2.json',encoded(rhythm)),
        'rhythm-engraving-v4.json':('installed-rhythm-engraving-v2.json',encoded(engraving)),
    }
    outputs={}
    for source in memory['sources']:
        data=extras.get(source['file'])
        if data is None:
            data=(RES/source['file']).read_bytes()
        assert sha(data)==source['sha256']
        files[source['file']]=('installed-source-'+sha(data)+'.xml',data)
    for name,data in extras.items():
        outputs[CONTENT/'drills'/name]=data
        outputs[RES/name]=data
    for name,data in files.values():
        outputs[RES/name]=data
        outputs[CONTENT/'drills'/name]=data
    outputs[CONTENT/'rhythm-puzzle-installed-v2.json']=encoded(rhythm)
    outputs[CONTENT/'drills/drill-stage-sets-v4.json']=encoded(course)
    outputs[RES/'drill-stage-sets-v4.json']=encoded(course)
    index=dict(version=1,course_version=VERSION,assets={logical:dict(file=name,sha256=sha(data),size_bytes=len(data))
               for logical,(name,data) in sorted(files.items())})
    outputs[RES/'installed-minigames-v2.json']=encoded(index)
    outputs[CONTENT/'drills/installed-minigames-v2.json']=encoded(index)
    for path,data in outputs.items():
        if path.exists() and path.read_bytes()!=data:
            raise ValueError('Published assets are immutable: '+str(path))
    for path,data in outputs.items():
        if not path.exists():
            path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)
    manifest_path=CONTENT/'client-content-manifest.json'
    manifest=json.loads(manifest_path.read_text(encoding='utf-8'))
    # Public lookup names are basenames; only the server's digest map contains
    # relative storage paths. This keeps the client path boundary unchanged.
    for name in list(manifest['assets']):
        if '/' in name:
            del manifest['assets'][name]
    for path,data in outputs.items():
        if CONTENT not in path.parents:
            continue
        name=path.relative_to(CONTENT).as_posix()
        entry=dict(sha256=sha(data),size_bytes=len(data),content_type='application/json' if path.suffix=='.json' else 'application/xml')
        manifest['assets'][path.name]=entry
        manifest['files'][sha(data)]=dict(path=name,**entry)
    manifest_path.write_bytes((json.dumps(manifest,ensure_ascii=False,indent=2)+'\n').encode('utf-8'))
    print(json.dumps(dict(memory=len(memory_ids),rhythm=len(rhythm_ids),tiles=len(tile_ids),bytes=sum(len(d) for _,d in files.values()))))
    return index


if __name__=='__main__':
    build()
