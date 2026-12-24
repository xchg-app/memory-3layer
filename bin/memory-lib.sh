# shellcheck shell=bash
# Shared by memory-3layer and memory-sync.sh: what a journal is and how two copies of one
# are joined. Sourced, never run. Works in bash 3.2.

is_journal() { [[ ( "$1" == */_tasks/*.md || "$1" == */CORE.log.*.md ) && "$1" != */superseded/* ]]; }

merge_journals() {
  # merge_journals <a> <b>: a journal is a set of records, so a conflict means joining
  # them in order of id. "Newer wins" would lose the other machine's work.
  awk 'function out() { if (rec != "") print id "\t" rec; rec = "" }
    FNR == 1 { out(); id = "" }
    /^## [0-9-]+T[0-9:]+Z-[0-9a-f]+ [a-z]+ s:[^ ]+( [a-z]+:[^ ]+)*$/ { out(); id = $2; rec = $0; next }
    id != "" { rec = rec "\001" $0 }
    END { out() }' "$1" "$2" \
    | LC_ALL=C sort -t "$(printf '\t')" -k1,1 -u | cut -f2- | tr '\001' '\n'
}

# --- projects.conf ------------------------------------------------------------
# Which directory of which repository is which project, for what its origin alone doesn't
# say. The same format and the same search as in xchg, each with a file of its own:
#   [project <key>]
#   repository = <address>       or, for a repository with no origin and for a directory
#   directory  = <path in it>    outside git: path = <absolute path>, on this machine only
#   files      = yes             kept in FILES_DIR/<space>, committed and exchanged by sync
# PLACES_HUB lies next to the profile and travels with it, PLACES_HERE next to storage.conf.

PLACES_AWK='function norm(u, host, rest) {
  u = tolower(u); sub(/[ \t\r]+$/, "", u); sub(/\/+$/, "", u); sub(/\.git$/, "", u)
  if (u ~ /^[a-z][a-z0-9+.-]*:\/\//) { sub(/^[a-z][a-z0-9+.-]*:\/\//, "", u); sub(/^[^\/@]*@/, "", u)
    if (!match(u, /^[^\/:]+/)) return ""; host = substr(u, 1, RLENGTH); rest = substr(u, RLENGTH + 1); sub(/^:[0-9]*/, "", rest) }
  else if (u ~ /^[^\/:]+:/) { sub(/^[^\/@:]*@/, "", u); match(u, /^[^\/:]+/); host = substr(u, 1, RLENGTH); rest = substr(u, RLENGTH + 2) }
  else return ""
  sub(/^\/+/, "", rest); if (host == "" || rest == "") return ""
  return host "/" rest
}
# An address with no host is a path, and is compared as it is.
function same(a, b, x) { if (a == "" || b == "") return 0; if (a == b) return 1; x = norm(a); return x != "" && x == norm(b) }
function section(l) { if (l !~ /^\[project[ \t]+.*\]$/) return ""; sub(/^\[project[ \t]+/, "", l); sub(/[ \t]*\]$/, "", l); return l }
'

