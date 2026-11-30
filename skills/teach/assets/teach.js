/*
 * Shared behaviour for teach pages. Everything is driven by markup, so pages
 * don't need their own script for the standard components:
 *
 *   contents      built from each <main> > <section id> and its <h2>
 *   progress      a reading-progress bar along the top
 *   reading time  fills any [data-reading-time] element
 *   anatomy       .anatomy containing .part[data-label][data-explain] and an .explain box
 *   tabs          [data-tabs] containing .pill[data-tab=x] buttons and [data-panel=x] panels
 *   annotated     .annotated with .hl[data-note=id] regions and .note#id notes
 *   mcq           .mcq[data-answer=x] with button[data-option=x] and .feedback[data-for=x]
 *
 * Page-specific widgets, such as a playground, go in a separate script after this one.
 */
(() => {
  "use strict";

  const fail = (msg, el) => {
    console.error("teach:", msg, el);
    if (el) el.style.outline = "2px solid red";
  };

  /* ---------- Contents ---------- */
  const sections = [...document.querySelectorAll("main > section[id]")];
  const toc = document.querySelector("nav.toc ol");
  if (toc) {
    for (const s of sections) {
      const h = s.querySelector("h2");
      if (!h) { fail("section has no <h2>", s); continue; }
      const li = document.createElement("li");
      const a = document.createElement("a");
      a.href = "#" + s.id;
      a.textContent = h.dataset.short || h.textContent.trim();
      li.appendChild(a);
      toc.appendChild(li);
    }
    const links = [...toc.querySelectorAll("a")];
    const io = new IntersectionObserver(entries => {
      for (const e of entries) {
        if (!e.isIntersecting) continue;
        links.forEach(a => a.classList.toggle("active", a.getAttribute("href") === "#" + e.target.id));
      }
    }, { rootMargin: "-30% 0px -65% 0px" });
    sections.forEach(s => io.observe(s));
  }

  /* ---------- Progress and reading time ---------- */
  const bar = document.createElement("div");
  bar.className = "progress";
  document.body.prepend(bar);
  const onScroll = () => {
    const max = document.documentElement.scrollHeight - innerHeight;
    bar.style.width = (max > 0 ? (scrollY / max) * 100 : 0) + "%";
  };
  addEventListener("scroll", onScroll, { passive: true });
  onScroll();

  const words = (document.querySelector("main")?.innerText || "").split(/\s+/).length;
  document.querySelectorAll("[data-reading-time]").forEach(el => {
    el.textContent = Math.max(1, Math.round(words / 220)) + " min read";
  });

  /* ---------- Anatomy ---------- */
  document.querySelectorAll(".anatomy").forEach(root => {
    const explain = root.querySelector(".explain");
    const parts = [...root.querySelectorAll(".part")];
    if (!explain || !parts.length) return fail("anatomy needs .part elements and an .explain box", root);
    const show = part => {
      parts.forEach(p => p.classList.toggle("active", p === part));
      explain.replaceChildren();
      const t = document.createElement("strong");
      t.textContent = part.dataset.label || part.textContent;
      const d = document.createElement("p");
      d.textContent = part.dataset.explain || "";
      explain.append(t, d);
    };
    parts.forEach(p => {
      if (!p.dataset.explain) fail("anatomy part has no data-explain", p);
      p.tabIndex = 0;
      p.addEventListener("mouseenter", () => show(p));
      p.addEventListener("click", () => show(p));
      p.addEventListener("focus", () => show(p));
    });
    show(root.querySelector(".part[data-default]") || parts[0]);
  });

  /* ---------- Tabs ---------- */
  document.querySelectorAll("[data-tabs]").forEach(root => {
    const buttons = [...root.querySelectorAll("[data-tab]")];
    const panels = [...root.querySelectorAll("[data-panel]")];
    const select = name => {
      buttons.forEach(b => b.setAttribute("aria-selected", String(b.dataset.tab === name)));
      panels.forEach(p => { p.hidden = p.dataset.panel !== name; });
    };
    buttons.forEach(b => {
      b.setAttribute("role", "tab");
      if (!panels.some(p => p.dataset.panel === b.dataset.tab)) fail("tab has no matching panel", b);
      b.addEventListener("click", () => select(b.dataset.tab));
    });
    if (buttons.length) select(buttons[0].dataset.tab);
  });

  /* ---------- Annotated code ---------- */
  document.querySelectorAll(".annotated").forEach(root => {
    const hls = [...root.querySelectorAll(".hl[data-note]")];
    const activate = id => {
      hls.forEach(h => h.classList.toggle("active", h.dataset.note === id));
      root.querySelectorAll(".note").forEach(n => n.classList.toggle("active", n.id === id));
    };
    hls.forEach(h => {
      const note = root.querySelector("#" + CSS.escape(h.dataset.note));
      if (!note) return fail("highlight points at a missing note", h);
      h.addEventListener("click", () => activate(h.dataset.note));
      note.addEventListener("click", () => activate(h.dataset.note));
    });
    if (hls.length) activate(hls[0].dataset.note);
  });

  /* ---------- Multiple choice ---------- */
  document.querySelectorAll(".mcq").forEach(root => {
    const answer = root.dataset.answer;
    const buttons = [...root.querySelectorAll("button[data-option]")];
    const feedback = [...root.querySelectorAll(".feedback[data-for]")];
    if (!answer || !buttons.some(b => b.dataset.option === answer)) return fail("mcq data-answer matches no option", root);
    feedback.forEach(f => { f.hidden = true; });
    buttons.forEach(b => {
      if (!feedback.some(f => f.dataset.for === b.dataset.option)) fail("mcq option has no feedback", b);
      b.addEventListener("click", () => {
        buttons.forEach(x => x.classList.remove("right", "wrong"));
        b.classList.add(b.dataset.option === answer ? "right" : "wrong");
        feedback.forEach(f => { f.hidden = f.dataset.for !== b.dataset.option; });
      });
    });
  });
})();
