import unittest
import plistlib
from pathlib import Path
import tempfile
from unittest.mock import patch
import app_store_preflight as preflight


class PrivacyManifestTests(unittest.TestCase):
    def check(self, manifest, source='@AppStorage("favorite") var favorite = ""'):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / "PrivacyInfo.xcprivacy"
            if manifest is not None:
                path.write_bytes(plistlib.dumps(manifest))
            (root / "Preferences.swift").write_text(source)
            with patch.object(preflight, "PRIVACY_MANIFEST", path), patch.object(preflight, "SOURCE_ROOT", root):
                return preflight.check_privacy_manifest()

    def manifest(self, reasons):
        return {"NSPrivacyAccessedAPITypes": [{
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
            "NSPrivacyAccessedAPITypeReasons": reasons,
        }]}

    def test_missing_manifest_fails(self):
        self.assertEqual(self.check(None).status, "FAIL")

    def test_empty_declarations_fail_for_app_storage_and_user_defaults(self):
        for source in ('@AppStorage("favorite") var favorite = ""', 'UserDefaults.standard.string(forKey: "favorite")'):
            self.assertEqual(self.check({"NSPrivacyAccessedAPITypes": []}, source).status, "FAIL")

    def test_app_local_reason_passes(self):
        self.assertEqual(self.check(self.manifest(["CA92.1"])).status, "PASS")

    def test_missing_wrong_or_malformed_reasons_fail(self):
        for reasons in ([], ["INVALID"], "CA92.1"):
            self.assertEqual(self.check(self.manifest(reasons)).status, "FAIL")

    def test_malformed_manifest_structure_fails(self):
        for manifest in ([], {"NSPrivacyAccessedAPITypes": {}}, {"NSPrivacyAccessedAPITypes": ["bad"]}):
            self.assertEqual(self.check(manifest).status, "FAIL")

    def test_no_user_defaults_does_not_require_category(self):
        self.assertEqual(self.check({}, "struct Example {}").status, "PASS")


class EndpointTests(unittest.TestCase):
    def check(self, url, payload):
        with patch.object(preflight, 'discovered_urls', return_value=[url]), patch.object(preflight, 'fetch_url', return_value=(200, payload)):
            return preflight.check_live_endpoints()[0]

    @patch.object(preflight, 'application_configurations', return_value=[{}])
    def test_release_x_feed_rejects_lab_only_and_missing_source_kinds(self, _configs):
        url = 'https://raw.githubusercontent.com/sfrancoe/hub-ball/lab-data/nba-x/data/nba'
        for payload in [b'{"source_kind":"syndication-lab"}', b'{"source_kind":"browser-lab"}', b'{}', b'[]']:
            self.assertEqual(self.check(url, payload).status, 'FAIL')
        allowed = self.check(url, b'{"source_kind":"x-api"}')
        self.assertEqual(allowed.status, 'PASS')
        self.assertEqual(allowed.name, 'X snapshot source')

    @patch.object(preflight, 'release_configurations', return_value=[{
        'CONFIGURATION': 'Release', 'SWIFT_ACTIVE_COMPILATION_CONDITIONS': 'HUB_FOUR_SPORTS HUB_TESTFLIGHT_X_FEEDS'
    }])
    def test_testflight_feed_build_checks_snapshot_source(self, _configs):
        url = 'https://raw.githubusercontent.com/sfrancoe/hub-ball/lab-data/nba-x/data/nba'
        self.assertEqual(self.check(url, b'{"source_kind":"syndication-lab"}').status, 'PASS')
        self.assertEqual(self.check(url, b'{}').status, 'FAIL')

    def test_team_link_beta_does_not_request_lab_snapshots(self):
        url = 'https://raw.githubusercontent.com/sfrancoe/hub-ball/lab-data/nba-x/data/nba'
        with patch.object(preflight, 'discovered_urls', return_value=[url]), patch.object(preflight, 'fetch_url') as fetch:
            self.assertEqual(preflight.check_live_endpoints()[0].status, 'SKIP')
            fetch.assert_not_called()

    def test_news_probes_use_a_team_query_and_require_an_rss_channel(self):
        for url in preflight.RSS_PROBES:
            with patch.object(preflight, 'discovered_urls', return_value=[url]), patch.object(
                preflight, 'fetch_url', return_value=(200, b'<rss><channel/></rss>')
            ) as fetch:
                self.assertEqual(preflight.check_live_endpoints()[0].status, 'PASS')
                self.assertIn('q=', fetch.call_args.args[0])
            self.assertEqual(self.check(url, b'<html><title>Search</title></html>').status, 'FAIL')

    def test_local_sentinels_and_provider_base_make_no_live_request(self):
        for url in {*preflight.LOCAL_SENTINELS, 'https://api.balldontlie.io'}:
            with patch.object(preflight, 'discovered_urls', return_value=[url]), patch.object(preflight, 'fetch_url') as fetch:
                self.assertEqual(preflight.check_live_endpoints()[0].status, 'SKIP')
                fetch.assert_not_called()

    def test_editorial_article_is_html(self):
        url = next(iter(preflight.EDITORIAL_LINKS))
        self.assertEqual(self.check(url, b'<html><head><title>Brewers</title></head></html>').status, 'PASS')
        self.assertEqual(self.check(url, b'not a page').status, 'FAIL')

    def test_testflight_help_is_html_and_uses_html_accept(self):
        for url in ['https://testflight.apple.com/', 'https://testflight.apple.com/a']:
            self.assertEqual(self.check(url, b'<html><title>TestFlight</title></html>').status, 'PASS')
            self.assertEqual(self.check(url, b'{"error":true}').status, 'FAIL')
            with patch.object(preflight.urllib.request, 'urlopen') as opener:
                response = opener.return_value.__enter__.return_value
                response.status = 200; response.read.return_value = b'<html><title>TestFlight</title></html>'
                preflight.fetch_url(url)
                self.assertEqual(opener.call_args.args[0].get_header('Accept'), 'text/html')

    def test_data_endpoint_still_requires_json(self):
        url = 'https://red-sox.netlify.app/api/data/seasons.json'
        self.assertEqual(self.check(url, b'<html><title>Error</title></html>').status, 'FAIL')
        self.assertEqual(self.check(url, b'{"2026": {}}').status, 'PASS')

    def test_configured_data_directory_probes_existing_feed(self):
        for host in ['red-sox.netlify.app', 'api.autumnlane.io']:
            url = f'https://{host}/api/data'
            with patch.object(preflight, 'discovered_urls', return_value=[url]), patch.object(preflight, 'fetch_url', return_value=(200, b'{}')) as fetch:
                self.assertEqual(preflight.check_live_endpoints()[0].status, 'PASS')
                fetch.assert_called_once_with(f'https://{host}/api/data/meta.json')


