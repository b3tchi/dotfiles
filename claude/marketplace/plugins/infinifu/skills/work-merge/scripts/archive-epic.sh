#!/usr/bin/env bash
# archive-epic.sh — last-child epic finale (local only).
#
# Runs when the just-closed bd task was the last open child of its parent epic.
# Flips AKM lifecycle statuses, moves the sp### entry from board.md →
# archive.md, closes the bd epic, and commits the whole flip as one
# "feat(akm): archive sp<NNN>" commit on $AKM_ROOT.
#
# Story-backed finale:
#   archive-epic.sh <sp-id> <us-id> <im-id> <epic-bd-id> [AKM_ROOT]
# Feature-add finale:
#   archive-epic.sh <sp-id> "" "" <epic-bd-id> [AKM_ROOT]
#
# For feature-add specs, the proposed ft### deliverable is resolved from the
# spec body. Mixed specs with both story-backed and proposed-feature lineage flip
# all applicable artifacts. Ambiguous shapes fail before any file mutation.
#
# Feature-refresh specs widen an ft### that was ALREADY accepted by an earlier
# spec. There is no status to flip — the feature was accepted before this spec
# and stays accepted after it — so the finale does everything except the ft###
# flip. The refreshed body is spec-retro's job. This shape is recognised ONLY
# from an explicit `## extends [[ft###]]` declaration; see the extractor below.
#
# Refactor specs rewrite existing code and deliver no us###/im###/ft###: the
# finale flips only the spec. Recognised ONLY from an explicit `## refactors`
# section naming what is rewritten, and refused together with other lineage.
#
# No push — spec-retro handles remote sync.

set -euo pipefail

SP="${1:?missing sp id, e.g. archive-epic.sh sp012 us007 im013 bd-XXXX}"
US="${2:-}"
IM="${3:-}"
EPIC="${4:?missing epic bd id}"
AKM_ROOT="${5:-${AKM_ROOT:-$(akm-root 2>/dev/null || pwd)}}"

SP_FILE="$AKM_ROOT/docs/notes/spec/$SP.md"
BOARD="$AKM_ROOT/docs/board.md"
ARCHIVE="$AKM_ROOT/docs/archive.md"
SP_ARCHIVE="$AKM_ROOT/docs/notes/archive/spec/$SP.md"

for f in "$SP_FILE" "$BOARD" "$ARCHIVE"; do
  [ -f "$f" ] || { echo "ERROR: missing $f" >&2; exit 1; }
done
[ ! -e "$SP_ARCHIVE" ] || { echo "ERROR: archive target already exists: $SP_ARCHIVE" >&2; exit 1; }

