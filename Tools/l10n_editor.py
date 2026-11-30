#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
SoulEngine Localization Editor (Tkinter)
========================================

Targets the two-layer localization layout used by this template:

    <project root>/
        Localization/<lang>.json          engine default layer (fallback, complete key set)
        Game/Localization/<lang>.json     Game override layer (patch, only the keys you change)

Merge rules (see Scripts/Libraries/Localize.lua):
    * the two layers merge key by key and the Game layer wins; a key missing on one side falls
      back to the other -> override + complement
    * nested objects merge recursively by key; arrays are replaced wholesale
    * array/string keys use the dotted flat form, e.g. "Battle.Spare"

What this tool does:
    1. Left pane: scans every .lua under Game/ and Scripts/, extracts the localization keys the
       code references (the strings the game really shows), and flags keys that are referenced
       but defined in neither layer
    2. Middle pane: the override layer. The editor shows the override when it has a value and the
       engine text otherwise (whole row greyed out), so you see whichever side has a value
       without diffing the two layers by hand
    3. Right pane: the second language, same "override first, engine fallback" rule, read-only,
       kept for comparison while translating
    4. Bottom: multi-line editor that always writes back to the override layer; the engine layer
       is read-only and never modified
    5. Ctrl+S saves; every 60 seconds an automatic backup (including unsaved in-memory edits)
       goes to LocalizationBackups/

Shortcuts: Ctrl+S save / Ctrl+Enter apply / Ctrl+F search / F5 rescan / Ctrl+O open project

Usage:
    python Tools/l10n_editor.py                 # picks the current directory or the last project
    python Tools/l10n_editor.py --project PATH  # a project root, Game dir, Localization dir or .json
