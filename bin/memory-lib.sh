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
