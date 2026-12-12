#!/usr/bin/env python3
"""Checks the Markdown files of the repository: every relative link and image points at a file that
exists, every #anchor matches a heading of that file, and the README's TL;DR block has no relative
link (it is copied to another site). Also lists images in docs/img that nothing refers to.

    python scripts/check-links.py

Web addresses are only counted, not fetched. Exit code 0 = nothing wrong.
"""
import os
import re
import sys
from urllib.parse import unquote

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP_DIRS = {".git", "external", "node_modules", "__pycache__", ".pytest_cache", "swagger-ui"}

LINK = re.compile(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
HTML_REF = re.compile(r"""<(?:img|a)\b[^>]*?\b(?:src|href)\s*=\s*["']([^"']+)["']""", re.I)
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")


def markdown_files():
    for folder, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for name in files:
            if name.lower().endswith(".md"):
                yield os.path.join(folder, name)


def slug(text):
    """GitHub's anchor for a heading: lower case, no punctuation, spaces to dashes"""
    text = re.sub(r"`([^`]*)`", r"\1", text)
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = text.strip().lower()
    text = re.sub(r"[^\w\- ]", "", text, flags=re.UNICODE)
    return text.replace(" ", "-")


def anchors(path):
    found, seen = set(), {}
    in_code = False
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if line.lstrip().startswith("```"):
                in_code = not in_code
                continue
            if in_code:
                continue
            match = HEADING.match(line)
            if match:
                base = slug(match.group(2))
                count = seen.get(base, 0)
                seen[base] = count + 1
                found.add(base if count == 0 else "%s-%d" % (base, count))
    return found


def references(path):
    """(line number, target) for every link and image outside code blocks"""
    in_code = False
    with open(path, encoding="utf-8") as handle:
        for number, line in enumerate(handle, 1):
            if line.lstrip().startswith("```"):
                in_code = not in_code
                continue
            if in_code:
                continue
            stripped = re.sub(r"`[^`]*`", "", line)
            for match in LINK.finditer(stripped):
                yield number, match.group(1)
            for match in HTML_REF.finditer(stripped):
                yield number, match.group(1)


def main():
    problems, checked, web = [], 0, 0
    cache = {}
    referenced = set()
    for path in sorted(markdown_files()):
        rel = os.path.relpath(path, ROOT).replace("\\", "/")
        for number, target in references(path):
            if re.match(r"^(https?:|mailto:)", target):
                web += 1
                continue
            checked += 1
            file_part, _, fragment = target.partition("#")
            file_part = unquote(file_part)
            if file_part == "":
                destination = path
            else:
                destination = os.path.normpath(os.path.join(os.path.dirname(path), file_part))
            if not os.path.exists(destination):
                problems.append("%s:%d  %s  (no such file)" % (rel, number, target))
                continue
            referenced.add(os.path.normcase(os.path.abspath(destination)))
            if fragment and destination.lower().endswith(".md"):
                if destination not in cache:
                    cache[destination] = anchors(destination)
                if unquote(fragment).lower() not in cache[destination]:
                    problems.append("%s:%d  %s  (no such heading)" % (rel, number, target))

    # the TL;DR is pasted on another site, so it needs full addresses
    readme = os.path.join(ROOT, "README.md")
    with open(readme, encoding="utf-8") as handle:
        text = handle.read()
    block = re.search(r"<!-- tldr:start -->(.*?)<!-- tldr:end -->", text, re.S)
    if not block:
        problems.append("README.md has no tldr markers")
    else:
        for target in LINK.findall(block.group(1)):
            if not re.match(r"^https?://", target):
                problems.append("README.md TL;DR has a relative link: " + target)

    # images that no Markdown file uses
    unused = []
    images = os.path.join(ROOT, "docs", "img")
    if os.path.isdir(images):
        for name in sorted(os.listdir(images)):
            if os.path.normcase(os.path.abspath(os.path.join(images, name))) not in referenced:
                unused.append("docs/img/" + name)

    print("%d relative links and images checked in %d Markdown files, %d web addresses not fetched"
          % (checked, len(list(markdown_files())), web))
    for line in problems:
        print("BROKEN  " + line)
    for name in unused:
        print("UNUSED  " + name)
    if problems or unused:
        print("LINK CHECK FAILED: %d broken, %d unused images" % (len(problems), len(unused)))
        return 1
    print("LINK CHECK PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
