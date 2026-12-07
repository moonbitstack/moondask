(() => {
  const root = document.documentElement;
  const THEME_KEY = "moondask.light";
  const TZ_KEY = "moondask.tz";
  const LANG_KEY = "moondask.lang";
  const nf = new Intl.NumberFormat("en");

  /* --- light: four states, one timezone ----------------------------------- */

  const hourIn = (tz) => {
    try {
      const parts = new Intl.DateTimeFormat("en-GB", {
        hour: "numeric",
        hour12: false,
        timeZone: tz,
      }).formatToParts(new Date());
      const h = parts.find((p) => p.type === "hour");
      return h ? Number(h.value) % 24 : new Date().getHours();
    } catch (_) {
      return new Date().getHours();
    }
  };

  const localZone = () => {
    try {
      return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
    } catch (_) {
      return "UTC";
    }
  };

  const resolve = (mode, tz) => {
    if (mode === "light" || mode === "dark") return mode;
    if (mode === "scheduled") return hourIn(tz) >= 7 && hourIn(tz) < 19 ? "light" : "dark";
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: light)").matches
      ? "light"
      : "dark";
  };

  const THEME_WORDS = {
    en: { system: "Auto", light: "Raw", dark: "Fired", scheduled: "Timed" },
    zh: { system: "随系统", light: "素坯", dark: "窑变", scheduled: "按时" },
  };

  function applyTheme(mode, persist = true) {
    if (persist) sessionStorage.setItem(THEME_KEY, mode);
    const tz = sessionStorage.getItem(TZ_KEY) || localZone();
    root.dataset.theme = mode;
    root.dataset.resolved = resolve(mode, tz);
    document.querySelectorAll("[data-theme-opt]").forEach((b) => {
      b.setAttribute("aria-pressed", b.dataset.themeOpt === mode ? "true" : "false");
    });
    const label = document.getElementById("theme-label");
    if (label) {
      const words = THEME_WORDS[root.dataset.lang === "zh" ? "zh" : "en"];
      label.textContent = words[mode] || words.system;
    }
  }

  /* --- language ----------------------------------------------------------- */

  function detectLang() {
    const saved = sessionStorage.getItem(LANG_KEY);
    if (saved === "zh" || saved === "en") return saved;
    const first = String(
      (navigator.languages && navigator.languages[0]) || navigator.language || ""
    ).toLowerCase();
    if (first.startsWith("zh")) return "zh";
    return "en";
  }

  function applyLang(lang, persist = true) {
    if (persist) sessionStorage.setItem(LANG_KEY, lang);
    root.dataset.lang = lang;
    root.lang = lang === "zh" ? "zh-CN" : "en";
    document.querySelectorAll("[data-en][data-zh]").forEach((el) => {
      el.textContent = lang === "zh" ? el.dataset.zh : el.dataset.en;
    });
    document
      .querySelectorAll("[data-ph-en][data-ph-zh]")
      .forEach((el) => el.setAttribute("placeholder", lang === "zh" ? el.dataset.phZh : el.dataset.phEn));
    const btn = document.getElementById("lang");
    if (btn) btn.textContent = lang === "zh" ? "EN" : "中文";
    applyTheme(root.dataset.theme || "system", false);
  }

  const ask = new URLSearchParams(location.search);
  root.dataset.theme = ask.get("theme") || sessionStorage.getItem(THEME_KEY) || "system";
  root.dataset.lang = ask.get("lang") || detectLang();
  root.dataset.resolved = resolve(root.dataset.theme, sessionStorage.getItem(TZ_KEY) || localZone());
  root.lang = root.dataset.lang === "zh" ? "zh-CN" : "en";

  /* --- the rim tightens once the slab starts moving ----------------------- */

  let scrollQueued = false;
  const readScroll = () => {
    scrollQueued = false;
    root.classList.toggle("is-scrolled", window.scrollY > 24);
  };
  window.addEventListener(
    "scroll",
    () => {
      if (scrollQueued) return;
      scrollQueued = true;
      requestAnimationFrame(readScroll);
    },
    { passive: true }
  );
  readScroll();

  // a sentinel at the very top, so the state also lands when a scroll event is not
  // guaranteed: an anchor jump, a restored position, or a momentum drag
  const watchRim = () => {
    const sentinel = document.createElement("div");
    sentinel.setAttribute("aria-hidden", "true");
    sentinel.style.cssText =
      "position:absolute;top:0;left:0;width:1px;height:1px;pointer-events:none;opacity:0";
    document.body.insertBefore(sentinel, document.body.firstChild);
    if ("IntersectionObserver" in window) {
      new IntersectionObserver(
        ([entry]) => root.classList.toggle("is-scrolled", !entry.isIntersecting),
        { threshold: 0 }
      ).observe(sentinel);
    }
    window.addEventListener("resize", readScroll, { passive: true });
    window.addEventListener("pageshow", readScroll);
  };
  if (document.body) watchRim();
  else document.addEventListener("DOMContentLoaded", watchRim);

  /* --- the model behind the lab ------------------------------------------- */

  const model = { shards: 8, workers: 4 };
  let engine = null;

  const FIELD = {
    fillPct: (v) => String(v) + "%",
    nodeCount: (v) => nf.format(v),
    levelCount: (v) => nf.format(v),
    tasks: (v) => nf.format(v),
    stolen: (v) => nf.format(v),
    checksum: (v) => nf.format(v),
    kernelItems: (v) => nf.format(v),
    elemsPerMs: (v) => (v >= 1000 ? Math.round(v / 1000) + "k" : nf.format(v)),
    micros: (v) => nf.format(v),
  };

  function paintSlots(fills) {
    const slots = document.querySelectorAll("[data-slot]");
    slots.forEach((slot, i) => {
      const bar = slot.querySelector("i");
      const pct = fills && i < fills.length ? fills[i] : 0;
      if (bar) bar.style.setProperty("--level", String(Math.round(pct)));
      const echo = slot.querySelector("em");
      if (echo) echo.textContent = String(Math.round(pct)) + "%";
      slot.classList.toggle("is-idle", !(fills && i < fills.length));
    });
  }

  function paint(result) {
    document.querySelectorAll("[data-field]").forEach((el) => {
      const key = el.dataset.field;
      const raw = result[key];
      if (raw === undefined) return;
      el.textContent = (FIELD[key] || String)(raw);
    });
    const trough = document.querySelector("[data-trough]");
    if (trough) trough.style.setProperty("--level", String(result.fillPct));
    paintSlots(result.fills);
    document.querySelectorAll("[data-levels]").forEach((el) => {
      el.textContent = result.levelsText;
    });
    document.querySelectorAll("[data-order]").forEach((el) => {
      el.textContent = result.topoPreview;
    });
    document.querySelectorAll("[data-spill]").forEach((el) => {
      el.textContent = result.fillPct > 99 ? "1" : "0";
    });
  }

  function settle() {
    if (!engine) return;
    let result;
    try {
      result = JSON.parse(engine.simulate_vessel(model.shards, model.workers));
    } catch {
      return;
    }
    if (!result.ok) return;
    paint(result);
  }

  async function startEngine() {
    if (!document.querySelector("[data-field]")) return;
    try {
      engine = await import(new URL("./engine/moondask.js", document.baseURI).href);
    } catch {
      document.querySelectorAll("[data-levels]").forEach((el) => {
        el.textContent = "docs/engine/moondask.js is built by the Docs workflow.";
      });
      return;
    }
    settle();
    let queued = 0;
    const schedule = () => {
      if (queued) return;
      queued = requestAnimationFrame(() => {
        queued = 0;
        settle();
      });
    };
    document.querySelectorAll("[data-knob]").forEach((input) => {
      const field = input.dataset.knob;
      input.value = String(model[field]);
      const echo = document.querySelector(`[data-echo="${field}"]`);
      if (echo) echo.textContent = input.value;
      input.addEventListener("input", () => {
        model[field] = Number(input.value);
        if (echo) echo.textContent = input.value;
        schedule();
      });
    });
  }

  /* --- the small rituals -------------------------------------------------- */

  document.addEventListener("DOMContentLoaded", () => {
    const tzSelect = document.getElementById("tz");
    if (tzSelect) {
      const current = sessionStorage.getItem(TZ_KEY) || localZone();
      const zones = [current, "UTC", "Asia/Shanghai", "Asia/Tokyo", "Europe/London", "America/New_York"]
        .filter((v, i, a) => v && a.indexOf(v) === i);
      tzSelect.innerHTML = zones.map((z) => `<option value="${z}">${z}</option>`).join("");
      tzSelect.value = current;
      tzSelect.addEventListener("change", () => {
        sessionStorage.setItem(TZ_KEY, tzSelect.value);
        applyTheme(root.dataset.theme || "system", false);
      });
    }

    const trigger = document.getElementById("theme-open");
    const pop = document.getElementById("theme-pop");
    if (trigger && pop) {
      const setOpen = (open) => {
        pop.classList.toggle("is-open", open);
        trigger.setAttribute("aria-expanded", open ? "true" : "false");
      };
      trigger.setAttribute("aria-expanded", "false");
      trigger.setAttribute("aria-haspopup", "true");
      trigger.addEventListener("click", (e) => {
        e.stopPropagation();
        setOpen(!pop.classList.contains("is-open"));
      });
      document.addEventListener("click", (e) => {
        if (!pop.contains(e.target) && e.target !== trigger) setOpen(false);
      });
      document.addEventListener("keydown", (e) => {
        if (e.key === "Escape" && pop.classList.contains("is-open")) {
          setOpen(false);
          trigger.focus();
        }
      });
    }

    document.querySelectorAll("[data-theme-opt]").forEach((b) => {
      b.addEventListener("click", () => applyTheme(b.dataset.themeOpt, true));
    });

    const langBtn = document.getElementById("lang");
    if (langBtn) {
      langBtn.addEventListener("click", () => applyLang(root.dataset.lang === "zh" ? "en" : "zh", true));
    }

    if (window.matchMedia) {
      window.matchMedia("(prefers-color-scheme: light)").addEventListener("change", () => {
        if ((root.dataset.theme || "system") === "system") applyTheme("system", false);
      });
    }

    document.querySelectorAll("[data-copy]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const el = document.querySelector(btn.dataset.copy);
        if (!el) return;
        try {
          await navigator.clipboard.writeText(el.textContent.trim());
          const was = btn.textContent;
          btn.textContent = root.dataset.lang === "zh" ? "已复制" : "Copied";
          setTimeout(() => {
            btn.textContent = was;
          }, 1400);
        } catch (_) {}
      });
    });

    const search = document.getElementById("search");
    if (search) {
      const groups = [...document.querySelectorAll("[data-pkg]")];
      const counter = document.getElementById("shown");
      const total = document.querySelectorAll(".decl").length;
      search.addEventListener("input", () => {
        const q = search.value.trim().toLowerCase();
        let shown = 0;
        groups.forEach((group) => {
          let here = 0;
          group.querySelectorAll(".decl").forEach((decl) => {
            const hit = !q || decl.textContent.toLowerCase().includes(q);
            decl.hidden = !hit;
            if (hit) here += 1;
          });
          group.hidden = here === 0;
          shown += here;
        });
        if (counter) counter.textContent = `${shown} / ${total}`;
      });
    }

    applyLang(root.dataset.lang, false);
    applyTheme(root.dataset.theme || "system", false);
    startEngine();
  });

  document.addEventListener("dragstart", (e) => {
    if (!(e.target && e.target.closest && e.target.closest("[draggable='true']"))) e.preventDefault();
  });

  document.addEventListener("keydown", (e) => {
    if (!(e.ctrlKey || e.metaKey) || e.altKey || e.shiftKey) return;
    if (String(e.key).toLowerCase() !== "a") return;
    const t = e.target;
    if (t && (t.tagName === "INPUT" || t.tagName === "TEXTAREA" || t.isContentEditable)) return;
    const sel = window.getSelection && window.getSelection();
    const anchor = sel && sel.anchorNode
      ? sel.anchorNode.nodeType === 1 ? sel.anchorNode : sel.anchorNode.parentElement
      : null;
    const block = anchor && anchor.closest ? anchor.closest("pre") : null;
    if (block && sel && !sel.isCollapsed) {
      e.preventDefault();
      const range = document.createRange();
      range.selectNodeContents(block);
      sel.removeAllRanges();
      sel.addRange(range);
      return;
    }
    e.preventDefault();
  });
})();
