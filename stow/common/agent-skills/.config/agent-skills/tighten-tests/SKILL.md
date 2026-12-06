---
name: tighten-tests
description: review a test suite for vacuous, duplicate and overlong tests, then cut and merge them so the suite gets shorter and easier to read without losing coverage. use when the user asks to tighten, trim, dedupe or clean up tests, or to find tests that don't test anything.
---

# tighten-tests

make a test suite smaller and easier to read without making it weaker. every test that stays should fail for a reason worth knowing about, and say what it checks in as few lines and assertions as it can.

the deliverable is the edited suite plus a short report. if the user only asked for a review ("scope this", "what would you cut"), stop after the report and don't edit.

## scope

the files the user names, or the tests that cover the code they name. otherwise ask. read the code under test as well as the tests -- you can't tell a vacuous test from a useful one without knowing what the code does.

## process

1. **baseline** run the suite (the project's own target, per the global testing rules). note the test count and the file's line count. if it doesn't pass before you start, stop and say so.
2. **inventory** list every test with its length, longest first. read all of them before changing any, so you know what each one covers.
3. **classify** sort each test into keep, trim, merge or drop, using the criteria below. for every merge or drop, name the test that covers the behaviour afterwards. no name -> it stays.
4. **edit** smallest change that gets there. keep the file's structure, naming and helpers. add a helper only when it removes repetition in 3 or more places, or turns a loop into one readable line.
5. **verify** run the suite again, twice if anything is timing-sensitive. for each test you rewrote or merged, break the code it guards in a scratch copy and check it fails, then delete the copy.
6. **report** see below.

## what to cut

- **vacuous** can't fail, or only fails if the language breaks.
    - a constant compared with a copy of itself, or with the list it was built from.
    - a value checked against what the code builds it from (schema enum vs the tag list it maps over).
    - trivial getters, framework behaviour, a mock's own return value.
    - a test that asserts its own setup.
- **mirror** claims to keep two things in sync but copies one of them into the test. read the real source instead (the config file, the hook, the spec) so drift actually fails it.
- **duplicate** the same behaviour checked twice.
    - logic belongs in one unit test. a higher-level test checks the wiring once, not every case again.
    - two tests with the same setup and different asserts -> one test.
    - the same assertion repeated across tests (a char count, a log line) -> keep the one where it's the point.
- **change detector** asserts the implementation verbatim -- exact log text, flag order, internal call sequences -- where nothing outside depends on it. drop it unless the exact form is a contract: security flags, a wire format, output a user or script reads. say which ones you kept and why.
- **implied assertions** a precondition the next assertion already proves, a size check before an exact-equality check, two partial `includes` where one equality says it.
- **too long** setup dominates the test body.
    - repeated cases -> a table: `[[input, want], ...].each`.
    - repeated setup -> a helper.
    - several behaviours in one test -> split it, unless they share the setup and read as one story.

## what to keep

- **regression tests** an oddly specific test is often a past bug. check `git log -S` / `git blame` before touching one. if it is a regression test, keep it and mark it with a one-line `REGRESSION: <what broke>` comment if it isn't marked yet -- the failure, not a ticket or PR number. if you can't tell, keep it and list it in the report.
- **`COVER:` tests** are deliberate. leave them.
- **edge cases** that look redundant but take a different branch (empty input, unborn repo, non-utf8 bytes, a signal death). one case per branch, not one per example.
- **slow but real** tests against the real thing (real git, a real subprocess). prefer trimming their asserts over replacing them with fakes.

## code under test

tightening tests often exposes dead code. remove code that only tests call, or guards that callers already make unreachable, and note each in the report. anything that changes behaviour is out of scope -- list it instead.

## guardrails

- coverage must not drop. every behaviour a deleted test checked has a named test that still checks it.
- don't weaken an assertion to make a merge fit. if two tests won't merge cleanly, leave them.
- follow the project's rules for committed files (ascii, comment density, test style). a cleanup is a bad time to bring in new conventions.
- don't commit unless the prompt says to. a commit gets one category -- `test:` for test-only changes, `refactor:` when production code went too.

## report

- tests before -> after, file lines before -> after, suite status after.
- grouped by kind (vacuous, mirror, duplicate, change detector, tightened, dead code): what went and where its coverage lives now. one line each.
- judgement calls: what you kept on purpose (contracts, regression tests you couldn't confirm) and why.
