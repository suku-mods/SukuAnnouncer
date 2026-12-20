# SukuAnnouncer

An arena-shooter announcer for Touhou Sukusuku Racing.

## Assets

The voice lines are not included: they may be copyrighted. Without them the
calls still show as big text on screen.

To add voice lines, put them in `<game>/mods/suku_announcer/assets/`, named
after the line, as `.ogg`, `.mp3` or `.wav` (`double_kill.mp3`, `godlike.ogg`...).

Only lines with a file are called, and the next one moves up. The names:

- `first_blood`
- `double_kill`
- `triple_kill`
- `mega_kill`
- `monster_kill`
- `mayhem`
- `rampage`
- `carnage`
- `killing_spree`
- `dominating`
- `massacre`
- `godlike`
- `ownage`

## Installation

> [!IMPORTANT]
> Needs [SukuLoader](https://github.com/suku-mods/SukuLoader/releases) 0.1.0 or newer.

Unzip the release zip into the game folder (`mods/suku_announcer/`) or copy
this folder to `<game>/mods/suku_announcer/`.

## AI disclosure

Most of the code and docs here were written with an AI assistant. The ideas, design decisions and playtesting are human.

Contributions are welcome whether you use AI tools or not; either way, test your change in the game and say how you checked it.

## License

MIT, see [LICENSE](LICENSE).

Touhou Project is by Team Shanghai Alice; Touhou Sukusuku Racing belongs to
its developers. This is an unofficial fan project, not affiliated with
either, and contains none of the game's files.
