#!/usr/bin/env python3
"""Build the bundled JMdict index without dropping spellings, readings or senses.

Run with /usr/bin/python3 on macOS. Downloads use HTTPS; --source accepts an
existing JMdict_e.gz for an offline, reproducible rebuild. The original XML is
not committed. The database and provenance are replaced only after validation.
"""

import argparse
import gzip
import hashlib
import json
import re
import sqlite3
import tempfile
import urllib.request
import unicodedata
from datetime import datetime, timezone
from pathlib import Path
from xml.etree import ElementTree as ET

SOURCE_URL = "https://www.edrdg.org/pub/Nihongo/JMdict_e.gz"
LICENSE_URL = "https://www.edrdg.org/edrdg/licence.html"
SCHEMA_VERSION = 2
DEFAULT_OUTPUT = Path(__file__).resolve().parents[1] / "ManabiManga/Resources/jmdict.db"


def texts(element, path):
    return [node.text for node in element.findall(path) if node.text]


def priority(tags):
    """Use JMdict's commonness flags; this is not a contextual confidence score."""
    score = 0
    for tag in tags:
        if tag in {"ichi1", "news1", "spec1", "gai1"}:
            score = max(score, 100)
        elif tag in {"ichi2", "news2", "spec2", "gai2"}:
            score = max(score, 60)
        elif re.fullmatch(r"nf\d\d", tag):
            score = max(score, 100 - int(tag[2:]))
    return score


def parse_entry(element, entity_codes=None):
    entity_codes = entity_codes or {}
    spellings = [
        {"text": node.findtext("keb"), "priority": priority(texts(node, "ke_pri")),
         **({"priorityTags": texts(node, "ke_pri")} if texts(node, "ke_pri") else {}),
         "info": texts(node, "ke_inf")}
        for node in element.findall("k_ele")
    ]
    readings = [
        {"text": node.findtext("reb"), "priority": priority(texts(node, "re_pri")),
         **({"priorityTags": texts(node, "re_pri")} if texts(node, "re_pri") else {}),
         "restrictions": texts(node, "re_restr"),
         "noKanji": node.find("re_nokanji") is not None, "info": texts(node, "re_inf")}
        for node in element.findall("r_ele")
    ]
    senses = []
    previous_pos = []
    for node in element.findall("sense"):
        # Per the JMdict DTD, omitted POS inherits from the preceding sense.
        explicit_pos = texts(node, "pos")
        if explicit_pos:
            previous_pos = [entity_codes.get(value, value) for value in explicit_pos]
        glosses = []
        for gloss in node.findall("gloss"):
            if not gloss.text or gloss.get("{http://www.w3.org/XML/1998/namespace}lang", "eng") != "eng":
                continue
            kind = gloss.get("g_type")
            glosses.append((kind + ": " if kind else "") + gloss.text)
        if glosses:
            senses.append({
                "glosses": glosses, "pos": previous_pos[:],
                "restrictedKanji": texts(node, "stagk"),
                "restrictedReadings": texts(node, "stagr"),
                "labels": texts(node, "misc") + texts(node, "field") + texts(node, "dial") + texts(node, "s_inf"),
            })
    if not readings or not senses:
        return None
    return {"id": int(element.findtext("ent_seq")), "spellings": spellings,
            "readings": readings, "senses": senses}


