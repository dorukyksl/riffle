# Contributing to Riffle

Bug reports, translations and code are all welcome. For a question, the [help page](https://appriffle.com/help) may already have the answer; if not, write to help@appriffle.com.

## Reporting a bug

[Open an issue](https://github.com/dorukyksl/riffle/issues/new/choose) and say what you did, what you expected and what happened. These help most:

- Riffle's version (Settings → About) and your macOS version
- the layout, and how many displays and desktops you use
- the app whose window behaves differently, if it's only one
- the last lines of `~/Library/Logs/Riffle/riffle.log`. The log never contains window titles and names apps only by bundle identifier, but read it before you post it.

Screenshots of the switcher show your window titles and previews. Check them before you attach one.

If you think you've found a security problem, don't open an issue: write to help@appriffle.com.

## Suggesting something

Open an issue before you write a larger change, so we can agree on it first. Riffle tries to stay a window switcher, so ideas that make switching faster or clearer fit best.

## Building it

You need a Mac with macOS 26 or later and Xcode 26. No certificate is needed.

```bash
./Scripts/build.sh --install   # builds Riffle and puts it in Applications
./Scripts/test.sh              # everything CI checks
./Scripts/test.sh unit l10n    # only the unit tests and the translations
```

Without a certificate the app is signed ad hoc, and macOS asks for Accessibility again after each build. To look at the layouts without giving any permission, use `--mock` (see [Development](README.md#development)).

## Sending a change

- Keep a pull request to one thing, and say why it's needed.
- Add a test for what you fix or add, where it can be tested. The layout, the search and the window filter all can.
- Run `./Scripts/test.sh` before you send it.
- Text people see is written as a Turkish and English pair, `L.t("Ayarlar", "Settings")`. If you don't speak Turkish, write the English twice and say so in the pull request. A new text also needs its translations: leave them out if you can't write them, and the check will list what's missing for us to fill in.
- Pictures and tests use made-up windows, never real ones.

## Translations

Each language is one file in `Localization/`. Correct the text there, then run:

```bash
python3 Scripts/l10n.py generate
python3 Scripts/l10n.py check
```

Commit both the JSON and the Swift table it makes. Corrections from people who speak the language are especially welcome.

The website's translations are in `Scripts/site-languages/words/`, one file per language, with a note on every text in `en.json`. To add or correct one (here Swedish):

```bash
python3 Scripts/site-languages/build.py new sv               # makes sv.json, or adds the texts it lacks
python3 Scripts/site-languages/build.py check sv             # what's missing or broken
python3 Scripts/site-languages/build.py preview sv /tmp/sv   # a copy of the site to look at
python3 Scripts/site-languages/build.py build                # writes the pages in website/
```

Use the words the app uses in `Localization/`. The pages in other languages are generated from the English ones, so don't edit them by hand; after a change to `index.html`, `alttab-alternative.html`, one of the four guides or `site.js`, run `words`, give the new texts a note, and `check` lists what each language has to catch up on. A language can do without a guide: until one of its texts is translated, the page and its links are left out.

## License

Riffle is under the [GNU General Public License, version 3](LICENSE). By sending a change you agree to share it under the same license. Everyone taking part is expected to follow the [code of conduct](CODE_OF_CONDUCT.md).
