---
name: tighten-tests
description: review a test suite for vacuous, duplicate and overlong tests, then cut and merge them so the suite gets shorter and easier to read without losing coverage. use when the user asks to tighten, trim, dedupe or clean up tests, or to find tests that don't test anything.
---

# tighten-tests

make a test suite smaller and clearer without making it weaker. every surviving test should fail for a reason worth knowing about, in as few lines and assertions as it can.

deliver the edited suite plus a short report. if the user only asked for a review ("scope this", "what would you cut"), stop after the report without editing.

## scope

use the files or tests covering the code the user names (otherwise ask). read the code under test as well as the tests -- you can't spot vacuous tests without knowing what the code does.

## process

1. **baseline** run the suite via the project's check target and note test and line counts. if it fails before you start, stop and say so.
2. **inventory** list every test by length (longest first) and read all of them before changing any.
3. **classify** sort each into keep, trim, merge or drop. every merge or drop must name the test covering that behaviour afterwards -- no name means it stays.
4. **edit** smallest change that gets there, keeping file structure, naming and helpers. add a helper only when it removes repetition in 3+ places or collapses a loop to one readable line.
5. **verify** rerun the suite (twice if timing-sensitive). for each rewritten or merged test, break the guarded code in a scratch copy to confirm it fails, then delete the copy.
6. **report** see below.

## what to cut

- **vacuous** can't fail or only tests the language -- a constant compared against itself, schema enum vs the list it maps over, trivial getters, framework behaviour, a mock's own return value, or asserting setup.
- **mirror** copies a config / hook / spec into the test to keep them in sync -- read the real source instead so drift actually fails.
- **duplicate** same behaviour tested twice -- unit-test logic once and wire-test higher layers once, merge tests with identical setup and different asserts, keep a repeated assertion only where it's the point.
- **change detector** asserts verbatim implementation (exact log text, flag order, internal call order) with no external contract -- drop unless exact form is a contract (security flags, wire format, script-parsed output), and note kept ones.
- **implied assertions** preconditions proven by the next assert, size checks before exact equality, partial `includes` subsumed by equality.
- **too long** setup dominates -- turn repeated cases into a table (`[[input, want], ...].each`), extract repeated setup, split unrelated behaviours unless they share setup and tell one story.

## what to keep

- **regression tests** check `git log -S` / `git blame` on oddly specific tests. keep confirmed regressions and mark unmarked ones with a one-line `REGRESSION: <what broke>` (the failure, not a ticket / PR). if unsure, keep and list in the report.
- **`COVER:` tests** deliberate -- leave them.
- **distinct edge cases** one case per distinct branch (empty input, unborn repo, non-utf8, signal death), not one per example.
- **slow but real** real git / subprocess tests -- prefer trimming asserts over swapping in fakes.

## code under test

fix dead test-only code or unreachable guards exposed in scope rather than leaving them "found, not fixed", and list each in the report. behaviour changes stay out of scope -- list those instead.

## guardrails

- never drop coverage or weaken an assertion just to force a merge.
- follow the project's rules for committed files (ascii, comment density, test style) -- don't introduce new conventions during cleanup.
- don't commit unless asked (one category per commit: `test:` for tests only, `refactor:` when production code changed too).

## report

keep it succinct (no "how it was checked" verification play-by-play):

- tests before -> after, lines before -> after, suite status after.
- grouped by kind (vacuous, mirror, duplicate, change detector, tightened, dead code): what went and where coverage lives now, one line each.
- judgement calls kept on purpose (contracts, unconfirmed regressions) and why.
