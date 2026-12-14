#!/usr/bin/env python3
"""
Lua 5.5 syntax, manifest, strict.lua, and persistence static verifier for QuackWorks.
Uses CorsixTH v0.70.3's bundled lua.dll via ctypes for exact Lua 5.5 compilation.
"""

import argparse
import ctypes
import os
import re
import sys
from pathlib import Path

DEFAULT_LUA_DLL = r"D:\SteamLibrary\steamapps\common\Theme Hospital\DOSBOX\lua.dll"
REQUIRED_MANIFEST_FIELDS = {
    "id": "string",
    "name": "string",
    "version": "string",
    "author": "string",
    "description": "string",
    "entry": "string",
    "default_enabled": "boolean",
}

LUA_TYPE_NAMES = {
    -1: "none",
    0: "nil",
    1: "boolean",
    2: "lightuserdata",
    3: "number",
    4: "string",
    5: "table",
    6: "function",
    7: "userdata",
    8: "thread",
}


class Lua55:
    def __init__(self, dll_path: str):
        if not os.path.isfile(dll_path):
            raise FileNotFoundError(f"lua.dll not found at {dll_path}")
        self.dll = ctypes.CDLL(dll_path)
        self.dll.luaL_newstate.restype = ctypes.c_void_p
        self.dll.luaL_openselectedlibs.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
        self.dll.luaL_loadfilex.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        self.dll.luaL_loadfilex.restype = ctypes.c_int
        self.dll.luaL_loadbufferx.argtypes = [
            ctypes.c_void_p,
            ctypes.c_char_p,
            ctypes.c_size_t,
            ctypes.c_char_p,
            ctypes.c_char_p,
        ]
        self.dll.luaL_loadbufferx.restype = ctypes.c_int
        self.dll.lua_pcallk.argtypes = [
            ctypes.c_void_p,
            ctypes.c_int,
            ctypes.c_int,
            ctypes.c_int,
            ctypes.c_ssize_t,
            ctypes.c_void_p,
        ]
        self.dll.lua_pcallk.restype = ctypes.c_int
        self.dll.lua_tolstring.argtypes = [
            ctypes.c_void_p,
            ctypes.c_int,
            ctypes.POINTER(ctypes.c_size_t),
        ]
        self.dll.lua_tolstring.restype = ctypes.c_char_p
        self.dll.lua_type.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.dll.lua_type.restype = ctypes.c_int
        self.dll.lua_getfield.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p]
        self.dll.lua_getfield.restype = ctypes.c_int
        self.dll.lua_settop.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.dll.lua_toboolean.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.dll.lua_toboolean.restype = ctypes.c_int
        self.dll.lua_close.argtypes = [ctypes.c_void_p]

    def _to_str(self, L, idx: int) -> str:
        sz = ctypes.c_size_t()
        raw = self.dll.lua_tolstring(L, idx, ctypes.byref(sz))
        if not raw:
            return ""
        return raw[: sz.value].decode("utf-8", errors="replace")

    def check_syntax(self, path: Path):
        L = self.dll.luaL_newstate()
        try:
            rc = self.dll.luaL_loadfilex(L, str(path).encode("utf-8"), None)
            if rc != 0:
                return False, self._to_str(L, -1)
            return True, None
        finally:
            self.dll.lua_close(L)

    def eval_manifest(self, mod_lua_path: Path):
        """
        Execute mod.lua in a strict Lua 5.5 sandbox and inspect the returned manifest table.
        """
        L = self.dll.luaL_newstate()
        try:
            self.dll.luaL_openselectedlibs(L, -1, 0)
            # Install a strict.lua-equivalent metatable on _G so manifests cannot leak globals.
            strict_boot = b"""
local mt = {
  __newindex = function(_, k)
    error("manifest assigns to undeclared global '" .. tostring(k) .. "'", 2)
  end,
  __index = function(_, k)
    error("manifest reads undeclared global '" .. tostring(k) .. "'", 2)
  end,
}
setmetatable(_G, mt)
"""
            rc = self.dll.luaL_loadbufferx(L, strict_boot, len(strict_boot), b"=strict_boot", None)
            if rc != 0:
                return None, f"internal strict boot error: {self._to_str(L, -1)}"
            rc = self.dll.lua_pcallk(L, 0, 0, 0, 0, None)
            if rc != 0:
                return None, f"internal strict boot pcall error: {self._to_str(L, -1)}"

            rc = self.dll.luaL_loadfilex(L, str(mod_lua_path).encode("utf-8"), None)
            if rc != 0:
                return None, f"syntax error: {self._to_str(L, -1)}"
            rc = self.dll.lua_pcallk(L, 0, 1, 0, 0, None)
            if rc != 0:
                return None, f"runtime error: {self._to_str(L, -1)}"

            t = self.dll.lua_type(L, -1)
            if t != 5:  # LUA_TTABLE
                return None, f"mod.lua must return a table, got {LUA_TYPE_NAMES.get(t, str(t))}"

            result = {}
            for field in REQUIRED_MANIFEST_FIELDS:
                ftype = self.dll.lua_getfield(L, -1, field.encode("utf-8"))
                tname = LUA_TYPE_NAMES.get(ftype, str(ftype))
                val = None
                if ftype == 4:  # string
                    val = self._to_str(L, -1)
                elif ftype == 1:  # boolean
                    val = bool(self.dll.lua_toboolean(L, -1))
                result[field] = (tname, val)
                self.dll.lua_settop(L, -2)  # pop field
            return result, None
        finally:
            self.dll.lua_close(L)