"""

from __future__ import annotations

import json
import os
import re
import shutil
import sys
import traceback
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import tkinter as tk
from tkinter import filedialog, messagebox, ttk
import tkinter.font as tkfont

APP_TITLE = "SoulEngine 本地化编辑器"
APP_VERSION = "1.0"
CONFIG_PATH = Path.home() / ".soulengine_l10n_editor.json"
BACKUP_INTERVAL_MS = 60_000          # auto-backup interval: every 60 seconds
BACKUP_KEEP = 60                     # how many backup snapshots to keep
BACKUP_DIRNAME = "LocalizationBackups"

MISS = object()                      # sentinel meaning "this layer has no such key"


# --------------------------------------------------------------------------- palette / fonts
C = {
    "bg":        "#14161b",
    "panel":     "#191c23",
    "row_a":     "#191c23",
    "row_b":     "#1e222b",
    "head":      "#22262f",
    "border":    "#2b3140",
    "input":     "#12141a",
    "btn":       "#242a35",
    "btn_hover": "#2f3745",
    "accent":    "#7aa2f7",
    "accent_dk": "#2b3d60",
    "sel":       "#33405c",
    "text":      "#dde2ec",
    "muted":     "#8891a3",
    "ok":        "#9ece6a",
    "warn":      "#e0af68",
    "err":       "#f7768e",
    "dim":       "#5d6473",
}

FILTERS = [
    "全部 key",
    "覆盖层缺（显示引擎原文）",
    "第二语言缺文本",
    "覆盖层与引擎同值（冗余）",
    "仅覆盖层有（引擎层没有）",
    "代码引用但没有任何文本",
    "只看被代码引用的 key",
]


def pick_font(candidates: List[str], size: int, weight: str = "normal"):
    try:
        families = set(tkfont.families())
    except tk.TclError:
        families = set()
    for name in candidates:
        if name in families:
            return (name, size, weight)
    return ("TkDefaultFont", size, weight)


# --------------------------------------------------------------------------- text helpers
_ESC = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "'": "'", "\\": "\\",
        "a": "\a", "b": "\b", "f": "\f", "v": "\v", "0": "\0"}


def unescape_lua(s: str) -> str:
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            out.append(_ESC.get(s[i + 1], s[i + 1]))
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def skip_string(text: str, i: int) -> int:
    """i points at the opening quote; returns the index just past the string."""
    q = text[i]
    j = i + 1
    while j < len(text):
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == q:
            return j + 1
        if c == "\n":
            return j
        j += 1
    return len(text)


def read_paren_arg(text: str, i: int) -> Tuple[str, int]:
    """i points just after '('; returns the bracketed text and the end position."""
    depth, j = 1, i
    while j < len(text):
        c = text[j]
        if c in "\"'":
            j = skip_string(text, j)
            continue
        if text.startswith("[[", j):
            k = text.find("]]", j + 2)
            j = (k + 2) if k != -1 else len(text)
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return text[i:j], j
        j += 1
    return text[i:], len(text)


def split_concat(arg: str) -> List[str]:
    """Splits a Lua concatenation on top-level `..`."""
    parts, buf, depth, i = [], [], 0, 0
    while i < len(arg):
        c = arg[i]
        if c in "\"'":
            j = skip_string(arg, i)
            buf.append(arg[i:j])
            i = j
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if depth == 0 and c == "." and arg.startswith("..", i):
            parts.append("".join(buf))
            buf = []
            i += 2
            continue
        buf.append(c)
        i += 1
    parts.append("".join(buf))
    return parts


STR_LIT_RE = re.compile(r'"((?:[^"\\]|\\.)*)"|\'((?:[^\'\\]|\\.)*)\'')
CALL_RE = re.compile(r"\blocalizeText\s*\(")


def _brackets_balanced(s: str) -> bool:
    """Tells whether a JSON fragment closes on the same line (i.e. a whole key: value)."""
    depth, i = 0, 0
    while i < len(s):
        c = s[i]
        if c in "\"'":
            i = skip_string(s, i)
            continue
        if c in "[{":
            depth += 1
        elif c in "]}":
            depth -= 1
            if depth < 0:
                return False
        i += 1
    return depth == 0


def preview_value(v: Any, limit: int = 150) -> str:
    if v is MISS:
        return "—"
    if v is None:
        s = "null"
    elif isinstance(v, str):
        s = v
    elif isinstance(v, list):
        s = "  |  ".join(preview_value(x, 60) for x in v)
    elif isinstance(v, dict):
        s = json.dumps(v, ensure_ascii=False)
    elif isinstance(v, bool):
        s = "true" if v else "false"
    else:
        s = json.dumps(v, ensure_ascii=False)
    s = s.replace("\r", "").replace("\n", " ↵ ").replace("\t", "→")
    s = s.strip()
    if len(s) > limit:
        s = s[:limit] + "…"
    return s


def clip_text(text: str, max_chars: int) -> str:
    return text if len(text) <= max_chars else text[: max_chars - 1] + "…"


# --------------------------------------------------------------------------- one JSON layer
class Layer:
    """One <lang>.json file; keeps the original formatting (indent/newlines/blank lines) so save diffs stay minimal."""

    def __init__(self, path: Path, label: str):
        self.path = path
        self.label = label
        self.exists = False
        self.raw: Dict[str, Any] = {}
        self.index: Dict[str, Tuple[str, ...]] = {}
        self.blank_before: set = set()
        self.sep_before: Dict[str, str] = {}
        self.orig_lines: Dict[str, str] = {}
        self.orig_values: Dict[str, Any] = {}
        self.indent = "  "
        self.nl = "\r\n"
        self.trailing_nl = True
        self.dirty = False
        self.error: Optional[str] = None
        self.load()

    # -- loading -------------------------------------------------------------
    def load(self):
        self.exists = self.path.is_file()
        self.raw, self.index, self.dirty, self.error = {}, {}, False, None
        self.sep_before = {}
        if not self.exists:
            return
        try:
            with open(self.path, "r", encoding="utf-8-sig", newline="") as fh:
                text = fh.read()
        except OSError as exc:
            self.error = f"读取失败：{exc}"
            return
        self._detect_format(text)
        if not text.strip():
            return
        try:
            data = json.loads(text)
        except json.JSONDecodeError as exc:
            self.error = f"JSON 解析失败：第 {exc.lineno} 行 {exc.msg}"
            return
        if not isinstance(data, dict):
            self.error = "顶层不是 JSON 对象"
            return
        self.raw = data
        self._reindex()
        # Keep the original text of every top-level line: untouched keys are emitted verbatim, so a diff only shows lines that really changed
        self.orig_values = json.loads(json.dumps(data))
        self.orig_lines = {}
        line_re = re.compile("^" + re.escape(self.indent) + r'"((?:[^"\\]|\\.)*)"\s*:\s*(.*)$')
        for line in text.split(self.nl):
            m = line_re.match(line)
            if not m:
                continue
            rest = m.group(2).rstrip()
            if rest.endswith(","):
                rest = rest[:-1].rstrip()
            if _brackets_balanced(rest):
                try:
                    key = json.loads('"' + m.group(1) + '"')
                except Exception:
                    key = m.group(1)
                # commas are joined by dumps; store each line without the trailing comma
                self.orig_lines[key] = line.rstrip().rstrip(",") if line.rstrip().endswith(",") else line.rstrip()

    def _detect_format(self, text: str):
        self.nl = "\r\n" if "\r\n" in text else "\n"
        self.trailing_nl = text.endswith("\n")
        m = re.search(r"\n([ \t]+)\"", text)
        self.indent = m.group(1) if m else "  "
        sep: Dict[str, str] = {}
        pattern = re.compile("^" + re.escape(self.indent) + r'"((?:[^"\\]|\\.)*)"\s*:')
        seen, last_blank = False, None
        for line in text.split(self.nl):
            if not line.strip():
                if seen and last_blank is None:
                    last_blank = line          # remember the separator line verbatim (blank, or whitespace only)
                continue
            m2 = pattern.match(line)
            if m2:
                try:
                    key = json.loads('"' + m2.group(1) + '"')
                except Exception:
                    key = m2.group(1)
                if seen and last_blank is not None:
                    sep[key] = last_blank
                seen, last_blank = True, None
        self.sep_before = sep

    def _reindex(self):
        self.index = {}
        order: List[Tuple[str, ...]] = []

        def walk(node: Dict[str, Any], path: Tuple[str, ...]):
            for k, v in node.items():
                p = path + (str(k),)
                if isinstance(v, dict) and v:
                    walk(v, p)
                else:
                    order.append(p)

        walk(self.raw, ())
        for p in order:
            dk = ".".join(p)
            if dk in self.index:
                n = 2
                while f"{dk} ⟨{n}⟩" in self.index:
                    n += 1
                dk = f"{dk} ⟨{n}⟩"
            self.index[dk] = p

    # -- access --------------------------------------------------------------
    def has(self, key: str) -> bool:
        return key in self.index

    def get(self, key: str, default: Any = MISS) -> Any:
        path = self.index.get(key)
        if path is None:
            return default
        node: Any = self.raw
        for k in path[:-1]:
            if not isinstance(node, dict) or k not in node:
                return default
            node = node[k]
        if isinstance(node, dict):
            return node.get(path[-1], default)
        return default

    def set(self, key: str, value: Any):
        path = self.index.get(key)
        if path is None:
            self.add(key, value)
            return
        node: Any = self.raw
        for k in path[:-1]:
            node = node[k]
        node[path[-1]] = value
        self.dirty = True

    def add(self, key: str, value: Any):
        """New keys are always written as top-level flat keys - runtime lookups use exactly these dotted strings."""
        self.raw[key] = value
        self.index[key] = (key,)
        self.dirty = True

    def delete(self, key: str):
        path = self.index.get(key)
        if path is None:
            return False
        node: Any = self.raw
        for k in path[:-1]:
            node = node.get(k) if isinstance(node, dict) else None
            if node is None:
                return False
        if isinstance(node, dict) and path[-1] in node:
            del node[path[-1]]
            self.index.pop(key, None)
            self.dirty = True
            return True
        return False

    # -- output --------------------------------------------------------------
    def dumps(self) -> str:
        if not self.raw:
            return "{}" + (self.nl if self.trailing_nl else "")
        ind, nl = self.indent, self.nl
        chunks = []
        for i, (k, v) in enumerate(self.raw.items()):
            if k in self.orig_lines and self.orig_values.get(k, MISS) == v:
                line = self.orig_lines[k]
            else:
                head = ind + json.dumps(str(k), ensure_ascii=False) + ": "
                line = head + self._fmt_value(v, len(head), ind, nl)
            if i and k in self.sep_before:
                line = self.sep_before[k] + nl + line
            chunks.append(line)
        text = "{" + nl + ("," + nl).join(chunks) + nl + "}"
        return text + (nl if self.trailing_nl else "")

    @staticmethod
    def _fmt_value(value: Any, prefix_len: int, ind: str, nl: str, limit: int = 118) -> str:
        """Keep it on one line whenever it fits (matching the source style), expand only when it does not."""
        compact = json.dumps(value, ensure_ascii=False)
        if not isinstance(value, (dict, list)) or not value:
            return compact
        if len(compact) + prefix_len <= limit:
            return compact
        return json.dumps(value, ensure_ascii=False, indent=2).replace("\n", nl + ind)

    def save(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_name(self.path.name + ".tmp")
        with open(tmp, "w", encoding="utf-8", newline="") as fh:
            fh.write(self.dumps())
        os.replace(tmp, self.path)
        self.exists = True
        self.dirty = False


# --------------------------------------------------------------------------- project
class ProjectError(Exception):
    pass


class Project:
    def __init__(self, root: Path, game_loc: Optional[Path], engine_loc: Optional[Path],
                 notes: Optional[List[str]] = None):
        self.root = Path(root)
        self.game_loc = Path(game_loc) if game_loc else None
        self.engine_loc = Path(engine_loc) if engine_loc else None
        self.notes = notes or []
        self._refs: Dict[str, List[str]] = {}
        self._ref_count: Dict[str, int] = {}
        self._dynamic: List[str] = []
        self._scanned = 0

    # -- description ---------------------------------------------------------
    @property
    def two_layer(self) -> bool:
        return bool(self.game_loc and self.engine_loc)

    @property
    def game_dir(self) -> Optional[Path]:
        if self.game_loc and self.game_loc.name.lower() == "localization":
            parent = self.game_loc.parent
            if parent.name.lower() == "game":
                return parent
        return None

    @property
    def code_roots(self) -> List[Tuple[Path, str]]:
        """Code directories to scan: (path, display name). Game first, then the engine Scripts / Maps."""
        roots: List[Tuple[Path, str]] = []
        gdir = self.game_dir
        if gdir and gdir.is_dir():
            roots.append((gdir, "Game"))
        base = gdir.parent if gdir else self.root
        for name in ("Scripts", "Maps"):
            d = base / name
            if d.is_dir():
                roots.append((d, name))
        return roots

    @property
    def backup_root(self) -> Path:
        base = self.root
        if base.name.lower() == "localization":
            base = base.parent
        return base / BACKUP_DIRNAME

    def languages(self) -> List[str]:
        codes = set()
        for d in (self.game_loc, self.engine_loc):
            if d and d.is_dir():
                for f in d.glob("*.json"):
                    if f.name.startswith((".", "_")):
                        continue
                    codes.add(f.stem)
        return sorted(codes, key=lambda c: (c != "en", c != "zh_CN", c.lower()))

    def json_files(self) -> List[Path]:
        out: List[Path] = []
        for d in (self.engine_loc, self.game_loc):
            if d and d.is_dir():
                for f in sorted(d.glob("*.json")):
                    if not f.name.startswith((".", "_")):
                        out.append(f)
        return out

    # -- collect the keys referenced by the code -----------------------------
    def scan_refs(self, known_keys: set, force: bool = False):
        if self._refs and not force:
            return self._refs, self._dynamic, self._scanned
        refs: Dict[str, List[str]] = {}
        counts: Dict[str, int] = {}
        per_root: Dict[str, set] = {}
        pairs: set = set()
        dynamic: List[str] = []
        scanned = 0

        for base_dir, label in self.code_roots:
            for path in sorted(base_dir.rglob("*.lua")):
                try:
                    if path.stat().st_size > 4 * 1024 * 1024:
                        continue
                    text = path.read_text(encoding="utf-8", errors="replace")
                except OSError:
                    continue
                scanned += 1
                try:
                    rel = os.path.relpath(path, self.root).replace(os.sep, "/")
                except ValueError:
                    rel = f"{label}/{path.name}"

                def push(key: str, line: int, rel: str = rel, label: str = label):
                    marker = (key, rel, line)
                    if marker in pairs:
                        return
                    pairs.add(marker)
                    counts[key] = counts.get(key, 0) + 1
                    per_root.setdefault(label, set()).add(key)
                    lst = refs.setdefault(key, [])
                    if len(lst) < 8:
                        lst.append(f"{rel}:{line}")

                for m in CALL_RE.finditer(text):
                    arg, _ = read_paren_arg(text, m.end())
                    line = text.count("\n", 0, m.start()) + 1
                    parts = split_concat(arg)
                    literals, unknown, prefix = [], False, ""
                    for part in parts:
                        chunk = part.strip()
                        lit = STR_LIT_RE.fullmatch(chunk)
                        if lit:
                            s = unescape_lua(lit.group(1) if lit.group(1) is not None else lit.group(2))
                            literals.append(s)
                            prefix += s
                        elif chunk.startswith("{") and chunk.endswith("}"):
                            inner = [STR_LIT_RE.fullmatch(x.strip()) for x in chunk[1:-1].split(",") if x.strip()]
                            if inner and all(inner):
                                for x in inner:
                                    s = unescape_lua(x.group(1) if x.group(1) is not None else x.group(2))
                                    literals.append(s)
                                    prefix += s
                            else:
                                unknown = True
                        else:
                            unknown = True
                    key = "".join(literals)
                    if unknown:
                        dynamic.append(f"{rel}:{line}  {prefix}…")
                    elif key and "." in key:
                        push(key, line)

                # fallback: keys hard-coded in table/index style calls
                for m in STR_LIT_RE.finditer(text):
                    s = unescape_lua(m.group(1) if m.group(1) is not None else m.group(2))
                    if s in known_keys:
                        push(s, text.count("\n", 0, m.start()) + 1)

        self._refs, self._ref_count, self._dynamic, self._scanned = refs, counts, dynamic, scanned
        self._per_root = per_root
        return refs, dynamic, scanned


def detect_project(raw_path: str | Path) -> Project:
    p = Path(raw_path).expanduser()
    if not p.exists():
        raise ProjectError(f"路径不存在：{p}")
    try:
        p = p.absolute()
    except OSError:
        pass

    if p.is_file() and p.suffix.lower() == ".json":
        return Project(p.parent, p.parent, None, [f"直接打开 JSON：{p.name}"])

    if not p.is_dir():
        raise ProjectError(f"不是文件夹：{p}")

    # A. the path itself is a Game override directory
    if p.name.lower() == "game" and (p / "Localization").is_dir():
        root = p.parent
        eng = root / "Localization"
        notes = ["已识别为 Game 覆盖层目录"]
        if eng.is_dir():
            notes.append(f"引擎默认层：{eng}")
        return Project(root, p / "Localization", eng if eng.is_dir() else None, notes)

    # B. project root: contains Game/
    if (p / "Game").is_dir():
        gl = p / "Game" / "Localization"
        el = p / "Localization"
        notes = []
        if gl.is_dir() and el.is_dir():
            notes.append("检测到 覆盖层 Game/Localization + 引擎层 Localization")
        elif gl.is_dir():
            notes.append("只检测到 Game/Localization，按单层打开")
        elif el.is_dir():
            notes.append("Game 下没有 Localization，按单层打开引擎层")
        else:
            notes.append("Game/Localization 尚不存在，保存时自动创建")
        return Project(p, gl, el if el.is_dir() else None, notes)

    # C. the path is a Localization directory
    if p.name.lower() == "localization" or any(f.suffix.lower() == ".json" for f in p.iterdir() if f.is_file()):
        notes = ["未检测到 Game，按单层 Localization 目录打开，直接加载 .json"]
        return Project(p, p, None, notes)

    # D. look one level down
    for cand in sorted([d for d in p.iterdir() if d.is_dir()])[:40]:
        has_layer = (cand / "Localization").is_dir()
        is_layer = cand.name.lower() == "localization" and any(
            f.suffix.lower() == ".json" for f in cand.glob("*.json"))
        if has_layer or is_layer:
            proj = detect_project(cand)
            proj.notes.insert(0, f"在子目录 {cand.name} 中找到本地化目录")
            return proj

    raise ProjectError("没有找到 Game 或 Localization 目录。\n请选择项目根目录，或直接选 Localization / Game 目录。")


# --------------------------------------------------------------------------- backups
class BackupManager:
    def __init__(self, app: "App"):
        self.app = app
        self.last_time: Optional[datetime] = None
        self.last_sig: Optional[tuple] = None
        self._last_extra: Optional[tuple] = None

    def _signature(self, files: List[Path]) -> tuple:
        sig = []
        for f in files:
            try:
                st = f.stat()
                sig.append((str(f), int(st.st_mtime), st.st_size))
            except OSError:
                sig.append((str(f), None, None))
        return tuple(sig)

    def snapshot(self, reason: str = "auto", force: bool = False,
                 extra_texts: Optional[Dict[str, str]] = None) -> Optional[Path]:
        """Copies each json on disk; extra_texts carries in-memory state that has not been saved yet."""
        proj = self.app.project
        if proj is None:
            return None
        files = [f for f in proj.json_files() if f.is_file()]
        extra = extra_texts or {}
        if not files and not extra:
            return None
        sig = self._signature(files)
        extra_sig = tuple(sorted(extra.items()))
        if not force and sig == self.last_sig and extra_sig == self._last_extra:
            return None

        stamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
        target = proj.backup_root / f"{stamp}_{reason}"
        n = 1
        while target.exists():
            n += 1
            target = proj.backup_root / f"{stamp}_{reason}_{n}"
        try:
            target.mkdir(parents=True, exist_ok=True)
            for f in files:
                is_game = bool(proj.game_loc and str(f.parent) == str(proj.game_loc))
                tag = "Game" if is_game else "Engine"
                shutil.copy2(f, target / f"{tag}_{f.name}")
            for name, text in extra.items():
                with open(target / name, "w", encoding="utf-8", newline="") as fh:
                    fh.write(text)
            (target / "_meta.txt").write_text(
                f"时间: {datetime.now():%Y-%m-%d %H:%M:%S}\n"
                f"原因: {reason}\n"
                f"项目: {proj.root}\n"
                f"磁盘文件: {len(files)}\n"
                f"未存盘快照: {', '.join(extra) if extra else '无'}\n",
                encoding="utf-8")
        except OSError as exc:
            self.app.toast(f"备份失败：{exc}", error=True)
            return None

        self.last_time = datetime.now()
        self.last_sig = sig
        self._last_extra = extra_sig
        self._prune(proj.backup_root)
        return target

    def _prune(self, root: Path):
        try:
            dirs = sorted([d for d in root.iterdir() if d.is_dir()], key=lambda d: d.name)
        except OSError:
            return
        for d in dirs[:-BACKUP_KEEP]:
            shutil.rmtree(d, ignore_errors=True)


# --------------------------------------------------------------------------- main window
class App(tk.Tk):
    def __init__(self, project: Optional[Project] = None):
        super().__init__()
        self.project: Optional[Project] = None
        self.lang: str = "en"
        self.cmp_lang: str = ""
        self._lang_picked = False
        self.game_layer: Optional[Layer] = None
        self.engine_layer: Optional[Layer] = None
        # second language (read-only reference): same "override first, engine fallback" rule
        self.cmp_a: Optional[Layer] = None
        self.cmp_b: Optional[Layer] = None

        self.refs: Dict[str, List[str]] = {}
        self.ref_counts: Dict[str, int] = {}
        self.dynamic_refs: List[str] = []
        self.all_keys: List[str] = []
        self.rows: List[str] = []
        self.row_pos: Dict[str, int] = {}
        self.baseline: Dict[str, Any] = {}

        self.editor_key: Optional[str] = None
        self.edit_mode = "text"
        self._syncing = False
        self._search_job = None

        self.backups = BackupManager(self)
        self.toast_job = None

        self.title(APP_TITLE)
        self.geometry("1560x920")
        self.minsize(1160, 660)
        self.configure(bg=C["bg"])
        self._build_style()
        self._build_ui()
        self._bind_keys()
        # The toolbar is a fixed-width row, so the minimum window width must cover it or "save" gets squeezed out
        self.update_idletasks()
        need = self.lbl_project.master.winfo_reqwidth() + 24
        self.minsize(min(max(1160, need), self.winfo_screenwidth() - 40), 660)

        if project is not None:
            self.set_project(project)
        self.protocol("WM_DELETE_WINDOW", self.on_close)
        self.after(1500, self._backup_tick)

    # ------------------------------------------------------------------ styling
    def _build_style(self):
        self.f_ui = pick_font(["Microsoft YaHei UI", "Microsoft YaHei", "Segoe UI", "PingFang SC"], 9)
        self.f_ui_b = pick_font(["Microsoft YaHei UI", "Microsoft YaHei", "Segoe UI", "PingFang SC"], 9, "bold")
        self.f_mono = pick_font(["Cascadia Mono", "Consolas", "JetBrains Mono", "Courier New"], 10)
        self.f_small = pick_font(["Microsoft YaHei UI", "Segoe UI"], 8)

        st = ttk.Style(self)
        try:
            st.theme_use("clam")
        except tk.TclError:
            pass
        st.configure(".", background=C["bg"], foreground=C["text"], font=self.f_ui, borderwidth=0)
        st.configure("TFrame", background=C["bg"])
        st.configure("Panel.TFrame", background=C["panel"])
        st.configure("TLabel", background=C["bg"], foreground=C["text"])
        st.configure("Muted.TLabel", background=C["bg"], foreground=C["muted"], font=self.f_small)
        st.configure("Head.TLabel", background=C["head"], foreground=C["muted"],
                     font=self.f_ui_b, padding=(8, 5))
        st.configure("TButton", background=C["btn"], foreground=C["text"], borderwidth=0,
                     focusthickness=0, padding=(10, 5))
        st.map("TButton",
               background=[("pressed", C["accent_dk"]), ("active", C["btn_hover"])],
               foreground=[("disabled", C["dim"])])
        st.configure("Accent.TButton", background=C["accent"], foreground="#10131a",
                     font=self.f_ui_b, padding=(12, 5))
        st.map("Accent.TButton", background=[("active", "#93b4ff"), ("pressed", "#5f8ae0")])
        st.configure("TCombobox", fieldbackground=C["input"], background=C["btn"],
                     foreground=C["text"], arrowcolor=C["text"], padding=(6, 3),
                     bordercolor=C["border"], lightcolor=C["border"], darkcolor=C["border"])
        st.map("TCombobox", fieldbackground=[("readonly", C["input"])],
               foreground=[("readonly", C["text"])])
        self.option_add("*TCombobox*Listbox.background", C["input"])
        self.option_add("*TCombobox*Listbox.foreground", C["text"])
        self.option_add("*TCombobox*Listbox.selectBackground", C["accent"])
        self.option_add("*TCombobox*Listbox.font", self.f_ui)

        st.configure("Treeview", background=C["row_a"], fieldbackground=C["row_a"],
                     foreground=C["text"], borderwidth=0, rowheight=26, font=self.f_ui)
        st.configure("Treeview.Heading", background=C["head"], foreground=C["muted"],
                     relief="flat", borderwidth=0, font=self.f_small, padding=(6, 4))
        st.map("Treeview.Heading", background=[("active", C["head"])])
        st.map("Treeview", background=[("selected", C["sel"])], foreground=[("selected", "#ffffff")])
        st.configure("TSeparator", background=C["border"])
        st.configure("Vertical.TScrollbar", background=C["btn"], troughcolor=C["bg"],
                     bordercolor=C["bg"], arrowcolor=C["muted"], gripcount=0)

    # ------------------------------------------------------------------ layout
    def _build_ui(self):
        self.rowconfigure(1, weight=5)
        self.rowconfigure(2, weight=2)
        self.columnconfigure(0, weight=1)

        # --- toolbar
        bar = ttk.Frame(self, padding=(10, 8, 10, 6))
        bar.grid(row=0, column=0, sticky="ew")
        bar.columnconfigure(2, weight=1)

        ttk.Button(bar, text="打开项目…", command=self.open_project_dialog).grid(row=0, column=0, padx=(0, 6))
        ttk.Button(bar, text="重新扫描", command=lambda: self.rescan(force=True)).grid(row=0, column=1, padx=(0, 14))

        self.lbl_project = ttk.Label(bar, text="未打开项目", foreground=C["muted"],
                                font=self.f_small, width=1, anchor="w")
        self.lbl_project.grid(row=0, column=2, sticky="ew", padx=(0, 12))
        self._widget_tip(self.lbl_project, lambda: getattr(self, "_project_tip", ""))

        right = ttk.Frame(bar)
        right.grid(row=0, column=3, sticky="e")

        ttk.Label(right, text="编辑", foreground=C["muted"], font=self.f_small).pack(side="left", padx=(0, 4))
        self.cmb_lang = ttk.Combobox(right, width=9, state="readonly")
        self.cmb_lang.pack(side="left", padx=(0, 4))
        self.cmb_lang.bind("<<ComboboxSelected>>", lambda e: self.change_lang())
        self._widget_tip(self.cmb_lang, lambda: "要编辑/要覆盖的语言（Game/Localization/<语言>.json）")

        ttk.Label(right, text="↔", foreground=C["muted"], font=self.f_small).pack(side="left", padx=(0, 4))
        ttk.Label(right, text="对比", foreground=C["muted"], font=self.f_small).pack(side="left", padx=(0, 4))
        self.cmb_cmp = ttk.Combobox(right, width=9, state="readonly")
        self.cmb_cmp.pack(side="left", padx=(0, 10))
        self.cmb_cmp.bind("<<ComboboxSelected>>", lambda e: self.change_cmp_lang())
        self._widget_tip(self.cmb_cmp, lambda: "第二门语言：只在右栏做对照，不会写入")

        self.cmb_filter = ttk.Combobox(right, width=22, state="readonly", values=FILTERS)
        self.cmb_filter.current(0)
        self.cmb_filter.pack(side="left", padx=(0, 10))
        self.cmb_filter.bind("<<ComboboxSelected>>", lambda e: self.refresh(reload=False))
        self._widget_tip(self.cmb_filter, lambda: "按 key 的覆盖情况筛选")

        self.ent_search = tk.Entry(
            right, width=16, bg=C["input"], fg=C["text"], insertbackground=C["accent"],
            relief="flat", highlightthickness=1, highlightbackground=C["border"],
            highlightcolor=C["accent"], font=self.f_ui, bd=0)
        self.ent_search.pack(side="left", ipady=4, padx=(0, 10))
        self.ent_search.bind("<KeyRelease>", self._on_search_typed)
        self.ent_search.bind("<Escape>", lambda e: (self.ent_search.delete(0, "end"), self.refresh(reload=False)))
        self._placeholder(self.ent_search, "搜索 key / 文本  Ctrl+F")

        mb = ttk.Menubutton(right, text="备份 ▾")
        mb.pack(side="left", padx=(0, 6))
        menu = tk.Menu(mb, tearoff=0, bg=C["panel"], fg=C["text"],
                       activebackground=C["sel"], activeforeground="#ffffff", bd=0, font=self.f_small)
        menu.add_command(label="立即备份一次", command=lambda: self.do_backup(force=True))
        menu.add_command(label="打开备份文件夹", command=self.open_backup_folder)
        menu.add_separator()
        menu.add_command(label="说明：每 60 秒自动备份，最多保留 60 份", state="disabled")
        mb.configure(menu=menu)
        ttk.Button(right, text="保存  Ctrl+S", style="Accent.TButton",
                   command=self.save_all).pack(side="left")

        # --- body: code references on the left, two-layer comparison on the right
        body = ttk.Frame(self)
        body.grid(row=1, column=0, sticky="nsew", padx=10, pady=(0, 4))
        body.rowconfigure(1, weight=1)
        body.columnconfigure(0, weight=0, minsize=330)
        body.columnconfigure(1, weight=1)

        # left column
        left = ttk.Frame(body, style="Panel.TFrame")
        left.grid(row=0, column=0, rowspan=2, sticky="nsew", padx=(0, 8))
        left.rowconfigure(1, weight=1)
        left.columnconfigure(0, weight=1)
        self.lbl_refs = ttk.Label(left, text="代码引用", style="Head.TLabel", anchor="w", width=14)
        self.lbl_refs.grid(row=0, column=0, sticky="ew")
        self.lbl_refs._full = ""
        self.lbl_refs.bind("<Configure>", lambda e: self._elastic(self.lbl_refs, getattr(self.lbl_refs, "_full", "")))
        self.tv_refs = self._make_tree(left, [("key", "代码里的 key", 205), ("n", "次", 44)],
                                       row=1, scroll=True)
        self.tv_refs.bind("<<TreeviewSelect>>", lambda e: self._on_tree_select(self.tv_refs))

        # right comparison pane
        cmp_frame = ttk.Frame(body)
        cmp_frame.grid(row=0, column=1, rowspan=2, sticky="nsew")
        cmp_frame.rowconfigure(1, weight=1)
        for c in (0, 1, 2):
            cmp_frame.columnconfigure(c, weight=1 if c < 2 else 0)

        self.lbl_game = ttk.Label(cmp_frame, text="覆盖层", style="Head.TLabel", anchor="w", width=14)
        self.lbl_game.grid(row=0, column=0, sticky="ew", padx=(0, 4))
        self.lbl_game._full = ""
        self.lbl_game.bind("<Configure>", lambda e: self._elastic(self.lbl_game, getattr(self.lbl_game, "_full", "")))
        self.lbl_cmp = ttk.Label(cmp_frame, text="第二语言", style="Head.TLabel", anchor="w", width=14)
        self.lbl_cmp.grid(row=0, column=1, sticky="ew", padx=(4, 0))
        self.lbl_cmp._full = ""
        self.lbl_cmp.bind("<Configure>", lambda e: self._elastic(self.lbl_cmp, getattr(self.lbl_cmp, "_full", "")))
        self._widget_tip(self.lbl_game, lambda: (
            "覆盖层：编辑写的就是这里。\n"
            "亮色行 = 覆盖层里已有的条目\n"
            "灰色行 = 覆盖层没有该 key，直接显示引擎原文，改完即写入覆盖层\n"
            "橙色行 = 覆盖值与引擎原文相同（可以不写）"))
        self._widget_tip(self.lbl_cmp, lambda: (
            "第二语言：只读对照，取法同样是“覆盖层优先、引擎层兜底”。\n"
            "用顶部 ↔ 右侧的下拉切换另一门语言。"))

        # left: the real override content (engine text in grey when absent); right: final text in the second language
        self.tv_game = self._make_tree(cmp_frame, [("key", "key", 240), ("val", "覆盖值 / 引擎原文", 250)],
                                       row=1, column=0, scroll=False, pad=(0, 4))
        self.tv_cmp = self._make_tree(cmp_frame, [("key", "key", 240), ("val", "第二语言", 250)],
                                      row=1, column=1, scroll=False, pad=(4, 0))
        self.sb_cmp = ttk.Scrollbar(cmp_frame, orient="vertical", style="Vertical.TScrollbar")
        self.sb_cmp.grid(row=1, column=2, sticky="ns")
        self.sb_cmp.configure(command=self._on_scrollbar)

        for tv in (self.tv_game, self.tv_cmp):
            tv.configure(yscrollcommand=self._on_tree_yscroll)
            tv.bind("<<TreeviewSelect>>", lambda e, t=tv: self._on_tree_select(t))
            tv.bind("<Button-3>", self._tree_menu)
            self._attach_tooltip(tv)

        # --- bottom editor
        ed = ttk.Frame(self, padding=(10, 4, 10, 8))
        ed.grid(row=2, column=0, sticky="nsew")
        ed.columnconfigure(0, weight=1)
        ed.rowconfigure(2, weight=1)

        head = ttk.Frame(ed)
        head.grid(row=0, column=0, sticky="ew", pady=(0, 4))
        head.columnconfigure(1, weight=1)

        self.lbl_key = tk.Label(head, text="未选择 key", bg=C["bg"], fg=C["accent"],
                                font=self.f_mono, anchor="w")
        self.lbl_key.grid(row=0, column=0, sticky="w", padx=(0, 12))

        # meta info sits in a fixed-height container, so long text is clipped instead of pushing the buttons aside
        meta_wrap = tk.Frame(head, bg=C["bg"], height=20)
        meta_wrap.grid(row=0, column=1, sticky="ew")
        meta_wrap.grid_propagate(False)
        self.lbl_meta = tk.Label(meta_wrap, text="", bg=C["bg"], fg=C["muted"], font=self.f_small, anchor="w")
        self.lbl_meta.place(x=0, y=1, relwidth=1.0, height=18)
        self.lbl_meta.bind("<Configure>", lambda e: self._render_meta())
        self._widget_tip(self.lbl_meta, lambda: getattr(self, "_meta_full", ""))

        btns = ttk.Frame(head)
        btns.grid(row=0, column=2, sticky="e", padx=(14, 0))
        ttk.Label(btns, text="写入 覆盖层", foreground=C["muted"], font=self.f_small).pack(side="left", padx=(0, 8))
        self.btn_mode = ttk.Button(btns, text="JSON", width=6, command=self.toggle_edit_mode)
        self.btn_mode.pack(side="left", padx=(0, 8))
        ttk.Button(btns, text="应用  Ctrl+↵", command=lambda: self.apply_editor(user=True)).pack(side="left", padx=(0, 6))
        self.btn_engine = ttk.Button(btns, text="填入引擎原文", command=self.fill_from_engine)
        self.btn_engine.pack(side="left", padx=(0, 6))
        ttk.Button(btns, text="还原", command=self.revert_key).pack(side="left", padx=(0, 6))
        self.btn_del = ttk.Button(btns, text="删除覆盖", command=self.delete_override)
        self.btn_del.pack(side="left")

        self.lbl_hint = tk.Label(ed, text="", bg=C["bg"], fg=C["warn"], font=self.f_small, anchor="w")
        self.lbl_hint.grid(row=1, column=0, sticky="ew")

        txt_wrap = tk.Frame(ed, bg=C["border"], bd=0)
        txt_wrap.grid(row=2, column=0, sticky="nsew")
        txt_wrap.rowconfigure(0, weight=1)
        txt_wrap.columnconfigure(0, weight=1)
        self.txt = tk.Text(txt_wrap, bg=C["input"], fg=C["text"], insertbackground=C["accent"],
                           relief="flat", bd=0, padx=10, pady=8, wrap="word", height=5, width=1,
                           font=self.f_mono, undo=True, selectbackground=C["sel"],
                           selectforeground="#ffffff", highlightthickness=0)
        self.txt.grid(row=0, column=0, sticky="nsew", padx=1, pady=1)
        self.txt.bind("<<Modified>>", self._on_text_modified)
        self.txt.bind("<KP_Enter>", lambda e: None)

        # --- status bar
        status = ttk.Frame(self, padding=(12, 3, 12, 5))
        status.grid(row=3, column=0, sticky="ew")
        status.columnconfigure(1, weight=1)
        self.lbl_stats = tk.Label(status, text="", bg=C["bg"], fg=C["muted"], font=self.f_small, anchor="w")
        self.lbl_stats.grid(row=0, column=0, sticky="w")
        self._widget_tip(self.lbl_stats, self._stats_tip)
        self.lbl_toast = tk.Label(status, text="", bg=C["bg"], fg=C["ok"], font=self.f_small, anchor="e")
        self.lbl_toast.grid(row=0, column=1, sticky="e")

        self._build_context_menu()

    def _make_tree(self, parent, columns, row, column=0, scroll=True, pad=(0, 0)):
        frame = tk.Frame(parent, bg=C["panel"], bd=0)
        frame.grid(row=row, column=column, sticky="nsew", padx=pad)
        frame.rowconfigure(0, weight=1)
        frame.columnconfigure(0, weight=1)

        tv = ttk.Treeview(frame, columns=[c[0] for c in columns], show="headings", selectmode="browse")
        for cid, title, width in columns:
            anchor = "e" if cid == "n" else "w"
            tv.heading(cid, text=title, anchor=anchor)
            tv.column(cid, width=width, minwidth=60, anchor=anchor,
                      stretch=(cid == "val"))
        tv.grid(row=0, column=0, sticky="nsew")

        if scroll:
            sb = ttk.Scrollbar(frame, orient="vertical", style="Vertical.TScrollbar", command=tv.yview)
            sb.grid(row=0, column=1, sticky="ns")
            tv.configure(yscrollcommand=sb.set)

        tv.tag_configure("stripe0", background=C["row_a"])
        tv.tag_configure("stripe1", background=C["row_b"])
        tv.tag_configure("missing", foreground=C["err"])
        tv.tag_configure("same", foreground=C["warn"])
        tv.tag_configure("override", foreground=C["text"])
        tv.tag_configure("muted", foreground=C["muted"])

        def on_wheel(event):
            step = -1 if event.delta > 0 else 1
            tv.yview_scroll(step * 3, "units")
            return "break"

        tv.bind("<MouseWheel>", on_wheel)
        return tv

    def _build_context_menu(self):
        self.menu = tk.Menu(self, tearoff=0, bg=C["panel"], fg=C["text"],
                            activebackground=C["sel"], activeforeground="#ffffff",
                            bd=0, font=self.f_small)
        self.menu.add_command(label="复制 key", command=lambda: self._copy("key"))
        self.menu.add_command(label="复制值", command=lambda: self._copy("value"))
        self.menu.add_separator()
        self.menu.add_command(label="把引擎值复制为覆盖", command=self.copy_engine_to_override)
        self.menu.add_command(label="删除覆盖条目", command=self.delete_override)
        self.menu.add_separator()
        self.menu.add_command(label="立即保存", command=self.save_all)

    def _bind_keys(self):
        self.bind("<Control-s>", lambda e: (self.save_all(), "break")[1])
        self.bind("<Control-S>", lambda e: (self.save_all(), "break")[1])
        self.bind("<Control-Return>", lambda e: (self.apply_editor(user=True), "break")[1])
        self.bind("<F5>", lambda e: self.rescan(force=True))
        self.bind("<Control-f>", lambda e: (self.ent_search.focus_set(), "break")[1])
        self.bind("<Control-o>", lambda e: self.open_project_dialog())

    # ------------------------------------------------------------------ scroll sync
    def _on_tree_yscroll(self, first, last):
        self.sb_cmp.set(first, last)
        if getattr(self, "_scroll_guard", False):
            return
        self._scroll_guard = True
        try:
            for tv in (self.tv_game, self.tv_cmp):
                tv.yview_moveto(first)
        finally:
            self._scroll_guard = False

    def _on_scrollbar(self, *args):
        for tv in (self.tv_game, self.tv_cmp):
            tv.yview(*args)

    # ------------------------------------------------------------------ project
    def open_project_dialog(self):
        initial = str(self.project.root) if self.project else str(Path.cwd())
        path = filedialog.askdirectory(title="选择项目根目录 / Game 目录 / Localization 目录",
                                       initialdir=initial, mustexist=True)
        if not path:
            return
        try:
            proj = detect_project(path)
        except ProjectError as exc:
            messagebox.showerror("打开失败", str(exc), parent=self)
            return
        self.set_project(proj)

    def set_project(self, proj: Project):
        if not self._confirm_discard():
            return
        self.project = proj
        langs = proj.languages()
        self.cmb_lang.configure(values=langs)
        if not langs:
            self.cmb_lang.set("")
            self.toast("该项目里没有任何 .json 语言文件", error=True)
            self.lang = ""
        else:
            # default to Chinese on first open, then remember the language the user picked
            if getattr(self, "_lang_picked", False) and self.lang in langs:
                pick = self.lang
            else:
                pick = "zh_CN" if "zh_CN" in langs else ("en" if "en" in langs else langs[0])
            self.lang = pick
            self.cmb_lang.set(pick)
        self._pick_cmp_lang()
        self.backups = BackupManager(self)
        self.load_layers()
        self.rescan(force=True)
        # single-layer mode: there is no engine text to fall back to, so "fill from engine" and "delete override" are pointless
        if proj.two_layer:
            self.btn_engine.state(["!disabled"])
        else:
            self.btn_engine.state(["disabled"])
        self._save_config()
        self.update_title()
        self.toast(f"已打开 {proj.root.name or proj.root}  ·  {'两层' if proj.two_layer else '单层'}  ·  {len(langs)} 种语言")

    def _pick_cmp_lang(self):
        """Second language: English by default, and never the language currently being edited."""
        langs = [l for l in (self.project.languages() if self.project else []) if l != self.lang]
        self.cmb_cmp.configure(values=langs, state="readonly" if langs else "disabled")
        if not langs:
            self.cmp_lang = ""
            self.cmb_cmp.set("")
            return
        if getattr(self, "_cmp_picked", False) and self.cmp_lang in langs:
            pick = self.cmp_lang
        else:
            pick = "en" if "en" in langs else ("zh_CN" if "zh_CN" in langs else langs[0])
        self.cmp_lang = pick
        self.cmb_cmp.set(pick)

    def change_lang(self):
        lang = self.cmb_lang.get()
        if not lang or lang == self.lang:
            return
        self._lang_picked = True
        if self.game_layer and self.game_layer.dirty:
            if not messagebox.askyesno("未保存", "切换语言会丢弃未保存的修改，先保存吗？", parent=self):
                self.cmb_lang.set(self.lang)
                return
            self.save_all()
        self.flush_editor()
        self.lang = lang
        self._pick_cmp_lang()
        self.load_layers()
        self.refresh(reload=False)
        self.update_title()

    def change_cmp_lang(self):
        lang = self.cmb_cmp.get()
        if not lang or lang == self.cmp_lang:
            return
        self._cmp_picked = True
        self.cmp_lang = lang
        self._load_cmp_layers()
        self.refresh(reload=False)

    def _load_cmp_layers(self):
        self.cmp_a = self.cmp_b = None
        if not self.project or not self.cmp_lang:
            return
        if self.project.game_loc:
            self.cmp_a = Layer(self.project.game_loc / f"{self.cmp_lang}.json", f"对比 {self.cmp_lang}")
        if self.project.engine_loc:
            self.cmp_b = Layer(self.project.engine_loc / f"{self.cmp_lang}.json", f"对比 {self.cmp_lang}")
        if self.cmp_a and self.cmp_b and self.cmp_a.path == self.cmp_b.path:
            self.cmp_b = None

    def load_layers(self):
        self.game_layer = self.engine_layer = None
        if not self.project or not self.lang:
            return
        errors = []
        if self.project.game_loc:
            self.game_layer = Layer(self.project.game_loc / f"{self.lang}.json", "覆盖层")
            if self.game_layer.error:
                errors.append(f"覆盖层：{self.game_layer.error}")
        if self.project.engine_loc:
            self.engine_layer = Layer(self.project.engine_loc / f"{self.lang}.json", "引擎层")
            if self.engine_layer.error:
                errors.append(f"引擎层：{self.engine_layer.error}")
        # revert baseline = the override content as loaded (the engine layer is never modified)
        self.baseline = {}
        if self.game_layer:
            for k in self.game_layer.index:
                self.baseline[k] = self.game_layer.get(k)
        self._load_cmp_layers()
        if errors:
            self.toast("  ".join(errors), error=True)

    def rescan(self, force: bool = False):
        if not self.project:
            return
        known = set()
        for layer in (self.game_layer, self.engine_layer, self.cmp_a, self.cmp_b):
            if layer:
                known.update(layer.index.keys())
        self.refs, self.dynamic_refs, scanned = self.project.scan_refs(known, force=force)
        self.ref_counts = self.project._ref_count
        self.refresh(reload=False)
        self.update_title()

    # ------------------------------------------------------------------ data
    # -- the two lookup rules ------------------------------------------------
    # current language: the override when present, otherwise the engine text (this is what the game really shows)
    # second language: same "override first, engine fallback" rule, read-only, never written
    def _row_text(self, key: str):
        """Returns (override value, engine value, effective text, whether it came from the engine fallback)."""
        gv = self.game_layer.get(key) if self.game_layer else MISS
        ev = self.engine_layer.get(key) if self.engine_layer else MISS
        if gv is not MISS:
            return gv, ev, gv, False
        if ev is not MISS:
            return gv, ev, ev, bool(self.engine_layer)
        return MISS, MISS, MISS, False

    def _cmp_text(self, key: str) -> Any:
        for layer in (self.cmp_a, self.cmp_b):
            if layer and layer.has(key):
                return layer.get(key)
        return MISS

    def _status_of(self, key: str) -> str:
        gv, ev, shown, fallback = self._row_text(key)
        if shown is MISS:
            return "refonly"
        if fallback:
            return "fallback"
        if gv is not MISS and ev is not MISS and gv == ev:
            return "same"
        return "override"

    def _filter_ok(self, key: str, mode: str) -> bool:
        g = bool(self.game_layer and self.game_layer.has(key))
        e = bool(self.engine_layer and self.engine_layer.has(key))
        c = self._cmp_text(key) is not MISS
        r = key in self.refs
        if mode == "全部 key":
            return True
        if mode == "覆盖层缺（显示引擎原文）":
            return not g
        if mode == "第二语言缺文本":
            return not c
        if mode == "覆盖层与引擎同值（冗余）":
            return g and e and self.game_layer.get(key) == self.engine_layer.get(key)
        if mode == "仅覆盖层有（引擎层没有）":
            return g and not e and self.engine_layer is not None
        if mode == "代码引用但没有任何文本":
            return r and not g and not e
        if mode == "只看被代码引用的 key":
            return r
        return True

    def refresh(self, reload: bool = False):
        if reload and self.project and self.lang:
            self.load_layers()
        self._rebuild_keys()
        self._render()

    def _rebuild_keys(self):
        keys, seen = [], set()
        for layer in (self.game_layer, self.engine_layer, self.cmp_a, self.cmp_b):
            if layer:
                for k in layer.index:
                    if k not in seen:
                        seen.add(k)
                        keys.append(k)
        for k in self.refs:
            if k not in seen:
                seen.add(k)
                keys.append(k)
        keys.sort(key=lambda s: s.lower())
        self.all_keys = keys

    def _render(self):
        for tv in (self.tv_game, self.tv_cmp, self.tv_refs):
            tv.delete(*tv.get_children())
        self.rows, self.row_pos = [], {}

        query = self._search_text().lower()
        mode = self.cmb_filter.get() or FILTERS[0]

        for key in self.all_keys:
            gv, ev, shown, is_fb = self._row_text(key)
            cmp_v = self._cmp_text(key)
            refs = self.refs.get(key, [])
            if not self._filter_ok(key, mode):
                continue
            if query:
                hay = key.lower()
                if query not in hay and query not in preview_value(shown, 4000).lower() \
                        and query not in preview_value(cmp_v, 4000).lower():
                    continue

            idx = len(self.rows)
            self.rows.append(key)
            self.row_pos[key] = idx
            iid = f"r{idx}"
            stripe = "stripe0" if idx % 2 == 0 else "stripe1"
            status = self._status_of(key)
            if status == "refonly":
                tags = (stripe, "missing")
            elif status == "same":
                tags = (stripe, "same")
            elif status == "fallback":
                tags = (stripe, "muted")
            else:
                tags = (stripe, "override")

            self.tv_game.insert("", "end", iid=iid,
                                values=(key, preview_value(shown)), tags=tags)
            self.tv_cmp.insert("", "end", iid=iid,
                               values=(key, preview_value(cmp_v)),
                               tags=(stripe, "muted") if cmp_v is MISS else (stripe,))
            if refs:
                self.tv_refs.insert("", "end", iid=iid,
                                    values=(key, self.ref_counts.get(key, len(refs))),
                                    tags=(stripe,))

        per = getattr(self.project, "_per_root", {}) if self.project else {}
        breakdown = " / ".join(f"{k} {len(v)}" for k, v in per.items())
        scanned = self.project._scanned if self.project else 0
        self._elastic(self.lbl_refs,
                      f"代码引用   {len(self.refs)}   ·   {breakdown or '未找到代码'}   ·   {scanned} lua")

        g_suffix = "" if (self.game_layer and self.game_layer.exists) else "   ·   新文件"
        if self.project and not self.project.two_layer:
            self._elastic(self.lbl_game, f"本地化文件   {self.lang or '—'}.json{g_suffix}")
        else:
            self._elastic(self.lbl_game, f"覆盖层   Game/Localization/{self.lang}.json{g_suffix}")
        self.tv_game.heading("val", text=f"{self.lang} 覆盖值 / 引擎原文")

        if not self.cmp_lang:
            self._elastic(self.lbl_cmp, "没有第二门语言")
            self.tv_cmp.heading("val", text="—")
        else:
            existing = [l for l in (self.cmp_a, self.cmp_b) if l and l.exists]
            pick = existing[0] if existing else (self.cmp_a or self.cmp_b)
            c_suffix = "" if existing else "   ·   缺失"
            name = pick.path.name if pick else f"{self.cmp_lang}.json"
            self._elastic(self.lbl_cmp, f"第二语言   {name}{c_suffix}")
            self.tv_cmp.heading("val", text=f"{self.cmp_lang} 对照")

        extra = f"   ·   {len(self.dynamic_refs)} 处动态 key" if self.dynamic_refs else ""
        self._extra_stats = extra
        self._refresh_stats()

        if self.editor_key and self.editor_key in self.row_pos:
            self._select_iid(self.row_pos[self.editor_key])
        elif self.rows:
            self._select_iid(0)
        else:
            self._clear_editor()
        self.update_title()

    # ------------------------------------------------------------------ selection
    def _stats_tip(self) -> str:
        """Status-bar tooltip: lists the dynamic keys that static analysis cannot resolve."""
        if not self.dynamic_refs:
            return ""
        lines = ["动态拼接的 key（静态扫描无法展开，需要人工核对）："]
        lines += ["  " + d for d in self.dynamic_refs[:20]]
        if len(self.dynamic_refs) > 20:
            lines.append(f"  … 共 {len(self.dynamic_refs)} 处")
        return "\n".join(lines)

    def _refresh_stats(self):
        """Counts are computed over all keys, unaffected by filter/search, so the numbers follow every edit."""
        n_all = len(self.all_keys)
        missing_g = fallback = same = refonly = missing_cmp = 0
        for key in self.all_keys:
            gv, ev, shown, is_fb = self._row_text(key)
            if gv is MISS:
                missing_g += 1
            if is_fb:
                fallback += 1
            if shown is MISS:
                if key in self.refs:
                    refonly += 1
            elif gv is not MISS and ev is not MISS and gv == ev:
                same += 1
            if self._cmp_text(key) is MISS:
                missing_cmp += 1
        cmp_part = f"{self.cmp_lang} 缺 {missing_cmp}  ·  " if self.cmp_lang else ""
        extra = getattr(self, "_extra_stats", "")
        text = (f"共 {n_all} keys  ·  覆盖层缺 {missing_g}（回退引擎 {fallback}）  ·  "
                f"{cmp_part}与引擎同值 {same}  ·  "
                f"代码引用但无文本 {refonly}  ·  当前列表 {len(self.rows)}{extra}")
        if self.backups.last_time:
            text += f"   ·   上次备份 {self.backups.last_time:%H:%M:%S}"
        self.lbl_stats.configure(text=text)

    def _select_iid(self, idx: int):
        iid = f"r{idx}"
        self._syncing = True
        try:
            for tv in (self.tv_game, self.tv_cmp, self.tv_refs):
                if tv.exists(iid):
                    tv.selection_set(iid)
                    tv.focus(iid)
                    tv.see(iid)
            self.load_editor(self.rows[idx])
        finally:
            self._syncing = False

    def _on_tree_select(self, tree):
        if self._syncing:
            return
        sel = tree.selection()
        if not sel:
            return
        iid = sel[0]
        try:
            idx = int(iid[1:])
        except ValueError:
            return
        if not (0 <= idx < len(self.rows)):
            return
        if self.rows[idx] == self.editor_key:
            return          # selection event fired by the code itself - ignore the loop
        self._select_iid(idx)

    # ------------------------------------------------------------------ editor
    def _clear_editor(self):
        self.editor_key = None
        self._editor_orig = MISS
        self.lbl_key.configure(text="未选择 key")
        self._meta_full = ""
        self.lbl_meta.configure(text="")
        self.lbl_hint.configure(text="")
        self._set_text("")

    def _render_meta(self):
        """Trims to the label's current width so the text never runs into the buttons on the right."""
        full = getattr(self, "_meta_full", "")
        if not full:
            self.lbl_meta.configure(text="")
            return
        width = self.lbl_meta.winfo_width()
        budget = max(24, int((width - 10) / 7.2)) if width > 60 else 80
        self.lbl_meta.configure(text=clip_text(full, budget))

    def _set_text(self, value: str):
        self.txt.configure(state="normal")
        self.txt.delete("1.0", "end")
        self.txt.insert("1.0", value)
        self.txt.edit_modified(False)
        self.txt.edit_reset()

    def _editor_value(self):
        """Parses the editor content into a value; returns (ok, value)."""
        text = self.txt.get("1.0", "end-1c")
        if self.edit_mode == "text":
            return True, text
        if not text.strip():
            return False, "JSON 不能为空"
        try:
            return True, json.loads(text)
        except json.JSONDecodeError as exc:
            return False, f"JSON 不合法：第 {exc.lineno} 行 {exc.msg}"

    def _current_value(self, key: str) -> Any:
        for layer in (self.game_layer, self.engine_layer):
            if layer and layer.has(key):
                return layer.get(key)
        return MISS

    def load_editor(self, key: str):
        if key == self.editor_key:
            return
        self.flush_editor()
        self.editor_key = key
        gv, ev, value, from_engine = self._row_text(key)

        self._editor_orig = value
        if isinstance(value, str):
            self.edit_mode = "text"
            self.btn_mode.configure(text="JSON")
            self._set_text(value)
        else:
            self.edit_mode = "json"
            self.btn_mode.configure(text="文本")
            self._set_text("" if value is MISS else json.dumps(value, ensure_ascii=False, indent=2))

        self.lbl_key.configure(text=clip_text(key, 42))

        # meta info
        bits = []
        if gv is not MISS and ev is not MISS:
            bits.append("覆盖层覆盖引擎" if gv != ev else "覆盖层与引擎同值")
        elif gv is not MISS:
            bits.append("仅覆盖层有")
        elif ev is not MISS:
            bits.append("覆盖层为空 · 显示引擎原文")
        else:
            bits.append("⚠ 代码引用但没有任何文本")
        if self.cmp_lang:
            cmp_v = self._cmp_text(key)
            bits.append(f"对比 {self.cmp_lang} " + ("缺" if cmp_v is MISS else "有值"))
        if isinstance(value, list):
            bits.append(f"数组 {len(value)} 项")
        elif isinstance(value, dict):
            bits.append("对象")
        elif isinstance(value, (int, float)) and not isinstance(value, bool):
            bits.append("数字")
        refs = self.refs.get(key, [])
        if refs:
            bits.append("引用 " + "、".join(refs[:3]) + ("…" if len(refs) > 3 else ""))
        self._meta_full = "   ·   ".join(bits)
        self._render_meta()

        hint = ""
        if from_engine:
            hint = "覆盖层没有这个 key：编辑框里是引擎原文，修改后会作为覆盖层条目保存。"
        if self.edit_mode == "json":
            hint = "非字符串值：JSON 模式，改完整 JSON（数组请保留方括号）。点右上「文本」可切换回纯文本编辑。"
        elif "\n" in (value if isinstance(value, str) else ""):
            hint = "多行文本按原样保存；列表里的 ↵ 只是换行预览，不会写进文件。"
        # Dialogue lines starting with "* " (Undertale battle/narration lines) are easy to mistake
        # for markers added by the editor, so say so explicitly to keep them from being deleted.
        if isinstance(value, str) and re.search(r"(?m)^\*", value):
            hint = "行首 * 是游戏原文的台词标记，属于文本内容、请保留。"
        self.lbl_hint.configure(text=hint)

        self._update_mode_button()

    def _update_mode_button(self):
        self.btn_mode.configure(text="JSON" if self.edit_mode == "text" else "文本")

    def toggle_edit_mode(self):
        if self.editor_key is None:
            return
        text = self.txt.get("1.0", "end-1c")
        if self.edit_mode == "text":
            self.edit_mode = "json"
            self._set_text(json.dumps(text, ensure_ascii=False, indent=2))
            self.lbl_hint.configure(text="JSON 模式：字符串已经加好引号，注意转义。")
        else:
            try:
                val = json.loads(text)
            except json.JSONDecodeError as exc:
                self.lbl_hint.configure(text=f"⚠ 当前内容不是合法 JSON（第 {exc.lineno} 行），无法切回文本")
                return
            if isinstance(val, str):
                self.edit_mode = "text"
                self._set_text(val)
                self.lbl_hint.configure(text="")
            else:
                self.lbl_hint.configure(text="⚠ 该值不是字符串，只能留在 JSON 模式")
                return
        self._update_mode_button()

    def _on_text_modified(self, event=None):
        if self.txt.edit_modified():
            self.txt.edit_modified(False)

    def _on_search_typed(self, event=None):
        if self._search_job:
            self.after_cancel(self._search_job)
        self._search_job = self.after(180, lambda: self.refresh(reload=False))

    # -- apply edits ---------------------------------------------------------
    @property
    def edit_layer(self) -> Optional[Layer]:
        """The only write target: the override layer (in single-layer mode, the Localization dir that was opened)."""
        return self.game_layer

    def apply_editor(self, user: bool = False):
        key = self.editor_key
        if key is None:
            return False
        layer = self.edit_layer
        if layer is None:
            if user:
                self.toast("没有可写入的覆盖层", error=True)
            return False

        ok, value = self._editor_value()
        if not ok:
            self.lbl_hint.configure(text=f"⚠ {value}，未写入")
            if user:
                self.toast(f"{value}，未写入", error=True)
            return False

        # Skip no-op writes: opening or tabbing away from a key must not create a redundant override entry
        orig = getattr(self, "_editor_orig", MISS)
        if orig is not MISS and value == orig:
            self.lbl_hint.configure(text="")
            return False

        old = layer.get(key, MISS)
        if old is MISS:
            layer.add(key, value)
        else:
            layer.set(key, value)
        self._editor_orig = value

        self._refresh_row(key)
        self._refresh_stats()
        self.update_title()
        if user:
            self.toast(f"已写入{layer.label}（内存）· Ctrl+S 存盘")
        self.lbl_hint.configure(text="")
        return True

    def _refresh_row(self, key: str):
        idx = self.row_pos.get(key)
        if idx is None:
            return
        iid = f"r{idx}"
        gv, ev, shown, _fb = self._row_text(key)
        cmp_v = self._cmp_text(key)
        status = self._status_of(key)
        stripe = "stripe0" if idx % 2 == 0 else "stripe1"
        tag = {"refonly": "missing", "same": "same", "fallback": "muted"}.get(status, "override")
        if self.tv_game.exists(iid):
            self.tv_game.item(iid, values=(key, preview_value(shown)), tags=(stripe, tag))
        if self.tv_cmp.exists(iid):
            ct = (stripe, "muted") if cmp_v is MISS else (stripe,)
            self.tv_cmp.item(iid, values=(key, preview_value(cmp_v)), tags=ct)

    def flush_editor(self):
        if self.editor_key is None:
            return
        self.apply_editor(user=False)

    def fill_from_engine(self):
        key = self.editor_key
        if not key or not self.engine_layer:
            return
        ev = self.engine_layer.get(key)
        if ev is MISS:
            self.toast("引擎层没有这个 key", error=True)
            return
        self._set_text(ev if isinstance(ev, str) else json.dumps(ev, ensure_ascii=False, indent=2))
        self.edit_mode = "text" if isinstance(ev, str) else "json"
        self._update_mode_button()
        self.toast("已填入引擎层原文，可直接改写")

    def revert_key(self):
        key = self.editor_key
        if not key:
            return
        layer = self.edit_layer
        if layer is None:
            return
        base = self.baseline.get(key, MISS)
        if base is MISS:
            if layer.has(key):
                layer.delete(key)
        elif layer.get(key, MISS) != base:
            layer.set(key, base)
        self.load_editor_force(key)

    def load_editor_force(self, key: str):
        self.editor_key = None
        self._refresh_row(key)
        self._refresh_stats()
        self.load_editor(key)
        self.toast("已还原到载入时的值")

    def delete_override(self):
        key = self.editor_key
        layer = self.edit_layer
        if not key or not layer or not layer.has(key):
            self.toast("覆盖层里没有这个 key", error=True)
            return
        layer.delete(key)
        self._refresh_row(key)
        self._refresh_stats()
        self.editor_key = None
        self.load_editor(key)
        self.update_title()
        self.toast("已从覆盖层删除（Ctrl+S 存盘）")

    def copy_engine_to_override(self):
        key = self.editor_key
        if not key or not self.game_layer or not self.engine_layer:
            return
        ev = self.engine_layer.get(key)
        if ev is MISS:
            return
        self.game_layer.set(key, ev)
        self._refresh_row(key)
        self.editor_key = None
        self.load_editor(key)
        self.toast("已复制为覆盖条目（Ctrl+S 存盘）")

    def _copy(self, what: str):
        key = self.editor_key
        if not key:
            return
        if what == "key":
            text = key
        else:
            val = self._current_value(key)
            text = "" if val is MISS else (val if isinstance(val, str) else json.dumps(val, ensure_ascii=False))
        self.clipboard_clear()
        self.clipboard_append(text)
        self.toast("已复制")

    def _tree_menu(self, event):
        tv = event.widget
        iid = tv.identify_row(event.y)
        if iid:
            tv.selection_set(iid)
            self._on_tree_select(tv)
        self.menu.tk_popup(event.x_root, event.y_root)

    def _placeholder(self, entry: tk.Entry, hint: str):
        """Placeholder text shown when the entry field is empty."""
        entry._ph = True
        entry.insert(0, hint)
        entry.configure(fg=C["dim"])

        def on_in(_=None):
            if getattr(entry, "_ph", False):
                entry._ph = False
                entry.delete(0, "end")
                entry.configure(fg=C["text"])

        def on_out(_=None):
            if not entry.get().strip():
                entry._ph = True
                entry.delete(0, "end")
                entry.insert(0, hint)
                entry.configure(fg=C["dim"])

        entry.bind("<FocusIn>", on_in, add="+")
        entry.bind("<FocusOut>", on_out, add="+")

    def _search_text(self) -> str:
        return "" if getattr(self.ent_search, "_ph", False) else self.ent_search.get().strip()

    def _elastic(self, label, text: str):
        """Trims heading text to the widget's current width, ending with an ellipsis when it does not fit."""
        label._full = text
        width = label.winfo_width()
        budget = max(16, int((width - 14) / 7.2)) if width > 60 else len(text)
        label.configure(text=clip_text(text, budget))

    def _widget_tip(self, widget, textfunc):
        """Attaches a hover tooltip to a plain widget (long text inside trees has its own tooltip)."""
        state = {"win": None}

        def hide(_=None):
            if state["win"] is not None:
                state["win"].destroy()
                state["win"] = None

        def show(_=None):
            text = textfunc()
            if not text:
                return
            hide()
            win = tk.Toplevel(widget)
            win.wm_overrideredirect(True)
            win.attributes("-topmost", True)
            tk.Label(win, text=text, justify="left", bg="#0e1015", fg=C["text"],
                     font=self.f_small, padx=8, pady=5, relief="solid", bd=1,
                     wraplength=620).pack()
            win.wm_geometry(f"+{widget.winfo_rootx() + 8}+{widget.winfo_rooty() + widget.winfo_height() + 4}")
            state["win"] = win

        widget.bind("<Enter>", show, add="+")
        widget.bind("<Leave>", hide, add="+")

    def _attach_tooltip(self, tv):
        tip = {"win": None, "iid": None}

        def hide(_=None):
            if tip["win"] is not None:
                tip["win"].destroy()
                tip["win"] = None
            tip["iid"] = None

        def show(iid, x, y, text):
            hide()
            win = tk.Toplevel(tv)
            win.wm_overrideredirect(True)
            win.attributes("-topmost", True)
            lbl = tk.Label(win, text=text, justify="left", bg="#0e1015", fg=C["text"],
                           font=self.f_small, padx=8, pady=5, relief="solid", bd=1,
                           wraplength=520)
            lbl.pack()
            win.wm_geometry(f"+{x + 16}+{y + 18}")
            tip["win"] = win
            tip["iid"] = iid

        def motion(event):
            iid = tv.identify_row(event.y)
            if iid != tip["iid"]:
                hide()
                if not iid:
                    return
                try:
                    idx = int(iid[1:])
                except ValueError:
                    return
                if idx >= len(self.rows):
                    return
                key = self.rows[idx]
                _gv, _ev, shown, _fb = self._row_text(key)
                cmp_v = self._cmp_text(key)
                cur_s = "" if shown is MISS else (shown if isinstance(shown, str) else json.dumps(shown, ensure_ascii=False))
                cmp_s = "" if cmp_v is MISS else (cmp_v if isinstance(cmp_v, str) else json.dumps(cmp_v, ensure_ascii=False))
                if not any(len(s) > 42 or "\n" in s for s in (cur_s, cmp_s)):
                    return
                parts = [f"key   {key}"]
                if cur_s:
                    parts.append(f"{self.lang}   " + cur_s)
                if cmp_s:
                    parts.append(f"{self.cmp_lang or '对比'}   " + cmp_s)
                show(iid, event.x_root, event.y_root, "\n".join(parts))

        tv.bind("<Motion>", motion, add="+")
        tv.bind("<Leave>", hide, add="+")

    # ------------------------------------------------------------------ save / backup
    def save_all(self):
        if not self.project:
            return
        self.flush_editor()
        saved = []
        layer = self.edit_layer
        if layer and layer.dirty:
            try:
                self.backups.snapshot(reason="presave")
                layer.save()
                saved.append(layer.path.name + ("（新建）" if not layer.exists else ""))
            except OSError as exc:
                messagebox.showerror("保存失败", f"{layer.path}\n{exc}", parent=self)
                return
        if saved:
            self.baseline = {}
            if self.game_layer:
                for k in self.game_layer.index:
                    self.baseline[k] = self.game_layer.get(k)
            self.toast(f"已保存 {', '.join(saved)}   ·   F2 可在游戏内热重载")
            self.refresh(reload=False)
        else:
            self.toast("没有需要保存的修改")
        self.update_title()

    def _dirty_snapshots(self) -> Dict[str, str]:
        """Also folds unsaved edits into the backup, so forgetting Ctrl+S before a crash is survivable."""
        extra: Dict[str, str] = {}
        layer = self.edit_layer
        if layer and layer.dirty:
            extra[f"Game_{self.lang}.unsaved.json"] = layer.dumps()
        return extra

    def do_backup(self, force: bool = False):
        target = self.backups.snapshot(reason="auto", force=force, extra_texts=self._dirty_snapshots())
        if target is not None:
            stamp = datetime.now().strftime("%H:%M:%S")
            extra = "（含未存盘修改）" if self._dirty_snapshots() else ""
            self.toast(f"已备份{extra} → {target.parent.name}/{target.name}  {stamp}")
            self._refresh_stats()
        elif force:
            self.toast("内容没有变化，跳过备份")

    def _backup_tick(self):
        try:
            if self.project:
                self.do_backup()
        except Exception:
            traceback.print_exc()
        finally:
            self.after(BACKUP_INTERVAL_MS, self._backup_tick)

    def open_backup_folder(self):
        if not self.project:
            return
        path = self.project.backup_root
        path.mkdir(parents=True, exist_ok=True)
        try:
            os.startfile(path)  # type: ignore[attr-defined]
        except Exception:
            self.clipboard_clear()
            self.clipboard_append(str(path))
            self.toast("已复制备份路径")

    # ------------------------------------------------------------------ misc
    def toast(self, text: str, error: bool = False):
        self.lbl_toast.configure(text=text, fg=C["err"] if error else C["ok"])
        if self.toast_job:
            self.after_cancel(self.toast_job)
        self.toast_job = self.after(6000, lambda: self.lbl_toast.configure(text=""))

    def update_title(self):
        if not self.project:
            self.title(APP_TITLE)
            self.lbl_project.configure(text="未打开项目")
            return
        dirty = bool(self.edit_layer and self.edit_layer.dirty)
        mode = "两层" if self.project.two_layer else "单层"
        pair = f"{self.lang} ↔ {self.cmp_lang}" if self.cmp_lang else self.lang
        self.title(f"{APP_TITLE} — {self.project.root.name}  [{mode}]  {pair}{' *' if dirty else ''}")
        self.lbl_project.configure(text=f"{clip_text(str(self.project.root), 54)}   ·   {mode}")
        self._project_tip = str(self.project.root) + (
            "\n" + "\n".join(self.project.notes) if self.project.notes else "")

    def _confirm_discard(self) -> bool:
        dirty = bool(self.edit_layer and self.edit_layer.dirty)
        if not dirty:
            return True
        ans = messagebox.askyesnocancel("未保存的修改", "当前有未保存的修改，是否先保存？", parent=self)
        if ans is None:
            return False
        if ans:
            self.save_all()
        return True

    def _save_config(self):
        try:
            data = {}
            if CONFIG_PATH.exists():
                data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
            if self.project:
                data["last_project"] = str(self.project.root.absolute())
            geo = self.geometry()
            if _geometry_ok(geo):
                data["geometry"] = geo
            CONFIG_PATH.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        except Exception:
            pass

    def on_close(self):
        self.flush_editor()
        if not self._confirm_discard():
            return
        try:
            self._save_config()
        except Exception:
            pass
        self.destroy()


