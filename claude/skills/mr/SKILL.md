---
name: mr
description: Open a merge request (GitLab via glab, GitHub via gh) the way the user wants it — fresh branch off latest origin/main, minimal diff with no whitespace/realignment noise, one commit, created as DRAFT, then stop and hand over. Use whenever you are about to push a branch for review, create/update an MR or PR, or the user says "create the MR", "open a merge request", "make a PR", "push it for review", even in repos you have not worked in before (terraform, infra, config repos included). Also governs every later action on that MR: marking ready, closing, replacing, force-pushing, assigning reviewers.
---

# Merge requests

The user reviews every MR before anyone else sees it as ready. An MR you open is
a proposal in draft, not a finished action. Everything below serves two goals:
the reviewer sees only the intended change, and the user keeps control of every
state change on the MR.

## 1. Start from the latest base

```bash
git fetch origin
git switch -c <topic-branch> origin/main   # or the repo's default branch
```

Never reuse an older feature branch for new work, even if its name fits. Old
branches are often already squash-merged: their commits reappear in the MR and
conflict with main. Check first with `git log --oneline origin/main..HEAD`. If
it lists commits that aren't part of this change, you're on the wrong base.

## 2. Make the minimal diff

Change only the lines the task needs. Formatters (`terraform fmt`, yaml/json
pretty-printers, editors) realign neighbouring lines. One long new key can shift
a whole `=` column and turn 1 real line into 5 changed ones.

- In terraform/HCL, alignment groups break at blank lines and multi-line blocks.
  Place a new attribute where it doesn't widen an existing group (e.g. after a
  block), or reuse a key length that's already there.
- Don't rewrite files through scripts that change line endings or trailing
  whitespace.
- Before committing, read `git diff origin/main` yourself. Every hunk must be a
  change you meant. If a hunk changes only whitespace or alignment (4 of 5 rows
  identical), fix it before it leaves your machine.

## 3. One commit, then push

Make the change one commit. Once you've pushed, fixes become extra commits
(squashing would need a force-push, see §5), so get it right before the first
push. Push with a plain `git push -u origin <topic-branch>`.

## 4. Create it as draft

```bash
glab mr create --draft --source-branch <b> --target-branch main --title "<what changed>" --description "<why + follow-ups>" --yes
gh pr create --draft --base main --title "..." --body "..."
```

Write the title for the change, not the branch. The description covers what
changed, why, and any steps needed after merge (apply, reconnect credentials…).
Don't assign reviewers or assignees: the user does that.

Then **stop**. Report the link and the diff summary (files, hunks) and say it's
waiting for their check.

## 5. Everything after creation is the user's call

Once the MR exists, these actions change what the reviewer and team see. Do them
only on a direct, unambiguous instruction for that specific action:

| Action | Rule |
|---|---|
| Mark ready (`--ready`) | Only on an explicit "mark it ready" instruction. "ok", "approved", "for approval" are not that instruction. If unsure, ask. |
| Close an MR | Never on your own. Not even to replace it with a cleaner one. |
| Open a replacement MR | Ask first. Offer it as one option. |
| Force-push / rebase / amend a pushed branch | Ask first. If a permission check blocks it, stop and explain. Never route around it with a new branch or MR. |
| Merge, approve, assign, request review | Never. |

`glab`/`gh` run with the user's token, so the timeline shows your actions under
their name. One unrequested ready→draft flip already confused a reviewer. That's
why every state change waits for the user.

When something goes wrong after creation (conflict, noisy history, blocked
push), describe the problem and the options (e.g. "tick Squash commits on
merge", "I can force-push if you allow it") and let the user pick. The smallest
reversible fix is usually right. The MR itself stays as it is until they answer.

## 6. Check state before reporting

Before you say what state an MR is in, read it live:

```bash
glab api projects/:id/merge_requests/<iid> | python3 -c "import json,sys;d=json.load(sys.stdin);print(d['state'],d['draft'],d['detailed_merge_status'])"
```

It may have been merged, re-drafted, or reviewed since you last looked.
