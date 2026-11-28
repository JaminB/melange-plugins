"""Store checks for the Melange 0.18 spice.json keys: network, modes, matchSettings, mcp, permissions.rules and
permissions.modSettings. Python 3.10+, standard library only.

Each check function returns a list of error strings and never raises on bad input. The rules mirror the Melange
parsers (spice.cpp) so a manifest the Store accepts also loads; the Store is stricter only where it says so.
"""
from __future__ import annotations

import json
import re
import struct
from pathlib import Path

INT24 = 1 << 24

NET_ID_RE = re.compile(r"^[a-z0-9][a-z0-9-]{1,31}$")
NET_MAX_SOURCES = 32

SETTING_KEY_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{0,47}$")
MODE_ID_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,31}$")
FIELD_NAME_RE = re.compile(r"^[A-Za-z][A-Za-z0-9._]{0,63}$")
MOD_ID_RE = re.compile(r"^[a-z0-9](?:[a-z0-9_-]{0,62}[a-z0-9])?$")

MAX_MODES = 8
MAX_MODE_SETTINGS = 32
MAX_MATCH_SETTINGS = 32
MAX_PRESETS = 16
MAX_OPTIONS = 32
CARD_MAX_W, CARD_MAX_H = 512, 256

MCP_TOOLS_FORMAT = "melange-mcp-tools-1"
MCP_NAME_RE = re.compile(r"^[a-z][a-z0-9_]{0,40}$")
MCP_MAX_TOOLS = 64
MCP_MAX_SCHEMA_BYTES = 32 * 1024
MCP_MAX_DESCRIPTION_BYTES = 2 * 1024
MCP_MAX_TITLE_BYTES = 80
MCP_MAX_INSTRUCTIONS_BYTES = 4 * 1024
MCP_MAX_FILE_BYTES = 1024 * 1024
MCP_PHASES = {"menu", "lobby", "match"}
MCP_TOOL_KEYS = {"name", "title", "description", "inputSchema", "mutating", "destructive", "idempotent", "phases"}
MCP_SCHEMA_KEYWORDS = {
    "type", "properties", "required", "enum", "const", "minimum", "maximum", "minLength", "maxLength",
    "minItems", "maxItems", "items", "additionalProperties", "oneOf",
    "description", "title", "default", "examples", "$comment", "$schema",
}
MCP_SCHEMA_TYPES = {"object", "array", "string", "number", "integer", "boolean", "null"}


def _is_int(v) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def _printable(s, lo: int, hi: int) -> bool:
    return isinstance(s, str) and lo <= len(s) <= hi and not any(ord(c) < 0x20 or ord(c) == 0x7F for c in s)


def semver_tuple(text: str) -> tuple[int, int, int] | None:
    m = re.match(r"^\s*(\d+)\.(\d+)\.(\d+)", text or "")
    return (int(m.group(1)), int(m.group(2)), int(m.group(3))) if m else None


def range_lower_bound(range_text) -> tuple[int, int, int] | None:
    """The version of a '>=X.Y.Z' range, or None for anything else."""
    if not isinstance(range_text, str):
        return None
    m = re.match(r"^>=\s*(\d+\.\d+\.\d+)$", range_text.strip())
    return semver_tuple(m.group(1)) if m else None


def safe_rel_path(p) -> bool:
    """A relative path that stays inside the mod folder (forward slashes, no '..', no drive or leading slash)."""
    if not isinstance(p, str) or not p or len(p) > 180:
        return False
    if "\\" in p or p.startswith("/") or ":" in p or "\x00" in p:
        return False
    return all(seg not in ("", ".", "..") for seg in p.split("/"))


def png_size(path: Path) -> tuple[int, int] | None:
    """Width and height from a PNG's IHDR, or None when the file is not a PNG."""
    try:
        with open(path, "rb") as f:
            head = f.read(24)
    except OSError:
        return None
    if len(head) < 24 or head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        return None
    w, h = struct.unpack(">II", head[16:24])
    return w, h


# --------------------------------------------------------------------------
# network


