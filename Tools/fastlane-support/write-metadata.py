#!/usr/bin/env python3
"""Writes fastlane/metadata (the App Store texts) from APP_STORE_SUBMISSION.md, the one place they are edited.
Checks App Store Connect's limits. Run it after changing the texts there: python3 Tools/fastlane-support/write-metadata.py"""
import os, sys
os.chdir(os.path.join(os.path.dirname(__file__), '..', '..'))
src = open('APP_STORE_SUBMISSION.md').read()

def block(title):
    i = src.index(title); j = src.index('\n## ', i + 1)
    lines = []
    for l in src[i:j].split('\n'):
        if l.startswith('> '): lines.append(l[2:])
        elif l.strip() == '>': lines.append('')
    paras = []
    for p in '\n'.join(lines).strip().split('\n\n'):
        merged = []
        for l in p.split('\n'):
            starts_item = l.startswith('•') or l.isupper()
            # A new sentence after a finished one keeps its own line (e.g. after a list).
            new_line = l[:1].isupper() and merged and merged[-1].rstrip().endswith(('.', '!', '?', ':'))
            if merged and not starts_item and not new_line and not merged[-1].isupper():
                merged[-1] += ' ' + l          # a line wrapped in the Markdown file
            else:
                merged.append(l)
        paras.append('\n'.join(merged))
    return '\n\n'.join(paras)

en = block('## Description (4000) — English')
de = block('## Description — German (optional localization)')
notes = block('## App Review Information')
urls = {'support_url.txt': 'https://petergerov.github.io/pedalbeat/faq.html',
        'marketing_url.txt': 'https://petergerov.github.io/pedalbeat/',
        'privacy_url.txt': 'https://petergerov.github.io/pedalbeat/privacy.html'}
files = {
    'en-US': {'name.txt': 'PedalBeat: Drum & Bass AUv3', 'subtitle.txt': 'Plugin & app, led by one pedal', 'description.txt': en,
              'keywords.txt': 'drum machine,backing track,drummer,beat,guitar,looper,midi,practice,live,audio unit,groove',
              'promotional_text.txt': 'Tap for a fill, hold for the chorus, double tap for the ending. PedalBeat plays drums and bass with you, from one pedal, and the bass follows your chords.',
              'release_notes.txt': 'First App Store release.', **urls},
    'de-DE': {'name.txt': 'PedalBeat: Drum & Bass AUv3', 'subtitle.txt': 'Plugin & App für dein Pedal', 'description.txt': de,
              'keywords.txt': 'drumcomputer,begleitung,schlagzeug,beat,gitarre,looper,midi,üben,live,audio unit,groove,drummer',
              'promotional_text.txt': 'Tippen für einen Fill, halten für den Refrain, doppelt tippen fürs Ende. PedalBeat spielt Drums und Bass mit dir, von einem Pedal aus, und der Bass folgt deinen Akkorden.',
              'release_notes.txt': 'Die erste Version im App Store.', **urls},
}
limits = {'name.txt': 30, 'subtitle.txt': 30, 'keywords.txt': 100, 'promotional_text.txt': 170, 'description.txt': 4000,
          'release_notes.txt': 4000}
base = 'fastlane/metadata'
bad = []
for loc, fs in files.items():
    os.makedirs(f'{base}/{loc}', exist_ok=True)
    for n, t in fs.items():
        if n in limits and len(t) > limits[n]: bad.append(f'{loc}/{n}: {len(t)} > {limits[n]}')
        open(f'{base}/{loc}/{n}', 'w').write(t + '\n')
open(f'{base}/copyright.txt', 'w').write('2026 Petar Gerov\n')
open(f'{base}/primary_category.txt', 'w').write('MUSIC\n')
os.makedirs(f'{base}/review_information', exist_ok=True)
# The phone number App Review may call: fill in by hand (not kept in the repository).
for n, t in {'first_name.txt': 'Petar', 'last_name.txt': 'Gerov', 'email_address.txt': 'pedalbeat@gerov.com', 'notes.txt': notes}.items():
    open(f'{base}/review_information/{n}', 'w').write(t + '\n')
if bad: sys.exit('too long: ' + ', '.join(bad))
print(f'metadata written: en-US description {len(en)}, de-DE {len(de)}, review notes {len(notes)} characters')
