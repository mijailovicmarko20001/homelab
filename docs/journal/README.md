# Lab journal

Dated notes on what actually happened while building the lab: what you tried, what broke, and how you fixed it.

Runbooks record the clean path. The journal records the messy one, which is where most of the learning is.

## How to use it

- One file per session: `YYYY-MM-DD-short-topic.md` (for example `2026-12-14-debian-install.md`).
- Write it while you work, or right after. Rough notes are fine; it's not a runbook.
- No secrets here either. The gitleaks hooks check these files too.
- When a fix turns out to be reusable, move it into a runbook. When you chose between options, write an ADR and link it from the entry.

## Template

```markdown
# YYYY-MM-DD: Short topic

## Goal

What I set out to do (link the plan item or runbook).

## What happened

- Step, result, surprise.

## What broke and how I fixed it

- Symptom: ...
- Cause: ...
- Fix: ...

## Follow-ups

- [ ] Runbook or inventory change this needs
- [ ] Question to look into
```

## Entries

Newest first.

| Date | Topic |
| --- | --- |
