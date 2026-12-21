#!/usr/bin/env python3
"""Independent JSON Schema validator for Reku rakuast-json-1 documents.

Uses the third-party `jsonschema` library (Draft 2020-12), not Reku's own
hand-written checks. Exit codes: 0 valid, 1 schema violation, 2 usage/parse
error, 3 python `jsonschema` package unavailable.
"""
import argparse
import json
import pathlib
import sys

try:
    from jsonschema import Draft202012Validator
except ImportError:  # pragma: no cover - environment guard
    print("python package 'jsonschema' is not available", file=sys.stderr)
    sys.exit(3)


def main() -> int:
    root = pathlib.Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser(description="Validate rakuast-json documents")
    ap.add_argument(
        "--schema",
        default=str(root / "docs" / "rakuast-json-v1.schema.json"),
        help="path to the JSON Schema file",
    )
    ap.add_argument("files", nargs="+", help="JSON files to validate ('-' for stdin)")
    args = ap.parse_args()

    try:
        schema = json.loads(pathlib.Path(args.schema).read_text(encoding="utf-8"))
    except OSError as exc:
        print(f"cannot read schema: {exc}", file=sys.stderr)
        return 2
    validator = Draft202012Validator(schema)

    failed = False
    for name in args.files:
        try:
            if name == "-":
                doc = json.load(sys.stdin)
            else:
                doc = json.loads(pathlib.Path(name).read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            print(f"ERROR {name}: {exc}", file=sys.stderr)
            return 2
        errors = sorted(validator.iter_errors(doc), key=lambda e: list(e.path))
        if errors:
            failed = True
            print(f"INVALID {name}: {len(errors)} error(s)")
            for err in errors[:10]:
                where = ".".join(str(p) for p in err.absolute_path) or "<root>"
                print(f"  - {where}: {err.message}")
        else:
            print(f"OK {name}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
