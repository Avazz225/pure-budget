# Store release

## Images

    tool/store/screenshots.sh de en

Draws real app pages with sample data (no device, no ads), then frames them.
Texts and sample names per language are in `strings.json`; a new language only
needs an entry there. The sample household stays within the free version, the
forecast is marked as Pro. Needs Python 3 with Pillow and
fontconfig (`fc-match`, for the arrow that Roboto lacks); fonttools, Noto Sans CJK
and Noto Sans Devanagari for hi, ja, ko and zh.

Google Play images go to `fastlane/metadata/android/<locale>/images`, Windows
images to `build/store/windows` and App Store images (iPhone 1320×2868, iPad
2064×2752, Mac 2880×1800) to `build/store/apple/<device>/<App Store locale>`.
All are generated and not committed.

On macOS, `/bin/bash` drops `DYLD_*` variables, so a Homebrew Raqm is not found
for Hindi there: run `compose.py hi …` directly with
`DYLD_FALLBACK_LIBRARY_PATH=/opt/homebrew/lib`.

## Texts

`fastlane/metadata/android/<locale>`, checked by `tool/store/check_metadata.py`
(`--all` requires all 14 languages).

## Google Play

    bundle config set --local path vendor/bundle && bundle install
    export PLAY_JSON_KEY=/path/outside/the/repository.json

    bundle exec fastlane versions                  # before the first upload
    bundle exec fastlane backup                    # always first
    bundle exec fastlane listing                   # images:false, version:47 during a staged release
    bundle exec fastlane internal                  # symbols:/path/native-debug-symbols.zip
    bundle exec fastlane launch                    # version, texts and images together, to all users
    bundle exec fastlane production rollout:0.1    # then 0.5 and 1.0

`listing`, `internal`, `launch` and `production` only validate. `real:true` sends the
changes after a confirmation.
