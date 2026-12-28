#!/usr/bin/env bash
# Minimal GitHub stats cards for an organization (terminal style) - GitHub REST API, curl + jq only, no token needed
set -euo pipefail

ORG="${GH_ORG:-RaisLinux}"
HOST="rais@linux" # prompt shown on the cards

api() {
  curl -fsS -H "User-Agent: stats-card" -H "Accept: application/vnd.github+json" \
    ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "https://api.github.com$1"
}
# commits on the default branch = number of 1-commit pages (search doesn't cover new orgs); empty repo -> 0
commits() {
  local head
  head=$(curl -sS -I -H "User-Agent: stats-card" ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} \
    "https://api.github.com/repos/$1/commits?per_page=1" | tr -d '\r')
  case $(awk 'NR==1{print $2}' <<<"$head") in
    200) sed -n 's/^link:.*[?&]page=\([0-9]*\)>; rel="last".*/\1/Ip' <<<"$head" | grep . || echo 1 ;;
    409) echo 0 ;;
    *) echo "commits: request failed for $1" >&2; return 1 ;;
  esac
}
count() { api "/search/$1" | jq .total_count; }
commas() { sed ':a;s/\B[0-9]\{3\}\>/,&/;ta' <<<"$1"; }
esc() { sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g' <<<"$1"; }

# ---------- data ----------
repos="[]"
for ((page = 1; ; page++)); do
  batch=$(api "/orgs/$ORG/repos?per_page=100&type=public&page=$page")
  repos=$(jq -s '.[0] + [.[1][] | select(.fork | not)]' <<<"$repos $batch")
  (($(jq length <<<"$batch") < 100)) && break
done

# this repo (.github) is only the profile page: not counted
repos=$(jq 'map(select(.name != ".github"))' <<<"$repos")
total=0 bytes="[]"
while read -r repo; do
  n=$(commits "$repo")
  total=$((total + n))
  batch=$(api "/repos/$repo/languages")
  bytes=$(jq -s '.[0] + [.[1] | to_entries[]]' <<<"$bytes $batch")
done < <(jq -r '.[].full_name' <<<"$repos")

labels=("Repositories" "Total stars" "Commits" "Pull requests" "Issues")
values=(
  "$(jq length <<<"$repos")"
  "$(jq 'map(.stargazers_count) | add // 0' <<<"$repos")"
  "$total"
  "$(count "issues?q=org:$ORG+type:pr")"
  "$(count "issues?q=org:$ORG+type:issue")"
)

# top 6 languages as % of code bytes in all repos ("percent<TAB>language")
mapfile -t langs < <(jq -r '
  (map(.value) | add) as $t
  | group_by(.key) | map([(map(.value) | add), .[0].key])
  | sort_by(-.[0]) | .[:6][] | [(.[0] * 100 / $t | round), .[1]] | select(.[0] > 0) | @tsv' <<<"$bytes")

# ---------- style ----------
BG="#0d1117" BORDER="#30363d" TEXT="#c9d1d9" MUTED="#8b949e" PROMPT="#3fb950"

# GitHub's official language colors (github/linguist)
declare -A LANG_COLORS=(
  [JavaScript]="#f1e05a" [TypeScript]="#3178c6" [Python]="#3572A5" [HTML]="#e34c26"
  [CSS]="#663399" [SCSS]="#c6538c" ["Jupyter Notebook"]="#DA5B0B" [Java]="#b07219"
  [C]="#555555" ["C++"]="#f34b7d" ["C#"]="#178600" [Go]="#00ADD8" [Rust]="#dea584"
  [PHP]="#4F5D95" [Ruby]="#701516" [Swift]="#F05138" [Kotlin]="#A97BFF" [Dart]="#00B4AB"
  [Shell]="#89e051" [Vue]="#41b883" [Svelte]="#ff3e00" [Lua]="#000080" [R]="#198CE7"
  [Dockerfile]="#384d54" [Makefile]="#427819" [Astro]="#ff5a03" [Solidity]="#AA6746"
)

# shared size: both cards grow to fit the longer one (langs = bar + legend)
W=300
line_y() { echo $((64 + $1 * 22)); }
rows=$((${#labels[@]} > ${#langs[@]} + 1 ? ${#labels[@]} : ${#langs[@]} + 1))
H=$((60 + rows * 22))

card() { # $1 = command name, $2 = body
  cat <<EOF
<svg xmlns="http://www.w3.org/2000/svg" width="$W" height="$H" viewBox="0 0 $W $H">
<style>text{font:13px ui-monospace,SFMono-Regular,Menlo,Consolas,monospace}</style>
<rect x="0.5" y="0.5" width="$((W - 1))" height="$((H - 1))" rx="8" fill="$BG" stroke="$BORDER"/>
<text x="20" y="34" fill="$PROMPT">$(esc "$HOST") ❯ <tspan fill="$TEXT">cat $1.md</tspan></text>
$2
</svg>
EOF
}

# ---------- cards ----------
stats_body=""
for i in "${!labels[@]}"; do
  y=$(line_y "$i")
  stats_body+="<text x=\"20\" y=\"$y\" fill=\"$MUTED\">${labels[i]}</text><text x=\"280\" y=\"$y\" fill=\"$TEXT\" text-anchor=\"end\">$(commas "${values[i]}")</text>"$'\n'
done

# stacked bar (grey remainder = other languages) + legend
bar="" legend="" x=20 by=$(($(line_y 0) - 9))
for i in "${!langs[@]}"; do
  n=${langs[i]%%$'\t'*} lang=${langs[i]#*$'\t'}
  y=$(line_y $((i + 1))) color=${LANG_COLORS[$lang]:-$MUTED} w=$((n * 260 / 100))
  bar+="<rect x=\"$x\" y=\"$by\" width=\"$w\" height=\"10\" fill=\"$color\"/>"
  legend+="<circle cx=\"25\" cy=\"$((y - 4))\" r=\"5\" fill=\"$color\"/><text x=\"40\" y=\"$y\" fill=\"$TEXT\">$(esc "$lang")</text><text x=\"280\" y=\"$y\" fill=\"$MUTED\" text-anchor=\"end\">$n%</text>"$'\n'
  x=$((x + w))
done
langs_body="<clipPath id=\"bar\"><rect x=\"20\" y=\"$by\" width=\"260\" height=\"10\" rx=\"5\"/></clipPath>
<g clip-path=\"url(#bar)\"><rect x=\"20\" y=\"$by\" width=\"260\" height=\"10\" fill=\"$BORDER\"/>$bar</g>
${legend%$'\n'}"

# ---------- typing banner (CSS only, plays once) ----------
CODE='echo "the secret to success: start, then give up, then blame the universe"'
N=$((${#CODE} + 2))                                  # + "❯ " prefix
TW=$(awk "BEGIN{print $N * 8.4}")                    # 8.4px per char at 14px monospace
DUR=$(awk "BEGIN{print $N * 0.05}")
typing=$(cat <<EOF
<svg xmlns="http://www.w3.org/2000/svg" width="$(awk "BEGIN{print $TW + 40}")" height="44" viewBox="0 0 $(awk "BEGIN{print $TW + 40}") 44">
<style>
text{font:14px ui-monospace,SFMono-Regular,Menlo,Consolas,monospace}
.type{animation:slide ${DUR}s steps($N) .5s both}
.cursor{animation:slide ${DUR}s steps($N) .5s both,blink 1s step-end $(awk "BEGIN{print $DUR + 0.5}")s infinite}
@keyframes slide{to{transform:translateX(${TW}px)}}
@keyframes blink{50%{opacity:0}}
</style>
<rect x="0.5" y="0.5" width="$(awk "BEGIN{print $TW + 39}")" height="43" rx="8" fill="$BG"/>
<text x="20" y="27" textLength="$TW" fill="$TEXT"><tspan fill="$PROMPT">❯ </tspan>$(esc "$CODE")</text>
<rect class="type" x="20" y="10" width="$TW" height="24" fill="$BG"/>
<rect class="cursor" x="20" y="15" width="8" height="16" fill="$PROMPT"/>
<rect x="0.5" y="0.5" width="$(awk "BEGIN{print $TW + 39}")" height="43" rx="8" fill="none" stroke="$BORDER"/>
</svg>
EOF
)

# ---------- write ----------
mkdir -p stats
card stats "${stats_body%$'\n'}" >stats/stats.svg
card langs "$langs_body" >stats/langs.svg
echo "$typing" >stats/typing.svg
paste <(printf '%s\n' "${labels[@]}") <(printf '%s\n' "${values[@]}")
printf '%s\n' "${langs[@]}"