# AGENTS.md

This repo builds a self-contained `tar.gz` that deploys the LanguageTool 6.6
embedded HTTP server behind an nginx TLS reverse proxy, with fastText language
detection, onto a small Debian VPS. There is no long-running app in the repo
itself — the deliverable is the tarball produced by `build.sh`.

## Cursor Cloud specific instructions

- **Build:** `./build.sh` produces `dist/languagetool-server-6.6-linux-x64.tar.gz`
  (~358 MB). It downloads LanguageTool 6.6 (~252 MB) and `lid.176.bin` (~131 MB)
  into `downloads/` (cached, checksum-pinned) and compiles a `fasttext` binary.
  `dist/`, `downloads/`, and `build/` are git-ignored — never commit the large
  artifacts.
- **fastText build gotcha:** fastText 0.9.2 does not compile as-is on modern
  toolchains. `build.sh` forces `CXX=g++` (on Ubuntu `c++` is clang without
  libstdc++ headers) and adds `-include cstdint` (GCC 13+ needs it). It also
  statically links libstdc++/libgcc so the binary is forward-compatible on the
  target's newer glibc. If you re-pin the fastText ref, re-verify it builds.
- **Testing the installer in the VM:** systemd is **not** PID 1 here (`tini` is),
  so `systemctl` cannot start services. `deploy/install.sh` auto-detects this and
  falls back to a `nohup` runner (`--runner` flag). `swapon` is also blocked in
  the container (install.sh treats this as non-fatal). Both work normally on the
  real Debian 13 VPS.
- **How to exercise end-to-end here:** generate a self-signed cert at the
  operator's paths (`/etc/ssl/uscn2.12888888.xyz/{fullchain.pem,private.key}`),
  `sudo deploy/install.sh --domain uscn2.12888888.xyz --cert ... --key ...`, then
  hit it with `curl --resolve uscn2.12888888.xyz:9443:127.0.0.1 -sk https://uscn2.12888888.xyz:9443/v2/check -d language=en-US -d "text=She go home."`.
  Use `language=auto` to exercise fastText detection.
- **Target constraints that drive config:** ports 443/8443/8080 are occupied on
 the VPS (public HTTPS defaults to **9443**); RAM budget is ~1 GB (hence
 `-Xmx768m` + SerialGC + capped metaspace + pruned language set
 `en,de,fr,es,ca,pt`; RSS measures ~1 GB with all default languages loaded;
 spikes lean on swap; systemd `MemoryMax=1400M` + daily recycle prevent host
 freezes); no n-grams (they need 4 GB+ RAM / ~15 GB disk).
- LanguageTool **never unloads** language dictionaries once checked. Loading
 too many languages OOMs a 512–768 MB heap. `deploy/prune-languages.sh` (called
 by `install.sh`) drops unused modules; override with `--languages all` only on
 larger boxes.
- The JRE is intentionally **not** bundled — `install.sh` apt-installs
 `openjdk-17-jre-headless` on the target (LanguageTool 6.6 requires Java 17+).
