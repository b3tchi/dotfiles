---
name: work-merge
description: "Use this when work-audit has just APPROVED a single bd task — auto-triggered from work-audit on the approved verdict, or invoked manually as 'merge bd-42', 'land task bd-7'. Per-task local landing: merges branch `bd-<id>.<N>` into base, runs tests, removes the worktree. If the closed task was the last open child of its parent epic, the skill also runs the epic finale. Story-backed finales flip `us###.status: ready → done`, `im###.status: proposed → accepted`, and `sp###.status: ready → done`; feature-add finales flip the proposed `ft###.status → accepted` and `sp###.status: ready → done` without requiring `us###` or `im###`; mixed finales flip all applicable artifacts; feature-refresh finales (a spec that widens an already-accepted `ft###`, declared with `## extends [[ft###]]`) archive the spec without flipping the feature at all. Story-refresh finales (a spec that delivers its `## solves` stories by refreshing already-accepted `im###`, declared with `## refreshes [[im###]]`) flip every solved `us###: ready → done` and leave the implementations untouched. Refactor finales (a spec that rewrites existing code with no story, implementation or feature lineage, declared with `## refactors <what>`) flip only the spec. The finale archives the spec file, moves `[[sp###]]` from `docs/board.md` to `docs/archive.md`, and closes the bd epic. All operations are LOCAL — no push, no PR; remote sync is `spec-retro`'s job, as is rewriting `im###`, minting ADRs, and minting draft stories."
---

# Work Merge (per-task local land + epic finale)

## Overview

Stage 7 of the AKM lifecycle, invoked per task. Triggered automatically by `work-audit` on its APPROVED verdict; a solo dev can also invoke it manually after a manual audit.

Two operations, gated by whether this task was the last open child of its parent epic:

1. **Always — per-task local land:**
   - Merge `bd-<id>.<N>` into base (`origin/HEAD`, e.g. `main`) with `--no-ff` to preserve the bd-task boundary in history.
   - Run the post-merge test command **derived from the task's own `success_criteria`** — see "Choosing `<test-command>`" in Step 2. Never invent a repo-wide quality command the task didn't claim; a gate that is already red on base can never certify the merge. Failure rolls the merge back (never `reset --hard` — base is usually the shared main worktree) and reopens the task as `in_progress` with a `POST-MERGE FAIL` note.
   - Refuse up front (exit 3, nothing merged) if the main worktree has uncommitted changes to paths the merge touches, or a staged index. Unrelated dirty paths are tolerated.
   - Remove the worktree (`git worktree remove`, no `--force`) and the local branch (`git branch -d`).
