#!/usr/bin/env python3
"""Non-Raku consumer demo for Reku's rakuast-json-1 bridge.

Reads an AST JSON document (produced by `reku ast dump --format=json`) using
only the Python standard library and queries nodes by type / field / source
text. This proves external tools can consume the flat node array without any
Raku dependency.

Examples:
  python3 tools/ast-query.py doc.json
  python3 tools/ast-query.py doc.json --type Call --field name=say
  python3 tools/ast-query.py doc.json --text 'say' --json
"""
import argparse
import json
import sys


def main() -> int:
    ap = argparse.ArgumentParser(description="Query a rakuast-json-1 document")
    ap.add_argument("file", help="AST JSON file, or '-' for stdin")
    ap.add_argument("--type", default="", help="node type exact or prefix match")
    ap.add_argument("--field", action="append", default=[], help="field filter k=v (repeatable)")
    ap.add_argument("--text", default="", help="case-insensitive node JSON filter")
    ap.add_argument("--limit", type=int, default=0, help="max matches (0 = all)")
    ap.add_argument("--json", action="store_true", help="emit JSON result")
    args = ap.parse_args()

    try:
        if args.file == "-":
            doc = json.load(sys.stdin)
        else:
            with open(args.file, "r", encoding="utf-8") as fh:
                doc = json.load(fh)
    except (OSError, ValueError) as exc:
        print(f"ERROR reading {args.file}: {exc}", file=sys.stderr)
        return 2

    nodes = doc.get("nodes") or []
    filters = []
    for spec in args.field:
        if "=" not in spec:
            print(f"ERROR bad --field (want k=v): {spec}", file=sys.stderr)
            return 2
        k, v = spec.split("=", 1)
        filters.append((k, v))
    text = args.text.lower()
    want_type = args.type

    def type_match(t: str) -> bool:
        if not want_type:
            return True
        full = want_type if want_type.startswith("RakuAST::") else "RakuAST::" + want_type
        return t == full or t.startswith(full + "::")

    matches = []
    for n in nodes:
        if not type_match(str(n.get("type", ""))):
            continue
        fields = n.get("fields") or {}
        ok = True
        for k, v in filters:
            if k not in fields or str(fields[k]) != v:
                ok = False
                break
        if not ok:
            continue
        if text:
            hay = json.dumps(n, ensure_ascii=False).lower()
            if text not in hay:
                continue
        matches.append(
            {
                "id": n.get("id"),
                "type": n.get("type"),
                "range": n.get("range"),
                "fields": fields,
                "parent": n.get("parent"),
            }
        )

    total = len(matches)
    if args.limit > 0:
        matches = matches[: args.limit]
    if args.json:
        print(json.dumps({"schema": "rakuast-query-py-1", "total": total, "count": len(matches), "matches": matches}, ensure_ascii=False, sort_keys=True))
    else:
        for m in matches:
            r = m["range"]
            rs = f"{r['start'][0]}:{r['start'][1]}..{r['end'][0]}:{r['end'][1]}" if r else "-"
            fs = " ".join(f"{k}={m['fields'][k]}" for k in sorted(m["fields"]))
            print(f"[{m['id']}] {m['type']} {rs} {fs}".rstrip())
        print(f"count: {len(matches)} (total: {total})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
