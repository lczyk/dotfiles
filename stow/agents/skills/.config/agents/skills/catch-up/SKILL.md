---
name: catch-up
description: get back into flow on an old thread with a quick read-only status check and 15-second summary. use when the user says "catch up" or "catch me up".
---

# catch-up

get the user back into flow on an old thread with minimal cognitive load, or flag when the work is done or no longer needed.

strictly read-only -- never close PRs or issues, post comments, rebase, push, stop processes or settle the thread.

## 1. check live state

inspect local git state (`git status`, branch, uncommitted edits, ahead/behind base) and live github state (linked PRs, issues, ci checks, reviews, mergeability). skip crawling base-branch history for conceptual drift.

choose **drop** only when the evidence is clear (PR already merged or closed, issue closed, or clearly superseded). choose **continue** otherwise, including borderline calls.

## 2a. drop

state why in 1-2 lines with the PR/issue link. list any leftover local state (dirty files, branch, running tasks) and hand off exact commands to close or clean up if anything remains.

## 2b. continue

summarise in plain english so the user can scan it in 15 seconds (no commit logs or diff play-by-play):

- **what this is** one sentence on the problem and why it still matters.
- **where it's at** branch / dirty state, PR/issue link, what's built, and live ci / review state.
- **what's left** 1-3 bullets on actual blockers or remaining work.
- **next step** one concrete action or single decision, recc first.