def load_network_policy(root: Path) -> dict:
    """policy/network-sources.json: {sources: {id: {host, since, risk, tos, approved, note}}}."""
    path = root / "policy" / "network-sources.json"
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    sources = data.get("sources") if isinstance(data, dict) else None
    return sources if isinstance(sources, dict) else {}


def check_network_policy(policy: dict) -> list[str]:
    """The policy file itself: every entry has the mirrored fields and no internal source slipped in."""
    errors = []
    for sid, e in policy.items():
        where = f"policy/network-sources.json: {sid!r}"
        if not NET_ID_RE.match(sid):
            errors.append(f"{where} is not a valid source id")
        if not isinstance(e, dict):
            errors.append(f"{where} must be an object")
            continue
        if set(e) != {"host", "since", "risk", "tos", "approved", "note"}:
            errors.append(f"{where} must have exactly host, since, risk, tos, approved, note")
            continue
        if not isinstance(e["host"], str) or not e["host"]:
            errors.append(f"{where}.host must be a host name")
        if semver_tuple(e["since"]) is None:
            errors.append(f"{where}.since must be a version like 0.18.0")
        if e["risk"] not in ("low", "medium", "high"):
            errors.append(f"{where}.risk must be low, medium or high")
        if not isinstance(e["tos"], str) or not e["tos"].startswith("https://"):
            errors.append(f"{where}.tos must be an https:// link")
        if not isinstance(e["approved"], str) or not isinstance(e["note"], str):
            errors.append(f"{where}.approved and .note must be strings")
    return errors


def check_network(spice: dict, policy: dict) -> list[str]:
    net = spice.get("network")
    if net is None:
        return []
    errors = []
    if not isinstance(net, dict) or set(net.keys()) != {"sources"}:
        return ["mod/spice.json network must be an object with exactly one key 'sources'"]
    sources = net["sources"]
    if not isinstance(sources, list) or not (1 <= len(sources) <= NET_MAX_SOURCES):
        return [f"mod/spice.json network.sources must be a list of 1-{NET_MAX_SOURCES} source ids"]
    seen: set[str] = set()
    sinces: list[tuple[int, int, int]] = []
    for sid in sources:
        if not isinstance(sid, str) or not NET_ID_RE.match(sid):
            errors.append(f"mod/spice.json network.sources entry {sid!r} is not a source id")
            continue
        if sid in seen:
            errors.append(f"mod/spice.json network.sources lists {sid!r} twice")
            continue
        seen.add(sid)
        entry = policy.get(sid)
        if entry is None:
            errors.append(
                f"mod/spice.json network.sources: {sid!r} is not in policy/network-sources.json "
                "(unknown, or an internal source that mods cannot declare)"
            )
            continue
        since = semver_tuple(entry.get("since", "")) if isinstance(entry, dict) else None
        if since:
            sinces.append(since)
    if spice.get("kind") != "client-only":
        errors.append("mod/spice.json network needs kind 'client-only' (a content mod cannot use network sources)")
    if sinces:
        need = max(sinces)
        got = range_lower_bound((spice.get("melange") or {}).get("range"))
        if got is not None and got < need:
            errors.append(
                f"mod/spice.json melange.range must be at least '>={'.'.join(map(str, need))}' "
                "(the newest declared source needs it)"
            )
    return errors


def check_version_network(version_entry: dict, policy: dict, label: str) -> list[str]:
    """versions[].network, written by release.yml from spice.json: a list of unique known source ids."""
    if "network" not in version_entry:
        return []
    net = version_entry["network"]
    if not isinstance(net, list) or not (1 <= len(net) <= NET_MAX_SOURCES) or len(set(map(str, net))) != len(net):
        return [f"{label}: network must be a list of 1-{NET_MAX_SOURCES} unique source ids"]
    errors = []
    for sid in net:
        if not isinstance(sid, str) or sid not in policy:
            errors.append(f"{label}: network source {sid!r} is not in policy/network-sources.json")
    return errors


# --------------------------------------------------------------------------
# modes and matchSettings


def _lit(v) -> bool:
    if isinstance(v, bool):
        return True
    if _is_int(v):
        return -INT24 <= v <= INT24
    return isinstance(v, str) and _printable(v, 0, 64)


