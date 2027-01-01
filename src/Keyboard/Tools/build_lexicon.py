#!/usr/bin/env python3
"""Build a deterministic, read-only pinyin index from the bundled Apache 2.0 word list."""
import hashlib, math, os, pathlib, sqlite3, sys
from collections import defaultdict
src = pathlib.Path(__file__).resolve().parents[1] / 'Lexicon'
target = pathlib.Path(sys.argv[1])
target.parent.mkdir(parents=True, exist_ok=True)
stage = target.with_name(target.name + '.tmp-' + str(os.getpid()))
source = (src / 'rawdict_utf16_65105_freq.txt').read_bytes()
assert hashlib.sha256(source).hexdigest() == '408700f28a56091fa07f3b849a0f134fbfc71e6b2ae9b3f52973a5b076f599ff'
keypad = str.maketrans('abcdefghijklmnopqrstuvwxyz', '22233344455566677778889999')
mapping = {}
for line in source.decode('utf-16').splitlines():
    word, frequency, rare, *reading = line.split()
    mapping[word,tuple(reading)] = float(frequency) * (0.16 if rare == '1' else 1)
for line in (src / 'extra.tsv').read_text().splitlines():
    if not line or line.startswith('#'): continue
    word, frequency, *reading = line.split()
    assert len(word) == len(reading), word
    mapping[word,tuple(reading)] = float(frequency)
# All ranking and segmenting run on the Mac. The index has no history or user fields.
def index(connection, source_words, digits):
    exact = defaultdict(list)
    partial = defaultdict(list)
    short = defaultdict(list)
    for (word, syllables), freq in sorted(source_words.items(), key=lambda x: (-x[1],x[0])):
        key = ''.join(syllables)
        assert key.isascii() and key.isalpha() and key.islower()
        if digits: key = key.translate(keypad)
        cost = round(1000 * (math.log(max(freq, .001)) - 17.7))
        row = word + ':' + "'".join(syllables) + ':' + str(cost)
        exact[key].append(row)
        if not digits and len(syllables) >= 2:
            initials = ''.join(s[0] for s in syllables)
            if len(short[initials]) < 24: short[initials].append(row)
        # Include both colloquial initials and partially completed final syllables.
        for n in range(1, len(key)):
            prefix = key[:n]
            if len(partial[prefix]) < 10: partial[prefix].append(row)
    for kind, data in [('e',exact), ('p',partial), ('s',short)]:
        connection.executemany('INSERT INTO idx VALUES(?, ?)',
            ((kind+code, '\n'.join(data[code])) for code in sorted(data)))
    return len(exact)
connection = sqlite3.connect(stage)
try:
    connection.executescript("""
      PRAGMA page_size=4096;
      PRAGMA journal_mode=OFF;
      PRAGMA user_version=1;
      CREATE TABLE idx(code TEXT PRIMARY KEY, entries TEXT NOT NULL) WITHOUT ROWID;
    """)
    alpha = index(connection,mapping,False)
    numeric = index(connection,mapping,True)
    connection.commit()
    assert connection.execute('PRAGMA integrity_check').fetchone() == ('ok',)
finally:
    connection.close()
stage.replace(target)
print("entries=%d alphabet=%d numeric=%d bytes=%d" % (len(mapping), alpha, numeric, target.stat().st_size))
