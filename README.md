# LanguageTool HTTPS server — deployable

Build a **self-contained `tar.gz`** that deploys the
[LanguageTool embedded HTTP server](https://dev.languagetool.org/http-server) (v6.6)
on a small VPS behind an **nginx TLS reverse proxy**, with **fastText** language
detection. Target: 1 vCPU / 2 GB RAM / 20 GB disk, Debian 13, existing SSL cert.
Default languages: **English + Chinese**.

## Get the tarball

### From GitHub (recommended — no local build)

The [`Build & ship tarball`](.github/workflows/release.yml) workflow builds it in CI:

- **Tagged release:** push a tag and a GitHub Release is created with the
  `.tar.gz` (+ `.sha256`) attached:

  ```bash
  git tag v1.0.0 && git push origin v1.0.0
  # -> Releases page has languagetool-server-6.6-linux-x64.tar.gz
  ```

- **Manual run:** Actions tab → *Build & ship tarball* → *Run workflow*. The
  tarball is uploaded as a downloadable build artifact (fill in `release_tag` to
  also publish a Release).

CI uses committed `vendor/` intermediates (fastText binary, compressed
`lid.176.ftz`, pruned LanguageTool tree), so the runner needs no C++ toolchain
and no ~380 MB of upstream downloads.

### Build locally

Host needs: `bash curl tar unzip sha256sum` (+ internet only if `vendor/` is
incomplete). Optional for a from-scratch rebuild: `git g++ make`.

```bash
./build.sh
# -> dist/languagetool-server-6.6-linux-x64.tar.gz
#
# BUILD_FULL=1 ./build.sh   # ignore vendor/, download fat LT + compile fastText
```

## Deploy on the VPS (as root)

```bash
tar xzf languagetool-server-6.6-linux-x64.tar.gz
cd languagetool-server
sudo ./install.sh \
  --domain uscn2.12888888.xyz \
  --cert   /etc/ssl/uscn2.12888888.xyz/fullchain.pem \
  --key    /etc/ssl/uscn2.12888888.xyz/private.key
```

See [`deploy/BUNDLE_README.md`](deploy/BUNDLE_README.md) for flags and operations.

## Repo layout

```
build.sh                 # produces the tarball (prefers vendor/)
vendor/                  # committed intermediates (keeps CI light)
deploy/install.sh        # installer shipped inside the tarball
deploy/prune-languages.sh
deploy/templates/
```

## Design notes

- **Languages:** default `en,zh`. LanguageTool never unloads dictionaries;
  pruning + systemd `MemoryMax` prevent OOM freezes on 2 GB RAM.
- **Vendor intermediates:** prebuilt `fasttext`, `lid.176.ftz` (~1 MB compressed
  model instead of 126 MB `.bin`), and a pruned LanguageTool tree so GitHub
  Actions skips compiling and large downloads.
- **No n-grams** (would need 4 GB+ RAM / ~15 GB disk).
