#!/usr/bin/env bash
#
# Restrict which LanguageTool language modules are registered.
#
# LanguageTool loads dictionaries permanently once a language is checked and
# never unloads them. On a ~2 GB VPS with a capped heap, checking too many
# languages causes java.lang.OutOfMemoryError and leaves the server dead.
#
# Usage: prune-languages.sh <lt-home> <csv-codes|all>
#   codes are short codes: en,de,fr,es,...
#
set -euo pipefail

LT_HOME="${1:?lt-home required}"
WANT="${2:?language list required}"

log() { printf '\033[1;32m[prune-languages]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[prune-languages]\033[0m %s\n' "$*" >&2; }

if [[ "${WANT}" == "all" ]]; then
  log "Keeping all LanguageTool languages."
  echo "all" > "${LT_HOME}/ENABLED_LANGUAGES"
  exit 0
fi

# CommonWordsDetector hard-requires es/ca/pt Language objects at class init
# (even if never checked). Always register them so auto-detect still starts.
ALWAYS_KEEP=(es ca pt)

keep_classes_for() {
  case "$1" in
    en) echo English AmericanEnglish BritishEnglish AustralianEnglish CanadianEnglish NewZealandEnglish SouthAfricanEnglish;;
    de) echo German GermanyGerman AustrianGerman SwissGerman SimpleGerman;;
    fr) echo French CanadianFrench SwissFrench BelgianFrench;;
    es) echo Spanish SpanishVoseo;;
    ca) echo Catalan ValencianCatalan BalearicCatalan;;
    pt) echo Portuguese PortugalPortuguese BrazilianPortuguese AngolaPortuguese MozambiquePortuguese;;
    nl) echo Dutch BelgianDutch;;
    pl) echo Polish;;
    it) echo Italian;;
    ru) echo Russian;;
    uk) echo Ukrainian;;
    zh) echo Chinese;;
    ja) echo Japanese;;
    da) echo Danish;;
    sv) echo Swedish;;
    el) echo Greek;;
    ro) echo Romanian;;
    sk) echo Slovak;;
    sl) echo Slovenian;;
    gl) echo Galician;;
    ar) echo Arabic;;
    be) echo Belarusian;;
    br) echo Breton;;
    eo) echo Esperanto;;
    fa) echo Persian;;
    ga) echo Irish;;
    ast) echo Asturian;;
    tl) echo Tagalog;;
    ta) echo Tamil;;
    km) echo Khmer;;
    crh) echo CrimeanTatar;;
    *) return 1;;
  esac
}

jars_for() {
  case "$1" in
    en) echo english-pos-dict.jar opennlp-chunk-models.jar opennlp-postag-models.jar opennlp-tokenize-models.jar opennlp-tools.jar;;
    de) echo german-pos-dict.jar jwordsplitter.jar;;
    fr) echo french-pos-dict.jar;;
    es) echo spanish-pos-dict.jar;;
    ca) echo catalan-pos-dict.jar;;
    pt) echo portuguese-pos-dict.jar;;
    nl) echo dutch-pos-dict.jar;;
    uk) echo morfologik-ukrainian-lt.jar;;
    zh) echo hanlp.jar;;
    ja) echo lucene-gosen-ipadic.jar;;
    el) echo morphology-el.jar;;
    be) echo linguistics.grammardb.spell.languagetool.jar;;
    ga) echo languagetool-ga-dicts.jar;;
    ast) echo asturian-pos-dict.jar;;
    crh) echo morfologik-crh-lt.jar;;
    *) echo "";;
  esac
}

KNOWN_CODES=(en de fr es ca pt nl pl it ru uk zh ja da sv el ro sk sl gl ar be br eo fa ga ast tl ta km crh)

IFS=',' read -r -a RAW <<<"${WANT}"
declare -A REQUESTED=()
for raw in "${RAW[@]}"; do
  code="$(echo "$raw" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
  [[ -n "$code" ]] || continue
  code="${code%%-*}"
  if ! keep_classes_for "$code" >/dev/null; then
    warn "Unknown language code '$code' (known: ${KNOWN_CODES[*]})"
    continue
  fi
  REQUESTED["$code"]=1
