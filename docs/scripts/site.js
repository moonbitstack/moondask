(() => {
  const THEME_KEY = "moonstack_theme_mode";
  const LANG_KEY = "moonstack_lang";

  function resolveTheme(mode) {
    if (mode === "light" || mode === "dark") return mode;
    if (mode === "scheduled") {
      const h = new Date().getHours();
      return h >= 7 && h < 19 ? "light" : "dark";
    }
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }

  function applyTheme(mode) {
    localStorage.setItem(THEME_KEY, mode);
    document.documentElement.dataset.themeMode = mode;
    document.documentElement.dataset.resolvedTheme = resolveTheme(mode);
    document.querySelectorAll("[data-theme-btn]").forEach((btn) => {
      btn.setAttribute("aria-pressed", btn.dataset.themeBtn === mode ? "true" : "false");
    });
    if (typeof window.onThemeResolved === "function") {
      window.onThemeResolved(document.documentElement.dataset.resolvedTheme);
    }
  }

  function applyLang(lang) {
    localStorage.setItem(LANG_KEY, lang);
    document.documentElement.lang = lang === "zh" ? "zh-CN" : "en";
    document.querySelectorAll("[data-zh][data-en]").forEach((el) => {
      el.textContent = lang === "zh" ? el.dataset.zh : el.dataset.en;
    });
    document.querySelectorAll("[data-lang-btn]").forEach((btn) => {
      btn.setAttribute("aria-pressed", btn.dataset.langBtn === lang ? "true" : "false");
    });
  }

  async function loadApi() {
    const list = document.getElementById("api-list");
    const verEl = document.getElementById("mod-version");
    const pkgEl = document.getElementById("pkg-count");
    const itemEl = document.getElementById("api-count");
    const search = document.getElementById("api-search");
    if (!list) return;
    try {
      const res = await fetch("./data/api.json");
      const data = await res.json();
      if (verEl) verEl.textContent = "v" + data.version;
      if (pkgEl) pkgEl.textContent = String(data.packages.length);
      const flat = [];
      for (const p of data.packages) {
        for (const it of p.items) {
          flat.push({ pkg: p.name, kind: it.kind, sig: it.sig });
        }
      }
      if (itemEl) itemEl.textContent = String(flat.length);
      const render = (q) => {
        const needle = (q || "").trim().toLowerCase();
        const filtered = needle
          ? flat.filter((x) => x.sig.toLowerCase().includes(needle) || x.pkg.toLowerCase().includes(needle))
          : flat.slice(0, 48);
        list.innerHTML = filtered
          .map(
            (x) =>
              `<div class="api-item"><span class="api-kind">${x.kind}</span><code>${x.pkg} :: ${x.sig.replace(/</g, "&lt;")}</code></div>`
          )
          .join("");
      };
      render("");
      if (search) {
        search.addEventListener("input", () => render(search.value));
      }
    } catch (_err) {
      if (verEl && !verEl.textContent) verEl.textContent = "local";
    }
  }

  document.addEventListener("DOMContentLoaded", () => {
    const savedTheme = localStorage.getItem(THEME_KEY) || "system";
    const savedLang = localStorage.getItem(LANG_KEY) || "zh";
    document.querySelectorAll("[data-theme-btn]").forEach((btn) => {
      btn.addEventListener("click", () => applyTheme(btn.dataset.themeBtn));
    });
    document.querySelectorAll("[data-lang-btn]").forEach((btn) => {
      btn.addEventListener("click", () => applyLang(btn.dataset.langBtn));
    });
    applyTheme(savedTheme);
    applyLang(savedLang);
    loadApi();
    if (typeof window.initWorkshop === "function") {
      window.initWorkshop();
    }
  });
})();
