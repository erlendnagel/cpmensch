# TOUCH(1) -- CP/MENSCH base utilities

## NAME

    touch - set a file's modification timestamp

## SYNOPSIS

    touch file

## DESCRIPTION

Sets `file`'s hd6fs mtime to the current wall-clock time with second
resolution. Existing contents and file size are not changed. A missing file
is created empty and then stamped.

The applet opens the file with `O_RDWR|O_CREAT`, issues `IO_CTL` command
`CTL_SETMTIME` (14), and closes it. The kernel writes the current RTC value
to inode offset 32. The file must be writable.

## EXIT STATUS

- `0`: the file was stamped successfully.
- `1`: command-line usage error.
- `3`: open, metadata, or close I/O error.

Diagnostics are written to fd 2.

## SEE ALSO

    make(1), syscall(2)