class NestedApplicationSourceTests(unittest.TestCase):
    def test_nested_app_sources_are_checked_without_sibling_test_sources(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / 'App'
            nested = root / 'Sports' / 'Stats'
            nested.mkdir(parents=True)
            source = nested / 'Client.swift'
            source.write_text('let endpoint = "http://insecure.invalid/stats"\n'
                              'let upstream = "https://statsapi.mlb.com/api/v1/teams"\n')
            tests = Path(directory) / 'AppTests'
            tests.mkdir()
            (tests / 'Fixture.swift').write_text('let fixture = "http://localhost:8765"')
            with patch.object(preflight, 'SOURCE_ROOT', root):
                self.assertEqual(preflight.swift_sources(), [source])
                self.assertEqual(preflight.check_transport_security().status, 'FAIL')
                self.assertEqual(preflight.check_unlicensed_runtime_sources().status, 'FAIL')
                self.assertIn('https://statsapi.mlb.com/api/v1/teams', preflight.discovered_urls())
                self.assertEqual(preflight.check_placeholders().status, 'PASS')

    def test_nested_preferences_require_privacy_declaration(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'Sports').mkdir()
            (root / 'Sports' / 'Preferences.swift').write_text(
                '@AppStorage("selectedSport") var sport = "mlb"')
            manifest = root / 'PrivacyInfo.xcprivacy'
            manifest.write_bytes(plistlib.dumps({'NSPrivacyAccessedAPITypes': []}))
            with patch.object(preflight, 'SOURCE_ROOT', root), patch.object(preflight, 'PRIVACY_MANIFEST', manifest):
                self.assertEqual(preflight.check_privacy_manifest().status, 'FAIL')


class ApplicationIdentityTests(unittest.TestCase):
    def project(self, bundle):
        return {'rootObject': 'root', 'objects': {
            'root': {'targets': ['app', 'tests']},
            'app': {'productType': 'com.apple.product-type.application', 'buildConfigurationList': 'app-list'},
            'tests': {'productType': 'com.apple.product-type.bundle.unit-test', 'buildConfigurationList': 'test-list'},
            'app-list': {'buildConfigurations': ['app-debug', 'app-release']},
            'test-list': {'buildConfigurations': ['test-debug']},
            'app-debug': {'buildSettings': {'PRODUCT_BUNDLE_IDENTIFIER': bundle}},
            'app-release': {'buildSettings': {'PRODUCT_BUNDLE_IDENTIFIER': bundle}},
            'test-debug': {'buildSettings': {'PRODUCT_BUNDLE_IDENTIFIER': 'com.scottfrancoeur.HubBallTests'}},
        }}

    def check(self, bundle):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'project.pbxproj'
            path.write_bytes(plistlib.dumps(self.project(bundle)))
            text = preflight.application_settings_text(path)
            return next(check for check in preflight.check_project_settings(text) if check.name == 'Bundle identifier')

    def test_unit_test_bundle_does_not_poison_app_identity(self):
        self.assertEqual(self.check('com.sfrancoe.HubBall').status, 'PASS')

    def test_wrong_application_bundle_still_fails(self):
        self.assertEqual(self.check('com.sfrancoe.OtherApp').status, 'FAIL')


class FourSportConfigurationTests(unittest.TestCase):
    def configurations(self, origin="https://stats.example.org"):
        return [dict(SWIFT_ACTIVE_COMPILATION_CONDITIONS="$(inherited) HUB_FOUR_SPORTS",
                     HUB_SHARED_STATS_ORIGIN=origin) for _ in range(2)]

    def check(self, configurations, embedded="$(HUB_SHARED_STATS_ORIGIN)"):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "Info.plist"
            path.write_bytes(plistlib.dumps({"HUB_SHARED_STATS_ORIGIN": embedded}))
            return preflight.check_four_sport_configuration(configurations, path)

    def test_legacy_mlb_project_does_not_require_four_sport_origin(self):
        self.assertEqual(self.check([{}, {}]).status, "SKIP")

    def test_same_https_origin_and_embedding_passes(self):
        for origin in ("https://stats.example.org", "https://stats.example.org/"):
            with self.subTest(origin=origin):
                self.assertEqual(self.check(self.configurations(origin)).status, "PASS")
        configurations = self.configurations()
        configurations[0]["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = ["$(inherited)", "HUB_FOUR_SPORTS"]
        self.assertEqual(self.check(configurations).status, "PASS")

    def test_scoped_beta_feed_matches_the_native_route_contract(self):
        host = "https://private.hubballfeeds.app/private/"
        self.assertEqual(self.check(self.configurations(host + "a" * 48)).status, "PASS")
        for origin in (host + "a" * 47, host + "a" * 48 + "/", host + "x" * 48,
                       "https://other.example.org/private/" + "a" * 48):
            self.assertEqual(self.check(self.configurations(origin)).status, "FAIL")

    def test_missing_inconsistent_or_private_configuration_fails(self):
        configurations = self.configurations()
        del configurations[1]["HUB_SHARED_STATS_ORIGIN"]
        self.assertEqual(self.check(configurations).status, "FAIL")
        configurations = self.configurations()
        configurations[1]["HUB_SHARED_STATS_ORIGIN"] = "https://other.example.org"
        self.assertEqual(self.check(configurations).status, "FAIL")
        configurations = self.configurations()
        configurations[1]["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "$(inherited)"
        self.assertEqual(self.check(configurations).status, "FAIL")
        configurations = self.configurations()
        configurations[0]["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] += " HUB_NBA_PROTOTYPE"
        self.assertEqual(self.check(configurations).status, "FAIL")

    def test_local_insecure_credentialed_and_non_origin_values_fail(self):
        for origin in ("", "http://stats.example.org", "https://localhost", "https://127.0.0.1",
                       "https://[::1]", "https://10.0.0.2", "https://host.local", "https://invalid.invalid",
                       "https://host", "https://stats.example.org/api", "https://stats.example.org?token=secret",
                       "https://stats.example.org#fragment", "https://stats.example.org?",
                       "https://stats.example.org#", "https://name:secret@stats.example.org",
                       "https://stats.example.org:bad", "https://stats. example.org"):
            with self.subTest(origin=origin):
                self.assertEqual(self.check(self.configurations(origin)).status, "FAIL")

    def test_unembedded_or_hardcoded_info_origin_fails(self):
        for embedded in ("", "https://stats.example.org", "$(HUB_OTHER_ORIGIN)"):
            with self.subTest(embedded=embedded):
                self.assertEqual(self.check(self.configurations(), embedded).status, "FAIL")


if __name__ == '__main__':
    unittest.main()
