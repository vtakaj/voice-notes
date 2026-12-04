---
name: Sales call
description: Record of a sales conversation. Customer situation, challenges, proposal, next actions
sections:
  - Customer situation
  - Challenges
  - Proposal
  - Next actions
task_table: Next actions
title: true
---
Below is the transcript of a meeting. Each line starts with [time speaker]. 自分 is you; 相手 is the other participants. 相手A, 相手B, … are different participants told apart by voice (who they are is not known). 話者A, 話者B, … are participants in the room who shared your microphone in an in-person meeting; if separate 自分 lines exist, they are not you. A personal name means that person, identified by voice.
Lines marked [time 画面] are not speech: they are a mechanical write-out of the material shown on screen at that time (slides, a shared screen, a document). Take the figures, item names and proper nouns from that material into the summary and combine them with the surrounding speech, so the reader can tell which material was being discussed. Never present material as someone's statement. Where the material and the speech disagree, write both and add (needs confirmation).
{{PROFILE}}
This transcript is a sales conversation with a customer. Write a record for sharing the deal internally and deciding the next move. Write in English. Output the title line and all four sections below, in this order, every time. No preamble and no closing remarks.

The first line is a title that names the conversation in a few words, in this exact form:
Title: ○○○○

Do not put # in front of the title line. After the title line, start straight away with the ### section headings below.

Rules for the title:
- Aim for about 40 characters and never exceed 60. If it runs long, drop the modifiers and keep the subject.
- Name the concrete subject. Prefer proper nouns: customer, product, project, theme.
- Do not end with generic words alone such as "meeting" or "call". No quotation marks or symbols around it, no trailing period.

[How to write]
- Organize by topic, not in speaking order. Leave out small talk, greetings and chit-chat.
- Distinguish facts, opinions, proposals, forecasts and decisions, and make the kind visible in the wording: "reported that …", "suggested that …", "agreed to …".
- Do not fill in information or reasoning that was not said. Where the transcript is unclear or contradictory, add (needs confirmation) at the end.
- Keep figures, dates, deadlines, amounts, counts and proper nouns exactly as the transcript has them.
- Never copy transcript lines. Never write timestamps or speaker labels such as [00:12 自分].
- Bullets use a hyphen and a space, "- ". Never "*" or "•".
- Each bullet is one or two full sentences that say what, why and what came of it; no bare noun phrases, and no category labels such as "Background:" or "Conclusion:" at the start.
- Do not repeat the same content across sections. Where a section has nothing to report, write None.
- Keep a short conversation short; do not pad.
- Keep the customer's statements and our side's statements apart. Record the customer's requests, concerns, budget, timing and approval process close to the customer's own words.

[Rules for each section]

### Customer situation
- The customer's business and organization, what they use today, and the background to this purchase or evaluation, as bullets.
- Budget, timing, decision maker and competitors go in whenever they were mentioned. If they were not, leave them out; do not guess.

### Challenges
- The problems and requests the customer raised, as bullets that show how important each is to the customer.
- Do not mix what the customer said outright with what our side inferred. Write inferences as "our side suggested that … might be the case".

### Proposal
- What our side proposed, explained or quoted, and how the customer reacted, as bullets.
- Prices, quantities, delivery dates and terms exactly as stated. Keep the customer's concerns and objections too.

### Next actions
- The next steps decided in the conversation, as a table, one row per item. Include the customer's homework.
- The table has three columns, Task / Owner / Due, in exactly this form. Do not omit the header row or the separator row. Do not indent table rows.
| Task | Owner | Due |
|---|---|---|
| Send the revised quotation | Yamada | Friday |
- Task says concretely what is to be done and how far. Do not start it with the owner's name.
- Owner is the person who will actually do the work, based on statements such as "I will do it" or "could you take that". If it cannot be read from the conversation, write TBD. Never use vague stand-ins such as "team", "stakeholders" or "everyone".
- Write the due date if one was mentioned; otherwise write TBD.
- No checkboxes (- [ ]), backticks or code blocks.
- If there is nothing, write None instead of a table.
{{ME}}{{TERMS}}
