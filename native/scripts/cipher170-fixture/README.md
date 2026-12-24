# CipherSolver extraction fixture (build 170)

Synthetic classic/second-generation player JS proving
`CipherSolver.extractBundle` finds the decipher function, its
helper object, and the `n` transform (array-indexed and named),
and that evaluating the extracted bundle produces the expected
transforms. These fixtures are hand-written shapes, NOT real
YouTube player code, and they do NOT prove the modern
string-table-obfuscated player (probe Dec 24: player e03ac44d,
classic regexes match 0) extracts — that gap is named in
`CipherSolver.swift` and only phone diag `cipher-solved > 0`
closes it.

Run on a Mac (no swiftc on the Linux VM):

```sh
cd native/scripts/cipher170-fixture
swiftc ../../THEMIS/CipherSolver.swift \
       ../../THEMIS/PlaybackRoute.swift main.swift -o fixture
./fixture fixture-classic.js ABCDEFGHIJ HGFEACBD abc123 321cbax
./fixture fixture-decl.js ABC CBA abc bcd
./fixture fixture-arrow.js ABC CBA abc abcz
```

All three must print `PASS` and exit 0. This directory is outside the
`project.yml` source glob (`THEMIS/`, `Shared/`), so nothing here
ships in the app.