# Lineage is declared by the spec's ## solves (story) and ## implements
# (implementation) sections — not by any mention of the id. A spec routinely
# cites an unrelated im###/us### in prose to record it as a surveyed
# NON-dependency, and reading the first match anywhere in the body turned such
# a citation into lineage: a feature-add spec then archived as story-backed and
# flipped somebody else's story to done. Scope the scan to the owning section.
extract_section_link () {
  local section="$1" prefix="$2" file="$3"
  awk -v section="## $section" '
    $0 == section { in_section = 1; next }
    /^## / { in_section = 0 }
    in_section { print }
  ' "$file" | grep -oE "\[\[$prefix[0-9]+" | head -1 | sed 's/^\[\[//' || true
}

status_of () {
  local file="$1"
  sed -n '1,20s/^status: //p' "$file" | head -1
}

require_status () {
  local file="$1" want="$2"
  local got
  got="$(status_of "$file")"
  [ "$got" = "$want" ] || {
    echo "ERROR: $file must have status: $want before archive finale (got: ${got:-missing})" >&2
    exit 1
  }
}

# Every link of one prefix in a declared section, in order, deduped. The link
# may sit in the heading itself (`## refreshes [[im002]]`) or in the body.
extract_declared_links () {
  local section="$1" prefix="$2" file="$3"
  awk -v section="$section" '
    $0 ~ "^## " section "([ \t]|$)" { in_section = 1; print; next }
    /^## / { in_section = 0 }
    in_section { print }
  ' "$file" | grep -oE "\[\[$prefix[0-9]+" | sed 's/^\[\[//' | awk '!seen[$0]++' || true
}

# A story-refresh spec delivers its ## solves stories by refreshing im### that
# earlier specs already accepted. It is DECLARED by a `## refreshes` section,
# never inferred from prose citations of accepted im### — the same fail-closed
# rule [[adr0026]] sets for `## extends` below. Every solved story flips
# ready → done; the refreshed im### are asserted, never written (spec-retro
# rewrites their bodies).
mapfile -t REFRESH_IMS < <(extract_declared_links refreshes im "$SP_FILE")
mapfile -t SOLVED_USS < <(extract_declared_links solves us "$SP_FILE")
HAS_STORY_REFRESH=0
if [ "${#REFRESH_IMS[@]}" -gt 0 ]; then
  if [ -n "$(extract_section_link implements im "$SP_FILE")" ]; then
    echo "ERROR: ambiguous lifecycle shape for $SP: declares both '## implements' (deliver a proposed im###) and '## refreshes' (refresh accepted im###)" >&2
    exit 1
  fi
  if [ -n "$US" ] || [ -n "$IM" ]; then
    echo "ERROR: $SP declares '## refreshes'; pass blank us/im args — story lineage comes from '## solves'" >&2
    exit 1
  fi
  if [ "${#SOLVED_USS[@]}" -eq 0 ]; then
    echo "ERROR: ambiguous lifecycle shape for $SP: '## refreshes' declared but '## solves' names no us###" >&2
    exit 1
  fi
  HAS_STORY_REFRESH=1
fi

# Allow callers to pass story lineage explicitly, but infer it from the spec's
# declared lineage sections when the slots are blank.
LINEAGE_MODE=""
HAS_STORY=0
if [ "$HAS_STORY_REFRESH" -eq 0 ]; then
  SPEC_US="$(extract_section_link solves us "$SP_FILE")"
  SPEC_IM="$(extract_section_link implements im "$SP_FILE")"
  US="${US:-$SPEC_US}"
  IM="${IM:-$SPEC_IM}"
  if [ -n "$US" ] || [ -n "$IM" ]; then
    if [ -z "$US" ] || [ -z "$IM" ]; then
      echo "ERROR: ambiguous lifecycle shape for $SP: story-backed finale needs both us### and im### (or a '## refreshes [[im###]]' declaration when the implementations were already accepted)" >&2
      exit 1
    fi
    HAS_STORY=1
  fi
fi

# A feature-add deliverable is the unique proposed ft### referenced by the spec
# or, as a fallback for older epics, the epic notes/design. Stable/accepted ft###
# links in story-backed specs are consumed features, not deliverables to flip.
proposed_ft_links () {
  while read -r ft; do
    [ -n "$ft" ] || continue
    ft_file="$AKM_ROOT/docs/notes/$ft.md"
    [ -f "$ft_file" ] || continue
    [ "$(status_of "$ft_file")" = "proposed" ] && printf '%s\n' "$ft"
  done | sort -u
}
mapfile -t PROPOSED_FTS < <(
  { grep -oE '\[\[ft[0-9]+' "$SP_FILE" | sed 's/^\[\[//'; } | proposed_ft_links
)
if [ "${#PROPOSED_FTS[@]}" -eq 0 ]; then
  mapfile -t PROPOSED_FTS < <(
    { bd show "$EPIC" 2>/dev/null || true; } | grep -oE 'ft[0-9]+' | proposed_ft_links
  )
fi

HAS_FEATURE=0
FT=""
if [ "${#PROPOSED_FTS[@]}" -eq 1 ]; then
  HAS_FEATURE=1
  FT="${PROPOSED_FTS[0]}"
elif [ "${#PROPOSED_FTS[@]}" -gt 1 ]; then
  echo "ERROR: ambiguous lifecycle shape for $SP: multiple proposed ft### deliverables: ${PROPOSED_FTS[*]}" >&2
  exit 1
fi

# A feature-refresh deliverable is DECLARED by the spec's `## extends` section
# (the link may sit in the heading, `## extends [[ft014]]`, or in the section
# body), never inferred from a citation — [[adr0026]] binds every tool that
# classifies a lifecycle shape.
#
# The declaration is load-bearing, not ceremony. "An accepted ft### is cited"
# cannot classify a refresh: a feature-add spec whose ft### was never minted as
# `proposed` cites its accepted-looking feature exactly the same way, and
# treating that as a refresh would archive it silently, leaving a feature
# permanently un-accepted with nobody told. The two cases are indistinguishable
# from citations alone, so the shape fails closed when the section is absent
# and the pre-existing "no unique proposed ft###" error still fires.
extract_extends_fts () {
  local file="$1"
  awk '
    /^## extends([ \t]|$)/ { in_section = 1; print; next }
    /^## / { in_section = 0 }
    in_section { print }
  ' "$file" | grep -oE '\[\[ft[0-9]+' | sed 's/^\[\[//' | awk '!seen[$0]++'
}

HAS_REFRESH=0
REFRESH_FT=""
REFRESH_FT_STATUS=""
mapfile -t EXTENDS_FTS < <(extract_extends_fts "$SP_FILE")
if [ "${#EXTENDS_FTS[@]}" -gt 1 ]; then
  echo "ERROR: ambiguous lifecycle shape for $SP: '## extends' declares multiple ft### deliverables: ${EXTENDS_FTS[*]}" >&2
  exit 1
elif [ "${#EXTENDS_FTS[@]}" -eq 1 ]; then
  EXT_FT="${EXTENDS_FTS[0]}"
  EXT_FT_FILE="$AKM_ROOT/docs/notes/$EXT_FT.md"
  [ -f "$EXT_FT_FILE" ] || {
    echo "ERROR: $SP declares '## extends [[$EXT_FT]]' but $EXT_FT_FILE is missing" >&2
    exit 1
  }
  REFRESH_FT_STATUS="$(status_of "$EXT_FT_FILE")"
  case "$REFRESH_FT_STATUS" in
    # Declaring a not-yet-accepted feature is the ordinary feature-add shape:
    # the proposed-ft resolution above already owns it and flips it.
    proposed) : ;;
    # Already terminal before this spec existed → refresh. Nothing to flip.
    accepted|stable)
      HAS_REFRESH=1
      REFRESH_FT="$EXT_FT"
      ;;
    *)
      echo "ERROR: ambiguous lifecycle shape for $SP: '## extends [[$EXT_FT]]' has status ${REFRESH_FT_STATUS:-missing}; expected proposed (feature-add) or accepted/stable (feature-refresh)" >&2
      exit 1
      ;;
  esac
fi

# A refactor spec rewrites existing code and delivers no story, implementation
# or feature: it has no lineage to flip, only the spec itself. Like
# `## extends` and `## refreshes`, the shape is DECLARED, by a `## refactors`
# section naming what is rewritten — never inferred from absent lineage
# ([[adr0026]]): a spec that merely forgot its `## solves` must keep failing.
# Declared together with any other lineage, the shape is ambiguous.
HAS_REFACTOR=0
REFACTOR_TARGET=""
if grep -qE '^## refactors([ \t]|$)' "$SP_FILE"; then
  REFACTOR_TARGET="$(awk '
    /^## refactors([ \t]|$)/ { in_section = 1; sub(/^## refactors[ \t]*/, ""); if ($0 != "") { print; exit } next }
    /^## / { in_section = 0 }
    in_section && NF { print; exit }
  ' "$SP_FILE")"
  if [ -z "$REFACTOR_TARGET" ]; then
    echo "ERROR: $SP declares '## refactors' but names nothing: say what the spec rewrites (a path or component)" >&2
    exit 1
  fi
  if [ "$HAS_STORY" -eq 1 ] || [ "$HAS_STORY_REFRESH" -eq 1 ] || [ "$HAS_FEATURE" -eq 1 ] || [ "$HAS_REFRESH" -eq 1 ]; then
    echo "ERROR: ambiguous lifecycle shape for $SP: declares '## refactors' (no lineage to flip) together with story, implementation or feature lineage" >&2
    exit 1
  fi
  HAS_REFACTOR=1
fi

if [ "$HAS_STORY" -eq 0 ] && [ "$HAS_STORY_REFRESH" -eq 0 ] && [ "$HAS_FEATURE" -eq 0 ] && [ "$HAS_REFRESH" -eq 0 ] && [ "$HAS_REFACTOR" -eq 0 ]; then
  echo "ERROR: ambiguous lifecycle shape for $SP: no complete story-backed lineage, no unique proposed ft### deliverable, no '## extends [[ft###]]' declaration for a feature-refresh, and no '## refactors' declaration for a refactor" >&2
  exit 1
fi

require_status "$SP_FILE" "ready"

TOUCH_PATHS=("$SP_FILE" "$BOARD" "$ARCHIVE")
if [ "$HAS_STORY" -eq 1 ]; then
  US_FILE="$AKM_ROOT/docs/notes/$US.md"
  IM_FILE="$AKM_ROOT/docs/notes/$IM.md"
  for f in "$US_FILE" "$IM_FILE"; do
    [ -f "$f" ] || { echo "ERROR: missing $f" >&2; exit 1; }
  done
  # Two valid story-backed lineage modes:
  #   owned    — this spec DELIVERS the story: us###=ready, im###=proposed.
  #              Both get flipped by the finale below.
  #   consumed — the story already shipped under an earlier spec and this one
  #              only consumes it, moving no acceptance criterion. Typical of a
  #              removal / decommission spec: us###=done and im###=accepted
  #              already, so there is nothing to flip and forcing a flip would
  #              regress another spec's artifacts.
  # Anything else is genuinely ambiguous and aborts before any mutation.
  US_STATUS="$(status_of "$US_FILE")"
  IM_STATUS="$(status_of "$IM_FILE")"
  if [ "$US_STATUS" = "ready" ] && [ "$IM_STATUS" = "proposed" ]; then
    LINEAGE_MODE=owned
    TOUCH_PATHS+=("$US_FILE" "$IM_FILE")
  elif [ "$US_STATUS" = "done" ] && [ "$IM_STATUS" = "accepted" ]; then
    LINEAGE_MODE=consumed
  else
    echo "ERROR: ambiguous story-backed lineage for $SP: expected ($US=ready, $IM=proposed) to deliver the story, or ($US=done, $IM=accepted) to consume it; got ($US=${US_STATUS:-missing}, $IM=${IM_STATUS:-missing})" >&2
    exit 1
  fi
fi
REFRESH_US_FILES=()
if [ "$HAS_STORY_REFRESH" -eq 1 ]; then
  for im in "${REFRESH_IMS[@]}"; do
    im_file="$AKM_ROOT/docs/notes/$im.md"
    [ -f "$im_file" ] || { echo "ERROR: $SP declares '## refreshes [[$im]]' but $im_file is missing" >&2; exit 1; }
    case "$(status_of "$im_file")" in
      accepted|stable) : ;;
      *)
        echo "ERROR: ambiguous lifecycle shape for $SP: '## refreshes [[$im]]' has status $(status_of "$im_file"); expected accepted/stable (a proposed im### belongs under '## implements')" >&2
        exit 1
        ;;
    esac
  done
  for us in "${SOLVED_USS[@]}"; do
    us_file="$AKM_ROOT/docs/notes/$us.md"
    [ -f "$us_file" ] || { echo "ERROR: missing $us_file" >&2; exit 1; }
    require_status "$us_file" "ready"
    REFRESH_US_FILES+=("$us_file")
  done
  TOUCH_PATHS+=("${REFRESH_US_FILES[@]}")
fi
if [ "$HAS_FEATURE" -eq 1 ]; then
  FT_FILE="$AKM_ROOT/docs/notes/$FT.md"
  [ -f "$FT_FILE" ] || { echo "ERROR: missing $FT_FILE" >&2; exit 1; }
  require_status "$FT_FILE" "proposed"
  TOUCH_PATHS+=("$FT_FILE")
fi

START_HEAD="$(git -C "$AKM_ROOT" rev-parse HEAD)"
BACKUP_DIR="$(mktemp -d)"
COMMIT_SHA=""   # set right after this script's own commit succeeds, below

# ── Shared-tree safety (auctions-ycr9h, same fix as land-bd-task.sh /
# auctions-zyvfr) ────────────────────────────────────────────────────────
# AKM_ROOT is the shared main worktree — parallel sessions have uncommitted
# work in it. This rollback used to be `git reset --hard -q "$START_HEAD"`
# whenever HEAD had moved, i.e. whenever this script's own "feat(akm):
# archive $SP" commit had already landed and something AFTER it (`bd close`)
# then failed. `--hard` wipes the working tree back to START_HEAD wholesale,
# discarding any uncommitted edit another session made in AKM_ROOT in the
# meantime — exactly the hazard land-bd-task.sh's rollback hit and fixed.
# Replacement contract:
#   - HEAD still at our own commit → `git reset --merge` (keeps unrelated
#     local changes, REFUSES rather than overwrite a conflicting one);
#   - HEAD has moved past our commit (another session committed on top while
#     we were mid-script, e.g. during the `bd close` call) → `git revert`
#     our commit instead of resetting past the one that followed it;
#   - neither is safe → stop loudly (exit 4), leave a note on the epic, and
#     NEVER escalate to --hard.
rollback_incomplete () {
  local how="$1"
  echo "ROLLBACK INCOMPLETE: ${how}. $AKM_ROOT still carries archive commit ${COMMIT_SHA:0:12} for $SP. NOT escalating to reset --hard (that would destroy uncommitted work in a shared tree). Recover by hand: commit/stash the conflicting local change, then \`git -C $AKM_ROOT revert ${COMMIT_SHA:0:12}\`." >&2
  bd update "$EPIC" --append-notes "ARCHIVE ROLLBACK INCOMPLETE for $SP: ${how}; $AKM_ROOT still carries archive commit ${COMMIT_SHA:0:12} — manual revert needed." >/dev/null 2>&1 || true
  rm -rf "$BACKUP_DIR"
  exit 4
}

rollback () {
  local code=$?
  trap - ERR
  local head
  head="$(git -C "$AKM_ROOT" rev-parse HEAD 2>/dev/null || echo "$START_HEAD")"
  if [ "$head" != "$START_HEAD" ]; then
    if [ -n "$COMMIT_SHA" ] && [ "$head" = "$COMMIT_SHA" ]; then
      git -C "$AKM_ROOT" reset --merge -q "$START_HEAD" \
        || rollback_incomplete "\`git reset --merge ${START_HEAD:0:12}\` refused (a local change overlaps the archive commit)"
    elif [ -n "$COMMIT_SHA" ] \
         && git -C "$AKM_ROOT" merge-base --is-ancestor "$COMMIT_SHA" "$head" 2>/dev/null; then
      echo "Base moved past the archive commit (another session committed on top) — reverting instead of resetting." >&2
      if ! git -C "$AKM_ROOT" revert --no-edit "$COMMIT_SHA"; then
        git -C "$AKM_ROOT" revert --abort 2>/dev/null || true
        rollback_incomplete "\`git revert ${COMMIT_SHA:0:12}\` failed"
      fi
    else
      rollback_incomplete "HEAD ${head:0:12} does not contain a recognizable archive commit to undo"
    fi
  fi
  for path in "${TOUCH_PATHS[@]}"; do
    rel="${path#$AKM_ROOT/}"
    if [ -f "$BACKUP_DIR/$rel" ]; then
      mkdir -p "$(dirname "$path")"
      cp -p "$BACKUP_DIR/$rel" "$path"
    fi
  done
  rm -f "$SP_ARCHIVE"
  git -C "$AKM_ROOT" reset -q HEAD -- "${TOUCH_PATHS[@]}" "$SP_ARCHIVE" 2>/dev/null || true
  rm -rf "$BACKUP_DIR"
  echo "ERROR: archive finale failed; rolled back file mutations for $SP" >&2
  exit "$code"
}
trap rollback ERR

for path in "${TOUCH_PATHS[@]}"; do
  rel="${path#$AKM_ROOT/}"
  mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
  cp -p "$path" "$BACKUP_DIR/$rel"
done

# Flip frontmatter status fields. The first `status:` line in each file is in
# the YAML block at the top — limit sed to lines 1–20 to avoid hitting body.
flip_status () {
  local file="$1" from="$2" to="$3"
  sed -i "1,20{s/^status: ${from}\$/status: ${to}/;}" "$file"
}

# Only the `owned` mode flips story lineage; `consumed` leaves the earlier
# spec's already-terminal us###/im### exactly as they are.
if [ "$HAS_STORY" -eq 1 ] && [ "$LINEAGE_MODE" = "owned" ]; then
  flip_status "$US_FILE" "ready" "done"
  flip_status "$IM_FILE" "proposed" "accepted"
fi
for us_file in "${REFRESH_US_FILES[@]}"; do
  flip_status "$us_file" "ready" "done"
done
[ "$HAS_FEATURE" -eq 0 ] || flip_status "$FT_FILE" "proposed" "accepted"
flip_status "$SP_FILE" "ready" "done"

# sp### footer Index flip (whole file — footer is usually last line)
sed -i 's/^Index: \[\[board\]\]$/Index: [[archive]]/' "$SP_FILE"

# Physically relocate the delivered spec into the archive mirror.
mkdir -p "$(dirname "$SP_ARCHIVE")"
git -C "$AKM_ROOT" mv "$SP_FILE" "$SP_ARCHIVE"

# Board → archive move. Match `[[sp###` to allow `[[sp012|title]]` aliases.
SP_LINE="$(grep -E "\[\[$SP(\||\])" "$BOARD" || true)"
if [ -n "$SP_LINE" ]; then
  sed -i "/\[\[$SP/d" "$BOARD"
  if grep -q '^## done' "$ARCHIVE"; then
    awk -v line="$SP_LINE" '
      {print}
      /^## done$/ && !done {print ""; print line; done=1}
    ' "$ARCHIVE" > "$ARCHIVE.tmp"
    mv "$ARCHIVE.tmp" "$ARCHIVE"
  else
    printf '\n## done\n\n%s\n' "$SP_LINE" >> "$ARCHIVE"
  fi
else
  echo "WARN: $SP not found in $BOARD — board may have been hand-edited" >&2
fi

# Commit the lifecycle flip as one AKM admin commit on main before closing bd.
# If the commit fails, bd state remains untouched. If bd close fails afterward,
# the ERR trap resets this local commit and restores the file snapshot.
git -C "$AKM_ROOT" add "$SP_ARCHIVE" "$BOARD" "$ARCHIVE"
[ "$HAS_STORY" -eq 0 ] || git -C "$AKM_ROOT" add "$US_FILE" "$IM_FILE"
[ "${#REFRESH_US_FILES[@]}" -eq 0 ] || git -C "$AKM_ROOT" add "${REFRESH_US_FILES[@]}"
[ "$HAS_FEATURE" -eq 0 ] || git -C "$AKM_ROOT" add "$FT_FILE"
git -C "$AKM_ROOT" commit -m "feat(akm): archive $SP"
COMMIT_SHA="$(git -C "$AKM_ROOT" rev-parse HEAD)"

bd close "$EPIC" --reason "Merged via $SP. All child tasks closed by work-audit." >/dev/null

trap - ERR
rm -rf "$BACKUP_DIR"

echo "---"
# Describe story lineage truthfully: `consumed` mode performs no flip, so
# claiming one in the summary would misreport what happened on disk.
story_summary () {
  if [ "$LINEAGE_MODE" = "consumed" ]; then
    printf '%s + %s consumed (already done/accepted, not flipped)' "$US" "$IM"
  else
    printf '%s → done, %s → accepted' "$US" "$IM"
  fi
}

SUMMARY="Archived: $SP → done ($SP_ARCHIVE)"
[ "$HAS_STORY" -eq 0 ] || SUMMARY="$SUMMARY, $(story_summary)"
if [ "$HAS_STORY_REFRESH" -eq 1 ]; then
  for us in "${SOLVED_USS[@]}"; do SUMMARY="$SUMMARY, $us → done"; done
  SUMMARY="$SUMMARY, ${REFRESH_IMS[*]} refreshed (already accepted, not flipped)"
fi
[ "$HAS_FEATURE" -eq 0 ] || SUMMARY="$SUMMARY, $FT → accepted"
# Report the refresh truthfully: the finale did NOT touch this feature.
[ "$HAS_REFRESH" -eq 0 ] || SUMMARY="$SUMMARY, $REFRESH_FT refreshed (already $REFRESH_FT_STATUS, not flipped)"
[ "$HAS_REFACTOR" -eq 0 ] || SUMMARY="$SUMMARY, refactor of $REFACTOR_TARGET (no lineage to flip)"
echo "$SUMMARY. Board → archive. Epic $EPIC closed."
echo "Next: run spec-retro for $SP to refresh AKM graph + push to remote."
