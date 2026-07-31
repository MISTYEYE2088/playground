# LanguageTool HTTPS server — deployable

Build a **self-contained `tar.gz`** that deploys the
[LanguageTool embedded HTTP server](https://dev.languagetool.org/http-server) (v6.6)
on a small VPS behind an **nginx TLS reverse proxy**, with **fastText** language
detection. Target: 1 vCPU / 2 GB RAM / 20 GB disk, Debian 13, existing SSL cert.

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

### Build locally

Host needs: `bash curl unzip git g++ make tar sha256sum` (+ internet).

```bash
./build.sh
# -> dist/languagetool-server-6.6-linux-x64.tar.gz  (~358 MB)
```

`build.sh` downloads LanguageTool 6.6 (checksum-pinned) and the `lid.176.bin`
fastText model, compiles a forward-compatible `fasttext` binary, and packages
everything with the installer. The JRE is **not** bundled (installed via apt on
the target).

## Deploy on the VPS (as root)

```bash
tar xzf languagetool-server-6.6-linux-x64.tar.gz
cd languagetool-server
sudo ./install.sh \
  --domain uscn2.12888888.xyz \
  --cert   /etc/ssl/uscn2.12888888.xyz/fullchain.pem \
  --key    /etc/ssl/uscn2.12888888.xyz/private.key
```

`install.sh` apt-installs `openjdk-17-jre-headless` + `nginx`, deploys to
`/opt/languagetool`, writes a systemd service (LanguageTool on `127.0.0.1:8081`),
configures the nginx TLS vhost (public port **9443**, since 443/8443/8080 are
occupied), creates a 2 GB swapfile, and health-checks the endpoint.

See [`deploy/BUNDLE_README.md`](deploy/BUNDLE_README.md) for all flags and
operations, and `./install.sh --help`.

## Repo layout

```
build.sh                 # produces the tarball
deploy/install.sh        # installer shipped inside the tarball
deploy/uninstall.sh
deploy/templates/        # server.properties / systemd / nginx templates
deploy/BUNDLE_README.md  # README shipped inside the tarball
```

## Design notes

- **No n-grams**: the "confused words" data needs 4 GB+ RAM and ~15 GB disk, so
  it is intentionally excluded to fit 2 GB. All other grammar/spelling/style
  checks are active.
- **Memory**: LanguageTool never unloads language dictionaries. Default install
  keeps `en,de,fr,es,ca,pt` only (`--languages`), uses `-Xmx768m` + SerialGC,
  systemd `MemoryMax=1400M`, `ExitOnOutOfMemoryError`, and a daily service
  recycle so a multi-language OOM cannot freeze the host. See
  `deploy/BUNDLE_README.md`.
- **fastText** binary statically links libstdc++/libgcc for cross-distro
  portability and is patched to build under modern GCC.
