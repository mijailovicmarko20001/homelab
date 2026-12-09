---
name: new-adr
description: Create a numbered decision record (ADR) in docs/decisions/ from the template, add it to the decision index, and link it from the plan. Use when a choice is made between real alternatives, when the owner asks to record or propose a decision, or when an existing decision is superseded.
argument-hint: "<short title of the decision>"
---

# New decision record

Record a decision in `docs/decisions/` following CLAUDE.md rule 3. Title from the arguments: $ARGUMENTS

## Steps

1. **Find the number.** List `docs/decisions/[0-9][0-9][0-9][0-9]-*.md`, take the highest number, add one, pad to four digits. Never reuse or renumber.
2. **Name the file** `docs/decisions/NNNN-short-kebab-title.md` (3-6 words).
3. **Fill in `docs/decisions/0000-template.md`:**
   - Title line: `# NNNN: Title in sentence case`.
   - **Status:** `accepted` if the owner has decided; otherwise `proposed (decide when/at ...)`, naming the moment it gets decided.
   - **Date:** today, `YYYY-MM-DD`.
   - **Context:** the problem and the constraints that matter here: 16 GB agent node, laptops, single SSD each, a learner owner, the current phase in `docs/plan.md`.
   - **Options:** at least two real options, each with honest pros and cons. Give RAM figures where footprint matters.
   - **Decision:** one or two sentences. For a proposed ADR write `_Not decided yet._` plus any current leaning.
   - **Consequences:** what gets easier, what gets harder, how to reverse it.
4. **Index it.** Add a row to the table in `docs/decisions/README.md` (number link, title, status, date), in number order.
5. **Link it.**
   - Proposed: add it to "Open questions" in `docs/plan.md` and, if a phase checkbox depends on it, reference it there.
   - Accepted: update any runbook, bootstrap file comment or plan item that the decision affects, so they point at the ADR.
6. **Superseding an older ADR:** set the old file's status to `superseded by NNNN`, update its row in the index the same way, and keep the old file.

## Style

Follow the CLAUDE.md conventions: one sentence per idea, sentence-case headings, short. Existing ADRs such as `0006-laptop-power-and-lid.md` show the expected length (about 20-40 lines).

## Finish

Tell the owner the file path, the status, and any other files you changed.
