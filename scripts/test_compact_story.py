import copy,json,tempfile,unittest
from pathlib import Path
from publish_story import stage
from story_content import validate_payload,validate_tree
ROOT=Path(__file__).resolve().parents[1]
class CompactStoryTests(unittest.TestCase):
    def setUp(self):
        self.path=ROOT/'ios/Hub Ball/HubBallTests/Fixtures/compact-ohtani.json'
        self.story=json.loads(self.path.read_text())
    def test_exact_counts_and_staging_capability(self):
        validate_payload(self.story)
        with tempfile.TemporaryDirectory() as directory:
            catalog=stage(self.path,Path(directory),'Compact native chart',[119])
            entry=catalog['stories'][0]
            self.assertEqual(entry['minimumRendererVersion'],7)
            self.assertEqual(validate_tree(Path(directory)),catalog)
            with self.assertRaises(ValueError):validate_payload(self.story,{**entry,'minimumRendererVersion':6})
    def test_bad_counts_styles_and_motion_rejected(self):
        mutations=[lambda s:s['compactBars']['categories'][0]['before'].update(hits=108),
                   lambda s:s['compactBars']['categories'][0]['before'].update(atBats=0),
                   lambda s:s['compactBars']['categories'][0]['after'].update(hits=True),
                   lambda s:s['compactBars'].update(style='execute'),
                   lambda s:s['compactBars'].update(numberFormat='innings'),
                   lambda s:s['chart'].update(durationSeconds=3),
                   lambda s:s['chart']['series'][0].update(color='coral'),
                   lambda s:s['chart']['series'][0]['points'][0].update(y=float('nan')),
                   lambda s:s['chart'].update(sequence={'secondsPerSeries':1})]
        for mutate in mutations:
            with self.subTest(mutation=mutate):
                story=copy.deepcopy(self.story);mutate(story)
                with self.assertRaises(ValueError):validate_payload(story)
if __name__=='__main__':unittest.main()
