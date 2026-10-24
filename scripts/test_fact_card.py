import copy, json, tempfile, unittest
from pathlib import Path
from story_content import validate_payload, validate_tree
from publish_story import stage
from featured_story import validate_tree as validate_featured

ROOT = Path(__file__).resolve().parents[1]

class FactCardTests(unittest.TestCase):
    def setUp(self):
        self.path = ROOT/'docs/stories/misiorowski-first-pitch.json'
        self.story = json.loads(self.path.read_text())

    def test_approved_fact_stages_with_capability_eight(self):
        with tempfile.TemporaryDirectory() as directory:
            catalog = stage(self.path,Path(directory),self.story['body'],[158,139])
            entry = catalog['stories'][0]
            self.assertEqual(entry['minimumRendererVersion'],8)
            self.assertEqual(validate_tree(Path(directory)),catalog)
            self.assertEqual(self.story['headline'],'103.5 mph.')
            self.assertEqual(self.story['subheadline'],'On his first pitch.')
            self.assertEqual(self.story['footnote'],'Pitch tracking began in 2008.')
            with self.assertRaises(ValueError): validate_payload(self.story,{**entry,'minimumRendererVersion':7})

    def test_no_hidden_chart_actions_or_playback_are_accepted(self):
        for field,value in [('chart',{}),('durationSeconds',1),('actions',[]),('html','<script/>'),('url','https://example.com')]:
            with self.subTest(field=field), self.assertRaises(ValueError): validate_payload({**self.story,field:value})

    def test_bounds_provenance_and_versions(self):
        mutations = [lambda p:p.update(body=''),lambda p:p.update(body='x'*801),lambda p:p.update(footnote='x'*301),lambda p:p.update(rendererVersion=2),lambda p:p.update(rendererVersion=True),lambda p:p.update(sources=[]),lambda p:p['sources'][0].update(url='javascript:alert(1)'),lambda p:p['sources'][0].update(url='https://user:password@example.com'),lambda p:p['sources'][0].update(retrievedAt='2026-10-24T12:00:00.1Z')]
        for change in mutations:
            story=copy.deepcopy(self.story);change(story)
            with self.subTest(story=story),self.assertRaises((ValueError,KeyError)):validate_payload(story)

    def test_featured_bundle_is_gated_and_not_a_chart(self):
        import base64
        value=json.loads((ROOT/'ios/Hub Ball/Hub Ball/featured-preview.json').read_text())
        self.assertEqual(value['manifest']['minimumBuild'],133)
        self.assertEqual(value['manifest']['entry']['minimumRendererVersion'],8)
        self.assertFalse(value['qaOpeningReplay'])
        self.assertEqual(json.loads(base64.b64decode(value['payloadBase64'])),self.story)

if __name__=='__main__':unittest.main()
