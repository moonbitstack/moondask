(() => {
  const root = document.documentElement;
  const THEME_KEY = "moondask.theme";
  const TZ_KEY = "moondask.tz";
  const LANG_KEY = "moondask.lang";
  const nf = new Intl.NumberFormat("en");

  /* --- scroll: the gauge at the edge of the stone ------------------------- */

  const markScroll = () => root.classList.toggle("at-top", window.scrollY <= 0);
  window.addEventListener("scroll", markScroll, { passive: true });
  markScroll();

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
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches
      ? "dark"
      : "light";
  };

  const THEME_WORDS = {
    en: { system: "Auto", light: "Stone", dark: "Kiln", scheduled: "Timed" },
    zh: { system: "随系统", light: "茶石", dark: "窑夜", scheduled: "按时" },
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

  /* --- the model behind the vessels --------------------------------------- */

  const model = { shards: 8, workers: 4 };
  let engine = null;

  const SETTLE = "cubic-bezier(.22,.9,.24,1)";

  function readWater(el, fill) {
    const geom = (el.dataset.water || "").split(",").map(Number);
    if (geom.length < 8) return;
    const [min, max, cy0, cy1, ry0, ry1, rx0, rx1] = geom;
    const t = Math.min(1, Math.max(0, (fill - min) / (max - min)));
    const cy = cy0 + (cy1 - cy0) * t;
    const ry = ry0 + (ry1 - ry0) * t;
    const rx = rx0 + (rx1 - rx0) * t;
    el.setAttribute("transform", `translate(0 ${cy.toFixed(1)})`);
    el.querySelectorAll("[data-water-face], [data-water-edge]").forEach((face) => {
      face.setAttribute("ry", ry.toFixed(1));
      face.setAttribute("rx", rx.toFixed(1));
    });
    // Where the pour lands: on the surface of the dome, not on a fixed spot.
    const reach = Math.sqrt(Math.max(0, 1 - ((120 * 120) / (rx * rx))));
    const edge = -(ry * reach);
    const ripple = el.querySelector("[data-ripple]");
    if (ripple) ripple.setAttribute("transform", `translate(0 ${edge.toFixed(1)})`);
    const bud = el.querySelector("[data-bud]");
    if (bud) {
      const x = bud.dataset.budX || "300";
      bud.setAttribute("transform", `translate(${x} ${(-ry * 0.62).toFixed(1)})`);
    }
  }

  function readCups(host, fills, proto) {
    if (!host || !proto) return;
    const want = fills.length;
    while (host.childElementCount > want) host.removeChild(host.lastElementChild);
    while (host.childElementCount < want) {
      const node = proto.cloneNode(true);
      node.removeAttribute("id");
      host.appendChild(node);
    }
    const span = Number(host.dataset.span || 96);
    const x0 = Number(host.dataset.x0 || 0);
    [...host.children].forEach((cup, i) => {
      const n = want > 1 ? i / (want - 1) : 0.5;
      const x = x0 + (n - 0.5) * span * (want > 1 ? 1 : 0);
      cup.setAttribute("transform", `translate(${x.toFixed(1)} ${host.dataset.y || 520})`);
      const level = Math.min(1, Math.max(0, fills[i] / 100)) * 0.94 + 0.02;
      const top = 5 + (1 - level) * 44;
      const water = cup.querySelector("[data-cup-water]");
      if (water) {
        water.setAttribute("y", top.toFixed(1));
        water.setAttribute("height", (56 - top).toFixed(1));
      }
      const lip = cup.querySelector("[data-cup-lip]");
      if (lip) lip.setAttribute("cy", top.toFixed(1));
      const num = cup.querySelector("[data-cup-num]");
      if (num) num.textContent = String(fills[i]) + "%";
    });
  }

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

  function paint(result) {
    document.querySelectorAll("[data-field]").forEach((el) => {
      const key = el.dataset.field;
      const raw = result[key];
      if (raw === undefined) return;
      el.textContent = (FIELD[key] || String)(raw);
    });
    document.querySelectorAll("[data-water]").forEach((el) => readWater(el, result.fillPct));
    const cups = document.getElementById("cups");
    if (cups) readCups(cups, result.fills, document.getElementById("cup-proto"));
    const levels = document.querySelectorAll("[data-levels]");
    levels.forEach((el) => {
      el.textContent = result.levelsText;
    });
    const order = document.querySelectorAll("[data-order]");
    order.forEach((el) => {
      el.textContent = result.topoPreview;
    });
    const badge = document.querySelectorAll("[data-spill]");
    badge.forEach((el) => {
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
      trigger.addEventListener("click", (e) => {
        e.stopPropagation();
        pop.classList.toggle("is-open");
      });
      document.addEventListener("click", (e) => {
        if (!pop.contains(e.target)) pop.classList.remove("is-open");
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
      window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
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
          btn.textContent = root.dataset.lang === "zh" ? "已拓下" : "Poured";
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
