"""The installed course is a small, hash-verified closure, not the whole bank."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import build_installed_minigames as builder
from app_content_policy import allowed_files


class InstalledMinigamesTests(unittest.TestCase):
    def setUp(self):
        self.resources=builder.RES
        self.index=json.loads((self.resources/builder.INDEX).read_text(encoding='utf-8'))

    def load(self,logical):
        return json.loads((self.resources/self.index['assets'][logical]['file']).read_text(encoding='utf-8'))

    def test_every_installed_dependency_is_hash_verified_and_kept_by_slim_policy(self):
        allowed=allowed_files()
        total=0
        for logical,entry in self.index['assets'].items():
            self.assertEqual(Path(logical).name,logical)
            self.assertEqual(Path(entry['file']).name,entry['file'])
            data=(self.resources/entry['file']).read_bytes()
            self.assertEqual(len(data),entry['size_bytes'])
            self.assertEqual(hashlib.sha256(data).hexdigest(),entry['sha256'])
            # v1 remains a reproducible legacy fixture; only the latest pack
            # belongs in a new device installation.
            if not (self.resources/'installed-minigames-v2.json').exists():
                self.assertIn(entry['file'],allowed)
            total+=len(data)
        self.assertLess(total,2*1024*1024)
        self.assertNotIn('memory-run-v3.json',allowed)
        self.assertNotIn('rhythm-puzzle-v4.json',allowed)
        self.assertNotIn('practice-catalog.json',allowed)

    def test_fixed_course_keeps_exact_questions_sources_and_notation(self):
        course=self.load('drill-stage-sets-v3.json')
        memory=self.load('memory-run-v3.json'); rhythm=self.load('rhythm-puzzle-v4.json')
        ink=self.load('rhythm-engraving-v4.json'); groove=self.load('memory-groove-v2.json')
        self.assertEqual(course,json.loads((self.resources/'drill-stage-sets-v3.json').read_text(encoding='utf-8')))
        for game,rows in [('memoryRun',memory['excerpts']),('rhythmPuzzle',rhythm['rounds'])]:
            ids={q['catalog_id'] for s in course['stages'] if s['game']==game for q in s['questions']}
            self.assertEqual(ids,{r['id'] for r in rows})
        self.assertEqual({e['sourceId'] for e in memory['excerpts']},{s['id'] for s in memory['sources']})
        for source in memory['sources']:
            self.assertEqual(self.index['assets'][source['file']]['sha256'],source['sha256'])
        self.assertEqual(groove['catalogSha256'],self.index['assets']['memory-run-v3.json']['sha256'])
        self.assertEqual(ink['catalog_sha256'],self.index['assets']['rhythm-puzzle-v4.json']['sha256'])
        needed={p['tile_id'] for r in rhythm['rounds'] for p in r['solution']}
        needed.update(t for r in rhythm['rounds'] for t in r['choices'])
        self.assertEqual(needed,{t['id'] for t in rhythm['tiles']})
        self.assertEqual(needed,set(ink['tiles']))

    def test_server_accepts_the_exact_installed_rhythm_version_without_replacing_the_original(self):
        entry=self.index['assets']['rhythm-puzzle-v4.json']
        data=(self.resources/entry['file']).read_bytes()
        self.assertEqual(data,(builder.CONTENT/entry['file']).read_bytes())
        manifest=json.loads((builder.CONTENT/'client-content-manifest.json').read_text(encoding='utf-8'))
        self.assertEqual(manifest['assets'][entry['file']]['sha256'],entry['sha256'])
        self.assertEqual(self.load('rhythm-puzzle-v4.json')['version'],'rhythm-puzzle-installed-v1')
        self.assertEqual(json.loads((builder.CONTENT/'rhythm-puzzle-v4.json').read_text(encoding='utf-8'))['version'],'rhythm-puzzle-v4')

    def test_immutable_conflict_fails_before_writing_any_destination(self):
        with tempfile.TemporaryDirectory(prefix='installed-pack-') as tmp:
            resources=Path(tmp)/'resources'; content=Path(tmp)/'content'
            resources.mkdir(); content.mkdir()
            names={'drill-stage-sets-v3.json','memory-run-v3.json','memory-groove-v2.json','rhythm-puzzle-v4.json','rhythm-engraving-v4.json'}
            names.update(s['file'] for s in self.load('memory-run-v3.json')['sources'])
            for name in names: shutil.copyfile(self.resources/name,resources/name)
            (content/'rhythm-puzzle-installed-v1.json').write_bytes(b'previous immutable asset')
            def files(): return {str(p.relative_to(tmp)):p.read_bytes() for p in Path(tmp).rglob('*') if p.is_file()}
            before=files()
            with patch.object(builder,'RES',resources),patch.object(builder,'CONTENT',content):
                with self.assertRaisesRegex(ValueError,'immutable'): builder.build()
            self.assertEqual(files(),before)

    def test_hash_pinned_files_keep_lf_even_on_windows_checkouts(self):
        paths=[str((self.resources/e['file']).relative_to(builder.ROOT)).replace('\\','/') for e in self.index['assets'].values()]
        paths.append('backend/content/rhythm-puzzle-installed-v1.json')
        # Binary NUL records avoid Python's Windows stdin CRLF translation.
        raw=subprocess.check_output(['git','check-attr','-z','--stdin','eol'],
            input=('\0'.join(paths)+'\0').encode('utf-8'),cwd=builder.ROOT).split(b'\0')
        attributes=list(zip(raw[0::3],raw[1::3],raw[2::3]))
        self.assertEqual(len(attributes),len(paths))
        self.assertTrue(all(attr==b'eol' and value==b'lf' for _,attr,value in attributes),attributes)


if __name__=='__main__': unittest.main()
