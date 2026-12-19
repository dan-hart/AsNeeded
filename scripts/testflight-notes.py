#!/usr/bin/env python3
"""Render one local What to Test file from the 1.4 change ledger. Never uploads."""
import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LEDGER = 'docs/maintenance/testflight-1.4-changes.md'
BASELINE = 'refs/tags/1.3.0'


def git(*args):
	return subprocess.check_output(['git', '-C', str(ROOT), *args], text=True).strip()


def source(args):
	if args.draft:
		return (ROOT / LEDGER).read_text(encoding='utf-8'), 'working-tree draft'
	rev = git('rev-parse', '--verify', '--end-of-options', f'{args.ref}^{{commit}}')
	git('merge-base', '--is-ancestor', BASELINE, rev)
	return git('show', f'{rev}:{LEDGER}'), rev


def rewrite(text):
	result = subprocess.run(
		['danvoice', '-c', 'generic', '--tone', 'friendly', '--candidates', '1', '--quiet'],
		input=text, text=True, capture_output=True, timeout=120,
	)
	if result.returncode != 0:
		raise ValueError('Danvoice failed; no new notes were saved.')
	line = re.sub(r'^(?:[-*•]|\d+\.)\s+', '', ' '.join(result.stdout.split()))
	if not line:
		raise ValueError('Danvoice returned an empty bullet; no new notes were saved.')
	return line


def main():
	parser = argparse.ArgumentParser(description=__doc__)
	mode = parser.add_mutually_exclusive_group(required=True)
	mode.add_argument('--draft', action='store_true', help='Use the working-tree ledger, not for upload.')
	mode.add_argument('--build', help='Exact verified 1.4.0 build number.')
	parser.add_argument('--ref', help='Exact archive source revision, from the release receipt.')
	parser.add_argument('--output-dir', type=Path, required=True, help='Private directory outside the checkout.')
	args = parser.parse_args()
	if args.draft and args.ref:
		parser.error('--draft does not accept --ref.')
	if args.build is not None and (not re.fullmatch(r'[1-9][0-9]*', args.build) or not re.fullmatch(r'[0-9a-fA-F]{40}', args.ref or '')):
		parser.error('--build requires a numeric build and a full source commit SHA in --ref.')
	out = args.output_dir.resolve()
	if out == ROOT or ROOT in out.parents:
		parser.error('Save generated notes outside the checkout.')

	try:
		ledger, rev = source(args)
		_, heading, checks = ledger.partition('\n## Tester checks\n')
		bullets = [line[2:] for line in checks.split('\n## ', 1)[0].splitlines() if line.startswith('- ')]
		if not heading or not bullets:
			raise ValueError('No tester checks found in the change ledger.')
		stem = 'DRAFT-what-to-test' if args.draft else f'build-{args.build}-{rev[:12]}-what-to-test'
		destination = out / f'{stem}.txt'
		if destination.exists():
			raise ValueError(f'{destination.name} already exists; choose a fresh output directory.')
		notes = '\n'.join(f'• {rewrite(bullet)}' for bullet in bullets) + '\n'
		out.mkdir(parents=True, exist_ok=True)
		with destination.open('x', encoding='utf-8') as stream:
			stream.write(notes)
	except (OSError, ValueError, subprocess.SubprocessError) as error:
		print(f'What to Test: {error}', file=sys.stderr)
		return 1
	print(f'{len(bullets)} Danvoice bullets from {rev}: {destination}')
	return 0


if __name__ == '__main__':
	sys.exit(main())
