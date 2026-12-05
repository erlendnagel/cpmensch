CRC32(1) -- CP/MENSCH Phase 2 base utilities

NAME
    crc32 - CRC-32 checksum

SYNOPSIS
    crc32 <src>

DESCRIPTION
    CRC-32 checksum (IEEE 802.3 standard)
    It Emits 8-digit uppercase hex CRC32 followed by CRLF.
    It reads argv[1] if provided for a file, else reads stdin (fd 0).

    crc32 can produce errors 'crc32: open failed' and 'crc32: i/o error'

EXAMPLES
    echo hello | crc32     - 3610a686

SEE ALSO
    cat(1)
