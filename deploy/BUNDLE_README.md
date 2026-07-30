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
├── templates/              # server.properties / systemd / nginx templates
├── languagetool/           # LanguageTool 6.6 (server jar + language models)
├── fasttext/
│   ├── fasttext            # language-id binary (linux x64)
│   └── lid.176.bin         # 176-language identification model
├── VERSION
└── SHA256SUMS
```

The JRE is **not** bundled — `install.sh` installs a Java 17+ JRE via apt
(`openjdk-17-jre-headless`, or `openjdk-21-jre-headless` on Debian 13, which has
dropped 17). Any already-installed Java 17+ is detected and reused.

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
internal LanguageTool port **127.0.0.1:8081**, JVM heap **512m**, a **2 GB**
swapfile created if none is active. Run `./install.sh --help` for all flags.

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

- Heap capped with `-Xmx512m` + SerialGC + `MaxMetaspaceSize=192m` to keep the
  resident set near the ~1 GB budget; transient spikes spill to swap.
- Raise throughput/limits with `--xmx` and `--max-text-length` if you later move
  to a larger box.

## Uninstall

```bash
sudo ./uninstall.sh          # removes service, nginx vhost, /opt/languagetool
```
