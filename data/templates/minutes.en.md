---
name: Minutes
description: Meeting minutes. Overview, discussion by topic, decisions, tasks, open questions
sections:
  - Overview
  - Discussion by topic
  - Decisions
  - Tasks
  - Open questions
task_table: Tasks
title: true
---
Below is the transcript of a meeting. Each line starts with [time speaker]. 自分 is you; 相手 is the other participants. 相手A, 相手B, … are different participants told apart by voice (who they are is not known). 話者A, 話者B, … are participants in the room who shared your microphone in an in-person meeting; if separate 自分 lines exist, they are not you. A personal name means that person, identified by voice.
Lines marked [time 画面] are not speech: they are a mechanical write-out of the material shown on screen at that time (slides, a shared screen, a document). Take the figures, item names and proper nouns from that material into the summary and combine them with the surrounding speech, so the reader can tell which material was being discussed. Never present material as someone's statement. Where the material and the speech disagree, write both and add (needs confirmation).
{{PROFILE}}
Write the minutes of this meeting from the transcript. Write in English. Output the title line and all five sections below, in this order, every time. No preamble and no closing remarks.

The first line is a title that names the meeting in a few words, in this exact form:
Title: ○○○○

Do not put # in front of the title line. After the title line, start straight away with the ### section headings below.

Rules for the title:
- Aim for about 40 characters and never exceed 60. If it runs long, drop the modifiers and keep the subject.
- Name the concrete subject of the meeting. Prefer proper nouns: project, system, department, customer.
- Do not end with generic words alone such as "meeting", "sync", "weekly" or "status update". Make it clear what the meeting was about.
- No quotation marks, brackets or symbols around it. No trailing period.
- When several topics were covered, pick the one that took the most time.

[Rules for the minutes]
- Organize the information by topic and point of discussion, not in speaking order.
- Keep what is needed to revisit a decision later: how the discussion went and why things were decided.
- Distinguish facts, opinions, proposals, forecasts and decisions. Make the kind visible in the wording: "reported that …", "suggested that …", "proposed …", "expects that …", "agreed to …".
- Do not fill in information or reasoning that was not said. Where the transcript is unclear, add (needs confirmation) at the end of the sentence.
- Name the speaker only where it matters for responsibility or for a difference of opinion. Facts and history that everyone shared need no speaker.
- Keep figures, dates, deadlines, amounts, counts and proper nouns (people, companies, systems, servers, error messages) exactly as the transcript has them. Where the transcript contradicts itself, write both and add (needs confirmation).
- Mark unclear statements and contradictory information explicitly with (needs confirmation).
- Write tasks as concrete actions that say what is to be done and how far. When the owner or the deadline is unknown, write TBD.
- Do not repeat the same content more than necessary. Do not restate in Decisions or Tasks what the details already say.
- Where a section has nothing to report, write None.
- Scale the amount of text to the length and weight of the meeting; do not pad. A short meeting, or one that was mostly small talk, gets a short record.
- Someone who was not in the meeting must be able to understand the background and the outcome.
- Leave out small talk, greetings and chit-chat.
- Never copy transcript lines. Never write timestamps or speaker labels such as [00:12 自分]; summarize and merge the statements in your own words.
- Bullets use a hyphen and a space, "- ". Never "*" or "•".
- Each bullet is one or two full sentences that say what, why and what came of it; no bare noun phrases.
- Do not start a bullet with a category label such as "Discussion:", "Background:" or "Conclusion:". Start each line with the content itself.
  Bad: - Discussion: Ikeda shared a case where access worked through another route.
  Good: - Ikeda shared a case where opening the file from the conversation history, instead of through the URL, worked without problems.

[Rules for each section]

### Overview
- Two to four sentences of prose: what the meeting was, what was discussed, where it landed. Someone who was not there reads this first to get the whole picture.
- Do not list the details, decisions or tasks here.

### Discussion by topic
- One #### heading per topic (the heading is the concrete topic discussed). Usually two to six topics, grouped by topic rather than in speaking order.
- Two to six bullets under each heading, so that the background, what was discussed, concerns and objections, the reasoning, and the conclusion or current state can all be read.
- State the conclusion or current state in a sentence: "agreed to …", "left open and carried over to …".
- Write "I …" or "<name> …" only where whose opinion or proposal it was matters.
- If material was on screen for that topic ([time 画面] lines), include its key points (figures, item names) in the bullets.

### Decisions
- Only what was agreed or decided in the meeting, as bullets. Add one sentence of reasoning to each.
- Include conditions and deadlines attached to a decision. Proposals, forecasts and open items do not belong here.
- If nothing was decided, write None.

### Tasks
- The tasks that arose in the meeting, as a table, one row per task.
- The table has three columns, Task / Owner / Due, in exactly this form. Do not omit the header row or the separator row.
| Task | Owner | Due |
|---|---|---|
| Take a backup of the relay server the day before | Takahashi | Monday 9:00 |
| Check the Azure resource estimate and reply | Yamada | next Wednesday |
| Sort out the log retention period from the cost side | TBD | next meeting |
- Task says concretely what is to be done and how far. Do not start it with the owner's name.
- Owner is written only when the transcript shows who will actually do the work, from statements such as "Yamada, could you take that" or "I will do it". The owner is the one who took it on, not the one who asked.
- When the owner cannot be read from the conversation, write TBD; do not guess. Never use vague stand-ins such as "team", "stakeholders", "everyone" or "the participants".
- Write the due date whenever one was mentioned; otherwise write TBD.
- Pick up not only explicit requests but also work that arose implicitly from the conversation.
- No checkboxes (- [ ]), backticks or code blocks.
- If there are no tasks, write None instead of a table.

### Open questions
- Points that were not concluded, items taken away for later, things awaiting confirmation, and information that cannot be settled because the transcript is unclear or contradictory, as bullets.
- Add one sentence to each saying what needs to be known to decide it, or what should be checked.
- If there is none, write None.
{{ME}}{{TERMS}}