def _lit_map(obj, path: str, errors: list[str]) -> bool:
    if not isinstance(obj, dict):
        errors.append(f"mod/spice.json {path} must be an object")
        return False
    ok = True
    for k, v in obj.items():
        if not FIELD_NAME_RE.match(k):
            errors.append(f"mod/spice.json {path}: {k!r} is not a field or setting name")
            ok = False
        elif not _lit(v):
            errors.append(f"mod/spice.json {path}.{k} must be an integer within +-2^24, a boolean or a short string")
            ok = False
    return ok


SETTING_KEYS = {"key", "type", "default", "min", "max", "step", "unit", "options", "labels", "label", "help", "group", "when"}


def _check_setting(item, path: str) -> tuple[list[str], dict | None]:
    errs: list[str] = []

    def fail(sub: str, text: str):
        errs.append(f"mod/spice.json {path}{'.' + sub if sub else ''}: {text}")
        return errs, None

    if not isinstance(item, dict):
        return fail("", "each setting must be an object")
    for k in item:
        if k not in SETTING_KEYS:
            return fail(k, "unknown key")
    key = item.get("key")
    if not isinstance(key, str) or not SETTING_KEY_RE.match(key):
        return fail("key", "must be 1-48 letters, digits or '_', starting with a letter")
    typ = item.get("type")
    if typ not in ("int", "bool", "enum"):
        return fail("type", "must be int, bool or enum (a match setting has no float: use int with a unit)")
    if not _printable(item.get("label"), 1, 60):
        return fail("label", "must be 1-60 characters")
    if "help" in item and not _printable(item["help"], 0, 280):
        return fail("help", "must be at most 280 characters")
    if "group" in item and not _printable(item["group"], 1, 32):
        return fail("group", "must be 1-32 characters")
    if "unit" in item:
        if item["unit"] not in ("ms", "permille", "count"):
            return fail("unit", "must be ms, permille or count")
        if typ != "int":
            return fail("unit", "is only for an int setting")
    if typ != "int":
        for k in ("min", "max", "step"):
            if k in item:
                return fail(k, "is only for an int setting")
    if typ != "enum" and ("options" in item or "labels" in item):
        return fail("options", "is only for an enum setting")
    if "default" not in item:
        return fail("default", "is required")
    d = item["default"]
    if typ == "int":
        for k in ("min", "max", "default"):
            v = item.get(k)
            if k not in item:
                return fail(k, "is required for an int setting")
            if not _is_int(v):
                return fail(k, "must be an integer")
            if not -INT24 <= v <= INT24:
                return fail(k, "must be within +-2^24 (16777216)")
        step = item.get("step", 1)
        if "step" in item and (not _is_int(step) or not 1 <= step <= INT24):
            return fail("step", "must be an integer from 1 to 2^24")
        if item["min"] > item["max"]:
            return fail("min", "must not be above max")
        if d < item["min"] or d > item["max"] or (d - item["min"]) % step != 0:
            return fail("default", "must be within min..max and on a step from min")
    elif typ == "bool":
        if not isinstance(d, bool):
            return fail("default", "must be true or false")
    else:
        opts = item.get("options")
        if not isinstance(opts, list) or not (2 <= len(opts) <= MAX_OPTIONS):
            return fail("options", "must be an array of 2-32 strings")
        for o in opts:
            if not isinstance(o, str) or not SETTING_KEY_RE.match(o):
                return fail("options", "each option must be 1-48 letters, digits or '_', starting with a letter")
        if len(set(opts)) != len(opts):
            return fail("options", "an option is listed twice")
        if "labels" in item:
            ls = item["labels"]
            if not isinstance(ls, list) or len(ls) != len(opts):
                return fail("labels", "must be an array as long as options")
            if not all(_printable(x, 1, 40) for x in ls):
                return fail("labels", "each label must be 1-40 characters")
        if not isinstance(d, str) or d not in opts:
            return fail("default", "must be one of the options")
    if "when" in item:
        sub: list[str] = []
        if not _lit_map(item["when"], f"{path}.when", sub):
            return sub, None
    return errs, item


