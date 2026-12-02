---
name: teach
description: Teach the user a topic with a self-contained, visual HTML page that mixes diagrams, annotated code, interactive explorations and retrieval practice, styled with a different themed palette each time. Use when the user asks you to teach them something, help them understand or learn a concept, explain it visually, or make a learning page or explainer, or when they say they're not clear on how something works and want more than a quick answer. For a back-and-forth session where the user is tutored, quizzed or drilled to mastery instead, use socratic-tutor.
---

# Teach

The user wants to understand something, not just be told about it. Build them a single HTML page that teaches it: grounded in fact, anchored in their own situation, visual, and ending with a check on whether it stuck. Learning is the goal; beauty is in service of it, because a page that's pleasant to read gets read.

## Before writing

**Work out what they need to learn.** Use the conversation: what prompted the question, what they already know, and what they got wrong or found confusing. Those confusions are the most valuable material on the page. If the request is genuinely ambiguous about depth or scope, ask one short question; otherwise pick a sensible level and say what you assumed.

**Find a running example.** The best anchor is the user's real situation: the ticket, codebase, config or decision that prompted the question. Thread it through every section, so each abstract idea lands on something they've seen. If there's nothing concrete in the conversation, choose one realistic example and stick with it rather than switching examples between sections.

**Research before writing.** Read the primary sources: official documentation, the code, the specification. An explanation that's confidently wrong is worse than none. Keep track of where each claim comes from. When something is your inference rather than documented fact, say so on the page. When you build a simplified model (a playground, an analogy), label it as simplified.

## Shape of the page

Teach in the order a learner needs it, not the order the reference docs use. A good default arc, to adapt or trim:

1. **Hero.** The question the page answers, framed in the reader's terms, with a one or two sentence lede.
2. **The big picture.** The whole thing at once, at low resolution, usually as a diagram. Name the two or three questions or parts everything else hangs off.
3. **Vocabulary.** The handful of terms the rest depends on, each with an example value from the running example. Define every term before you use it.
4. **The mechanics.** One idea per section. Pair each idea with a visual that says the same thing a different way (a diagram, an anatomy breakdown, annotated code, a comparison table). For a process with several parties, such as a protocol or a lifecycle, a sequence diagram with numbered steps shows who does what, and when. Analogies help when they're precise; say where an analogy breaks down.
5. **Distinctions and misconceptions.** Things that are easily confused, pulled apart side by side, and wrong beliefs named explicitly and then corrected. A reader who holds a misconception won't notice a correction that doesn't name it.
6. **Worked example.** The running example end to end, now that the reader has every piece.
7. **Explore.** An interactive model, where fiddling with inputs builds intuition faster than prose: a matcher, a simulator, a calculator. Only when it earns its place.
8. **Check yourself.** Five to eight questions: open-answer reveals and multiple choice with feedback on every option, wrong ones included. Aim them at the misconceptions and the transfer cases ("what happens if…"), not at recall of wording.
9. **Cheat sheet.** What they'd pin above their desk, plus links to the sources.

Throughout:

- **Ask them to predict.** Put a prediction prompt before a surprising result, so they commit to a guess before reading the answer.
- **Keep the main path short.** Put optional depth in collapsed "going deeper" blocks.
- **End long sections with takeaways.** Two or three bullets, each of which stands on its own.
- **Give every figure a caption that states the takeaway**, not just what's pictured.
- **Write plainly.** Use short paragraphs, concrete nouns and sentence-case headings. Prefer prose to bullets for explanations; use bullets for lists of parallel things.

## Building it

Create the page with the bundled script. It inlines the shared styles, the shared behaviour and a theme, choosing a different theme from the last page unless told otherwise:

```bash
python3 <skill-dir>/scripts/new_page.py "${TEACH_DIR:-$HOME/Documents/teach}/<topic-slug>.html" --title "<title>"
```

Then fill in the page's `<main>`, replacing the skeleton sections. Before writing markup, read `assets/components.html`: it's the markup reference for every component (callouts, prediction prompts, concept cards, glossary, anatomy breakdowns, tabs, annotated code, steps, distinction rows, tables, playgrounds, quizzes and cheat sheets). Reuse those components rather than inventing new styles. To see them rendered, run the script with `--gallery`, or `--preview <dir>` for every theme.

Rules that keep pages working:

- **Colour only through the theme.** Use the CSS variables and classes in `assets/teach.css`, such as `tone-1` to `tone-4` for categories, `s-box`, `s-tone` and `t-muted` in SVG, and the `#arrow…` markers in the template. Never hard-code a colour: it would break the other themes and dark mode.
- **One `<section id>` and one `<h2>` per section.** The contents list and section numbers are generated from them; use `data-short` on the `<h2>` for a shorter contents label.
- **Hand-write diagrams as inline SVG** with a `viewBox`, `role="img"` and an `aria-label`. Keep labels inside their boxes; leave room for the longest one.
- **Keep the page self-contained.** No CDNs, web fonts or external scripts, so it opens offline.
- **Page-specific behaviour goes in its own `<script>`** inside the relevant section. The shared script handles the standard components from markup alone.
- **Fix styling in the skill, not in the page.** If a component is missing or wrong, add or fix it in `assets/teach.css`, `assets/teach.js` and `assets/components.html` so every future page benefits. A new theme goes in `assets/themes.json`; run `--check` afterwards, which fails if any colour pairing lacks contrast in light or dark mode.

You're welcome to improve or change this skill, its assets and its script whenever you see a way to make pages better, but check with the user before committing or pushing those changes.

## Check it

- Extract each `<script>` and run `node --check` on it, if Node is available.
- If a headless Chrome is available, screenshot the page in both colour schemes (`--blink-settings=preferredColorScheme=1` forces light) and look at it: overflowing SVG labels, cramped grids and unreadable colours are easy to miss in the source. The shared script outlines in red, and logs to the console, any component whose markup it can't wire up.
- Reread the page as the learner. Is every term defined before it's used? Does each section say one thing? Would the quiz catch someone who'd only skimmed?

Then open the page for the user (`open` on macOS, `xdg-open` on Linux), and reply with a short tour: what each part covers, and any claims that are your inference or simplified models.
