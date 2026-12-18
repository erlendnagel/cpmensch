# NAME

`ar` — archive file manipulator for a65 format

# SYNOPSIS

`ar` `c` *archive* *file1* [*file2* ...]  
`ar` `t` *archive*  
`ar` `x` *archive* [*directory*]  

# DESCRIPTION

The `ar` utility creates, lists, and extracts members from `.a65` archives.
It streams member data in 512-byte chunks. On creation it indexes exports from
recognized `.o65` objects; other files are stored without symbol entries.

The first non-option argument must be one of the operational keys: `c`, `t`, or `x`.

# COMMANDS

`c`
: **Create/Truncate:** Creates a new archive named *archive* containing the specified input files (*file1*, *file2*, ...). If *archive* already exists, it is overwritten. Input file paths are stripped down to their basenames.

`t`
: **Table of Contents:** Displays a list of member filenames stored within *archive* to standard output, each followed by a CRLF.

`x`
: **Extract:** Extracts all member files into *directory*, or the current
working directory if omitted.

# FILE FORMAT

Version 2 integers are little-endian; offsets are absolute byte offsets from
the start of the archive.

1. **Header:** ASCII `a65` (3 bytes), version `2` (1 byte), member count
   (u16), and symbol-index offset (u32).
2. **Members:** each contains a filename length (u8), basename, file size
   (u32), and that many verbatim file bytes.
3. **Symbol index:** each entry contains a nonzero symbol-name length (u8),
   the name, member data offset (u32), and member size (u32). A zero length
   ends the index. Every exported symbol has its own entry.

`ar t` and `ar x` also read version 1 archives, which have a six-byte header
and no symbol index. `ld816` requires version 2 libraries.

# LIMITATIONS & CONSTRAINTS

- Member sizes and archive offsets are u32, subject to filesystem limits.
- Basenames are limited to 40 bytes. Extracted paths must fit in 43 bytes.
- Indexing recognizes the toolchain's single-bank `.o65` object dialect.

# EXIT STATUS

`0`
: Successful completion.

`2`
: Invalid usage, malformed archive/object, or an I/O error. Extraction
rejects member names containing `/`, NUL, or the names `.` and `..`.

# EXAMPLES

Create an archive named `lib.a65` containing two files:
```sh
ar c lib.a65 file1.o file2.o
```

List the contents of an existing archive:
```sh
ar t lib.a65
```

Extract all files from `lib.a65` into the directory `/tmp`:
```sh
ar x lib.a65 /tmp
```

# SEE ALSO

`ld816`(1), `strings`(1)
