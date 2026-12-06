# NAME

`strip` — remove symbol, relocation, and auxiliary data from o65 object files and executables

# SYNOPSIS

`strip` *in_file* *out_file*

# DESCRIPTION

The `strip` utility reads an input **o65** binary image (*in_file*), strips off non-essential trailing sections (such as undefined/relocation/export symbol tables or trailing relocation terminators), and writes the trimmed binary to *out_file*.

The resulting stripped executable remains fully compatible with the kernel's binary loader (`PROC_NEW`), which only requires the 26-byte header, TLV options block, text segment, and data segment to execute.

# OPERATION & FILE FORMAT

When processing an input image, `strip` performs the following steps:

1. **Header Validation:** Checks that byte `0` equals `0x01` and bytes `2..4` match the ASCII magic signature `"o65"`.
2. **Segment Parsing:** 
   - Preserves the **26-byte o65 header**.
   - Iterates through and copies the variable-length **TLV (Type-Length-Value) options block** until encountering the byte length terminator (`0x00`).
   - Reads the 16-bit text segment size (`tlen`) from header offset `$0A` and data segment size (`dlen`) from header offset `$0E`.
3. **Trimming:** Copies exact body bytes matching `tlen + dlen` immediately following the TLV block. All trailing data (symbol tables, relocation records, export blocks) past the text and data segments are discarded.

# LIMITATIONS & CONSTRAINTS

- **Maximum Image Size:** The combined input file size and generated output file size are each capped at 8,192 bytes (`IMG_CAP`).
- **File In-Place Modification:** Modifying a file in-place by passing the same path for *in_file* and *out_file* is not directly supported; output paths are truncated upon opening (`O_TRUNC`).

# EXIT STATUS

`0`
: Successful completion.

`2`
: An error occurred due to invalid usage (missing command-line arguments), invalid file format (non-o65 header magic), or an I/O error during file read or write operations.

# EXAMPLES

Strip non-essential debug and relocation data from `app.o65` and save the compact binary to `app.x65`:
```sh
strip app.o65 app.x65
```

# DIAGNOSTICS

`strip: usage: strip <in> <out>`
: Returned when fewer than two file arguments are passed.

`strip: not an o65 image`
: Returned when the input file does not begin with the valid o65 header format signature.

`strip: i/o error`
: Returned when an error occurs while opening, reading, or writing files.

# SEE ALSO

`ar`(1)