#!/usr/bin/env python3
# Copyright 2026 Leo Cheng
# SPDX-License-Identifier: Apache-2.0
"""Check the pages of the site against the rules the site is built by.

The pages are hand-written HTML and CSS, so a broken rule does not fail a compiler. This checks the
ones that are easy to lose: a page that forgets its language or its way back to the repository, a
styled scrollbar that Chrome ignores, a colour bar bent around a rounded corner, a grid that lets a
long identifier push the page sideways, a drawing without a viewBox.

Usage: python3 scripts/check_site.py
"""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
PAGES = ["index.html", "guide.html", "lab.html", "api.html"]
DESTINATIONS = ["./", "./guide.html", "./lab.html", "./api.html"]
REPO = "https://github.com/moonbitstack/moondask"


def blocks(css):
    """Yield (at_rules, selector, declarations) for every rule in the sheet."""
    stack, buffer, selector = [], [], ""
    for char in css:
        if char == "{":
            chunk = "".join(buffer).strip()
            buffer = []
            if chunk.startswith("@"):
                stack.append(chunk)
                selector = ""
            else:
                selector = chunk
        elif char == "}":
            chunk = "".join(buffer).strip()
            if selector:
                yield stack, selector, chunk
            elif stack:
                stack.pop()
            buffer = []
            selector = ""
        else:
            buffer.append(char)


def declarations(text):
    found = {}
    for line in text.split(";"):
        if ":" in line:
            name, value = line.split(":", 1)
            found[name.strip()] = value.strip()
    return found


def check_css(problems):
    css = (DOCS / "styles" / "clay.css").read_text(encoding="utf-8")

    for at_rules, selector, body in blocks(css):
        rules = declarations(body)
        radius = rules.get("border-radius", "")
        zero = radius in ("", "0", "0px") or radius.startswith("0 ")
        if not zero and ("border-left" in rules or "border-top" in rules):
            problems.append(f"clay.css: {selector} pairs a one-sided border with a radius")

        for name in ("scrollbar-width", "scrollbar-color"):
            if name in rules and not any("not selector(::-webkit-scrollbar)" in a for a in at_rules):
                problems.append(f"clay.css: {selector} sets {name} outside the @supports guard")

        columns = re.sub(r"minmax\([^()]*\)", "", rules.get("grid-template-columns", ""))
        if re.search(r"\d[\d.]*fr", columns):
            problems.append(f"clay.css: {selector} has a bare fr column")

    for needed in (
        "font-variant-ligatures: no-contextual",
        "::-webkit-scrollbar",
        "user-select: none",
        "-webkit-user-drag: none",
        "@media (width <= 860px)",
        "background-blend-mode: soft-light",
        "--edge-light",
        "--recess-top",
    ):
        if needed not in css:
            problems.append(f"clay.css: missing {needed}")

    for gone in ("stoneware", "travertine", "ash-wood"):
        if gone in css:
            problems.append(f"clay.css: still refers to the retired {gone}")


def check_page(name, problems):
    path = DOCS / name
    if not path.exists():
        problems.append(f"{name}: missing")
        return
    text = path.read_text(encoding="utf-8")

    def need(condition, message):
        if not condition:
            problems.append(f"{name}: {message}")

    need('<html lang="en">' in text, "does not declare the default language")
    need('rel="icon"' in text, "has no favicon")
    need('href="./styles/clay.css"' in text, "does not load the sheet")
    need('src="./scripts/clay.js"' in text, "does not load the script")
    need('class="rim"' in text, "has no rim: the header that holds the slab")
    need('class="colophon' in text, "has no colophon")
    for gone in ("stoneware", "travertine", "ash-wood", "cup", "bowl", "vessel"):
        need(gone not in text.lower(), f"still carries the retired {gone}")
    need(REPO in text, "has no link back to the repository")
    need("<title>" in text and "</title>" in text, "has no title")
    need('name="viewport"' in text, "has no viewport tag")
    need('name="description"' in text, "has no description")

    for dest in DESTINATIONS:
        need(f'href="{dest}"' in text, f"does not link to {dest}")

    for tag in re.findall(r"<img\b[^>]*>", text):
        need('alt="' in tag or "alt='' " in tag or 'alt=""' in tag, f"image without alt: {tag[:60]}")

    for tag in re.findall(r"<svg\b[^>]*>", text):
        need("viewBox" in tag, f"drawing without a viewBox: {tag[:60]}")

    need(text.count("<section") >= 2, "is thinner than a page")

    for other in PAGES:
        href = "./" if other == "index.html" else f"./{other}"
        if other != name and f'href="{href}"' not in text:
            problems.append(f"{name}: unreachable from here ({other})")


def check_api(problems):
    text = (DOCS / "api.html").read_text(encoding="utf-8")
    if text.count('class="pkg-group"') < 5:
        problems.append("api.html: fewer package groups than the module has")
    if "<!-- VERSION -->" in text or "<!-- GENERATED_API -->" in text:
        problems.append("api.html: still holds a template placeholder")
    if 'class="decl"' not in text:
        problems.append("api.html: lists no declarations")


def main():
    problems = []
    for page in PAGES:
        check_page(page, problems)
    check_css(problems)
    if (DOCS / "api.html").exists():
        check_api(problems)
    for problem in problems:
        print(problem)
    if problems:
        print(f"{len(problems)} problem(s) in the site")
        return 1
    print(f"the {len(PAGES)} pages keep the site rules")
    return 0


if __name__ == "__main__":
    sys.exit(main())
