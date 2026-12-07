(() => {
  const THEME_KEY = "moondask_theme_mode";
  const TZ_KEY = "moondask_tz";
  const LANG_KEY = "moondask_lang";
  const root = document.documentElement;

  const markScroll = () => root.classList.toggle("at-top", window.scrollY === 0);
  window.addEventListener("scroll", markScroll, { passive: true });
  markScroll();

  function detectLang() {
    const saved = sessionStorage.getItem(LANG_KEY);
    if (saved === "zh" || saved === "en") return saved;
    const primary = String((navigator.languages && navigator.languages[0]) || navigator.language || "").toLowerCase();
    if (primary.startsWith("zh")) return "zh";
    if (primary.startsWith("en")) return "en";
    return "en";
  }

  function defaultTz() {
    try {
      return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
    } catch (_) {
      return "UTC";
    }
  }

  function hourInTz(tz) {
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
  }

  function resolveTheme(mode, tz) {
    if (mode === "light" || mode === "dark") return mode;
    if (mode === "scheduled") {
      const h = hourInTz(tz);
      return h >= 7 && h < 19 ? "light" : "dark";
    }
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches
      ? "dark"
      : "light";
  }

  function applyTheme(mode, persist = true) {
    const tz = sessionStorage.getItem(TZ_KEY) || defaultTz();
    if (persist) sessionStorage.setItem(THEME_KEY, mode);
    const resolved = resolveTheme(mode, tz);
    root.dataset.themeMode = mode;
    root.dataset.resolvedTheme = resolved;
    document.querySelectorAll("[data-theme-opt]").forEach((b) => {
      b.setAttribute("aria-pressed", b.dataset.themeOpt === mode ? "true" : "false");
    });
    const lbl = document.getElementById("k-theme-label");
    if (lbl) {
      const en = { system: "Auto", light: "Tea Stone", dark: "Kiln Night", scheduled: "Timed" };
      const zh = { system: "随系统", light: "茶席昼", dark: "窑火夜", scheduled: "定时" };
      lbl.textContent = ((root.dataset.lang === "zh" ? zh : en)[mode]) || "Auto";
    }
  }

  function applyLang(lang, persist = true) {
    if (persist) sessionStorage.setItem(LANG_KEY, lang);
    root.dataset.lang = lang;
    root.lang = lang === "zh" ? "zh-CN" : "en";
    document.querySelectorAll("[data-en][data-zh]").forEach((el) => {
      el.textContent = lang === "zh" ? el.dataset.zh : el.dataset.en;
    });
    document.querySelectorAll("[data-placeholder-en][data-placeholder-zh]").forEach((el) => {
      el.setAttribute("placeholder", lang === "zh" ? el.dataset.placeholderZh : el.dataset.placeholderEn);
    });
    const btn = document.getElementById("lang-toggle");
    if (btn) btn.textContent = lang === "zh" ? "EN" : "中文";
    applyTheme(root.dataset.themeMode || "system", false);
  }

  const params = new URLSearchParams(window.location.search);
  const initMode = params.get("theme") || sessionStorage.getItem(THEME_KEY) || "system";
  const initLang = params.get("lang") || detectLang();
  root.dataset.themeMode = initMode;
  root.dataset.resolvedTheme = resolveTheme(initMode, sessionStorage.getItem(TZ_KEY) || defaultTz());
  root.dataset.lang = initLang;
  root.lang = initLang === "zh" ? "zh-CN" : "en";

  document.addEventListener("DOMContentLoaded", () => {
    const tz = document.getElementById("k-tz");
    if (tz) {
      const cur = sessionStorage.getItem(TZ_KEY) || defaultTz();
      const zones = [cur, "UTC", "Asia/Shanghai", "Asia/Tokyo", "Europe/London", "America/New_York"].filter(
        (v, i, a) => v && a.indexOf(v) === i
      );
      tz.innerHTML = zones.map((z) => `<option value="${z}">${z}</option>`).join("");
      tz.value = cur;
      tz.addEventListener("change", () => {
        sessionStorage.setItem(TZ_KEY, tz.value);
        applyTheme(root.dataset.themeMode || "system", false);
      });
    }

    const trig = document.getElementById("k-theme-trigger");
    const pop = document.getElementById("kiln-pop");
    if (trig && pop) {
      trig.addEventListener("click", (e) => {
        e.stopPropagation();
        pop.classList.toggle("is-open");
      });
      document.addEventListener("click", (e) => {
        if (!pop.contains(e.target) && e.target !== trig) pop.classList.remove("is-open");
      });
    }

    document.querySelectorAll("[data-theme-opt]").forEach((b) => {
      b.addEventListener("click", () => applyTheme(b.dataset.themeOpt, true));
    });

    const langBtn = document.getElementById("lang-toggle");
    if (langBtn) {
      langBtn.addEventListener("click", () => applyLang(root.dataset.lang === "zh" ? "en" : "zh", true));
    }

    if (window.matchMedia) {
      window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
        if ((root.dataset.themeMode || "system") === "system") applyTheme("system", false);
      });
    }

    document.querySelectorAll("[data-copy]").forEach((b) => {
      b.addEventListener("click", async () => {
        const el = document.querySelector(b.dataset.copy);
        if (!el) return;
        try {
          await navigator.clipboard.writeText(el.textContent.trim());
          const old = b.textContent;
          b.textContent = root.dataset.lang === "zh" ? "已复制" : "Copied";
          setTimeout(() => { b.textContent = old; }, 1200);
        } catch (_) {}
      });
    });

    applyLang(initLang, false);
    applyTheme(initMode, false);

    const search = document.getElementById("kiln-search");
    if (search) {
      search.addEventListener("input", () => {
        const q = search.value.trim().toLowerCase();
        document.querySelectorAll(".kiln-sec[data-pkg]").forEach((sec) => {
          let vis = 0;
          sec.querySelectorAll(".decl-pottery").forEach((r) => {
            const ok = !q || r.textContent.toLowerCase().includes(q);
            r.style.display = ok ? "" : "none";
            if (ok) vis += 1;
          });
          sec.style.display = vis > 0 ? "" : "none";
        });
      });
    }
  });

  document.addEventListener("dragstart", (e) => {
    if (!(e.target && e.target.closest && e.target.closest("[draggable='true']"))) {
      e.preventDefault();
    }
  });

  document.addEventListener("keydown", (e) => {
    if ((e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey && String(e.key).toLowerCase() === "a") {
      const t = e.target;
      if (t && (t.tagName === "INPUT" || t.tagName === "TEXTAREA" || t.isContentEditable)) {
        return;
      }
      const sel = window.getSelection && window.getSelection();
      const anchor = sel && sel.anchorNode
        ? (sel.anchorNode.nodeType === 1 ? sel.anchorNode : sel.anchorNode.parentElement)
        : null;
      const pre = anchor && anchor.closest ? anchor.closest("pre") : null;
      if (pre && sel && !sel.isCollapsed) {
        e.preventDefault();
        const range = document.createRange();
        range.selectNodeContents(pre);
        sel.removeAllRanges();
        sel.addRange(range);
        return;
      }
      e.preventDefault();
    }
  });
})();