def _check_setting_list(arr, path: str, maximum: int, keys: set[str], collected: list[dict]) -> list[str]:
    if not isinstance(arr, list) or len(arr) > maximum:
        return [f"mod/spice.json {path} must be an array of at most {maximum} settings"]
    errors: list[str] = []
    for i, item in enumerate(arr):
        p = f"{path}[{i}]"
        errs, ok = _check_setting(item, p)
        errors += errs
        if ok is None:
            continue
        if ok["key"] in keys:
            errors.append(
                f"mod/spice.json {p}.key: duplicate key {ok['key']!r} "
                "(a match setting key is unique across the mod's modes and matchSettings)"
            )
            continue
        keys.add(ok["key"])
        collected.append(ok)
    return errors


def _check_presets(presets, p: str) -> list[str]:
    if not isinstance(presets, list) or len(presets) > MAX_PRESETS:
        return [f"mod/spice.json {p}.presets: must be an array of at most {MAX_PRESETS} presets"]
    errors: list[str] = []
    ids: set[str] = set()
    for j, e in enumerate(presets):
        pp = f"{p}.presets[{j}]"
        if not isinstance(e, dict) or set(e) != {"id", "label", "values"}:
            errors.append(f'mod/spice.json {pp}: must be {{"id", "label", "values"}}')
            continue
        pid = e["id"]
        if not isinstance(pid, str) or not MODE_ID_RE.match(pid) or pid in ids:
            errors.append(f"mod/spice.json {pp}.id: must be a unique id of 1-32 of a-z, 0-9, '_' or '-'")
            continue
        ids.add(pid)
        if not _printable(e["label"], 1, 40):
            errors.append(f"mod/spice.json {pp}.label: must be 1-40 characters")
        _lit_map(e["values"], f"{pp}.values", errors)
    return errors