done
for c in "${ALWAYS_KEEP[@]}"; do REQUESTED["$c"]=1; done
[[ ${#REQUESTED[@]} -gt 0 ]] || { echo "no valid languages left after parse" >&2; exit 1; }

declare -A KEEP_SIMPLE=()
declare -A KEEP_JAR=()
declare -A ALL_LANG_JARS=()
for code in "${KNOWN_CODES[@]}"; do
  for j in $(jars_for "$code"); do ALL_LANG_JARS["$j"]=1; done
done
for code in "${!REQUESTED[@]}"; do
  for cls in $(keep_classes_for "$code"); do KEEP_SIMPLE["$cls"]=1; done
  for j in $(jars_for "$code"); do KEEP_JAR["$j"]=1; done
done

PROPS="${LT_HOME}/META-INF/org/languagetool/language-module.properties"
[[ -f "${PROPS}" ]] || { echo "missing ${PROPS}" >&2; exit 1; }
cp -a "${PROPS}" "${PROPS}.bak"

LT_KEEP_SIMPLE="$(printf '%s,' "${!KEEP_SIMPLE[@]}" | sed 's/,$//')" \
python3 - "${PROPS}" <<'PY'
import sys, os
path = sys.argv[1]
keep = set(filter(None, os.environ["LT_KEEP_SIMPLE"].split(",")))
lines = open(path).read().splitlines(True)
header, kept = [], []
for line in lines:
    if line.startswith("languageClasses="):
        classes = [c.strip() for c in line.strip().split("=", 1)[1].split(",") if c.strip()]
        filtered = [c for c in classes if c.rsplit(".", 1)[-1] in keep]
        if filtered:
            kept.append("languageClasses=" + ",".join(filtered) + "\n")
    elif not kept and (line.startswith("#") or line.strip() == ""):
        header.append(line)
open(path, "w").write("".join(header) + "\n" + "\n".join(kept) + "\n")
PY

# Drop unused resource/rule trees (saves disk).
for dir in resource rules; do
  base="${LT_HOME}/org/languagetool/${dir}"
  [[ -d "$base" ]] || continue
  for d in "$base"/*; do
    [[ -d "$d" ]] || continue
    code="$(basename "$d")"
    short="${code%%-*}"
    if [[ -z "${REQUESTED[$short]+x}" && -z "${REQUESTED[$code]+x}" ]]; then
      rm -rf "$d"
    fi
  done
done

# Drop unused language-specific jars.
if [[ -d "${LT_HOME}/libs" ]]; then
  for jar in "${LT_HOME}/libs/"*.jar; do
    base="$(basename "$jar")"
    if [[ -n "${ALL_LANG_JARS[$base]+x}" && -z "${KEEP_JAR[$base]+x}" ]]; then
      rm -f "$jar"
    fi
  done
fi

# Drop unused language class files.
if [[ -d "${LT_HOME}/org/languagetool/language" ]]; then
  declare -A ALL_SIMPLE=()
  for code in "${KNOWN_CODES[@]}"; do
    for cls in $(keep_classes_for "$code"); do ALL_SIMPLE["$cls"]=1; done
  done
  for classfile in "${LT_HOME}/org/languagetool/language/"*.class; do
    [[ -f "$classfile" ]] || continue
    simple="$(basename "$classfile" .class)"
    simple="${simple%%\$*}"
    if [[ -n "${ALL_SIMPLE[$simple]+x}" && -z "${KEEP_SIMPLE[$simple]+x}" ]]; then
      rm -f "$classfile"
    fi
  done
fi

kept_codes="$(printf '%s\n' "${!REQUESTED[@]}" | sort | paste -sd, -)"
log "Pruned LanguageTool languages to: ${kept_codes}"
log "(es,ca,pt are always kept so fastText auto-detect can start.)"
echo "${kept_codes}" > "${LT_HOME}/ENABLED_LANGUAGES"