# --------------------------------------------------------------------------- entry point
def load_config() -> dict:
    try:
        return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    except Exception:
        return {}


def _geometry_ok(geo: str, min_w: int = 800, min_h: int = 500) -> bool:
    """Keeps 1x1 style window sizes out of the saved config."""
    try:
        size = geo.split("+")[0]
        w, h = (int(x) for x in size.split("x"))
        return w >= min_w and h >= min_h
    except Exception:
        return False


def main(argv: List[str]) -> int:
    # Windows high DPI
    if sys.platform == "win32":
        try:
            from ctypes import windll
            windll.shcore.SetProcessDpiAwareness(1)
        except Exception:
            pass

    cfg = load_config()
    arg_project = None
    selftest = "--selftest" in argv
    for i, a in enumerate(argv[1:], 1):
        if a in ("--project", "-p") and i + 1 < len(argv):
            arg_project = argv[i + 1]
        elif not a.startswith("-") and arg_project is None and i > 0:
            arg_project = a

    project = None
    candidates = []
    if arg_project:
        candidates.append(arg_project)
    if cfg.get("last_project"):
        candidates.append(cfg["last_project"])
    candidates.append(str(Path.cwd()))

    for cand in candidates:
        try:
            project = detect_project(cand)
            break
        except Exception:
            continue

    app = App(project=project)
    if cfg.get("geometry") and not selftest and _geometry_ok(cfg["geometry"]):
        try:
            app.geometry(cfg["geometry"])
        except Exception:
            pass

    if selftest:
        def dump():
            print("— selftest —")
            print("project:", app.project.root if app.project else None,
                  "two_layer:", app.project.two_layer if app.project else None)
            print("lang:", app.lang, "↔", app.cmp_lang, "keys:", len(app.all_keys), "rows:", len(app.rows),
                  "refs:", len(app.refs), "dynamic:", len(app.dynamic_refs))
            print("game layer:", app.game_layer.path if app.game_layer else None,
                  "exists:", app.game_layer.exists if app.game_layer else None)
            print("engine layer:", app.engine_layer.path if app.engine_layer else None,
                  "keys:", len(app.engine_layer.index) if app.engine_layer else None)
            print("cmp layer:", app.cmp_a.path if app.cmp_a else None,
                  "exists:", app.cmp_a.exists if app.cmp_a else None)
            if app.rows:
                app._select_iid(0)
                print("editor key:", app.editor_key)
                print("editor text:", repr(app.txt.get("1.0", "end-1c"))[:80])
                print("editor meta:", app.lbl_meta.cget("text"))
            print("stats:", app.lbl_stats.cget("text"))
            print("refs header:", app.lbl_refs.cget("text"))
            print("geometry trees:", app.tv_game.winfo_width(), app.tv_cmp.winfo_width(),
                  "refs:", app.tv_refs.winfo_width())
            print("window:", app.geometry(), "| screen:", app.winfo_screenwidth(), "x", app.winfo_screenheight(),
                  "| scaling:", round(float(app.tk.call("tk", "scaling")), 2))
            for name, w in (("body", app.tv_game), ("editor", app.txt)):
                print(name, "mapped:", w.winfo_ismapped())
            app.after(300, app.destroy)

        app.after(700, dump)
        app.mainloop()
        return 0

    app.mainloop()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
