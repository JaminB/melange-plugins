import json
import shutil
import stat
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import store  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
FIXTURES = REPO_ROOT / "tests" / "fixtures"


def make_repo(tmp_dir: Path, fixture_name: str, plugin_id: str | None = None) -> Path:
    """A throwaway repo root: real policy/schema + one fixture under plugins/<id>."""
    root = tmp_dir / "repo"
    (root / "plugins").mkdir(parents=True)
    shutil.copytree(REPO_ROOT / "policy", root / "policy")
    shutil.copytree(REPO_ROOT / "schema", root / "schema")
    plugin_id = plugin_id or fixture_name
    shutil.copytree(FIXTURES / fixture_name, root / "plugins" / plugin_id)
    return root


class ValidateGoodPlugin(unittest.TestCase):
    def test_sample_plugin_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            errors = store.Validator(root).validate_plugin("sample-plugin")
            self.assertEqual(errors, [])


class ValidateMissingLicence(unittest.TestCase):
    def test_missing_licence_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "bad-missing-licence")
            errors = store.Validator(root).validate_plugin("bad-missing-licence")
            self.assertTrue(any("LICENSE is missing" in e for e in errors), errors)


class ValidateSpiceVersion(unittest.TestCase):
    def test_missing_spice_version_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            spice_path = root / "plugins" / "sample-plugin" / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            del spice["spiceVersion"]
            spice_path.write_text(json.dumps(spice), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-plugin")
            self.assertTrue(any("spiceVersion" in e for e in errors), errors)

    def test_wrong_spice_version_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            spice_path = root / "plugins" / "sample-plugin" / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            spice["spiceVersion"] = 2
            spice_path.write_text(json.dumps(spice), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-plugin")
            self.assertTrue(any("spiceVersion" in e for e in errors), errors)


class ValidateMelangeRange(unittest.TestCase):
    def errors_for(self, melange_range: str) -> list[str]:
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            spice_path = root / "plugins" / "sample-plugin" / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            spice["melange"]["range"] = melange_range
            spice_path.write_text(json.dumps(spice), encoding="utf-8")
            return store.Validator(root).validate_plugin("sample-plugin")

    def test_lower_bound_passes(self):
        self.assertEqual(self.errors_for(">=0.3.0"), [])

    def test_upper_limit_fails(self):
        for r in (">=0.3.0 <0.5.0", "<0.5.0", "^0.3.0", "~0.3.0", "0.3.0", ">=0.3.0 <=0.6.1"):
            errors = self.errors_for(r)
            self.assertTrue(any("lower bound only" in e for e in errors), (r, errors))


class ValidateScreenshotFile(unittest.TestCase):
    def errors_for(self, file: str) -> list[str]:
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            store_path = root / "plugins" / "sample-plugin" / "store.json"
            store_json = json.loads(store_path.read_text(encoding="utf-8"))
            store_json["screenshots"] = [{"file": file, "caption": "x"}]
            store_path.write_text(json.dumps(store_json), encoding="utf-8")
            return store.Validator(root).validate_plugin("sample-plugin")

    def test_path_in_file_fails(self):
        for f in ("../../README.md", "..\\x.png", "sub/x.png", "/x.png", ""):
            errors = self.errors_for(f)
            self.assertTrue(any("must be a file name" in e for e in errors), (f, errors))

    def test_bare_name_passes_the_name_check(self):
        self.assertFalse(any("must be a file name" in e for e in self.errors_for("shot.png")))


class ValidateOversize(unittest.TestCase):
    def test_oversize_file_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            with mock.patch.object(store, "MAX_FILE_BYTES", 4):
                errors = store.Validator(root).validate_plugin("sample-plugin")
            self.assertTrue(any("larger than 4 bytes" in e for e in errors), errors)

    def test_oversize_total_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            with mock.patch.object(store, "MAX_SOURCE_BYTES", 4):
                errors = store.Validator(root).validate_plugin("sample-plugin")
            self.assertTrue(any("larger than 4 bytes in total" in e for e in errors), errors)


class FileTypeRules(unittest.TestCase):
    def test_ini_file_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            (root / "plugins" / "sample-plugin" / "mod" / "effect.ini").write_text("[effect]\n", encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-plugin")
            self.assertEqual(errors, [])

    def test_unknown_extension_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            (root / "plugins" / "sample-plugin" / "mod" / "notes.xyz").write_text("hi", encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-plugin")
            self.assertTrue(any("file type" in e and ".xyz" in e for e in errors), errors)


class LayoutRules(unittest.TestCase):
    def test_good_layout_passes(self):
        errors = store.check_layout("sample-plugin", [
            "sample-plugin/spice.json",
            "sample-plugin/client/init.lua",
            "sample-plugin/LICENSE",
        ])
        self.assertEqual(errors, [])

    def test_traversal_path_fails(self):
        errors = store.check_layout("sample-plugin", [
            "sample-plugin/spice.json",
            "sample-plugin/../../evil.txt",
        ])
        self.assertTrue(any("'..' segment" in e for e in errors), errors)

    def test_absolute_path_fails(self):
        errors = store.check_layout("sample-plugin", ["/etc/passwd"])
        self.assertTrue(errors)

    def test_backslash_path_fails(self):
        errors = store.check_layout("sample-plugin", ["sample-plugin\\evil.exe"])
        self.assertTrue(any("backslash" in e for e in errors), errors)

    def test_wrong_top_folder_fails(self):
        errors = store.check_layout("sample-plugin", ["other-id/spice.json"])
        self.assertTrue(any("not under top folder" in e for e in errors), errors)

    def test_two_top_folders_fails(self):
        errors = store.check_layout("sample-plugin", [
            "sample-plugin/spice.json",
            "extra/evil.txt",
        ])
        self.assertTrue(any("more than one top-level folder" in e for e in errors)
                         or any("not under top folder" in e for e in errors), errors)

    def test_reserved_user_path_fails(self):
        errors = store.check_layout("sample-plugin", ["sample-plugin/user/save.dat"])
        self.assertTrue(any("reserved path" in e for e in errors), errors)

    def test_case_insensitive_duplicate_fails(self):
        errors = store.check_layout("sample-plugin", [
            "sample-plugin/Init.lua",
            "sample-plugin/init.lua",
        ])
        self.assertTrue(any("duplicates" in e for e in errors), errors)

    def test_device_name_fails(self):
        errors = store.check_layout("sample-plugin", ["sample-plugin/CON.txt"])
        self.assertTrue(any("device name" in e for e in errors), errors)


class PackAndVerify(unittest.TestCase):
    def test_pack_then_verify_release_ok(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, "sample-plugin")
            out_dir = tmp / "dist"
            facts = store.pack_plugin(root, "sample-plugin", out_dir)
            zip_path = out_dir / "sample-plugin-1.0.0.zip"
            self.assertTrue(zip_path.exists())
            self.assertEqual(facts["id"], "sample-plugin")
            errors = store.verify_release(
                zip_path, "sample-plugin", "1.0.0", facts["sha256"], facts["size"]
            )
            self.assertEqual(errors, [])

    def test_bad_hash_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, "sample-plugin")
            out_dir = tmp / "dist"
            facts = store.pack_plugin(root, "sample-plugin", out_dir)
            zip_path = out_dir / "sample-plugin-1.0.0.zip"
            wrong_hash = "0" * 64
            errors = store.verify_release(
                zip_path, "sample-plugin", "1.0.0", wrong_hash, facts["size"]
            )
            self.assertTrue(any("sha256 mismatch" in e for e in errors), errors)

    def test_bad_size_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, "sample-plugin")
            out_dir = tmp / "dist"
            facts = store.pack_plugin(root, "sample-plugin", out_dir)
            zip_path = out_dir / "sample-plugin-1.0.0.zip"
            errors = store.verify_release(
                zip_path, "sample-plugin", "1.0.0", facts["sha256"], facts["size"] + 1
            )
            self.assertTrue(any("size mismatch" in e for e in errors), errors)

    def test_pack_sets_regular_file_unix_mode(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, "sample-plugin")
            out_dir = tmp / "dist"
            store.pack_plugin(root, "sample-plugin", out_dir)
            zip_path = out_dir / "sample-plugin-1.0.0.zip"
            with zipfile.ZipFile(zip_path) as zf:
                self.assertTrue(zf.infolist())
                for info in zf.infolist():
                    mode = info.external_attr >> 16
                    self.assertTrue(stat.S_ISREG(mode), (info.filename, oct(mode)))
                    self.assertEqual(mode & 0o777, 0o644)


class ChangelogSection(unittest.TestCase):
    TEXT = (
        "# Changes\n\n"
        "## 1.1.0\n\n"
        "- First item, wrapped onto\n  a second line.\n"
        "- Second item.\n\n"
        "A closing paragraph that is\nalso wrapped.\n\n"
        "## 1.0.0\n\n"
        "First release: a sentence that is hard-wrapped in the\n"
        "source so the name Renewation HD\n0.2A2 is split.\n"
    )

    def test_unwraps_paragraph_lines(self):
        self.assertEqual(
            store.changelog_section(self.TEXT, "1.0.0"),
            "First release: a sentence that is hard-wrapped in the source so the name Renewation HD 0.2A2 is split.",
        )

    def test_keeps_list_items_and_paragraph_breaks(self):
        self.assertEqual(
            store.changelog_section(self.TEXT, "1.1.0"),
            "- First item, wrapped onto a second line.\n- Second item.\n\nA closing paragraph that is also wrapped.",
        )

    def test_missing_version_is_empty(self):
        self.assertEqual(store.changelog_section(self.TEXT, "9.9.9"), "")

    def test_crlf_keeps_paragraph_breaks(self):
        self.assertEqual(
            store.changelog_section(self.TEXT.replace("\n", "\r\n"), "1.1.0"),
            "- First item, wrapped onto a second line.\n- Second item.\n\nA closing paragraph that is also wrapped.",
        )

    def test_heading_with_trailing_text_matches_pack(self):
        text = "## 1.2.0 - 2026-10-09\n\nA note.\n"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "CHANGELOG.md"
            path.write_text(text, encoding="utf-8")
            self.assertEqual(store.newest_changelog_version(path), "1.2.0")
        self.assertEqual(store.changelog_section(text, "1.2.0"), "A note.")

    def test_keeps_other_markdown_blocks(self):
        text = (
            "## 1.0.0\n\n"
            "### Fixed\nA wrapped\nline.\n"
            "1. One\n2. Two\n"
            "+ Plus\n  - nested\n\n"
            "```\nx = 1\ny = 2\n```\n"
        )
        self.assertEqual(
            store.changelog_section(text, "1.0.0"),
            "### Fixed\nA wrapped line.\n1. One\n2. Two\n+ Plus\n  - nested\n\n```\nx = 1\ny = 2\n```",
        )

    def test_hash_number_is_prose_not_a_heading(self):
        text = "## 1.0.0\n\nWorks with the Steam build\n#1077 only.\n"
        self.assertEqual(store.changelog_section(text, "1.0.0"), "Works with the Steam build #1077 only.")

    def test_longer_fence_is_not_closed_by_a_shorter_one(self):
        text = "## 1.0.0\n\n````\n```\n\nx = 1\n```\n````\nafter\nmore\n"
        self.assertEqual(
            store.changelog_section(text, "1.0.0"),
            "````\n```\n\nx = 1\n```\n````\nafter more",
        )

    def test_tables_rules_and_tilde_fences_stay_as_written(self):
        text = (
            "## 1.0.0\n\n"
            "| a | b |\n|---|---|\n| 1 | 2 |\n\n"
            "Before\n\n---\n\nAfter\n\n"
            "~~~\nx = 1\ny = 2\n~~~\n"
        )
        self.assertEqual(
            store.changelog_section(text, "1.0.0"),
            "| a | b |\n|---|---|\n| 1 | 2 |\n\nBefore\n\n---\n\nAfter\n\n~~~\nx = 1\ny = 2\n~~~",
        )


class IndexGeneration(unittest.TestCase):
    def test_index_omits_plugin_with_no_versions(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin")
            index = store.build_index(root)
            self.assertEqual(index["plugins"], [])

    def test_index_includes_released_version_and_is_deterministic(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, "sample-plugin")
            store_json_path = root / "plugins" / "sample-plugin" / "store.json"
            store_json = json.loads(store_json_path.read_text(encoding="utf-8"))
            store_json["versions"] = [{
                "version": "1.0.0",
                "released": "2026-10-20",
                "melange": ">=0.9.0 <0.10.0",
                "kind": "client-only",
                "permissions": {"unsafe": False, "filesystem": "none"},
                "dependencies": [],
                "conflicts": [],
                "url": (
                    "https://github.com/JaminB/melange-plugins/releases/download/"
                    "sample-plugin-v1.0.0/sample-plugin-1.0.0.zip"
                ),
                "sha256": "a" * 64,
                "size": 100,
                "unpackedSize": 200,
                "files": 2,
                "changelog": "First release.",
            }]
            store_json_path.write_text(json.dumps(store_json), encoding="utf-8")

            index1 = store.build_index(root)
            index2 = store.build_index(root)
            self.assertEqual(index1["plugins"], index2["plugins"])
            self.assertEqual(len(index1["plugins"]), 1)
            self.assertEqual(index1["plugins"][0]["id"], "sample-plugin")

    def test_index_check_detects_staleness(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, "sample-plugin")
            (root / "index.json").write_text('{"indexVersion": 1, "serial": 0, "plugins": []}\n', encoding="utf-8")
            rendered = store.render_index(store.build_index(root) | {"serial": 1})
            self.assertNotEqual((root / "index.json").read_text(encoding="utf-8"), rendered)


class ReservedAndNaming(unittest.TestCase):
    def test_reserved_id_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-plugin", plugin_id="store")
            spice_path = root / "plugins" / "store" / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            spice["id"] = "store"
            spice_path.write_text(json.dumps(spice), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("store")
            self.assertTrue(any("reserved" in e for e in errors), errors)

    def test_dash_underscore_twin_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, "sample-plugin", plugin_id="hd-water")
            spice_path = root / "plugins" / "hd-water" / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            spice["id"] = "hd-water"
            spice_path.write_text(json.dumps(spice), encoding="utf-8")

            twin_dir = root / "plugins" / "hd_water"
            shutil.copytree(root / "plugins" / "hd-water", twin_dir)
            twin_spice_path = twin_dir / "mod" / "spice.json"
            twin_spice = json.loads(twin_spice_path.read_text(encoding="utf-8"))
            twin_spice["id"] = "hd_water"
            twin_spice_path.write_text(json.dumps(twin_spice), encoding="utf-8")

            errors = store.Validator(root).validate_plugin("hd-water")
            self.assertTrue(any("collides with" in e for e in errors), errors)


class ImporterRecipe(unittest.TestCase):
    def _load_recipe(self, tmp):
        root = make_repo(Path(tmp), "sample-importer")
        recipe_path = root / "plugins" / "sample-importer" / "mod" / "import.json"
        recipe = json.loads(recipe_path.read_text(encoding="utf-8"))
        return root, recipe_path, recipe

    def test_valid_recipe_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-importer")
            errors = store.Validator(root).validate_plugin("sample-importer")
            self.assertEqual(errors, [])

    def test_http_url_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, recipe_path, recipe = self._load_recipe(tmp)
            recipe["sources"][0]["urls"] = ["http://mod.worms.pro/resources/sample.zip"]
            recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-importer")
            self.assertTrue(any("must be https://" in e for e in errors), errors)

    def test_level_type_list_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, recipe_path, recipe = self._load_recipe(tmp)
            recipe["select"]["levelType"] = [3, 7, 8, 11, 16]
            recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
            self.assertEqual(store.Validator(root).validate_plugin("sample-importer"), [])

    def test_bad_level_type_fails(self):
        for bad in ([], [3] * 9, [65], "3", True, [3, "7"]):
            with tempfile.TemporaryDirectory() as tmp:
                root, recipe_path, recipe = self._load_recipe(tmp)
                recipe["select"]["levelType"] = bad
                recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
                errors = store.Validator(root).validate_plugin("sample-importer")
                self.assertTrue(any("select.levelType" in e for e in errors), (bad, errors))

    def test_unknown_host_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, recipe_path, recipe = self._load_recipe(tmp)
            recipe["sources"][0]["urls"] = ["https://evil.example/sample.zip"]
            recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-importer")
            self.assertTrue(any("is not in policy/import-hosts.json" in e for e in errors), errors)

    def test_bad_sha_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, recipe_path, recipe = self._load_recipe(tmp)
            recipe["sources"][0]["sha256"] = "not-hex"
            recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-importer")
            self.assertTrue(any("sha256 must be 64 lowercase hex" in e for e in errors), errors)

    def test_unknown_key_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, recipe_path, recipe = self._load_recipe(tmp)
            recipe["bogus"] = True
            recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-importer")
            self.assertTrue(any("unexpected key 'bogus'" in e for e in errors), errors)

    def test_prefix_mismatch_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, recipe_path, recipe = self._load_recipe(tmp)
            recipe["output"]["packPrefix"] = "other"
            recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-importer")
            self.assertTrue(
                any("packPrefix" in e and "must equal the plugin id" in e for e in errors), errors
            )

    def test_generated_key_in_spice_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-importer")
            spice_path = root / "plugins" / "sample-importer" / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            spice["generated"] = {"by": "sample-importer", "recipe": "x", "format": 1}
            spice_path.write_text(json.dumps(spice), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-importer")
            self.assertTrue(any("must not declare 'generated'" in e for e in errors), errors)

    def test_reserved_generated_pack_id_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-importer", plugin_id="caravan-1")
            spice_path = root / "plugins" / "caravan-1" / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            spice["id"] = "caravan-1"
            spice_path.write_text(json.dumps(spice), encoding="utf-8")
            recipe_path = root / "plugins" / "caravan-1" / "mod" / "import.json"
            recipe = json.loads(recipe_path.read_text(encoding="utf-8"))
            recipe["output"]["packPrefix"] = "caravan-1"
            recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("caravan-1")
            self.assertTrue(any("reserved" in e for e in errors), errors)

    def test_expect_maps_over_cap_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, recipe_path, recipe = self._load_recipe(tmp)
            recipe["select"]["expect"]["maps"] = 257
            recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
            errors = store.Validator(root).validate_plugin("sample-importer")
            self.assertTrue(any("exceeds the engine cap of 256" in e for e in errors), errors)

    def test_engine_rules_fail(self):
        cases = [
            (lambda r: r["select"].__setitem__("require", ["xan"]), "select.require"),
            (lambda r: r.pop("groups"), "missing required key 'groups'"),
            (lambda r: r["groups"][0].pop("default"), "groups must have exactly one"),
            (lambda r: r["output"].pop("packName"), "missing required key 'packName'"),
            (lambda r: r["output"].__setitem__("packName", "Sample maps"), "output.packName"),
            (lambda r: r["transform"].pop("stem"), "missing required key 'stem'"),
            (lambda r: r["select"]["expect"].__setitem__("fromGame", 1), "select.expect"),
            (lambda r: r["content"].__setitem__("title", "x" * 65), "content.title"),
            (lambda r: r["sources"][0].__setitem__("urls", ["https://mod.worms.pro/a.zip?sig=1"]), "credentials"),
        ]
        for mutate, want in cases:
            with tempfile.TemporaryDirectory() as tmp:
                root, recipe_path, recipe = self._load_recipe(tmp)
                mutate(recipe)
                recipe_path.write_text(json.dumps(recipe), encoding="utf-8")
                errors = store.Validator(root).validate_plugin("sample-importer")
                self.assertTrue(any(want in e for e in errors), (want, errors))

    def test_caravan_plugin_recipe_is_valid(self):
        """The real Caravan recipe, validated against the repo's own policy/schema."""
        root = Path(__file__).resolve().parents[2]
        errors = store.Validator(root).validate_plugin("caravan")
        self.assertEqual(errors, [])


# --------------------------------------------------------------------------
# Melange 0.18 manifest keys: network, modes / matchSettings, mcp, permissions.rules / modSettings


def png_bytes(width: int, height: int) -> bytes:
    """A minimal PNG (valid signature and IHDR; the Store only reads the header)."""
    import struct
    import zlib

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)
    raw = b"".join(b"\x00" + b"\x00" * width for _ in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


class Manifest018(unittest.TestCase):
    PLUGIN = "sample-plugin"

    def errors_for(self, mutate, files=None, mutate_policy=None) -> list[str]:
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), self.PLUGIN)
            plugin_dir = root / "plugins" / self.PLUGIN
            spice_path = plugin_dir / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            spice["melange"]["range"] = ">=0.18.0"
            mutate(spice)
            spice_path.write_text(json.dumps(spice), encoding="utf-8")
            for rel, data in (files or {}).items():
                target = plugin_dir / "mod" / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))
            if mutate_policy:
                pp = root / "policy" / "network-sources.json"
                pol = json.loads(pp.read_text(encoding="utf-8"))
                mutate_policy(pol)
                pp.write_text(json.dumps(pol), encoding="utf-8")
            return store.Validator(root).validate_plugin(self.PLUGIN)

    def assertFails(self, errors, want):
        self.assertTrue(any(want in e for e in errors), (want, errors))

    # ---- policy file

    def test_policy_file_is_well_formed_and_has_no_internal_sources(self):
        policy = store.spice018.load_network_policy(REPO_ROOT)
        self.assertEqual(store.spice018.check_network_policy(policy), [])
        self.assertIn("treasury-rates", policy)
        for internal in ("radio-browser", "archive-search", "jamendo-api"):
            self.assertNotIn(internal, policy)
        self.assertNotIn("rss-googlenews", policy)
        for entry in policy.values():
            self.assertEqual(entry["approved"], "")

    def test_policy_mirrors_core_registry_when_available(self):
        core = REPO_ROOT.parent / "melange-wt-018-netfeeds" / "src" / "netfeed" / "sources.json"
        if not core.exists():
            self.skipTest("core registry not checked out next to this repo")
        reg = json.loads(core.read_text(encoding="utf-8"))["sources"]
        want = {s["id"] for s in reg if not s.get("internal")}
        policy = store.spice018.load_network_policy(REPO_ROOT)
        self.assertEqual(set(policy), want)
        for s in reg:
            if not s.get("internal"):
                for k in ("host", "since", "risk", "tos"):
                    self.assertEqual(policy[s["id"]][k], s[k], (s["id"], k))

    def test_bad_policy_entry_is_reported(self):
        errs = store.spice018.check_network_policy({"x-y": {"host": "a.b", "since": "0.18.0", "risk": "extreme",
                                                           "tos": "https://a.b", "approved": "", "note": ""}})
        self.assertTrue(any("risk" in e for e in errs), errs)

    # ---- network

    def test_network_accepted(self):
        def m(s):
            s["network"] = {"sources": ["treasury-rates", "frankfurter", "rss-fed"]}
        self.assertEqual(self.errors_for(m), [])

    def test_network_unknown_id(self):
        errs = self.errors_for(lambda s: s.__setitem__("network", {"sources": ["no-such-source"]}))
        self.assertFails(errs, "'no-such-source' is not in policy/network-sources.json")

    def test_network_internal_id(self):
        for sid in ("radio-browser", "archive-search", "jamendo-api"):
            errs = self.errors_for(lambda s, sid=sid: s.__setitem__("network", {"sources": [sid]}))
            self.assertFails(errs, f"{sid!r} is not in policy")

    def test_network_content_kind(self):
        def m(s):
            s["kind"] = "content"
            s["network"] = {"sources": ["frankfurter"]}
        self.assertFails(self.errors_for(m), "needs kind 'client-only'")

    def test_network_range_below_since(self):
        def m(s):
            s["melange"]["range"] = ">=0.17.0"
            s["network"] = {"sources": ["frankfurter"]}
        self.assertFails(self.errors_for(m), "melange.range must be at least '>=0.18.0'")

    def test_network_range_uses_the_newest_since(self):
        def m(s):
            s["melange"]["range"] = ">=0.18.0"
            s["network"] = {"sources": ["frankfurter", "bls"]}

        def pol(p):
            p["sources"]["bls"]["since"] = "0.19.0"
        self.assertFails(self.errors_for(m, mutate_policy=pol), "'>=0.19.0'")

    def test_network_permission_true(self):
        def m(s):
            s["network"] = {"sources": ["frankfurter"]}
            s["permissions"]["network"] = True
        self.assertFails(self.errors_for(m), "permissions.network must be absent or false")

    def test_network_permission_false_is_fine(self):
        def m(s):
            s["network"] = {"sources": ["frankfurter"]}
            s["permissions"]["network"] = False
        self.assertEqual(self.errors_for(m), [])

    def test_network_shape_rules(self):
        cases = [
            ({"sources": []}, "1-32"),
            ({"sources": ["frankfurter", "frankfurter"]}, "twice"),
            ({"sources": ["frankfurter"], "extra": 1}, "exactly one key 'sources'"),
            ({"sources": "frankfurter"}, "1-32"),
            ({"sources": ["Bad_Id"]}, "is not a source id"),
            ({"sources": [f"src-{i:02d}" for i in range(33)]}, "1-32"),
        ]
        for net, want in cases:
            self.assertFails(self.errors_for(lambda s, net=net: s.__setitem__("network", net)), want)

    def test_unknown_id_is_an_error_even_with_known_ones(self):
        errs = self.errors_for(lambda s: s.__setitem__("network", {"sources": ["frankfurter", "future-source"]}))
        self.assertFails(errs, "'future-source'")

    def test_pack_writes_network_into_facts(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, self.PLUGIN)
            spice_path = root / "plugins" / self.PLUGIN / "mod" / "spice.json"
            spice = json.loads(spice_path.read_text(encoding="utf-8"))
            spice["network"] = {"sources": ["frankfurter", "rss-fed"]}
            spice_path.write_text(json.dumps(spice), encoding="utf-8")
            facts = store.pack_plugin(root, self.PLUGIN, tmp / "out")
            self.assertEqual(facts["network"], ["frankfurter", "rss-fed"])

    def test_pack_without_network_has_no_network_fact(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            root = make_repo(tmp, self.PLUGIN)
            facts = store.pack_plugin(root, self.PLUGIN, tmp / "out")
            self.assertNotIn("network", facts)

    def _released_root(self, tmp: Path, network):
        root = make_repo(tmp, self.PLUGIN)
        sp = root / "plugins" / self.PLUGIN / "store.json"
        st = json.loads(sp.read_text(encoding="utf-8"))
        entry = {
            "version": "1.0.0", "released": "2026-10-20", "melange": ">=0.18.0", "kind": "client-only",
            "permissions": {"unsafe": False, "filesystem": "none"}, "dependencies": [], "conflicts": [],
            "url": "https://github.com/JaminB/melange-plugins/releases/download/sample-plugin-v1.0.0/sample-plugin-1.0.0.zip",
            "sha256": "a" * 64, "size": 100, "unpackedSize": 200, "files": 2, "changelog": "First release.",
        }
        if network is not None:
            entry["network"] = network
        st["versions"] = [entry]
        sp.write_text(json.dumps(st), encoding="utf-8")
        return root

    def test_index_copies_versions_network(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self._released_root(Path(tmp), ["frankfurter", "rss-fed"])
            index = store.build_index(root)
            self.assertEqual(index["plugins"][0]["versions"][0]["network"], ["frankfurter", "rss-fed"])
            self.assertEqual(store.Validator(root).validate_plugin(self.PLUGIN), [])

    def test_index_without_network_has_no_network_key(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self._released_root(Path(tmp), None)
            self.assertNotIn("network", store.build_index(root)["plugins"][0]["versions"][0])

    def test_versions_network_must_be_known_ids(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self._released_root(Path(tmp), ["frankfurter", "radio-browser"])
            errs = store.Validator(root).validate_plugin(self.PLUGIN)
            self.assertFails(errs, "network source 'radio-browser'")

    def test_store_schema_accepts_versions_network(self):
        schema = json.loads((REPO_ROOT / "schema" / "store-1.schema.json").read_text(encoding="utf-8"))
        props = schema["properties"]["versions"]["items"]["properties"]
        self.assertEqual(props["network"]["type"], "array")
        self.assertFalse(schema["properties"]["versions"]["items"]["additionalProperties"])

    # ---- modes and matchSettings

    GOOD_SETTING = {"key": "teamClockMs", "type": "int", "default": 180000, "min": 30000, "max": 600000,
                    "step": 15000, "unit": "ms", "label": "Sand clock per team", "group": "Sand"}

    def good_modes(self):
        return [{
            "id": "sandworms", "title": "Sandworms", "scheme": "FETXT.Scheme.Sandworms",
            "blurb": "Each team has 3:00 of sand.", "card": "landsraad/sandworms-card.png",
            "featured": [{"field": "RoundTime", "label": "Water rises at"}, {"field": "TurnTime"}],
            "lock": {"SuddenDeath": 1}, "requires": [],
            "settings": [dict(self.GOOD_SETTING),
                         {"key": "technique", "type": "enum", "options": ["player", "random", "rend"],
                          "default": "player", "label": "Technique", "when": {"hungry": True}}],
            "presets": [{"id": "quick", "label": "Quick sands", "values": {"teamClockMs": 90000}}],
        }]

    def apply_modes(self, spice, modes=None, match=None):
        spice["modes"] = modes if modes is not None else self.good_modes()
        spice["matchSettings"] = match if match is not None else [
            {"key": "hungry", "type": "bool", "default": True, "label": "Hungry sands"},
            {"key": "slowWalk", "type": "int", "default": 350, "min": 100, "max": 1000, "unit": "permille",
             "label": "Slow walk"},
        ]

    def test_good_modes_block_passes(self):
        errs = self.errors_for(self.apply_modes, files={"landsraad/sandworms-card.png": png_bytes(256, 128)})
        self.assertEqual(errs, [])

    def test_card_at_the_size_limit_passes(self):
        errs = self.errors_for(self.apply_modes, files={"landsraad/sandworms-card.png": png_bytes(512, 256)})
        self.assertEqual(errs, [])

    def test_card_too_big_fails(self):
        errs = self.errors_for(self.apply_modes, files={"landsraad/sandworms-card.png": png_bytes(513, 256)})
        self.assertFails(errs, "at most 512x256")

    def test_card_missing_fails(self):
        self.assertFails(self.errors_for(self.apply_modes), "does not exist")

    def test_card_not_a_png_fails(self):
        errs = self.errors_for(self.apply_modes, files={"landsraad/sandworms-card.png": b"not a png at all, really"})
        self.assertFails(errs, "is not a PNG file")

    def test_card_path_rules(self):
        for bad in ("../x.png", "a\\b.png", "/abs.png", "card.jpg", "C:/x.png"):
            def m(s, bad=bad):
                modes = self.good_modes()
                modes[0]["card"] = bad
                self.apply_modes(s, modes)
            self.assertFails(self.errors_for(m), "relative path to a .png")

    def _bad_mode_cases(self):
        def setting(**kw):
            d = dict(self.GOOD_SETTING)
            d.update(kw)
            return d
        return [
            (lambda m: m[0]["settings"].__setitem__(0, setting(type="float")), "must be int, bool or enum"),
            (lambda m: m[0]["settings"].__setitem__(0, setting(default=2 ** 24 + 1, max=2 ** 24 + 5)), "within +-2^24"),
            (lambda m: m[0]["settings"].__setitem__(0, setting(max=2 ** 24 + 1)), "within +-2^24"),
            (lambda m: m[0]["settings"].__setitem__(0, setting(default=31000)), "on a step from min"),
            (lambda m: m[0]["settings"].__setitem__(0, setting(min=700000)), "must not be above max"),
            (lambda m: m[0]["settings"].__setitem__(0, setting(unit="seconds")), "ms, permille or count"),
            (lambda m: m[0]["settings"].__setitem__(0, setting(key="1bad")), "must be 1-48 letters"),
            (lambda m: m[0]["settings"].__setitem__(0, setting(label="")), "label"),
            (lambda m: m[0]["settings"].__setitem__(0, setting(extra=1)), "unknown key"),
            (lambda m: m[0]["settings"].append(dict(self.GOOD_SETTING)), "duplicate key 'teamClockMs'"),
            (lambda m: m[0]["settings"][1].__setitem__("default", "nope"), "must be one of the options"),
            (lambda m: m[0]["settings"][1].__setitem__("options", ["only"]), "2-32 strings"),
            (lambda m: m[0]["settings"][1].__setitem__("options", ["a", "a"]), "listed twice"),
            (lambda m: m[0]["settings"][1].__setitem__("labels", ["A"]), "as long as options"),
            (lambda m: m[0]["settings"][1].__setitem__("when", {"nokey": True}), "not a match setting of this mod"),
            (lambda m: m[0]["settings"][1].__setitem__("when", {"hungry": 3}), "must be true or false"),
            (lambda m: m[0]["settings"][1].__setitem__("when", {"teamClockMs": 31000}), "on a step"),
            (lambda m: m[0]["presets"][0]["values"].__setitem__("teamClockMs", 1000), "not a value the setting takes"),
            (lambda m: m[0]["presets"][0]["values"].__setitem__("technique", "nope"), "not a value the setting takes"),
            (lambda m: m[0].__setitem__("id", "Bad Id"), "modes[0].id"),
            (lambda m: m.append(dict(m[0])), "duplicate mode id"),
            (lambda m: m[0].__setitem__("title", ""), "title"),
            (lambda m: m[0].__setitem__("extra", 1), "unknown key"),
            (lambda m: m[0].__setitem__("lock", {"SuddenDeath": 1.5}), "lock.SuddenDeath"),
            (lambda m: m[0].__setitem__("featured", [{"field": "A", "other": 1}]), "featured"),
            (lambda m: m[0].__setitem__("presets", [{"id": "x", "label": "X"}]), "presets[0]"),
            (lambda m: m[0].__setitem__("requires", ["Bad Id"]), "requires"),
            (lambda m: m.__setitem__(slice(None), []), "1-8 modes"),
        ]

    def test_bad_modes_blocks_fail(self):
        for mutate, want in self._bad_mode_cases():
            def m(s, mutate=mutate):
                modes = self.good_modes()
                mutate(modes)
                self.apply_modes(s, modes)
            self.assertFails(self.errors_for(m, files={"landsraad/sandworms-card.png": png_bytes(8, 8)}), want)

    def test_match_setting_key_clash_between_modes_and_match_settings_fails(self):
        def m(s):
            self.apply_modes(s, match=[{"key": "teamClockMs", "type": "bool", "default": True, "label": "Dup"},
                                       {"key": "hungry", "type": "bool", "default": True, "label": "H"}])
        errs = self.errors_for(m, files={"landsraad/sandworms-card.png": png_bytes(8, 8)})
        self.assertFails(errs, "duplicate key 'teamClockMs'")

    def test_match_settings_alone_pass(self):
        def m(s):
            s["matchSettings"] = [{"key": "executions", "type": "enum", "options": ["perTeam", "perMatch", "off"],
                                   "default": "perMatch", "label": "Executions"}]
        self.assertEqual(self.errors_for(m), [])

    def test_too_many_settings_fail(self):
        def m(s):
            s["matchSettings"] = [{"key": f"k{i}", "type": "bool", "default": False, "label": "L"} for i in range(33)]
        self.assertFails(self.errors_for(m), "at most 32 settings")

    # ---- rules permissions

    def test_rules_permissions_accepted(self):
        def m(s):
            s["permissions"]["rules"] = "edit"
            s["permissions"]["modSettings"] = True
        self.assertEqual(self.errors_for(m), [])

    def test_rules_permissions_bad_values_fail(self):
        def m1(s):
            s["permissions"]["rules"] = "write"

        def m2(s):
            s["permissions"]["modSettings"] = "yes"
        self.assertFails(self.errors_for(m1), "permissions.rules")
        self.assertFails(self.errors_for(m2), "permissions.modSettings")

    # ---- mcp

    GOOD_TOOLS = {
        "format": "melange-mcp-tools-1",
        "tools": [{
            "name": "get_config", "title": "Read the lobby rules",
            "description": "Returns the rules the lobby is using, or the host's draft.",
            "inputSchema": {"type": "object", "additionalProperties": False,
                            "properties": {"which": {"enum": ["applied", "draft"]},
                                           "n": {"type": "integer", "minimum": 0, "maximum": 9}}},
            "mutating": False, "phases": ["menu", "lobby", "match"],
        }],
    }

    def mcp_errors(self, instructions=None, mutate=None, raw=None):
        doc = json.loads(json.dumps(self.GOOD_TOOLS))
        if mutate:
            mutate(doc)
        files = {"mcp/tools.json": raw if raw is not None else json.dumps(doc)}
        if instructions is not None:
            files["mcp/instructions.md"] = instructions

        def m(s):
            s["mcp"] = {"tools": "mcp/tools.json"}
            if instructions is not None:
                s["mcp"]["instructions"] = "mcp/instructions.md"
        return self.errors_for(m, files=files)

    def test_good_mcp_manifest_passes(self):
        self.assertEqual(self.mcp_errors(instructions="# Hello\nUse get_config first.\n"), [])

    def test_bad_mcp_manifests_fail(self):
        cases = [
            (lambda d: d.__setitem__("format", "melange-mcp-tools-2"), "format must be"),
            (lambda d: d["tools"][0].__setitem__("name", "Get-Config"), "name: must match"),
            (lambda d: d["tools"][0].__setitem__("name", "a" * 42), "name: must match"),
            (lambda d: d["tools"].append(dict(d["tools"][0])), "used twice"),
            (lambda d: d["tools"][0].pop("description"), "description: required"),
            (lambda d: d["tools"][0].__setitem__("description", "x" * 2049), "longer than 2048"),
            (lambda d: d["tools"][0].pop("inputSchema"), "inputSchema: required"),
            (lambda d: d["tools"][0]["inputSchema"]["properties"]["which"].__setitem__("pattern", "^a$"),
             "keyword 'pattern' is not supported"),
            (lambda d: d["tools"][0]["inputSchema"].__setitem__("anyOf", []), "keyword 'anyOf'"),
            (lambda d: d["tools"][0].__setitem__("extra", 1), "unknown key 'extra'"),
            (lambda d: d["tools"][0].__setitem__("phases", ["lobby", "sky"]), "phases"),
            (lambda d: d["tools"][0].__setitem__("destructive", True), "needs mutating"),
            (lambda d: d["tools"][0].__setitem__("title", "t" * 81), "title"),
            (lambda d: d.__setitem__("tools", [dict(d["tools"][0], name=f"t{i}") for i in range(65)]), "at most 64"),
            (lambda d: d.__setitem__("extra", 1), "unknown key 'extra'"),
        ]
        for mutate, want in cases:
            self.assertFails(self.mcp_errors(mutate=mutate), want)

    def test_mcp_invalid_json_fails(self):
        self.assertFails(self.mcp_errors(raw="{ nope"), "invalid JSON")

    def test_mcp_missing_tools_file_fails(self):
        errs = self.errors_for(lambda s: s.__setitem__("mcp", {"tools": "mcp/tools.json"}))
        self.assertFails(errs, "does not exist")

    def test_mcp_instructions_missing_or_too_long_fails(self):
        self.assertFails(self.errors_for(
            lambda s: s.__setitem__("mcp", {"tools": "mcp/tools.json", "instructions": "mcp/i.md"}),
            files={"mcp/tools.json": json.dumps(self.GOOD_TOOLS)}), "instructions")
        self.assertFails(self.mcp_errors(instructions="x" * 4097), "longer than 4096")

    def test_mcp_paths_stay_inside_the_mod(self):
        self.assertFails(self.errors_for(lambda s: s.__setitem__("mcp", {"tools": "../tools.json"})),
                         "mcp.tools must be a relative path")

    def test_mcp_instructions_must_be_markdown(self):
        errs = self.errors_for(
            lambda s: s.__setitem__("mcp", {"tools": "mcp/tools.json", "instructions": "mcp/instructions.txt"}),
            files={"mcp/tools.json": json.dumps(self.GOOD_TOOLS), "mcp/instructions.txt": "hi"})
        self.assertFails(errs, "to a .md file")

    def test_mcp_path_longer_than_96_fails(self):
        long_rel = "mcp/" + "t" * 88 + ".json"
        errs = self.errors_for(lambda s: s.__setitem__("mcp", {"tools": long_rel}),
                               files={long_rel: json.dumps(self.GOOD_TOOLS)})
        self.assertFails(errs, "at most 96 characters")

    def test_mcp_schema_bound_types(self):
        def bad_min(d):
            d["tools"][0]["inputSchema"]["properties"]["n"]["minimum"] = "0"

        def bad_len(d):
            d["tools"][0]["inputSchema"]["properties"]["which"]["maxLength"] = -1
        self.assertFails(self.mcp_errors(mutate=bad_min), "minimum: must be a number")
        self.assertFails(self.mcp_errors(mutate=bad_len), "maxLength: must be a whole number")

    def test_sample_018_fixture_passes(self):
        """tests/fixtures/sample-018 declares every 0.18 key (network, modes with a card, matchSettings, mcp,
        permissions.rules and modSettings) and validates clean."""
        with tempfile.TemporaryDirectory() as tmp:
            root = make_repo(Path(tmp), "sample-018")
            self.assertEqual(store.Validator(root).validate_plugin("sample-018"), [])
            facts = store.pack_plugin(root, "sample-018", Path(tmp) / "out")
            self.assertEqual(facts["network"], ["treasury-rates", "frankfurter"])

    def test_core_sandtide_rules_fixture_passes_when_available(self):
        """Melange's own modes fixture (rules worktree, ld-03) passes the Store's modes check, card aside."""
        core = REPO_ROOT.parent / "melange-wt-018-rules" / "tests" / "fixtures" / "rules" / "mods" / "sandtide" / "spice.json"
        if not core.exists():
            self.skipTest("rules worktree not checked out next to this repo")
        spice = json.loads(core.read_text(encoding="utf-8"))
        self.assertEqual(store.spice018.check_modes(spice, None), [])

    def test_existing_plugins_are_untouched_by_the_new_checks(self):
        """A plugin that declares no 0.18 key gets no new error from any of the new checks."""
        v = store.Validator(REPO_ROOT)
        for plugin_id in store.all_ids(REPO_ROOT):
            spice = json.loads((REPO_ROOT / "plugins" / plugin_id / "mod" / "spice.json").read_text(encoding="utf-8"))
            if not any(k in spice for k in ("network", "modes", "matchSettings", "mcp")):
                self.assertEqual(store.spice018.check_network(spice, v.network_policy), [], plugin_id)
                self.assertEqual(store.spice018.check_modes(spice, None), [], plugin_id)
                self.assertEqual(store.spice018.check_mcp(spice, None, plugin_id), [], plugin_id)


if __name__ == "__main__":
    unittest.main()
