#!/usr/bin/env python3
"""Best-effort Swift *syntax* check using the tree-sitter Swift grammar.

This is NOT a compiler: it only finds parse errors (unbalanced braces, broken
expressions, typos in keywords). Type errors still need `swift build` / Xcode.
Useful in environments without a Swift toolchain (e.g. Linux CI sandboxes).

    pip install tree-sitter tree-sitter-swift
    python3 tools/lint/swift_syntax_check.py ios/
"""
import sys
from pathlib import Path

import tree_sitter_swift
from tree_sitter import Language, Parser

LANG = Language(tree_sitter_swift.language())
parser = Parser(LANG)


def errors(node, out):
    if node.type == "ERROR" or node.is_missing:
        out.append(node)
        return  # children of an ERROR are noise
    for child in node.children:
        errors(child, out)


def main(paths):
    files = []
    for p in map(Path, paths or ["ios"]):
        files += [p] if p.suffix == ".swift" else sorted(p.rglob("*.swift"))
    bad = 0
    for f in files:
        src = f.read_bytes()
        tree = parser.parse(src)
        found = []
        errors(tree.root_node, found)
        for n in found:
            bad += 1
            line = n.start_point[0] + 1
            snippet = src.splitlines()[n.start_point[0]].decode(errors="replace").strip()
            kind = "missing " + n.type if n.is_missing else "syntax error"
            print(f"{f}:{line}:{n.start_point[1] + 1}: {kind}: {snippet[:120]}")
    print(f"checked {len(files)} files, {bad} issue(s)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