def check_modes(spice: dict, plugin_dir: Path | None) -> list[str]:
    """modes and matchSettings (MASTER 2.1). plugin_dir is plugins/<id> (cards live under mod/)."""
    if "modes" not in spice and "matchSettings" not in spice:
        return []
    errors: list[str] = []
    keys: set[str] = set()
    all_settings: list[dict] = []

    modes = spice.get("modes")
    if "modes" in spice:
        if not isinstance(modes, list) or not (1 <= len(modes) <= MAX_MODES):
            errors.append(f"mod/spice.json modes must be an array of 1-{MAX_MODES} modes")
            modes = []
        ids: set[str] = set()
        for i, m in enumerate(modes):
            p = f"modes[{i}]"
            if not isinstance(m, dict):
                errors.append(f"mod/spice.json {p}: each mode must be an object")
                continue
            for k in m:
                if k not in ("id", "title", "scheme", "blurb", "card", "featured", "lock", "requires", "settings", "presets"):
                    errors.append(f"mod/spice.json {p}.{k}: unknown key")
            mid = m.get("id")
            if not isinstance(mid, str) or not MODE_ID_RE.match(mid):
                errors.append(f"mod/spice.json {p}.id: must be 1-32 of a-z, 0-9, '_' or '-', starting with a letter or digit")
            elif mid in ids:
                errors.append(f"mod/spice.json {p}.id: duplicate mode id {mid!r}")
            else:
                ids.add(mid)
            if not _printable(m.get("title"), 1, 40):
                errors.append(f"mod/spice.json {p}.title: must be 1-40 characters")
            sch = m.get("scheme")
            if not isinstance(sch, str) or not FIELD_NAME_RE.match(sch):
                errors.append(f"mod/spice.json {p}.scheme: must be a game style key")
            if "blurb" in m and not _printable(m["blurb"], 0, 200):
                errors.append(f"mod/spice.json {p}.blurb: must be at most 200 characters")
            if "card" in m:
                errors += _check_card(m["card"], f"{p}.card", plugin_dir)
            if "featured" in m:
                f = m["featured"]
                if not isinstance(f, list) or len(f) > 8:
                    errors.append(f"mod/spice.json {p}.featured: must be an array of at most 8 entries")
                else:
                    for e in f:
                        ok = (
                            isinstance(e, dict) and set(e) <= {"field", "label"} and "field" in e
                            and isinstance(e["field"], str) and FIELD_NAME_RE.match(e["field"])
                            and ("label" not in e or _printable(e["label"], 1, 60))
                        )
                        if not ok:
                            errors.append(
                                f'mod/spice.json {p}.featured: each entry must be {{"field": <scheme field>, "label"?: <1-60 characters>}}'
                            )
            if "lock" in m:
                _lit_map(m["lock"], f"{p}.lock", errors)
            if "requires" in m:
                r = m["requires"]
                if not isinstance(r, list) or len(r) > 8:
                    errors.append(f"mod/spice.json {p}.requires: must be an array of at most 8 mod ids")
                else:
                    for e in r:
                        if not isinstance(e, str) or not MOD_ID_RE.match(e):
                            errors.append(f"mod/spice.json {p}.requires: each entry must be a mod id")
            if "settings" in m:
                errors += _check_setting_list(m["settings"], f"{p}.settings", MAX_MODE_SETTINGS, keys, all_settings)
            if "presets" in m:
                errors += _check_presets(m["presets"], p)

    if "matchSettings" in spice:
        errors += _check_setting_list(spice["matchSettings"], "matchSettings", MAX_MATCH_SETTINGS, keys, all_settings)

    # A preset's value for one of its mode's own settings is one that setting takes (its other keys are scheme
    # fields, which Melange checks against its field catalog).
    for i, m in enumerate(modes if isinstance(modes, list) else []):
        if not isinstance(m, dict) or not isinstance(m.get("presets"), list) or not isinstance(m.get("settings"), list):
            continue
        own = {s.get("key"): s for s in m["settings"] if isinstance(s, dict) and any(s is t for t in all_settings)}
        for e in m["presets"]:
            if not isinstance(e, dict) or not isinstance(e.get("values"), dict):
                continue
            for k, v in e["values"].items():
                if k in own and not _fits(own[k], v):
                    errors.append(f"mod/spice.json modes[{i}].presets.{e.get('id')}.values.{k}: not a value the setting takes")

    # A "when" names another match setting of this mod with a value that setting can take.
    by_key = {s["key"]: s for s in all_settings}
    for s in all_settings:
        for wk, wv in (s.get("when") or {}).items():
            tgt = by_key.get(wk)
            if tgt is None:
                errors.append(f"mod/spice.json setting {s['key']!r}: when names {wk!r}, which is not a match setting of this mod")
            elif tgt["key"] == s["key"]:
                errors.append(f"mod/spice.json setting {s['key']!r}: when cannot name itself")
            elif tgt["type"] == "bool" and not isinstance(wv, bool):
                errors.append(f"mod/spice.json setting {s['key']!r}: when.{wk} must be true or false")
            elif tgt["type"] == "int" and not _fits(tgt, wv):
                errors.append(f"mod/spice.json setting {s['key']!r}: when.{wk} must be an integer within {wk}'s min..max, on a step")
            elif tgt["type"] == "enum" and wv not in tgt["options"]:
                errors.append(f"mod/spice.json setting {s['key']!r}: when.{wk} must be one of {wk}'s options")
    return errors


def _fits(s: dict, v) -> bool:
    """A value a checked setting takes (core CheckRulesRefs): on a step within min..max, a bool, or an option."""
    if s["type"] == "int":
        return _is_int(v) and s["min"] <= v <= s["max"] and (v - s["min"]) % s.get("step", 1) == 0
    if s["type"] == "bool":
        return isinstance(v, bool)
    return isinstance(v, str) and v in s["options"]


def _check_card(card, where: str, plugin_dir: Path | None) -> list[str]:
    if not safe_rel_path(card) or not card.lower().endswith(".png"):
        return [f"mod/spice.json {where}: must be a relative path to a .png file inside the mod folder"]
    if plugin_dir is None:
        return []
    path = plugin_dir / "mod" / card
    if not path.is_file():
        return [f"mod/spice.json {where}: file {card!r} does not exist"]
    size = png_size(path)
    if size is None:
        return [f"mod/spice.json {where}: {card!r} is not a PNG file"]
    if size[0] > CARD_MAX_W or size[1] > CARD_MAX_H or size[0] < 1 or size[1] < 1:
        return [f"mod/spice.json {where}: {card!r} is {size[0]}x{size[1]}, at most {CARD_MAX_W}x{CARD_MAX_H} is allowed"]
    return []


