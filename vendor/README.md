# Vendored build intermediates

These files keep CI and local builds light (no C++ toolchain, no ~380 MB of
upstream downloads on the default path).

| File | Purpose |
|------|---------|
| `fasttext` | Prebuilt linux-x64 fastText 0.9.2 binary (static libstdc++/libgcc) |
| `lid.176.ftz` | Compressed 176-language ID model (~917 KB; replaces 126 MB `.bin`) |
| `languagetool-en-zh.tgz` | Pruned LanguageTool 6.6 tree (`en`+`zh`, with es/ca/pt stubs) |

Refresh after changing language set or toolchain:

```bash
BUILD_FULL=1 BUNDLE_LANGUAGES=en,zh ./build.sh
# build.sh rewrites vendor/languagetool-en-zh.tgz (+ copies fasttext / model)
git add vendor && git commit -m "Refresh vendor intermediates"
```
