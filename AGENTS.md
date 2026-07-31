# AGENTS.md

This repo builds a self-contained `tar.gz` that deploys the LanguageTool 6.6
embedded HTTP server behind an nginx TLS reverse proxy, with fastText language
detection, onto a small Debian VPS. There is no long-running app in the repo
itself — the deliverable is the tarball produced by `build.sh`.

## Cursor Cloud specific instructions

- **Build:** `./build.sh` produces `dist/languagetool-server-6.6-linux-x64.tar.gz`.
  Default path uses committed `vendor/` intermediates (fastText binary,
  `lid.176.ftz`, pruned en+zh LanguageTool tree) so no C++ toolchain or large
  upstream downloads are required. `BUILD_FULL=1 ./build.sh` rebuilds from
  upstream (downloads LT ~252 MB, compiles fastText). `dist/` and `downloads/`
  are git-ignored; **`vendor/` is committed** on purpose.
- **fastText build gotcha (BUILD_FULL only):** fastText 0.9.2 does not compile
  as-is on modern toolchains. `build.sh` forces `CXX=g++` and `-include cstdint`,
  and statically links libstdc++/libgcc. Prefer the vendored binary.
- **Testing the installer in the VM:** systemd is **not** PID 1 here (`tini` is),
  so `systemctl` cannot start services. `deploy/install.sh` auto-detects this and
  falls back to a `nohup` runner (`--runner` flag). `swapon` is also blocked in
  the container (install.sh treats this as non-fatal). Both work normally on the
  real Debian 13 VPS.
- **How to exercise end-to-end here:** generate a self-signed cert at the
  operator's paths (`/etc/ssl/uscn2.12888888.xyz/{fullchain.pem,private.key}`),
  `sudo deploy/install.sh --domain uscn2.12888888.xyz --cert ... --key ...`, then
  hit it with `curl --resolve uscn2.12888888.xyz:9443:127.0.0.1 -sk https://uscn2.12888888.xyz:9443/v2/check -d language=en-US -d "text=She go home."`.
  Use `language=zh-CN` or `language=auto` for Chinese / fastText detection.
- **Target constraints that drive config:** ports 443/8443/8080 are occupied on
  the VPS (public HTTPS defaults to **9443**); RAM budget is ~1 GB (hence
  `-Xmx512m` + SerialGC + pruned `en,zh`; RSS ~350–400 MB; systemd
  `MemoryMax=900M` + daily recycle); no n-grams.
- LanguageTool **never unloads** language dictionaries. Default languages are
  `en,zh` (`deploy/prune-languages.sh`). es/ca/pt are stub-registered for
  CommonWordsDetector. Use `--languages all` only on larger boxes.
- The JRE is intentionally **not** bundled — `install.sh` apt-installs
  `openjdk-17-jre-headless` on the target (LanguageTool 6.6 requires Java 17+).