def strip_comments_and_strings(src: str) -> str:
    """Replace comments and string literals with spaces while preserving line numbers."""
    out = []
    i = 0
    n = len(src)
    while i < n:
        ch = src[i]
        # Long comment --[=[ ... ]=]
        if ch == "-" and i + 1 < n and src[i + 1] == "-":
            m = re.match(r"--\[(=*)\[", src[i:])
            if m:
                eq = m.group(1)
                end_tok = f"]{eq}]"
                j = src.find(end_tok, i + len(m.group(0)))
                seg = src[i : n if j == -1 else j + len(end_tok)]
                out.append(re.sub(r"[^\n]", " ", seg))
                i = n if j == -1 else j + len(end_tok)
                continue
            j = src.find("\n", i)
            if j == -1:
                out.append(" " * (n - i))
                break
            out.append(" " * (j - i) + "\n")
            i = j + 1
            continue
        # Long string [=[ ... ]=]
        if ch == "[":
            m = re.match(r"\[(=*)\[", src[i:])
            if m:
                eq = m.group(1)
                end_tok = f"]{eq}]"
                j = src.find(end_tok, i + len(m.group(0)))
                seg = src[i : n if j == -1 else j + len(end_tok)]
                out.append(re.sub(r"[^\n]", " ", seg))
                i = n if j == -1 else j + len(end_tok)
                continue
        # Quoted string
        if ch in ("'", '"'):
            quote = ch
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == quote:
                    j += 1
                    break
                if src[j] == "\n":
                    break
                j += 1
            out.append(" " * (j - i))
            i = j
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def strip_comments_only(src: str) -> str:
    """Replace Lua comments with spaces while preserving string literals and line numbers."""
    out = []
    i = 0
    n = len(src)
    while i < n:
        ch = src[i]
        # Long comment --[=[ ... ]=]
        if ch == "-" and i + 1 < n and src[i + 1] == "-":
            m = re.match(r"--\[(=*)\[", src[i:])
            if m:
                eq = m.group(1)
                end_tok = f"]{eq}]"
                j = src.find(end_tok, i + len(m.group(0)))
                seg = src[i : n if j == -1 else j + len(end_tok)]
                out.append(re.sub(r"[^\n]", " ", seg))
                i = n if j == -1 else j + len(end_tok)
                continue
            j = src.find("\n", i)
            if j == -1:
                out.append(" " * (n - i))
                break
            out.append(" " * (j - i) + "\n")
            i = j + 1
            continue
        # Preserve long string [=[ ... ]=]
        if ch == "[":
            m = re.match(r"\[(=*)\[", src[i:])
            if m:
                eq = m.group(1)
                end_tok = f"]{eq}]"
                j = src.find(end_tok, i + len(m.group(0)))
                seg = src[i : n if j == -1 else j + len(end_tok)]
                out.append(seg)
                i = n if j == -1 else j + len(end_tok)
                continue
        # Preserve quoted string
        if ch in ("'", '"'):
            quote = ch
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == quote:
                    j += 1
                    break
                if src[j] == "\n":
                    break
                j += 1
            out.append(src[i:j])
            i = j
            continue
        out.append(ch)
        i += 1
    return "".join(out)