2. **Conditional — epic finale** (only if `bd list --parent <epic-id>` shows no open/in_progress/blocked children left):
   - Classify the lifecycle shape before mutation: story-backed (`us###` + `im###`), story-refresh (`## refreshes [[im###]]…` naming already `accepted`/`stable` implementations, with every `## solves` `us###` at `ready`), feature-add (one proposed `ft###` deliverable), feature-refresh (`## extends [[ft###]]` naming an already `accepted`/`stable` feature), refactor (`## refactors <what>`, no other lineage: only the spec flips), or mixed (both story and feature).
   - Fail before any board/archive/status mutation if the shape is unsupported or ambiguous (for example, only `us###`, only `im###`, `## refreshes` together with `## implements` or without any `## solves` story, a `## refreshes` im### that is not `accepted`/`stable`, no proposed feature *and* no `## extends` declaration for a feature spec, multiple proposed `ft###` deliverables, more than one `ft###` in `## extends`, or `## refactors` empty or declared together with any other lineage).
   - Flip applicable statuses: story-backed `us###.status: ready → done` and `im###.status: proposed → accepted`; story-refresh flips every `## solves` `us###: ready → done` and NOTHING on the refreshed `im###`; feature-add `ft###.status: proposed → accepted`; feature-refresh flips NOTHING on the `ft###` — it was accepted before this spec and stays accepted; always `sp###.status: ready → done` + footer `Index: [[board]] → [[archive]]`.
   - Remove `[[sp###]]` from `$AKM_ROOT/docs/board.md`. Add to `$AKM_ROOT/docs/archive.md ## done`.
   - Commit on `$AKM_ROOT`: `feat(akm): archive sp<NNN>`.
   - Close the bd epic with `bd close <epic-id>` only after the file edits and commit succeed. If commit fails, bd is not touched; if bd close fails, the local archive commit is reset and files are restored.

**LOCAL ONLY.** This skill never pushes, never opens a PR, never touches a remote. `spec-retro` pushes the AKM commits, archive move, and any new branches/refs once it has refreshed the knowledge graph.

**Out of scope (deferred to `spec-retro`):**

- `git push` / `git push --all` / `bd dolt push` — spec-retro syncs to remote.
- Rewriting `im###.approach` / `## components` / `## data_model` / `## api_surface` to reflect shipped reality.
- Filing new ADRs for decisions that shifted during execution.
- Updating `ft###` zettels for features whose surface or constraints changed.
- Drafting new `us###` for follow-up work discovered during implementation.

**Announce at start:** "Using work-merge to land bd-<id>.<N> (and run epic finale if last child)."

## AKM Workspace Resolution

The bd task and the AKM zettels are shared product knowledge — they live on **main**. work-merge typically runs from the main worktree (because `work-audit` already removed/will-remove the feature worktree); even if invoked from elsewhere, resolve the root first:

```bash
AKM_ROOT="$(akm-root)"
```

`akm-root` returns the main-worktree path (default branch); outside git, cwd. Anchor every AKM path on `$AKM_ROOT`. If `akm-root` errors, surface its stderr and abort.

work-merge is a **transition skill that commits on main** per the AKM commit policy. The epic-finale flip lands as one AKM admin commit on `$AKM_ROOT`:

```bash
git -C "$AKM_ROOT" commit -m "feat(akm): archive sp<NNN>"
```

Per-task land also commits a merge commit (`merge: bd-<id>.<N>`) on base. Both stay local until `spec-retro` pushes.

## AKM hooks

Stage 7 of the AKM lifecycle (see `claude/akm/akm-lifecycle.md`).

**Reads:**

- bd task `<id>` (status, parent epic id, design / criteria from work-audit's evidence).
- `bd list --parent <epic-id>` — to determine whether this is the last open child.
- On epic finale: `sp###` frontmatter/body; story-backed `us###` and `im###` frontmatter when present; feature-add proposed `ft###` frontmatter when present; `docs/board.md`; `docs/archive.md`. A feature-refresh `ft###` is read (to classify and to assert it exists) but never written — `spec-retro` rewrites its refreshed body.

**Writes:**

- Local merge commit on base: `merge: bd-<id>.<N>`.
- Worktree removal + local branch deletion.
- On epic finale: applicable `sp###.md` / `us###.md` / `im###.md` / `ft###.md` frontmatter, spec file relocated `docs/notes/spec/ → docs/notes/archive/spec/`, `board.md`, `archive.md`, one `feat(akm): archive sp<NNN>` commit on `$AKM_ROOT`.
- `bd close <epic-id>` on epic finale.

## Trigger contract

work-merge is invoked **per task**, with the bd task id, by `work-audit` after a successful APPROVED verdict. The id is the only required input.

```
work-merge <bd-id>
```

work-audit's Step 7 Approved path ends with this invocation. No manual user step is required between audit-approve and land.

For a solo developer running outside the scrum-master pipeline, invoke manually after a manual audit:

```
"merge bd-42"   →  work-merge skill fires
```

## Process

### Step 1 — Resolve context

```bash
AKM_ROOT="$(akm-root)"
ID="<bd-task-id>"
# The approved iteration is whichever branch was checked out in the worktree
# that work-audit just inspected. work-audit passes it through.
ITER="<N>"
EPIC="$(bd show "$ID" --json | jq -r '.parent_id // empty')"
SP="$(bd show "$EPIC" --json | jq -r '.notes // ""' | grep -oE 'sp[0-9]+' | head -1)"
```

Required: `$ID`, `$ITER`, `$AKM_ROOT`, `$EPIC`. Spec id `$SP` is only needed for the epic finale; resolve from the epic notes or design. If `$SP` can't be resolved when the finale fires, escalate to the human.

### Step 2 — Per-task local land

#### Choosing `<test-command>` — derive it, never invent it

**The gate must be a command the task's own `success_criteria` asserts will pass.** Read them (`bd show <id>`) and use exactly what they claim. If a criterion says "`npm run test:unit` green", the gate is `npm run test:unit`. If it says "`cargo test -p auth` passes", that's the gate.

**Never reach for a repo-wide "quality" command the task never claimed.** That is the failure mode this rule exists to prevent:

> A reviewer picked `npm run check && npm run test:unit` because it looked like the responsible choice. But `npm run check` was **permanently non-zero** in that repo — 31 pre-existing type errors, tracked as a separate bug. The gate could never pass, on any task, ever. It rolled back a good merge and reported `POST-MERGE FAIL`, which reads as "the code is broken" when the truth was "the gate was impossible".

The trap is that the invented gate is *more* stringent, so it feels safer. It isn't — it's a false-rejection generator, and a gate that cannot pass teaches everyone to ignore gate failures.

Sanity-check before passing a command:

- **Does the task's `success_criteria` actually name it?** If not, don't use it.
- **Is it already failing on base, independent of this task?** Run it on base first if unsure. A command that's red *before* the merge cannot certify the merge. Repos routinely carry known-red tooling (type-check debt, a broken lint config) tracked as its own issue — that belongs to that issue, not to this gate.
- **Does the criterion say "no NEW errors vs a baseline" rather than "zero errors"?** Then a bare exit-code gate is the wrong shape — it cannot express "no worse than before". Pass the part that IS a clean binary (usually the test command) and leave the baseline comparison to work-audit, which already verified it with real numbers.
- **When in doubt, narrower is better.** `<test-command>` is optional and the script skips it if empty. A missing gate is a known hole; a permanently-red gate is a landmine that makes every future failure ambiguous.

#### Prefer a gate script file over an inline command

`<test-command>` may be a **path to a script file** (absolute, or relative to `$AKM_ROOT`). The script runs it directly if executable, else with `nu` for `*.nu` and `bash` otherwise, from `$AKM_ROOT`. Anything else is run with `bash -c` in a clean shell.

Use a file for anything with quotes, pipes, or a nested interpreter (`nu -c '...'`). An inline gate goes through your shell, then the script's `bash -c`, then maybe `nu -c` — each layer eats one level of quoting. On 2026-09-25 exactly that produced three **false** `POST-MERGE FAIL`s in one day (auctions-zyvfr), and the old `reset --hard` rollback then wiped another session's uncommitted work. A file has no quoting layer to get wrong:

```bash
GATE="$(mktemp --suffix=.sh)"
cat > "$GATE" <<'GATE_EOF'
nu -c 'use tools/x.nu *; x check "a b"'
GATE_EOF
bash <skill-path>/work-merge/scripts/land-bd-task.sh "$ID" "$ITER" "$AKM_ROOT" "$GATE"
```

Simple one-word gates (`npm run test:unit`, `cargo test -p auth`) are fine inline.

```bash
bash <skill-path>/work-merge/scripts/land-bd-task.sh "$ID" "$ITER" "$AKM_ROOT" "<test-command-or-gate-file>"
```

Exit codes: `0` landed · `1` usage error or merge conflict (merge aborted, base unchanged) · `2` REJECTED, a post-merge gate failed (merge undone, task reopened) · `3` REFUSED, uncommitted changes overlap the merge or the index is staged (nothing merged, bd untouched; this is not a rejection, so wait for the other session and re-run) · `4` ROLLBACK INCOMPLETE, a gate failed and the merge could not be undone safely (base still carries it; see the message and the bd note for the manual `git revert -m 1`).

Script behavior (`scripts/land-bd-task.sh`):

- Resolves worktree for `bd-<id>.<N>` via `git worktree list --porcelain`.
- `git checkout <base> && git pull --ff-only` (no-op if no upstream).
- **Shared-tree preflight (auctions-zyvfr).** `$AKM_ROOT` is usually the main worktree, shared with parallel sessions. It compares the paths the merge will touch (`git diff --name-only $(merge-base) bd-<id>.<N>`) with every uncommitted path (unstaged, staged, untracked). Any overlap → exit 3 listing the paths, before merging. A staged index → exit 3 too, because git refuses a non-ff merge over a dirty index (that used to surface as git's own exit 2, which callers read as REJECTED). Dirty paths outside the merge are left alone and survive both a land and a rollback.
- `git merge --no-ff bd-<id>.<N> -m "merge: bd-<id>.<N>"`. A conflicting merge is `git merge --abort`ed (exit 1), so base is never left half-merged.
- **Rollback, on any failing post-merge step (dep sync, Go rebuild, test gate), is never `reset --hard`:** `git reset --merge <pre-merge sha>` if HEAD is still our merge commit (it keeps unrelated local changes, and refuses rather than overwrite a conflicting one); `git revert -m 1 <merge>` if another session has committed on top meanwhile. If neither is safe → exit 4 with a loud message and bd note. The script does not escalate.
- **Syncs deps if the merge changed a lockfile**, before the test gate. A task that adds a dependency leaves base's installed deps stale — the tree declares a package that isn't on disk — so the gate fails at config/import time (e.g. vitest `ERR_MODULE_NOT_FOUND`) and rolls back a perfectly good merge as a false `POST-MERGE FAIL`. Detected per ecosystem from the changed lockfile's name: `package-lock.json`/`npm-shrinkwrap.json` → `npm ci`, `yarn.lock`, `pnpm-lock.yaml`, `bun.lockb`, `go.sum`, `Gemfile.lock`, `composer.lock`, `uv.lock`, `poetry.lock`, `Pipfile.lock`. (`Cargo.lock` is deliberately excluded — `cargo test` resolves deps itself.) Only fires when a lockfile actually changed; this is not a blanket install on every land. A failing sync rolls back and reports `POST-MERGE FAIL (dep sync)`, distinguishing "the dependency change is broken" from "the tests failed". Env: `LAND_INSTALL_CMD` overrides *what* runs (never *whether* — still gated on a lockfile change), `LAND_LOCKFILES="a.lock b.lock"` teaches it unrecognised ecosystems, `LAND_SKIP_INSTALL=1` opts out.
- **Rebuilds stale Go artifacts for modules the merge touched**, after dep sync and before the test gate (dotfiles-xwg0). Six `dot.yaml` files build a Go binary that then lives outside source control (`agent-monitor`, `akm-graph`, `preview`, `hotkeyd`, `gopass` ×2, `d2`); `go test` — the usual `<test-command>` — exercises the *source*, not that installed binary, so a merge that changes Go source can otherwise land clean while the artifact everyone actually runs silently keeps the old build (this bit twice in one session before this gate existed — a human caught it both times, not a gate). Runs `go-stale rebuild --repo "$AKM_ROOT" --since ORIG_HEAD` (`nushell/actions/go-stale`), scoped by `--since` to only the module(s) this merge's diff actually touched — not all six/seven on every land. A build failure rolls back and reports `POST-MERGE FAIL (go rebuild)`, same contract as the dep-sync and test gates: the merge itself is what's broken, not a pre-existing test. No-op (never blocks) if `go-stale` isn't present or executable, or `nu` isn't on PATH. Env: `LAND_SKIP_GO_REBUILD=1` opts out.
- Runs `<test-command>` if provided.
  - **Fail (exit 2):** undoes the merge as above (exit 4 if it cannot), reopens task as `in_progress` with `POST-MERGE FAIL` note, leaves worktree intact, exits 2. work-merge propagates this as REJECTED back to work-audit.
  - **Pass:** continues.
- Removes the approved worktree (`git worktree remove`, no `--force`) and deletes the approved branch (`git branch -d`).
- **Sweeps sibling iterations:** any other `bd-<id>.*` branches (rejected earlier attempts whose cleanup was skipped) get their worktrees removed `--force` and branches deleted `-D`. Rejected iterations never merge into base, so `-D` is required and safe.
- `git worktree prune`.

No push. The base branch has a new merge commit; it stays local until spec-retro.

### Accepting the worker after a successful land

The per-task land above (Step 2) is runtime-neutral — it merges the branch,
gates on tests, and removes the worktree the same way regardless of what
dispatched the worker. What the land script does NOT do is retire the
worker's own session: a completed worker stays inspectable (cite the
*inspect* row in `../meta-patterns/runtime-adapter.md`'s `## operation
binding`) until something explicitly runs *accept and clean* for it.

After `land-bd-task.sh` succeeds, the dispatcher runs *accept and clean* for
that task's worker and no other — cite the binding row rather than a tool
name here. Accept-and-clean refuses a worker that isn't complete, and refuses
one whose worktree still holds uncommitted work, so a successful merge never
licenses deleting something nobody reviewed. It must also tolerate a worker
that an earlier retry already accepted and cleaned — a no-op on an
already-clean state, not an error. If the land FAILED, do not run accept and
clean: the worker and its worktree are what the retry needs.

A cleanup that fails midway is reported, and the worker's identity and result
stay readable via *inspect* — finish by hand from there.

### Step 3 — Last-child check

```bash
OPEN_CHILDREN=$(bd list --parent "$EPIC" --status open,in_progress,blocked --json | jq 'length')
```

- `OPEN_CHILDREN > 0` → report `TASK_LANDED`. Done. Other tasks still in flight.
- `OPEN_CHILDREN == 0` → continue to Step 4 (epic finale).

### Step 4 — Epic finale (last child only)

```bash
# Feature-add specs have no story lineage — pass the slots empty and let
# archive-epic.sh classify the shape and resolve the proposed ft### deliverable.
# Story lineage lives ONLY in the spec's ## solves / ## implements sections;
# never grep the whole body for the first [[us###]] / [[im###]], because specs
# cite unrelated ids in prose to record them as surveyed NON-dependencies, and
# reading one of those as lineage archives the spec under the wrong shape (and
# flips another story's status). archive-epic.sh infers the same way when the
# slots are blank, so passing "" "" is the normal call for both shapes.
US="" ; IM=""

bash <skill-path>/work-merge/scripts/archive-epic.sh "$SP" "$US" "$IM" "$EPIC" "$AKM_ROOT"
```

Script behavior (`scripts/archive-epic.sh`):

- Validates lifecycle shape before mutation: story-backed (`us###` + `im###`), story-refresh (`## refreshes [[im###]]…` on already `accepted`/`stable` implementations; all `## solves` stories `ready`), feature-add (unique proposed `ft###`), feature-refresh (`## extends [[ft###]]` on an already `accepted`/`stable` feature), refactor (`## refactors <what>` with no other lineage), or mixed (story + feature). Unsupported or ambiguous shapes abort with no file changes.
- Flips applicable statuses: story-backed `us###.status: ready → done` and `im###.status: proposed → accepted`; story-refresh flips every solved `us###: ready → done` and leaves the refreshed `im###` untouched; feature-add `ft###.status: proposed → accepted`; feature-refresh leaves the `ft###` untouched; always `sp###.status: ready → done`.
- Flips `sp###` footer line `Index: [[board]] → [[archive]]`.
- `git mv`s the delivered spec `docs/notes/spec/sp###.md → docs/notes/archive/spec/sp###.md` (the archive mirror; `spec/` then holds only active specs). akm id-allocation + alias lookup span both dirs, so the id stays reserved and the spec stays findable via `akm read`.
- Removes `[[sp###...]]` line from `$AKM_ROOT/docs/board.md`.
- Inserts `[[sp###...]]` under `$AKM_ROOT/docs/archive.md ## done`.
- `git -C "$AKM_ROOT" add ... && git commit -m "feat(akm): archive sp<NNN>"`.
- `bd close <epic-id> --reason "Merged via sp###. All child tasks closed by work-audit."` only after the archive commit succeeds.

All local. No push.

### Step 5 — Report

After per-task land only:

```
work-merge: TASK_LANDED bd-<id>.<N>

Base: <base-branch> (local, +1 merge commit)
Worktree: removed (was <path>)
Branch: deleted (bd-<id>.<N>)
Epic <epic-id>: <N> open children remaining
```

After epic finale:

```
work-merge: TASK_LANDED + EPIC_DONE bd-<id>.<N>

Base: <base-branch> (local, +1 merge commit)
Worktree: removed
Branch: deleted (bd-<id>.<N>)
AKM flip: story-backed us### → done + im### → accepted, story-refresh every solved us### → done (im### unchanged), feature-add ft### → accepted, feature-refresh ft### unchanged, sp### → done (only applicable artifacts)
Board → archive: sp### moved
Epic <epic-id>: closed
Local commits pending push: <count from git log @{u}..HEAD if upstream, else N>

Next: run spec-retro for sp### — it refreshes the AKM graph and pushes everything to remote.
```

## Disambiguation

- **Task not yet closed by work-audit** → block; this skill is post-approval only. The implementer should be running `work-audit` first.
- **Branch `bd-<id>.<N>` doesn't exist** → block; the implementer didn't follow the naming convention. Manual recovery: have implementer rename the branch, then re-run.
- **Land refused (exit 3)** → the main worktree has someone's uncommitted changes on paths this merge touches, or a staged index. Do NOT stash or discard them: they belong to another session. Wait for it to commit, then re-run the land. The task stays closed, and nothing is rejected.
- **Rollback incomplete (exit 4)** → base still carries the merge. Follow the message: once the conflicting local change is committed or stashed by its owner, `git revert -m 1 <merge sha>`.
- **Post-merge tests fail** → script rolls back, reopens task, returns REJECTED. work-audit (or the user) re-dispatches the implementer.
- **Worktree has uncommitted changes** → `git worktree remove` refuses. Investigate before forcing — usually an in-flight discovery that wasn't filed as a separate task. File it, commit / stash / discard, then re-run.
- **Epic finale fires but `sp###` id can't be resolved from epic notes** → escalate; finale needs the spec id to flip statuses. Manual recovery: provide the id, re-run with explicit sp.
- **Feature-add finale cannot resolve exactly one proposed `ft###` deliverable** → block before mutation and route back to spec refinement; do not invent `us###` or `im###` lineage.
- **Spec widens an `ft###` that is already `accepted` / `stable`** → that is the feature-refresh shape, and it is recognised ONLY from an explicit `## extends [[ft###]]` section in the spec. Add the declaration to the spec and re-run; do NOT relax the check so a cited accepted `ft###` classifies on its own. A feature-add spec whose `ft###` was never minted as `proposed` cites it identically, and inferring a refresh from the citation would archive that spec silently and strand the feature un-accepted forever. Absent the declaration, the shape fails closed on the pre-existing "no unique proposed `ft###`" error — which is the correct, loud outcome.
- **Story-backed finale has only one of `us###` / `im###`** → block before mutation; the existing story-backed contract is unchanged.
- **Spec delivers stories by refreshing `im###` that are already `accepted` / `stable`** (typically several `us###` in `## solves`, no new im) → that is the story-refresh shape, recognised ONLY from an explicit `## refreshes [[im###]] …` section. Add the declaration and re-run with blank us/im slots; do NOT infer it from accepted im### cited in prose, for the same fail-closed reason as `## extends`. Spec-retro rewrites the refreshed im### bodies.
- **Spec rewrites existing code and delivers no `us###`, `im###` or `ft###`** (a language port, a refactor) → that is the refactor shape, recognised ONLY from an explicit `## refactors <what>` section naming what is rewritten. Add the declaration and re-run with blank us/im slots; only the spec flips. Do NOT treat absent lineage as a refactor: a spec that forgot its `## solves` would then archive silently with its story stranded ([[adr0026]]).

## Key Principles

- **Local only.** Every command here mutates the local repo. Push lives in spec-retro so the AKM refresh and the code land remotely as one batch.
- **Per-task land, not per-spec.** Each `bd-<id>.<N>` lands as it passes audit. Worktrees are ephemeral — they vanish before the next task starts, so the stale-worktree problem doesn't exist.
- **`--no-ff` preserves bd boundaries.** `git log --first-parent <base>` shows one commit per bd task — readable history.
- **Test gate before cleanup.** Worktree is the only place to recover from a bad merge. Remove it only after post-merge tests pass.
- **No partial epic finale.** If the AKM flip starts and any file edit or archive commit fails, the script aborts before bd close and restores the file snapshot. If bd close fails after the archive commit, the script resets that local commit and restores the same snapshot before exiting.
- **Spec-retro is the next caller.** On epic finale, the report points the human/dispatcher at spec-retro for graph refresh + push. work-merge does not call spec-retro itself.

## Integration

**Triggered by:**

- `infinifu:work-audit` — auto-invokes work-merge on APPROVED verdict (per task).
- Solo dev — manual invocation after manual audit.

**Calls:**

- `scripts/land-bd-task.sh` — per-task merge + test + worktree cleanup.
- `scripts/archive-epic.sh` — last-child epic finale (AKM flip + board→archive + bd close epic + AKM commit).
- `bd list --parent <epic-id>` / `bd show` / `bd close` — task / epic queries and state writes.

**Hands off to:**

- `infinifu:spec-retro` — only when EPIC_DONE was reported. spec-retro refreshes the AKM graph (im### body rewrite, new ADRs, ft### updates, us### drafts) and pushes everything to remote.

**Out of scope (do NOT call from here):**

- `spec-retro` — work-merge announces, does not invoke. The user (or dispatcher) runs spec-retro.
- `implementation-write` / `adr-write` / `story-write` — narrative refresh belongs to spec-retro.
- `git push` / `gh pr create` / `bd dolt push` — spec-retro owns remote sync.
- Source code changes — work-merge does not edit `src/`.
