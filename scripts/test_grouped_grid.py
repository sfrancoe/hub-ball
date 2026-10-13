import copy,json,tempfile,unittest
from pathlib import Path
from publish_story import stage
from story_content import validate_payload,decode,PAYLOAD_LIMIT

ROOT=Path(__file__).resolve().parents[1]
FIXTURE=ROOT/'ios/Hub Ball/HubBallTests/Fixtures/grouped-at-bats.json'
class GroupedGridTests(unittest.TestCase):
    def story(self):return decode(FIXTURE.read_bytes(),PAYLOAD_LIMIT)
    def test_exact_counts_and_local_staging_gate(self):
        s=validate_payload(self.story());self.assertEqual(sum(g['atBats'] for g in s['groups']),26);self.assertEqual(sum(g['hits'] for g in s['groups']),2)
        with tempfile.TemporaryDirectory() as tmp:
            catalog=stage(FIXTURE,Path(tmp),'Pages2for3; others0for23.',[119],'2026-10-13T12:40:12Z')
            self.assertEqual(catalog['stories'][0]['minimumRendererVersion'],6)
            self.assertEqual(catalog['stories'][0]['fallback'],s['payoff'])
    def test_invalid_content(self):
        changes=[lambda s:s['groups'][0].update(atBats=-1),lambda s:s['groups'][0].update(hits=4),lambda s:s['groups'][0].update(hits=True),lambda s:s['groups'][0].update(revealStartSeconds=4),lambda s:s.update(unit='out'),lambda s:s.update(durationSeconds=float('inf')),lambda s:s['sources'][0].update(url='javascript:bad'),lambda s:s['groups'][1].update(id='pages')]
        for mutate in changes:
            with self.subTest(mutate=mutate):
                s=self.story();mutate(s)
                with self.assertRaises(ValueError):validate_payload(s)
    def test_wrong_minimum_rejected(self):
        s=self.story();entry={k:s[k] for k in ['id','title','renderer','rendererVersion']};entry['minimumRendererVersion']=5
        with self.assertRaises(ValueError):validate_payload(s,entry)
if __name__=='__main__':unittest.main()
