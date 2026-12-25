#!/bin/sh
# git as an agent sees it (SEAT-097). Refuses the GAL-D12 verbs, and the verbs
# that do the same job, however the global options in front of them are spelled.
#
# This prevents mistakes; it is not a security boundary, because an agent can
# still name /usr/bin/git. The backstop is the check on what comes back: the
# supervisor accepts only commits that descend from the dispatch tip (SEAT-094).
real=/usr/bin/git
skip=0
verb=
for a in "$@"; do
  if [ "$skip" = 1 ]; then
    skip=0
    case "$a" in
      [Aa][Ll][Ii][Aa][Ss].*) echo "GAL-D12: a git alias is refused" >&2; exit 126 ;;
    esac
    continue
  fi
  case "$a" in
    -C|-c|--git-dir|--work-tree|--namespace|--config-env) skip=1 ;;
    --config-env=[Aa][Ll][Ii][Aa][Ss].*) echo "GAL-D12: a git alias is refused" >&2; exit 126 ;;
    -*) ;;
    *) verb=$a; break ;;
  esac
done
case "$verb" in
  checkout|restore|reset|clean|stash|push|switch|update-ref)
    echo "GAL-D12: git $verb is refused" >&2
    exit 126 ;;
esac
if [ -n "$verb" ] && "$real" config --get "alias.$verb" >/dev/null 2>&1; then
  echo "GAL-D12: a git alias is refused" >&2
  exit 126
fi
exec "$real" "$@"