UI_FONT01V_CALL_RE = re.compile(r"\b(?:setLabel|makeButton|drawWrapped|draw)\s*\(")
UI_FONT01V_UNSAFE_RE = re.compile(r"[#\^|\[\]<>~/]")
LUA_PATTERN_CALL_PREFIX_RE = re.compile(r"(?:[:.]\s*(?:gsub|find|match|gmatch))\s*\(\s*$")


def check_font01v_ui_literals(path: Path, src: str):
    """
    Scan UI setLabel, makeButton, draw, and drawWrapped call arguments for Font01V-unsafe
    characters (#, ^, |, [, ], <, >, ~, /). Ignores Lua pattern arguments to gsub/find/match.
    """
    errors = []
    txt = strip_comments_only(src)
    n = len(txt)
    for m in UI_FONT01V_CALL_RE.finditer(txt):
        open_idx = txt.find("(", m.start())
        if open_idx == -1:
            continue
        depth = 0
        end_idx = open_idx
        in_q = None
        i = open_idx
        while i < n:
            ch = txt[i]
            if in_q:
                if ch == "\\":
                    i += 2
                    continue
                if ch == in_q:
                    in_q = None
            else:
                if ch in ('"', "'"):
                    in_q = ch
                elif ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
                    if depth == 0:
                        end_idx = i + 1
                        break
            i += 1
        snippet = txt[open_idx:end_idx]
        base_line = txt[: m.start()].count("\n") + 1
        for lm in re.finditer(r'"((?:\\.|[^"\\])*)"|\'((?:\\.|[^\'\\])*)\'', snippet):
            lit = lm.group(1) if lm.group(1) is not None else lm.group(2)
            if not UI_FONT01V_UNSAFE_RE.search(lit):
                continue
            # Skip Lua pattern string literals inside nested :gsub("...", ...), :find("..."), etc.
            before = snippet[: lm.start()]
            if LUA_PATTERN_CALL_PREFIX_RE.search(before):
                continue
            lineno = base_line + snippet[: lm.start()].count("\n")
            errors.append(
                f"{path}:{lineno}: UI Font01V-unsafe glyph in {m.group(0).strip()} literal: {lit!r}"
            )
    return errors


def static_strict_and_safety_lint(path: Path):
    """
    Lightweight static checks for CorsixTH strict.lua and persistance.lua traps.
    Returns (errors, warnings).
    """
    errors = []
    warnings = []
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        warnings.append(f"{path}: has UTF-8 BOM (prefer BOM-free UTF-8)")

    src = raw.decode("utf-8", errors="replace")
    cleaned = strip_comments_and_strings(src)

    # Collect declared globals & classes in this file.
    declared_globals = set(
        re.findall(r'strict_declare_global\s*\(?\s*["\']([A-Za-z_][A-Za-z0-9_.]*)["\']', src)
    )
    declared_classes = set(re.findall(r'\bclass\s*\(?\s*["\']([A-Za-z_][A-Za-z0-9_]*)["\']', src))
    allowed_top_assign = declared_globals | declared_classes | {"_G"}

    # Check top-level global function definitions `function foo(` (without local, dot, or colon).
    for lineno, line in enumerate(cleaned.splitlines(), start=1):
        m_fn = re.match(r"^function\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(", line)
        if m_fn:
            name = m_fn.group(1)
            if name not in allowed_top_assign:
                errors.append(
                    f"{path}:{lineno}: undeclared global function '{name}' (add 'local' or strict_declare_global)"
                )

        # Check top-level bare assignment `foo = ...` (column 0, not local, not table field).
        m_assign = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)", line)
        if m_assign:
            name = m_assign.group(1)
            if name not in allowed_top_assign:
                # Could be reassigning an earlier file-level local; check if `local <name>` exists earlier.
                earlier = "\n".join(cleaned.splitlines()[: lineno - 1])
                if not re.search(rf"\blocal\s+(?:function\s+)?(?:[A-Za-z0-9_,\s]*\b)?{re.escape(name)}\b", earlier):
                    errors.append(
                        f"{path}:{lineno}: top-level assignment to possibly undeclared global '{name}'"
                    )

    # Forbid subprocess spawning (os.execute / io.popen): steals focus and corrupts fullscreen D3D11.
    for lineno, line in enumerate(cleaned.splitlines(), start=1):
        if re.search(r"\b(?:os\.execute|io\.popen)\b", line):
            errors.append(
                f"{path}:{lineno}: forbidden subprocess call (os.execute / io.popen corrupts fullscreen D3D11)"
            )

    # Check if file uses persistable comments while being inside mods/ (only works if loaded via persist.dofile).
    if "mods" in path.parts and "--[[persistable:" in src:
        warnings.append(
            f"{path}: uses --[[persistable:...]] comment (verify loader loads mod files via persist.dofile)"
        )

    # Check UI setLabel / makeButton / draw / drawWrapped string literals for Font01V-unsafe glyphs.
    errors.extend(check_font01v_ui_literals(path, src))

    return errors, warnings


