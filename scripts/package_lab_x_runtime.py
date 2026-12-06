#!/usr/bin/env python3
"""Copy the explicit, credential-free Lab refresh runtime into an isolated checkout."""
import argparse
import hashlib
import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    files = [p.relative_to(ROOT) for p in (ROOT / 'scripts/nba_x').glob('*.py')]
    files += [Path('scripts/nba_x/refresh.sh')]
    files += [p.relative_to(ROOT) for p in (ROOT / 'scripts/nba_x/fixtures').glob('*') if p.is_file()]
    files += [Path('scripts') / name for name in ['mlb_bdl.py', 'nfl_bdl.py', 'nhl_bdl.py', 'sync_lab_x_lists.py']]
    configs = ['nba-teams.json', 'nba-x.json', 'nfl-teams.json', 'nhl-teams.json',
               'mlb-lab-teams.json', 'mlb-teams.json', 'lab-x-lists.json']
    files += [Path('config') / name for name in configs]
    # Tests verify that the native registry inputs match the runtime inputs.
    files += [Path('ios/Hub Ball/Hub Ball/NBA') / name for name in configs if name in
              ['nba-teams.json', 'nfl-teams.json', 'nhl-teams.json', 'mlb-lab-teams.json']]
    records = []
    for path in sorted(files):
        source, target = ROOT / path, args.destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
        records.append(dict(path=str(path), sha256=hashlib.sha256(source.read_bytes()).hexdigest()))
    (args.destination / 'manifest.json').write_text(json.dumps(records, indent=2) + '\n')
    print(f'Packaged {len(records)} explicit runtime files; no environment or app source files copied.')


if __name__ == '__main__':
    main()