def build(source, output, minimum_entries=200_000):
    compressed = Path(source).read_bytes()
    xml = gzip.decompress(compressed)
    # ElementTree expands the internal entity declarations. Recover the original
    # grammatical codes rather than guessing classes from English substrings.
    header = xml[:xml.index(b"]>") + 2].decode("utf-8")
    entity_codes = {description: code for code, description in
                    re.findall(r'<!ENTITY\s+([\w-]+)\s+"([^"<>]+)"\s*>', header)}
    output = Path(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    # Keep intermediate databases outside the app's synchronized resource tree:
    # Xcode can otherwise bundle the temporary copy during a concurrent build.
    staging_root = Path(__file__).resolve().parents[1] if output.resolve() == DEFAULT_OUTPUT.resolve() else output.parent
    with tempfile.TemporaryDirectory(prefix=".jmdict-build-", dir=staging_root) as directory:
        temporary = Path(directory) / "jmdict.db"
        connection = sqlite3.connect(temporary)
        connection.executescript("""
            PRAGMA journal_mode=OFF;
            PRAGMA user_version=2;
            CREATE TABLE entries (id INTEGER PRIMARY KEY, data TEXT NOT NULL);
            CREATE TABLE terms (
                term TEXT NOT NULL, entry_id INTEGER NOT NULL REFERENCES entries(id),
                priority INTEGER NOT NULL, PRIMARY KEY (term, entry_id)
            ) WITHOUT ROWID;
            CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
        """)
        # iterparse releases each entry; the source remains available for hashing.
        import io
        count = 0
        sense_count = 0
        for _, node in ET.iterparse(io.BytesIO(xml), events=("end",)):
            if node.tag != "entry":
                continue
            entry = parse_entry(node, entity_codes)
            node.clear()
            if entry is None:
                continue
            connection.execute("INSERT INTO entries VALUES (?, ?)",
                               (entry["id"], json.dumps(entry, ensure_ascii=False, separators=(",", ":"))))
            terms = {}
            for form in entry["spellings"] + entry["readings"]:
                term = unicodedata.normalize("NFKC", form["text"])
                terms[term] = max(terms.get(term, 0), form["priority"])
            connection.executemany("INSERT INTO terms VALUES (?, ?, ?)",
                                   [(term, entry["id"], rank) for term, rank in terms.items()])
            count += 1
            sense_count += len(entry["senses"])
        if count < minimum_entries:
            raise ValueError(f"Refusing to replace the dictionary with only {count} entries")
        created = re.search(rb"JMdict created:\s*(\d{4}-\d{2}-\d{2})", xml[:100_000])
        provenance = {
            "schema_version": SCHEMA_VERSION, "source_url": SOURCE_URL,
            "source_sha256": hashlib.sha256(compressed).hexdigest(),
            "source_date": created.group(1).decode().strip() if created else None,
            "built_at": datetime.now(timezone.utc).isoformat(),
            "entry_count": count, "english_sense_count": sense_count,
            "term_count": connection.execute("SELECT COUNT(*) FROM terms").fetchone()[0],
            "license": "CC-BY-SA-4.0", "license_url": LICENSE_URL,
            "copyright": "James William Breen and the Electronic Dictionary Research and Development Group",
            "transformation": "Indexed all spellings/readings and all English senses; preserved reading and sense restrictions, POS inheritance, and raw form-specific priority tags.",
        }
        connection.executemany("INSERT INTO metadata VALUES (?, ?)",
                               [(key, json.dumps(value, ensure_ascii=False)) for key, value in provenance.items()])
        connection.commit()
        if connection.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
            raise ValueError("Dictionary integrity check failed")
        if connection.execute("PRAGMA foreign_key_check").fetchall():
            raise ValueError("Dictionary contains dangling term references")
        connection.execute("VACUUM")
        connection.close()
        if temporary.stat().st_size >= 100 * 1024 * 1024:
            raise ValueError("Bundled dictionary exceeds the repository's 100 MiB file limit")
        provenance["database_sha256"] = hashlib.sha256(temporary.read_bytes()).hexdigest()
        temporary_provenance = Path(directory) / "jmdict.provenance.json"
        temporary_provenance.write_text(
            json.dumps(provenance, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        temporary.replace(output)
        temporary_provenance.replace(output.with_suffix(".provenance.json"))
    return provenance


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    arguments = parser.parse_args()
    if arguments.source:
        result = build(arguments.source, arguments.output)
    else:
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "JMdict_e.gz"
            with urllib.request.urlopen(SOURCE_URL, timeout=60) as response:
                source.write_bytes(response.read())
            result = build(source, arguments.output)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
