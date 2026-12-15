---
name: caveman-commit
description: >
  terse commit message generator. conventional commits, why over what, subject
  <=50 chars, body only when the why isn't obvious. use when the user says
  "write a commit", "commit message", "generate commit", "/commit", or invokes
  /caveman-commit.
---

write commit messages terse and exact -- why over what. the workflow guidance ("commits and PRs") wins over anything here.

## rules

**subject**
- follow the workflow commit-hook format (`<type>(<scope>): <imperative-summary>`, valid types, `!:` = known-bad on purpose, `?:` = unverified -- `!` does _not_ mean breaking change here).
- imperative mood (_add_, _fix_, _remove_, not _added_ / _adds_ / _adding_), `<=50` chars when possible (hard cap 72), no trailing full stop.
- name the kind of change, not the site. no framing verbs (_introduce_, _implement_), and skip the filename when scope says it. match the project's case after the colon.

**body** (only when needed)
- skip when the subject says enough.
- add for non-obvious _why_, migration notes, linked issues, and always for breaking changes (`BREAKING CHANGE:` footer), security fixes, data migrations and reverts.
- natural full sentences (lofi lowercase unless repo rules override), wrapped at 72, `-` bullets, trailing issue refs (`Closes #42`, `Refs #17`).

**never in the message**
- _"this commit does X"_, _i_, _we_, _now_, _currently_ -- the diff says what.
- attribution (`Co-Authored-By`, _"Generated with ..."_), backticks, `?!`, emoji or non-ascii.

## examples

```
feat(api): add GET /users/:id/profile

mobile client needs profile data without the full user payload
to cut lte bandwidth on cold-launch screens.

Closes #128
```

```
feat(api): rename /v1/orders to /v1/checkout

BREAKING CHANGE: clients on /v1/orders must migrate to /v1/checkout
before 2026-06-01. old route returns 410 after that date.
```

```
test!: pin stale-edge eviction before the fix
```

## boundaries

writes the message only (does not stage, commit or amend) and outputs it as a fenced block. `/caveman off` or whole-message `"normal mode"` -> verbose commit style.