# --------------------------------------------------------------------------
# permissions.rules / permissions.modSettings


def check_rules_permissions(spice: dict) -> list[str]:
    perms = spice.get("permissions")
    if not isinstance(perms, dict):
        return []
    errors = []
    if "rules" in perms and perms["rules"] not in ("none", "edit"):
        errors.append("mod/spice.json permissions.rules must be 'none' or 'edit'")
    if "modSettings" in perms and not isinstance(perms["modSettings"], bool):
        errors.append("mod/spice.json permissions.modSettings must be a boolean")
    return errors


# --------------------------------------------------------------------------
# mcp


def _check_schema(schema, path: str, errors: list[str], depth: int = 0) -> None:
    if depth > 16:
        errors.append(f"inputSchema{path}: nested more than 16 levels")
        return
    if not isinstance(schema, dict):
        errors.append(f"inputSchema{path}: a schema must be an object")
        return
    for k, v in schema.items():
        if k not in MCP_SCHEMA_KEYWORDS:
            errors.append(f"inputSchema{path}: keyword {k!r} is not supported")
            continue
        if k == "type":
            names = v if isinstance(v, list) else [v]
            if not names or not all(isinstance(n, str) and n in MCP_SCHEMA_TYPES for n in names):
                errors.append(f"inputSchema{path}.type: must be a type name or a list of type names")
        elif k == "properties":
            if not isinstance(v, dict):
                errors.append(f"inputSchema{path}.properties: must be an object")
            else:
                for pk, pv in v.items():
                    _check_schema(pv, f"{path}.properties.{pk}", errors, depth + 1)
        elif k == "items":
            _check_schema(v, f"{path}.items", errors, depth + 1)
        elif k == "additionalProperties":
            if isinstance(v, dict):
                _check_schema(v, f"{path}.additionalProperties", errors, depth + 1)
            elif not isinstance(v, bool):
                errors.append(f"inputSchema{path}.additionalProperties: must be true, false or a schema")
        elif k == "oneOf":
            if not isinstance(v, list) or not v:
                errors.append(f"inputSchema{path}.oneOf: must be a non-empty array of schemas")
            else:
                for i, sub in enumerate(v):
                    _check_schema(sub, f"{path}.oneOf[{i}]", errors, depth + 1)
        elif k == "required":
            if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
                errors.append(f"inputSchema{path}.required: must be an array of property names")
        elif k == "enum":
            if not isinstance(v, list) or not v:
                errors.append(f"inputSchema{path}.enum: must be a non-empty array")
        elif k in ("minimum", "maximum"):
            if isinstance(v, bool) or not isinstance(v, (int, float)):
                errors.append(f"inputSchema{path}.{k}: must be a number")
        elif k in ("minLength", "maxLength", "minItems", "maxItems"):
            if not _is_int(v) or v < 0:
                errors.append(f"inputSchema{path}.{k}: must be a whole number >= 0")


def _mcp_path(p, ext: str) -> bool:
    return safe_rel_path(p) and len(p) <= 96 and p.lower().endswith(ext)


