# LanguageTool HTTPS server — deployable bundle

Self-contained deploy of the [LanguageTool embedded HTTP server](https://dev.languagetool.org/http-server)
(v6.6) behind an nginx TLS reverse proxy, with fastText language detection.

Sized for a small VPS (1 vCPU / 2 GB RAM / 20 GB disk, Debian 13). Default
languages are **English + Chinese** (other modules pruned). n-gram
"confused words" data is intentionally **not** included.

## Contents

```
languagetool-server/
├── install.sh              # installer (run as root)
├── uninstall.sh
├── prune-languages.sh      # drops unused language modules (called by install/build)
├── templates/              # server.properties / systemd / nginx templates
├── languagetool/           # LanguageTool 6.6 (pruned to en+zh by default)
├── fasttext/
│   ├── fasttext            # language-id binary (linux x64)
│   └── lid.176.ftz         # compressed 176-language identification model (~1 MB)
├── VERSION
└── SHA256SUMS
```

The JRE is **not** bundled — `install.sh` installs `openjdk-17-jre-headless` via apt.

## Quick start (on the VPS, as root)

```bash
tar xzf languagetool-server-6.6-linux-x64.tar.gz
cd languagetool-server
sudo ./install.sh \
  --domain uscn2.12888888.xyz \
  --cert   /etc/ssl/uscn2.12888888.xyz/fullchain.pem \
  --key    /etc/ssl/uscn2.12888888.xyz/private.key
```

Defaults: public HTTPS port **9443**, internal LanguageTool port **127.0.0.1:8081**,
JVM heap **512m**, languages **en,zh**, a **2 GB** swapfile if none is active.
Run `./install.sh --help` for all flags.

## Verify

```bash
curl -d "language=en-US" -d "text=This are a test." \
  https://uscn2.12888888.xyz:9443/v2/check

curl -d "language=zh-CN" -d "text=我是一个测试。" \
  https://uscn2.12888888.xyz:9443/v2/check
```

Auto language detection (`language=auto`) is biased toward en/zh via
`preferredLanguages`.

## Manage

```bash
systemctl status  languagetool
systemctl restart languagetool
journalctl -u languagetool -f
```

## Architecture

```
Internet ──:9443 TLS──▶ nginx (your cert) ──▶ 127.0.0.1:8081  LanguageTool (systemd, root)
```

## Memory notes

- LanguageTool never unloads dictionaries once a language is checked. Default
  install keeps **en + zh** only (`--languages`); es/ca/pt are stub-registered
  so auto-detect can start, without their heavy dictionaries.
- JVM `-Xmx512m` + `ExitOnOutOfMemoryError`, systemd `MemoryMax=900M`,
  `Restart=always`, and a daily recycle keep a 2 GB box healthy.
- Override with `--languages all` / higher `--xmx` only on ≥4 GB boxes.

## Fix an existing install (OOM / full RAM)

```bash
systemctl stop languagetool || kill "$(cat /opt/languagetool/lt.pid)"
# from a fresh unpacked bundle:
sudo ./prune-languages.sh /opt/languagetool en,zh
sudo ./install.sh --domain ... --cert ... --key ... --no-apt
```

## Uninstall

```bash
sudo ./uninstall.sh          # removes service, nginx vhost, /opt/languagetool
```
