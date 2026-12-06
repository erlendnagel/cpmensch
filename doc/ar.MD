# NAME

`ar` — archive file manipulator for a65 format

# SYNOPSIS

`ar` `c` *archive* *file1* [*file2* ...]  
`ar` `t` *archive*  
`ar` `x` *archive* [*directory*]  

# DESCRIPTION

The `ar` utility creates, modifies, and extracts members from archives in the `a65` binary archive format.

The first non-option argument must be one of the operational keys: `c`, `t`, or `x`.

# COMMANDS

`c`
: **Create/Truncate:** Creates a new archive named *archive* containing the specified input files (*file1*, *file2*, ...). If *archive* already exists, it is overwritten. Input file paths are stripped down to their basenames before being stored in the archive index.

`t`
: **Table of Contents:** Displays a list of member filenames stored within *archive* to standard output, each followed by a CRLF.

`x`
: **Extract:** Extracts all member files from *archive*. If an optional target *directory* is specified, extracted files are placed into that directory (e.g., `directory/filename`); otherwise, files are extracted to the root path `/` by default.

# FILE FORMAT

The `ar` tool uses the **a65** archive format (Version 1). The structure of an archive is formatted as follows:

1. **Header (6 bytes):**
   - `Magic Bytes` (3 bytes): `"a65"` (ASCII)
   - `Version` (1 byte): `0x01`
   - `Member Count` (2 bytes): 16-bit little-endian integer specifying the total number of archived files.

2. **Member Entries (repeats per member):**
   - `Name Length` (1 byte): Length $N$ of the member's filename (up to 40 bytes).
   - `Filename` ($N$ bytes): Relative basename string.
   - `File Size` (4 bytes): 32-bit little-endian integer specifying the size in bytes.
   - `File Data` (variable): Raw, verbatim content of the member file.

# LIMITATIONS & CONSTRAINTS

- **Maximum Member File Size:** Individual files read into memory during archive creation are capped at 2,048 bytes (`FILE_CAP`).
- **Maximum Archive Size:** The maximum supported archive buffer capacity for reading or listing is 8,192 bytes (`ARCH_CAP`).
- **Filename Length:** Basenames are capped at 40 characters (`NAME_CAP`).
- **Path Length:** Target output path length during extraction cannot exceed the system DP path buffer allocation limit (`PATH_CAP`).

# EXIT STATUS

`0`
: Successful completion.

`2`
: An error occurred due to invalid usage (incorrect command-line arguments) or an I/O error during open, read, or write operations.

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

`strings`(1)
