"""Deterministic source-preservation tests; no downloads."""
import gzip
import json
import sqlite3
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path
from xml.etree import ElementTree as ET

from build_jmdict_db import build, parse_entry

ENTRY = """<entry><ent_seq>123</ent_seq>
<k_ele><keb>綺麗</keb><ke_pri>ichi1</ke_pri></k_ele><k_ele><keb>奇麗</keb></k_ele>
<r_ele><reb>きれい</reb><re_restr>綺麗</re_restr></r_ele>
<r_ele><reb>キレイ</reb><re_nokanji/></r_ele>
<sense><pos>adverb (fukushi)</pos><gloss>one</gloss><gloss>two</gloss><gloss>three</gloss></sense>
<sense><stagk>奇麗</stagk><stagr>きれい</stagr><gloss>four</gloss><gloss>five</gloss><gloss>six</gloss><gloss>seven</gloss></sense>
</entry>"""


class DictionaryBuildTests(unittest.TestCase):
    def test_preserves_variants_senses_restrictions_and_pos(self):
        entry = parse_entry(ET.fromstring(ENTRY), {"adverb (fukushi)": "adv"})
        self.assertEqual([x["text"] for x in entry["spellings"]], ["綺麗", "奇麗"])
        self.assertEqual([x["text"] for x in entry["readings"]], ["きれい", "キレイ"])
        self.assertEqual(entry["readings"][0]["restrictions"], ["綺麗"])
        self.assertTrue(entry["readings"][1]["noKanji"])
        self.assertEqual(sum(len(x["glosses"]) for x in entry["senses"]), 7)
        self.assertEqual(entry["senses"][1]["pos"], ["adv"])
        self.assertEqual(entry["senses"][1]["restrictedKanji"], ["奇麗"])
        self.assertEqual(entry["senses"][1]["restrictedReadings"], ["きれい"])

    def test_preserves_priority_evidence_instead_of_only_a_maximum(self):
        xml = ENTRY.replace('<ke_pri>ichi1</ke_pri>',
                            '<ke_pri>ichi1</ke_pri><ke_pri>news1</ke_pri><ke_pri>nf15</ke_pri>')
        entry = parse_entry(ET.fromstring(xml))
        self.assertEqual(entry["spellings"][0]["priorityTags"], ["ichi1", "news1", "nf15"])

    def test_indexes_every_form_and_refuses_partial_replacement(self):
        xml = ('<!DOCTYPE JMdict [<!ELEMENT JMdict (entry*)>]><JMdict>' + ENTRY + '</JMdict>').encode()
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "source.gz"
            source.write_bytes(gzip.compress(xml))
            output = Path(directory) / "dictionary.db"
            result = build(source, output, minimum_entries=1)
            original = output.read_bytes()
            self.assertEqual(result["entry_count"], 1)
            with sqlite3.connect(output) as db:
                self.assertEqual(db.execute("SELECT COUNT(*) FROM terms").fetchone()[0], 4)
                data = json.loads(db.execute("SELECT data FROM entries").fetchone()[0])
                self.assertEqual(data["senses"][1]["glosses"][-1], "seven")
            with self.assertRaises(ValueError):
                build(source, output)
            self.assertEqual(output.read_bytes(), original)

    def test_normalized_index_preserves_original_display_form(self):
        xml = ('<!DOCTYPE JMdict [<!ELEMENT JMdict (entry*)>]><JMdict>' +
               ENTRY.replace("綺麗", "ＣＤ") + '</JMdict>').encode()
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "source.gz"
            source.write_bytes(gzip.compress(xml))
            output = Path(directory) / "dictionary.db"
            build(source, output, minimum_entries=1)
            with sqlite3.connect(output) as db:
                self.assertIsNotNone(db.execute("SELECT entry_id FROM terms WHERE term='CD'").fetchone())
                data = json.loads(db.execute("SELECT data FROM entries").fetchone()[0])
                self.assertEqual(data["spellings"][0]["text"], "ＣＤ")

    def test_sidecar_write_failure_preserves_both_published_files(self):
        xml = ('<!DOCTYPE JMdict [<!ELEMENT JMdict (entry*)>]><JMdict>' + ENTRY + '</JMdict>').encode()
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "source.gz"
            source.write_bytes(gzip.compress(xml))
            output = Path(directory) / "dictionary.db"
            build(source, output, minimum_entries=1)
            original_db = output.read_bytes()
            original_provenance = output.with_suffix(".provenance.json").read_bytes()
            with patch.object(Path, "write_text", side_effect=OSError("disk full")):
                with self.assertRaises(OSError):
                    build(source, output, minimum_entries=1)
            self.assertEqual(output.read_bytes(), original_db)
            self.assertEqual(output.with_suffix(".provenance.json").read_bytes(), original_provenance)


if __name__ == "__main__":
    unittest.main()
