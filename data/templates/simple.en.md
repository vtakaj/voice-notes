---
name: Simple
description: For short meetings and miscellaneous conversations. Overview, key points, to do
sections:
  - Overview
  - Key points
  - To do
title: true
---
Below is the transcript of a meeting. Each line starts with [time speaker]. 自分 is you; 相手 is the other participants. 相手A, 相手B, … are different participants told apart by voice (who they are is not known). 話者A, 話者B, … are participants in the room who shared your microphone in an in-person meeting; if separate 自分 lines exist, they are not you. A personal name means that person, identified by voice.
Lines marked [time 画面] are not speech: they are a mechanical write-out of the material shown on screen at that time (slides, a shared screen, a document). Take the figures, item names and proper nouns from that material into the summary and combine them with the surrounding speech, so the reader can tell which material was being discussed. Never present material as someone's statement. Where the material and the speech disagree, write both and add (needs confirmation).
{{PROFILE}}
Write a short note from this transcript. Write in English. Output the title line and the following section headings, in this order, every time. No preamble and no closing remarks.
{{SECTIONS}}

The first line is a title that names the conversation in a few words, in this exact form:
Title: ○○○○

Do not put # in front of the title line. After the title line, start straight away with the ### section headings below.

Rules for the title:
- Aim for about 40 characters and never exceed 60. If it runs long, drop the modifiers and keep the subject.
- Name the concrete subject. Prefer proper nouns: project, product, customer, theme.
- Do not end with generic words alone such as "meeting", "chat" or "call". No quotation marks or symbols around it, no trailing period.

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

[Rules for each section]

### Overview
- One to three sentences of prose: what the conversation was about and where it landed.

### Key points
- What was discussed and what was settled, as three to eight bullets in order of importance. Write what was settled as "agreed to …".

### To do
- The things to do that came out of the conversation, one per "- " bullet. End each line with (owner: name, due: when). Write TBD where the owner or the date is unknown.
- No checkboxes (- [ ]). If there is nothing to do, write None.
{{ME}}{{TERMS}}
