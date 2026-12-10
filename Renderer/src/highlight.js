// Find (⌘F) and list-search word highlighting for the rendered document
// (FD-01). Mirrors Sources/AIBCCPoC/Search/Highlight.swift; keep in step.
// A plain script (no bundling): index.html loads it after renderer.js.
//
// Words: underlined on a light teal fill ("why the list found this"); while
// finding, the underline alone. Find text: yellow fill. Current ⌘G place:
// orange fill with an outline. Where a word and the find text overlap, the
// fill is the find text's and the underline stays. ⌘G steps through the
// find text only; the words step from their own line (FindStrip).
// Matches are found within one block (paragraph, list item, cell…), across
// its bold, code and link edges, never across blocks or line breaks. A run
// of spaces in the find text matches any run of white space, as HTML shows
// a line break inside a paragraph as one space.
(() => {
  const MARK = "data-aib";
  let marks = { terms: [], find: "", current: -1 };
  let last = { count: 0, terms: 0 };

  const isBlank = (text) => !text || !text.trim();
  const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  // Literal, but white space as shown: any run of it.
  const literal = (text) => text.split(/(\s+)/).filter(Boolean).map((part) => (/^\s+$/.test(part) ? "\\s+" : escape(part))).join("");

  // Where `needle` occurs: any case, literally, not overlapping; composed
  // and decomposed Hangul alike (as the list search, Foundation, finds them).
  function ranges(needle, text) {
    if (isBlank(needle)) return [];
    const found = [];
    const forms = [...new Set([needle, needle.normalize("NFC"), needle.normalize("NFD")])];
    const pattern = new RegExp(forms.map(literal).join("|"), "giu");
    for (let match = pattern.exec(text); match; match = pattern.exec(text)) {
      if (match[0].length === 0) break;
      found.push([match.index, match.index + match[0].length]);
    }
    return found;
  }

  // Where any word occurs; words that overlap or touch are one place.
  function termRanges(terms, text) {
    const sorted = terms.flatMap((term) => ranges(term, text)).sort((a, b) => a[0] - b[0]);
    const merged = [];
    for (const next of sorted) {
      const last = merged[merged.length - 1];
      if (last && next[0] <= last[1]) last[1] = Math.max(last[1], next[1]);
      else merged.push([next[0], next[1]]);
    }
    return merged;
  }

  function unmark(root) {
    for (const mark of root.querySelectorAll(`mark[${MARK}]`)) mark.replaceWith(...mark.childNodes);
    root.normalize();
  }

  // A match never crosses these; within one it runs across bold, code and
  // link edges, so "`aibccShow`는" or "**중요**한" is found whole.
  const BLOCK = "p, li, h1, h2, h3, h4, h5, h6, td, th, pre, dt, dd, blockquote, figcaption, summary, caption";
  // Stands for a <br>: no search text holds it, so no match crosses a line break.
  const BREAK = "\u0000";

  // The document's text, one run per block: the joined text and where
  // each text node starts in it.
  function runs(root) {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
    const found = [];
    let run = null;
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      if (node.nodeType === Node.ELEMENT_NODE) {
        if (node.tagName === "BR" && run) run.text += BREAK;
        continue;
      }
      // The renderer's own failure notice is not the document.
      if (!node.nodeValue || node.parentElement.closest(".render-error")) continue;
      const block = node.parentElement.closest(BLOCK) || root;
      if (!run || run.block !== block) {
        run = { block, text: "", nodes: [] };
        found.push(run);
      }
      run.nodes.push({ node, start: run.text.length });
      run.text += node.nodeValue;
    }
    return found;
  }

  function wrap(piece, term, found, place) {
    const mark = document.createElement("mark");
    mark.setAttribute(MARK, "");
    if (term) mark.classList.add("aib-term");
    if (found) mark.classList.add("aib-find");
    if (place >= 0) mark.dataset.place = String(place);
    mark.textContent = piece;
    return mark;
  }

  // Matches one run, then cuts each of its text nodes at every edge and
  // wraps the marked pieces (a match over two nodes is two pieces with one
  // place number). Returns [⌘G places (numbered from `base`), word places].
  function paint(run, terms, find, base) {
    const words = termRanges(terms, run.text);
    const finds = ranges(find, run.text);
    if (!words.length && !finds.length) return [0, 0];
    const places = isBlank(find) ? words : finds;
    const edges = [...words.flat(), ...finds.flat()];
    for (const { node, start } of run.nodes) {
      const text = node.nodeValue;
      const end = start + text.length;
      const cuts = [...new Set([start, end, ...edges.filter((edge) => edge > start && edge < end)])].sort((a, b) => a - b);
      const fragment = document.createDocumentFragment();
      let marked = false;
      for (let i = 0; i + 1 < cuts.length; i += 1) {
        const [lower, upper] = [cuts[i], cuts[i + 1]];
        const inside = (range) => range[0] <= lower && upper <= range[1];
        const piece = text.slice(lower - start, upper - start);
        const term = words.some(inside);
        const found = finds.some(inside);
        if (!term && !found) {
          fragment.append(piece);
          continue;
        }
        marked = true;
        const place = places.findIndex(inside);
        fragment.append(wrap(piece, term, found, place >= 0 ? base + place : -1));
      }
      if (marked) node.replaceWith(fragment);
    }
    return [places.length, words.length];
  }

  function apply(reveal) {
    const root = document.getElementById("doc");
    if (!root) return { count: 0, terms: 0 };
    unmark(root);
    const terms = (marks.terms || []).filter((term) => !isBlank(term));
    const find = isBlank(marks.find) ? "" : marks.find;
    // While finding, the words keep only their underline.
    root.classList.toggle("aib-finding", Boolean(find));
    let count = 0;
    let words = 0;
    if (terms.length || find) {
      for (const run of runs(root)) {
        const [places, termPlaces] = paint(run, terms, find, count);
        count += places;
        words += termPlaces;
      }
    }
    for (const mark of root.querySelectorAll(`mark[data-place="${marks.current}"]`)) mark.classList.add("aib-current");
    if (reveal) revealCurrent();
    last = { count, terms: words };
    return last;
  }

  // Return, ⌘G or a new find text: this move wins over a reload's scroll
  // restore still waiting for its frame.
  function revealCurrent() {
    const current = document.querySelector("mark.aib-current");
    if (!current) return;
    if (window.aibccRestore) {
      window.cancelAnimationFrame(window.aibccRestore);
      window.aibccRestore = 0;
    }
    current.scrollIntoView({ block: "center" });
  }

  // Only the current place moved (⌘G): move its look, keep the rest.
  function moveCurrent(reveal) {
    for (const mark of document.querySelectorAll("mark.aib-current")) mark.classList.remove("aib-current");
    for (const mark of document.querySelectorAll(`mark[data-place="${marks.current}"]`)) mark.classList.add("aib-current");
    if (reveal) revealCurrent();
    return last;
  }

  // Called from Swift: { terms: [string], find: string, current: number, reveal: boolean }.
  // A painting error must not take the document down: drop the marks.
  function safely(paintNow) {
    try {
      return paintNow();
    } catch (error) {
      const root = document.getElementById("doc");
      if (root) unmark(root);
      last = { count: 0, terms: 0, error: String(error) };
      return last;
    }
  }

  window.aibccMark = (payload) => {
    const next = { terms: payload.terms || [], find: payload.find || "", current: payload.current ?? -1 };
    const same = next.find === marks.find && next.terms.join(BREAK) === marks.terms.join(BREAK);
    marks = next;
    const reveal = Boolean(payload.reveal);
    return safely(() => (same ? moveCurrent(reveal) : apply(reveal)));
  };

  // aibccShow (renderer.js) replaces the document: paint it again at once.
  // It never scrolls to a place: a new document opens at its top (even with
  // the find text in it), a reloaded one keeps its scroll; only Return, ⌘G
  // or a new find text (aibccMark's reveal) move to a place.
  const show = window.aibccShow;
  if (show) {
    window.aibccShow = (payload) => {
      if (payload.marks) {
        const given = payload.marks;
        marks = { terms: given.terms || [], find: given.find || "", current: given.current ?? -1 };
      }
      show(payload);
      return safely(() => apply(false));
    };
  }
})();