places() {
  # places <file>: one line per section: key, repository, directory, path, files.
  [[ -f "$1" ]] || return 0
  H="$HOME" awk "$PLACES_AWK"'
    function flush() { if (key != "") print key "\t" repo "\t" dir "\t" path "\t" files; key = repo = dir = path = files = "" }
    { sub(/^[ \t]+/, ""); sub(/[ \t\r]+$/, ""); gsub(/\t/, " ") }
    /^\[/ { flush(); key = section($0); next }
    /^#/ || !/=/ { next }
    { k = v = $0; sub(/[ \t]*=.*/, "", k); sub(/^[^=]*=[ \t]*/, "", v)
      if (k == "directory" || k == "path") sub(/\/+$/, "", v)
      if (k == "repository") repo = (v ~ /^[^:@\/]+\// ? "https://" v : v)   # host/path is an address too
      else if (k == "directory") { sub(/^(\.\/)+/, "", v); dir = (v == "." ? "" : v) }
      else if (k == "path") { if (v ~ /^~\//) v = ENVIRON["H"] substr(v, 2); path = v }
      else if (k == "files") files = v }
    END { flush() }' "$1"
}

place_key() {
  # place_key <origin> <root> <directory>: the key of a directory. <root> is that of its
  # repository, empty outside git; both are physical paths. The longest entry wins, and
  # this machine's file comes before the hub's. Fails with 1 when nothing lists the
  # directory, with 3 when the lists split its repository and leave the directory out.
  local f r known=1
  for f in "$PLACES_HERE" "$PLACES_HUB"; do
    r=$(places "$f" | O="$1" R="$2" D="$3" awk -F'\t' "$PLACES_AWK"'
      function under(d, p) { return d == p || index(d, p "/") == 1 }
      BEGIN { o = ENVIRON["O"]; root = ENVIRON["R"]; d = ENVIRON["D"] }
      { p = ""
        if ($4 != "") { if (root == "" || under($4, root)) p = $4 }
        else if (root != "" && same($2, o)) p = root ($3 == "" ? "" : "/" $3)
        if (p == "") next
        if (root != "") known = 1
        if (under(d, p) && length(p) > best) { best = length(p); key = $1 } }
      END { if (best) print "=" key; else if (known) print "-" }')
    case "$r" in
      =*) printf '%s' "${r#=}"; return 0 ;;
      -) known=3 ;;
    esac
  done
  return $known
}

drop_place() {
  # drop_place <file> <key> <origin> <directory in it> <path>: removes the sections of
  # that key, and those that name that place. An empty argument matches nothing.
  local n
  [[ -f "$1" ]] || return 0
  n=$(places "$1" | K="$2" O="$3" D="$4" P="$5" awk -F'\t' "$PLACES_AWK"'
    (ENVIRON["K"] != "" && $1 == ENVIRON["K"]) || (ENVIRON["P"] != "" && $4 == ENVIRON["P"]) ||
    ($4 == "" && $3 == ENVIRON["D"] && same($2, ENVIRON["O"])) { printf "%d ", NR }')
  [[ -n "$n" ]] || return 0
  N=" $n" awk "$PLACES_AWK"'
    { l = $0; sub(/^[ \t]+/, "", l); sub(/[ \t\r]+$/, "", l) }
    l ~ /^\[/ { skip = 0; if (section(l) != "") skip = index(ENVIRON["N"], " " (++i) " ") }
    !skip' "$1" > "$1.$$.tmp" && mv -f "$1.$$.tmp" "$1"
}

add_place() {
  # add_place <file> <key> <repository|path> <value> [directory] [files]
  mkdir -p "${1%/*}" || return 1
  { [[ ! -s "$1" ]] || { cat "$1"; [[ -z "$(tail -n 1 "$1")" ]] || echo; }
    printf '[project %s]\n%s = %s\n' "$2" "$3" "$4"
    [[ -z "${5:-}" ]] || printf 'directory = %s\n' "$5"
    [[ -z "${6:-}" ]] || printf 'files = yes\n'; } > "$1.$$.tmp" && mv -f "$1.$$.tmp" "$1"
}

files_of() {
  # files_of <file> [space]: the projects whose files sync keeps: key, repository, directory.
  places "$1" | S="${2:-}" awk -F'\t' '$5 == "yes" && $1 ~ /^[A-Za-z0-9._-]+(\/[A-Za-z0-9._-]+)+$/ && ("/" $1 "/") !~ /\/\.\.?\// {
    s = $1; sub(/\/[^\/]*$/, "", s); if (ENVIRON["S"] == "" || s == ENVIRON["S"]) print $1 "\t" $2 "\t" $3 }'
}

files_spaces() {
  { files_of "$PLACES_HERE"; files_of "$PLACES_HUB"; } | cut -f1 | sed 's#/[^/]*$##' | sort -u
}

settle_files() {
  # settle_files <space>: its repository on this machine is as the hub's list says: made
  # when it is missing, with the origin the list names. Once there is an origin, projects
  # made before it move from this machine's list to the hub's, for other machines to see.
  local dir="$FILES_DIR/$1" want have k d
  want=$(files_of "$PLACES_HUB" "$1" | cut -f2 | grep -m 1 '^[^-]')
  if [[ ! -e "$dir/.git" ]]; then
    mkdir -p "$dir" && git init -q "$dir" && git -C "$dir" symbolic-ref HEAD refs/heads/main || return 1
  fi
  have=$(git -C "$dir" config --get remote.origin.url)
  if [[ -n "$want" ]] && ! A="$want" B="$have" awk "$PLACES_AWK"'BEGIN { exit !same(ENVIRON["A"], ENVIRON["B"]) }'; then
    git -C "$dir" remote remove origin 2>/dev/null
    git -C "$dir" remote add origin "$want" || return 1
    have=$want
  fi
  [[ -n "$have" ]] || return 0
  while IFS=$'\t' read -r k _; do
    [[ -n "$k" ]] || continue
    d=${k##*/}
    drop_place "$PLACES_HUB" "$k" "$have" "$d" ""
    add_place "$PLACES_HUB" "$k" repository "$have" "$d" files && drop_place "$PLACES_HERE" "$k" "" "" ""
  done < <(files_of "$PLACES_HERE" "$1")
  return 0
}
