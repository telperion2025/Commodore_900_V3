# Running everything on both boot ROMs

Every emulator, game and program workflow can run on either boot ROM:

- `real`: the Commodore EPROM dumps, fetched at runtime by
  `tools/fetch_roms.sh` with pinned MD5s. Never committed, never published.
- `synthetic`: the clean-room ROM from
  [Commodore_900_synthrom](https://github.com/telperion2025/Commodore_900_synthrom),
  assembled from source by the same script.

The switch is one environment variable, read by `tools/fetch_roms.sh`:

```sh
C900_ROM=synthetic bash tools/fetch_roms.sh   # clean-room ROM
bash tools/fetch_roms.sh                      # real EPROMs (default)
```

Both land at the same file names in `assets/roms/`, so every test, tool and
game factory picks them up unchanged; switching overwrites the other pair.

## In a workflow

Existing workflows that already call `tools/fetch_roms.sh` need only a matrix
and the env var on the job, plus a per-ROM artifact name:

```yaml
jobs:
  game:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        rom: [real, synthetic]
    env:
      C900_ROM: ${{ matrix.rom }}
    steps:
      ...
      - uses: actions/upload-artifact@v4
        with:
          name: game-${{ matrix.rom }}-${{ github.run_id }}
```

New workflows can use the shared setup action instead of copying the FPC,
ROM and Vol3 steps (see `bigdisk.yml`):

```yaml
      - uses: actions/checkout@v4
      - uses: ./.github/actions/c900-setup
        with:
          rom: ${{ matrix.rom }}
          vol3: true
```

A workflow in another repository (for example game sources in
Commodore_900_software) checks this repository out as the harness and points
the action at it:

```yaml
      - uses: actions/checkout@v4                       # the game sources
      - uses: actions/checkout@v4
        with:
          repository: telperion2025/Commodore_900_V3
          path: c900
      - uses: telperion2025/Commodore_900_V3/.github/actions/c900-setup@main
        with:
          rom: ${{ matrix.rom }}
          path: c900
          vol3: true
```
