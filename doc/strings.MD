# STRINGS(1)

## NAME

**strings** — extract printable character sequences from files or standard input

## SYNOPSIS

**strings** [**-n** *len*] [*file* ...]

## DESCRIPTION

**strings** scans input streams for contiguous sequences of printable characters and outputs each qualifying sequence followed by a carriage return and line feed (`CR` `LF`, bytes `13` and `10`) to standard output (`fd 1`).

A byte is treated as printable if it is a horizontal tab (`$09`) or an ASCII character in the range `$20` through `$7E` inclusive. Any byte outside that range terminates the current character run. If the run contains at least *len* characters, the run is terminated with `CR` `LF`; if it contains fewer than *len* characters, the buffered characters are discarded.

When one or more *file* operands are supplied, **strings** processes each argument in order. A single dash (`-`) reads from standard input (`fd 0`) at that point in the argument list. If no *file* operands are given, **strings** reads from standard input (`fd 0`).

## OPTIONS

* **-n** *len* (or **-n***len*)
Set the minimum character run length to *len*. The value must be a positive decimal integer (`1` through `MIN_RUN`, where `MIN_RUN` defaults to `4` in the 512-byte buffer build).



## OPERANDS

* *file*
Path to an input file opened read-only (`O_RDONLY`). Passing `-` selects standard input (`fd 0`) for that operand.

## EXIT STATUS

* **0**
All input streams were processed and flushed to standard output without error.
* **1**
An invalid option or argument was passed, a file could not be opened, or a read/write I/O error occurred.

## DIAGNOSTICS

Error messages are written to standard error (`fd 2`):

* `strings: usage: strings [-n len] [file ...]`
* `strings: open failed`
* `strings: i/o error`

## NOTES

* Output lines are delimited by `CR` (`$0D`) followed by `LF` (`$0A`) rather than bare `LF`.
* When multiple files are provided, **strings** reports open or I/O errors to standard error, closes any opened non-zero file descriptor, continues to remaining arguments, and exits with status `1` after flushing buffered output.
