#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$ROOT_DIR" <<'PY'
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit
import sys

root = Path(sys.argv[1]).resolve()
expected = {
    "index.html",
    "index_de.html",
    "index_en.html",
    "index_es.html",
    "index_fr.html",
    "index_it.html",
    "index_ja.html",
    "index_pt.html",
    "index_zh.html",
    "index_zh_hans.html",
    "privacy.html",
    "privacy_de.html",
    "privacy_en.html",
    "privacy_es.html",
    "privacy_fr.html",
    "privacy_it.html",
    "privacy_ja.html",
    "privacy_pt.html",
    "privacy_zh.html",
    "privacy_zh_hans.html",
}
actual = {path.name for path in root.glob("*.html")}
if actual != expected:
    raise SystemExit(f"HTML document set differs: expected={sorted(expected)} actual={sorted(actual)}")


class Document(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.ids = set()
        self.links = []
        self.lang = None
        self.languages = []
        self.alternates = []
        self.current = []
        self.has_title = False

    def handle_starttag(self, tag, attrs):
        values = dict(attrs)
        if tag == "html":
            self.lang = values.get("lang")
        if tag == "a" and "hreflang" in values:
            self.languages.append((values["hreflang"], values.get("href")))
            if values.get("aria-current") == "page":
                self.current.append(values.get("href"))
        if tag == "link" and values.get("rel") == "alternate":
            self.alternates.append((values.get("hreflang"), values.get("href")))
        if tag == "title":
            self.has_title = True
        identifier = values.get("id")
        if identifier:
            if identifier in self.ids:
                raise ValueError(f"duplicate id: {identifier}")
            self.ids.add(identifier)
        for attribute in ("href", "src"):
            value = values.get(attribute)
            if value:
                self.links.append(value)


documents = {}
for path in sorted(root.glob("*.html")):
    document = Document()
    try:
        document.feed(path.read_text(encoding="utf-8"))
        document.close()
    except (UnicodeError, ValueError) as error:
        raise SystemExit(f"{path.name}: {error}") from error
    if not document.lang or not document.has_title:
        raise SystemExit(f"{path.name}: missing html lang or title")
    documents[path.resolve()] = document

for source, document in documents.items():
    index = source.name.startswith("index")
    kind, other = ("index", "privacy") if index else ("privacy", "index")
    translations = {(doc.lang, path.name) for path, doc in documents.items()
                    if path.name.startswith(kind)}
    if len(document.languages) != len(translations) or set(document.languages) != translations:
        raise SystemExit(f"{source.name}: language links must match all {kind} pages")
    if document.current != [source.name]:
        raise SystemExit(f"{source.name}: incorrect current language")
    if index and set(document.alternates) != translations:
        raise SystemExit(f"{source.name}: missing or incorrect hreflang alternate")
    if source.name.replace(kind, other, 1) not in document.links:
        raise SystemExit(f"{source.name}: missing localized {other} link")
    for raw in document.links:
        parsed = urlsplit(raw)
        if parsed.scheme or parsed.netloc:
            continue
        relative = Path(unquote(parsed.path)) if parsed.path else Path(source.name)
        target = (source.parent / relative).resolve()
        try:
            target.relative_to(root)
        except ValueError as error:
            raise SystemExit(f"{source.name}: link escapes repository: {raw}") from error
        if not target.is_file():
            raise SystemExit(f"{source.name}: missing local link target: {raw}")
        if parsed.fragment:
            target_document = documents.get(target)
            if target_document is None or unquote(parsed.fragment) not in target_document.ids:
                raise SystemExit(f"{source.name}: missing fragment target: {raw}")

print(f"PASS static HTML contract: {len(documents)} documents")
PY

git -C "$ROOT_DIR" diff --check
echo "PASS Furly pages checks"
