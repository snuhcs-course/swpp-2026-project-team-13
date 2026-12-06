"""Content/notation regressions runnable without Django, Xcode or a provider."""
from copy import deepcopy
from fractions import Fraction as F
import hashlib
import contextlib
import io
import json
from pathlib import Path
import sys
import unittest
import xml.etree.ElementTree as ET
from app_content_policy import allowed_files

ROOT=Path(__file__).resolve().parents[1]
RES=ROOT/'frontend/IPadApp/IPadApp/Resources'
sys.path.insert(0,str(ROOT/'backend'))
from solfege.rhythm import sounding
import build_beta_minigames_v2 as builder


def read(path):
    return json.loads(path.read_text(encoding='utf-8'))


class BetaPackTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.index=read(RES/'installed-minigames-v2.json')
        cls.course=cls.load('drill-stage-sets-v3.json')
        cls.memory=cls.load('memory-run-v3.json')
        cls.rhythm=cls.load('rhythm-puzzle-v4.json')

    @classmethod
    def load(cls,logical):
        return read(RES/cls.index['assets'][logical]['file'])

    def test_current_dependency_closure_is_small_hash_pinned_and_server_published(self):
        allowed=allowed_files();size=0
        manifest=read(ROOT/'backend/content/client-content-manifest.json')
        for entry in self.index['assets'].values():
            self.assertIn(entry['file'],allowed)
            data=(RES/entry['file']).read_bytes();size+=len(data)
            self.assertEqual(hashlib.sha256(data).hexdigest(),entry['sha256'])
            self.assertEqual(len(data),entry['size_bytes'])
            name='drills/'+entry['file']
            self.assertEqual((ROOT/'backend/content'/name).read_bytes(),data)
            self.assertEqual(manifest['assets'][entry['file']]['sha256'],entry['sha256'])
        self.assertLess(size,2*1024*1024)
        self.assertNotIn('installed-minigames-v1.json',allowed)
        self.assertNotIn('installed-drill-course-v1.json',allowed)
        self.assertNotIn('memory-run-v3.json',allowed)
        self.assertEqual(self.course['version'],'drill-stage-sets-4')

    def test_rebuilding_is_byte_reproducible_and_preserves_legacy_catalogs(self):
        paths=[RES/e['file'] for e in self.index['assets'].values()]
        paths += [RES/n for n in ('installed-minigames-v2.json','installed-minigames-v1.json',
                  'memory-run-v3.json','rhythm-puzzle-v4.json','drill-stage-sets-v3.json')]
        paths += [ROOT/'backend/content/client-content-manifest.json']
        before={p:hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
        with contextlib.redirect_stdout(io.StringIO()):builder.build()
        self.assertEqual({p:hashlib.sha256(p.read_bytes()).hexdigest() for p in paths},before)

    def test_question_closure_and_every_rhythm_answer_sound_match(self):
        for game,rows in [('memoryRun',self.memory['excerpts']),('rhythmPuzzle',self.rhythm['rounds'])]:
            ids={q['catalog_id'] for s in self.course['stages'] if s['game']==game for q in s['questions']}
            self.assertEqual(ids,{r['id'] for r in rows})
        tile_map={t['id']:t for t in self.rhythm['tiles']}
        for r in self.rhythm['rounds']:
            actual=sounding(r['solution'],r['solution_ties'],tile_map,F(r['total_duration']),F(r['measure_duration']))
            self.assertEqual(actual,r['rhythm'],r['id'])
            self.assertEqual(actual,[{k:n[k] for k in ('onset','duration')} for n in r['audio']])
            self.assertEqual(len(set(r['choices'])),12)
        self.assertEqual(self.load('memory-groove-v2.json')['catalogSha256'],self.index['assets']['memory-run-v3.json']['sha256'])

    def test_intro_memory_is_musical_two_bar_c_major_at_original_tempo(self):
        stage=next(s for s in self.course['stages'] if s['number']==2)
        sources={s['id']:s for s in self.memory['sources']}
        original={s['id']:s for s in read(RES/'memory-run-v3.json')['sources']}
        self.assertEqual(len(stage['questions']),4)
        for q in stage['questions']:
            source=sources[q['source_id']]
            self.assertEqual((q['bars'],source['fifths'],source['collection']),(2,0,'classical'))
            self.assertEqual(q['bpm'],original[source['originalSourceId']]['quarterBpm'])
            data=(RES/self.index['assets'][source['file']]['file']).read_bytes()
            root=ET.fromstring(data)
            self.assertTrue(all(k.text=='0' for k in root.findall('.//key/fifths')))
            e=next(e for e in self.memory['excerpts'] if e['id']==q['catalog_id'])
            self.assertLessEqual(e['attacks'],8)
        first_rhythm=next(s for s in self.course['stages'] if s['number']==3)
        for q in first_rhythm['questions']:
            r=next(r for r in self.rhythm['rounds'] if r['id']==q['catalog_id'])
            self.assertEqual(r['meter'],dict(numerator=4,denominator=4))
            self.assertGreater(len({n['duration'] for n in r['rhythm']}),1)

    def test_g2_third_answer_shows_audibly_equivalent_dotted_quarter_tie(self):
        q=next(s for s in self.course['stages'] if s['number']==12)['questions'][2]
        r=next(r for r in self.rhythm['rounds'] if r['id']==q['catalog_id'])
        original=next(o for o in read(RES/'rhythm-puzzle-v4.json')['rounds'] if o['id']==r['source_round_id'])
        self.assertEqual(r['rhythm'],original['rhythm'])
        self.assertEqual(r['audio'],original['audio'])
        self.assertEqual(r['solution_ties'],['9/2'])
        self.assertEqual([p['start'] for p in r['solution'] if F(p['start'])>=3],['3','9/2'])

    def test_musescore_geometry_and_meter_coverage(self):
        bank=self.load('rhythm-engraving-v4.json')
        self.assertEqual(bank['catalog_sha256'],self.index['assets']['rhythm-puzzle-v4.json']['sha256'])
        for drawing in bank['tiles'].values():
            self.assertEqual(drawing['height'],98)
            self.assertTrue(all(p['kind'] in {'Note','Rest','Stem','Hook','NoteDot','Beam','Tie','Tuplet'} for p in drawing['paths']))
        glyphs=read(RES/'notation-meters-v1.json')['glyphs']
        meters={(r['meter']['numerator'],r['meter']['denominator']) for r in self.rhythm['rounds']}
        meters|={(s['beats'],s['beatType']) for s in self.memory['sources']}
        for n,d in meters:
            ops=glyphs[f'meter-{n}-{d}']['commands']
            self.assertTrue(ops)
            xs=[c['values'][i] for c in ops for i in range(0,len(c['values']),2)]
            ys=[c['values'][i] for c in ops for i in range(1,len(c['values']),2)]
            self.assertLess(max(xs)-min(xs),32,'Do not include a repeated courtesy signature')
            self.assertLess(max(ys)-min(ys),34)


if __name__=='__main__':unittest.main()
