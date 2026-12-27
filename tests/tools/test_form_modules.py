"""
Form module files (ADR-021).

The module files in ApertureDomain are the same bytes PEN-lapluma_infra carries in
contracts/modules/, so both repositories pin each file's SHA-256. Changing a module
means changing the file and its pin in both, in the same pair of pull requests.
"""
import hashlib
import json
import pathlib
import re
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
MODULES = REPO_ROOT / "apps/packages/ApertureKit/Sources/ApertureDomain/Resources"

PINNED = {
    "health": "70e12e4897c070fa06d6bb6fa916a68531c4697beff2d03af2f63a5b5501ca0f",
    "immigration": "532c55576f689e44ca1d5a8ba175a7deec35f31b71b2e38def5d5a82a59541d2",
}


class FormModuleFileTests(unittest.TestCase):
    def setUp(self):
        self.modules = {
            path.stem: json.loads(path.read_text(encoding="utf-8")) for path in sorted(MODULES.glob("*.json"))
        }

    def test_every_module_file_is_pinned(self):
        self.assertEqual(set(self.modules), set(PINNED))
        for module_id, digest in PINNED.items():
            actual = hashlib.sha256((MODULES / f"{module_id}.json").read_bytes()).hexdigest()
            self.assertEqual(actual, digest, f"{module_id}.json changed; update the pin in both repositories")

    def test_the_registry_loads_exactly_these_files(self):
        registry = (MODULES.parent / "FormModuleRegistry.swift").read_text(encoding="utf-8")
        listed = re.search(r"bundledModuleIDs = \[([^\]]*)\]", registry).group(1)
        self.assertEqual(set(re.findall(r'"([a-z_-]+)"', listed)), set(self.modules))

    def test_every_blank_says_what_where_and_why(self):
        for module_id, module in self.modules.items():
            sources = {source["sourceId"]: source for source in module["sources"]}
            for source in sources.values():
                self.assertTrue(source["url"].startswith("https://"), source["sourceId"])
            for package in module["packages"]:
                starter = package.get("starter")
                if starter is None:
                    continue
                for field in starter["fields"]:
                    with self.subTest(module=module_id, package=package["packageCode"], field=field["canonicalPath"]):
                        self.assertTrue(field["label"]["en"] and field["label"]["es"])
                        self.assertTrue(field["formReference"])
                        self.assertIn(field.get("sourceId", starter["sourceId"]), sources)

    def test_prompts_name_the_person_in_both_languages(self):
        for module in self.modules.values():
            for package in module["packages"]:
                for question in package.get("starter", {}).get("questions", []):
                    for language in ("en", "es"):
                        text = question["prompt"][language]
                        self.assertIn("{person}", text)
                        self.assertEqual(re.findall(r"\{[^}]*\}", text), ["{person}"], text)

    def test_health_stays_a_preview_until_adr_021_is_met(self):
        for module_id, module in self.modules.items():
            if module["dataClass"] == "HEALTH":
                self.assertEqual(module["status"], "PREVIEW", module_id)

    def test_recognizer_patterns_compile(self):
        for module in self.modules.values():
            known = {identifier["code"] for identifier in module["identifiers"]}
            types = {document["code"] for document in module["documentTypes"]}
            for identifier in module["identifiers"]:
                re.compile(identifier["pattern"])
            for recognizer in module["recognizers"]:
                self.assertIn(recognizer["documentType"], types)
                self.assertLessEqual(set(recognizer.get("anyIdentifier", [])), known)


if __name__ == "__main__":
    unittest.main()