def main():
    parser = argparse.ArgumentParser(description="QuackWorks Lua 5.5 static verifier")
    parser.add_argument("--repo", required=True, help="Path to QuackWorks repo")
    parser.add_argument("--lua-dll", default=DEFAULT_LUA_DLL, help="Path to CorsixTH lua.dll")
    parser.add_argument(
        "--require-mods",
        default="",
        help="Comma-separated list of mod IDs required to exist (optional)",
    )
    args = parser.parse_args()

    repo = Path(args.repo)
    lua = Lua55(args.lua_dll)

    errors = []
    warnings = []
    checked_files = 0
    checked_manifests = 0

    search_roots = [repo / "loader", repo / "mods"]
    lua_files = []
    for root in search_roots:
        if root.is_dir():
            lua_files.extend(sorted(root.rglob("*.lua")))

    if not lua_files:
        print("[WARN] No .lua files found under loader/ or mods/ yet.")
        return 0

    for f in lua_files:
        checked_files += 1
        ok, err = lua.check_syntax(f)
        if not ok:
            errors.append(f"[SYNTAX] {f}: {err}")
            continue
        file_errs, file_warns = static_strict_and_safety_lint(f)
        errors.extend([f"[STRICT] {e}" for e in file_errs])
        warnings.extend([f"[WARN] {w}" for w in file_warns])

    mods_dir = repo / "mods"
    found_mods = set()
    if mods_dir.is_dir():
        for entry in sorted(mods_dir.iterdir()):
            if not entry.is_dir():
                continue
            mod_id_dir = entry.name
            found_mods.add(mod_id_dir)
            manifest_path = entry / "mod.lua"
            if not manifest_path.is_file():
                errors.append(f"[MANIFEST] {entry}: missing mod.lua")
                continue
            checked_manifests += 1
            manifest, err = lua.eval_manifest(manifest_path)
            if err:
                errors.append(f"[MANIFEST] {manifest_path}: {err}")
                continue
            for field, expected_type in REQUIRED_MANIFEST_FIELDS.items():
                actual_type, val = manifest[field]
                if actual_type != expected_type:
                    errors.append(
                        f"[MANIFEST] {manifest_path}: field '{field}' expected {expected_type}, got {actual_type}"
                    )
                elif expected_type == "string" and not val:
                    errors.append(f"[MANIFEST] {manifest_path}: field '{field}' is empty")
            if manifest["id"][0] == "string" and manifest["id"][1] != mod_id_dir:
                errors.append(
                    f"[MANIFEST] {manifest_path}: id '{manifest['id'][1]}' does not match folder '{mod_id_dir}'"
                )
            if manifest["entry"][0] == "string" and manifest["entry"][1]:
                entry_file = entry / manifest["entry"][1]
                if not entry_file.is_file():
                    errors.append(
                        f"[MANIFEST] {manifest_path}: entry file '{manifest['entry'][1]}' not found"
                    )

    if args.require_mods:
        required = [m.strip() for m in args.require_mods.split(",") if m.strip()]
        for m in required:
            if m not in found_mods:
                errors.append(f"[MODS] Required mod folder 'mods/{m}' not found")

    for w in warnings:
        print(w)

    if errors:
        print(f"\nFAILED: {len(errors)} error(s) across {checked_files} Lua file(s), {checked_manifests} manifest(s):")
        for e in errors:
            print("  " + e)
        return 1

    print(
        f"OK: {checked_files} Lua 5.5 file(s) compiled cleanly, {checked_manifests} manifest(s) valid, 0 errors ({len(warnings)} warning(s))."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
