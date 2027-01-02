#!/usr/bin/env python3
import argparse
import re
import sys
from pathlib import Path

ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
FAILURE = re.compile(
    r"\b(fail(?:ure|ed)?|error|exception|assert(?:ion)?|halted|timeout|"
    r"unimplemented|undefined symbol|duplicate|rel8|enomem|einval|"
    r"not reached|sh:\s*not found)\b",
    re.IGNORECASE,
)
FIELD_PATTERNS = {
    "cpu": (
        r"^\s*[\"']?cpu[\"']?\s*[:=]\s*(.+?)\s*$",
        r"\bcpu\s*[:=]\s*([^\r\n,;]+)",
    ),
    "pc": (
        r"^\s*[\"']?(?:pc|program\s+counter)[\"']?\s*[:=]\s*(.+?)\s*$",
        r"\bpc\s*[:=]\s*(\$[0-9a-fA-F]+|0x[0-9a-fA-F]+|\d+)",
    ),
    "last-opcodes": (
        r"^\s*[\"']?(?:last[-_ ]?opcodes?|last[-_ ]?ops?|opcodes?)[\"']?\s*[:=]\s*(.+?)\s*$",
        r"\blast[-_ ]?opcodes?\s*[:=]\s*([^\r\n]+)",
    ),
}


def clean(line):
    return ANSI.sub("", line).replace("\x00", "").strip()


def field(text, name):
    for pattern in FIELD_PATTERNS[name]:
        match = re.search(pattern, text, re.IGNORECASE | re.MULTILINE)
        if match:
            return clean(match.group(1))[:180]
    return None


def compact_events(lines, limit):
    events = []
    for number, line in lines:
        if FAILURE.search(line) or re.search(r"\b[PQCLRUVMESF]\d+=-?[1-9]\d*\b", line):
            events.append((number, line[:180]))
    if len(events) <= limit:
        return events
    first = limit // 2
    return events[:first] + events[-(limit - first):]


def distill(text, source, max_lines):
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    lines = [clean(line) for line in normalized.split("\n")]
    nonempty = [(i + 1, line) for i, line in enumerate(lines) if line]
    result = [
        "CP/Mensch emulator failure summary",
        "source: " + source,
        "raw-lines: " + str(len(lines)),
        "status: " + ("failure-marker" if FAILURE.search(normalized) else "no-failure-marker"),
    ]
    values = {name: field(normalized, name) for name in FIELD_PATTERNS}
    opcode = re.search(
        r"unimplemented\s+opcode\s+(\$[0-9a-fA-F]+|0x[0-9a-fA-F]+)"
        r"\s+at\s+(\$[0-9a-fA-F]+|0x[0-9a-fA-F]+)",
        normalized,
        re.IGNORECASE,
    )
    if opcode:
        if not values["last-opcodes"]:
            values["last-opcodes"] = opcode.group(1)
        if not values["pc"]:
            values["pc"] = opcode.group(2)
    for name in ("cpu", "pc", "last-opcodes"):
        if values[name]:
            result.append(name + ": " + values[name])
    result.append("key-events:")
    event_limit = max(1, min(24, max_lines - len(result) - 8))
    events = compact_events(nonempty, event_limit)
    if events:
        for number, line in events:
            result.append("  " + str(number) + ": " + line)
    else:
        result.append("  (none)")
    result.append("tail:")
    tail_limit = max(0, max_lines - len(result))
    for number, line in nonempty[-tail_limit:] if tail_limit else []:
        result.append("  " + str(number) + ": " + line[:180])
    if len(result) > max_lines:
        result = result[:max_lines - 1] + ["... truncated ..."]
    return "\n".join(result) + "\n"


def main():
    parser = argparse.ArgumentParser(description="Distill a CP/Mensch harness log")
    parser.add_argument("raw", nargs="?", default="-", help="raw log, or - for stdin")
    parser.add_argument("--output", "-o", default=".artifacts/emu_fail/latest.summary")
    parser.add_argument("--max-lines", type=int, default=60)
    parser.add_argument("--stdout", action="store_true")
    args = parser.parse_args()
    if args.max_lines < 12:
        parser.error("--max-lines must be at least 12")
    try:
        if args.raw == "-":
            text = sys.stdin.read()
            source = "stdin"
        else:
            path = Path(args.raw)
            text = path.read_text(encoding="latin1")
            source = str(path)
        output = Path(args.output)
        output.parent.mkdir(parents=True, exist_ok=True)
        summary = distill(text, source, args.max_lines)
        temporary = output.with_name(output.name + ".tmp")
        temporary.write_text(summary, encoding="latin1")
        temporary.replace(output)
    except (OSError, UnicodeError) as error:
        print("distill_emu_fail: " + str(error), file=sys.stderr)
        return 2
    if args.stdout:
        sys.stdout.write(summary)
    else:
        print("distill_emu_fail: wrote %s (%d lines)" % (output, len(summary.splitlines())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