def check_mcp(spice: dict, plugin_dir: Path | None, plugin_id: str) -> list[str]:
    mcp = spice.get("mcp")
    if mcp is None:
        return []
    if not isinstance(mcp, dict) or not set(mcp) <= {"tools", "instructions"} or "tools" not in mcp:
        return ["mod/spice.json mcp must be an object {tools, instructions?}"]
    errors: list[str] = []

    tools_rel = mcp["tools"]
    if not _mcp_path(tools_rel, ".json"):
        return errors + ["mod/spice.json mcp.tools must be a relative path (at most 96 characters) to a .json file inside the mod folder"]
    instr = mcp.get("instructions")
    if "instructions" in mcp:
        if not _mcp_path(instr, ".md"):
            errors.append("mod/spice.json mcp.instructions must be a relative path (at most 96 characters) to a .md file inside the mod folder")
        elif plugin_dir is not None:
            ip = plugin_dir / "mod" / instr
            if not ip.is_file():
                errors.append(f"mod/spice.json mcp.instructions: file {instr!r} does not exist")
            elif ip.stat().st_size > MCP_MAX_INSTRUCTIONS_BYTES:
                errors.append(f"mod/{instr}: instructions are longer than {MCP_MAX_INSTRUCTIONS_BYTES} bytes")

    if plugin_dir is None:
        return errors
    tp = plugin_dir / "mod" / tools_rel
    if not tp.is_file():
        return errors + [f"mod/spice.json mcp.tools: file {tools_rel!r} does not exist"]
    if tp.stat().st_size > MCP_MAX_FILE_BYTES:
        return errors + [f"mod/{tools_rel}: larger than 1 MiB"]
    try:
        doc = json.loads(tp.read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        return errors + [f"mod/{tools_rel}: invalid JSON ({e})"]

    where = f"mod/{tools_rel}"
    if not isinstance(doc, dict) or doc.get("format") != MCP_TOOLS_FORMAT:
        return errors + [f"{where}: format must be {MCP_TOOLS_FORMAT!r}"]
    for k in doc:
        if k not in ("format", "tools"):
            errors.append(f"{where}: unknown key {k!r}")
    tools = doc.get("tools")
    if not isinstance(tools, list) or len(tools) > MCP_MAX_TOOLS:
        return errors + [f"{where}: tools must be an array of at most {MCP_MAX_TOOLS} tools"]
    prefix = re.sub(r"[-.]", "_", plugin_id) + "_"
    names: set[str] = set()
    for i, t in enumerate(tools):
        p = f"{where} tools[{i}]"
        if not isinstance(t, dict):
            errors.append(f"{p}: must be an object")
            continue
        for k in t:
            if k not in MCP_TOOL_KEYS:
                errors.append(f"{p}: unknown key {k!r}")
        name = t.get("name")
        if not isinstance(name, str) or not MCP_NAME_RE.match(name):
            errors.append(f"{p}.name: must match [a-z][a-z0-9_]{{0,40}}")
        else:
            if name in names:
                errors.append(f"{p}.name: {name!r} is used twice")
            names.add(name)
            if len(prefix + name) > 64:
                errors.append(f"{p}.name: the MCP name {prefix + name!r} is longer than 64 characters")
        if "title" in t and (not isinstance(t["title"], str) or len(t["title"].encode("utf-8")) > MCP_MAX_TITLE_BYTES):
            errors.append(f"{p}.title: must be at most {MCP_MAX_TITLE_BYTES} bytes")
        desc = t.get("description")
        if not isinstance(desc, str) or not desc.strip():
            errors.append(f"{p}.description: required")
        elif len(desc.encode("utf-8")) > MCP_MAX_DESCRIPTION_BYTES:
            errors.append(f"{p}.description: longer than {MCP_MAX_DESCRIPTION_BYTES} bytes")
        schema = t.get("inputSchema")
        if not isinstance(schema, dict) or schema.get("type") != "object":
            errors.append(f'{p}.inputSchema: required, an object schema ("type": "object")')
        else:
            if len(json.dumps(schema).encode("utf-8")) > MCP_MAX_SCHEMA_BYTES:
                errors.append(f"{p}.inputSchema: larger than {MCP_MAX_SCHEMA_BYTES} bytes")
            sub: list[str] = []
            _check_schema(schema, "", sub)
            errors += [f"{p}.{e}" for e in sub]
        for flag in ("mutating", "destructive", "idempotent"):
            if flag in t and not isinstance(t[flag], bool):
                errors.append(f"{p}.{flag}: must be true or false")
        if t.get("destructive") is True and t.get("mutating") is not True:
            errors.append(f"{p}.destructive: needs mutating: true")
        if "phases" in t:
            ph = t["phases"]
            # isinstance first: `x in set` raises TypeError for an unhashable entry ({} or [])
            if (not isinstance(ph, list) or not ph or not all(isinstance(x, str) and x in MCP_PHASES for x in ph)
                    or len(set(ph)) != len(ph)):
                errors.append(f"{p}.phases: must be a non-empty list of unique values from menu, lobby, match")
    return errors
