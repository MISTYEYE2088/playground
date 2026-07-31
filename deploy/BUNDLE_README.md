# LanguageTool HTTPS server — deployable bundle

Self-contained deploy of the [LanguageTool embedded HTTP server](https://dev.languagetool.org/http-server)
(v6.6) behind an nginx TLS reverse proxy, with fastText language detection.

Sized for a small VPS (1 vCPU / 2 GB RAM / 20 GB disk, Debian 13). n-gram
"confused words" data is intentionally **not** included (it needs 4 GB+ RAM).

## Contents

```
languagetool-server/
├── install.sh              # installer (run as root)
├── uninstall.sh
├── prune-languages.sh      # drops unused language modules (called by install)
├── templates/              # server.properties / systemd / nginx templates
├── languagetool/           # LanguageTool 6.6 (server jar + language models)
├── fasttext/
│   ├── fasttext            # language-id binary (linux x64)
│   └── lid.176.bin         # 176-language identification model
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

Defaults: public HTTPS port **9443** (443/8443/8080 assumed occupied),
internal LanguageTool port **127.0.0.1:8081**, JVM heap **768m**, languages
**en,de,fr,es,ca,pt** (pruned to fit 2 GB RAM), a **2 GB** swapfile created if
none is active. Run `./install.sh --help` for all flags.

## Verify

```bash
curl -d "language=en-US" -d "text=This are a test." \
  https://uscn2.12888888.xyz:9443/v2/check
```

You should get JSON with grammar/spelling `matches`. Auto language detection:

```bash
curl -d "language=auto" -d "text=Ceci est un teste." \
  https://uscn2.12888888.xyz:9443/v2/check
```

## Manage

```bash
systemctl status  languagetool     # service state
systemctl restart languagetool     # after editing /opt/languagetool/server.properties
journalctl -u languagetool -f      # live logs
```

## Architecture

```
Internet ──:9443 TLS──▶ nginx (your cert) ──▶ 127.0.0.1:8081  LanguageTool (systemd, root)
```

LanguageTool binds to loopback only; nginx is the sole public listener. Point
DNS for your domain at the VPS and open the chosen HTTPS port in any firewall.

## Memory notes

- **Root cause of "full RAM / dead after a day":** LanguageTool loads each
  language's dictionaries permanently the first time that language is checked
  and never unloads them. With the fat 6.6 distribution and `language=auto`,
  browsers/extensions can force-load enough languages to exhaust a 512–768 MB
  heap (`OutOfMemoryError`), leaving the process wedged while RAM stays full.
- **Mitigation shipped here:**
  - Default `--languages en,de,fr,es,ca,pt` (prunes the rest at install time).
    Override with `--languages all` only on ≥4 GB boxes.
  - JVM `-Xmx768m` + `ExitOnOutOfMemoryError`, systemd `MemoryMax=1400M`,
    `Restart=always`, and a daily `RuntimeMaxSec` recycle.
  - Request rate limits / check timeouts in `server.properties`.
- Raise throughput with `--xmx` / `--languages` / `--max-text-length` if you
  later move to a larger box.

## Fix an existing install (OOM / full RAM)

If an older install filled the box's RAM, LanguageTool has likely OOMed after
loading too many languages. Rebuild/reinstall from a tarball that includes this
fix, or on the VPS:

```bash
# stop the wedged JVM
systemctl stop languagetool || kill "$(cat /opt/languagetool/lt.pid)"

# from a fresh unpacked bundle that contains prune-languages.sh:
sudo ./prune-languages.sh /opt/languagetool en,de,fr,es,ca,pt
# copy updated server.properties + systemd unit from templates (or re-run install.sh)
sudo ./install.sh --domain ... --cert ... --key ... --no-apt
```

Then confirm RSS stays near ~1 GB after exercising en/de/fr/es/ca/pt, and that
unknown languages return HTTP 400 instead of being loaded.

## Uninstall

```bash
sudo ./uninstall.sh          # removes service, nginx vhost, /opt/languagetool
```
