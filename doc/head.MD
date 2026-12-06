# HEAD(1) - General Commands Manual

## NAME
`head` — output the first part of files

## SYNOPSIS
**`head`** [**`-n`** *lines*] [*file* ...]

## DESCRIPTION
The **`head`** utility reads the specified *file*s (or standard input if no files are given or if a filename of `-` is specified) and writes the first **10** lines of each file to standard output.

If more than one file is specified, **`head`** processes each file sequentially in the order provided on the command line.

## OPTIONS
* **`-n`** *lines*  
  Print the first *lines* lines instead of the default **10**. *lines* must be a positive decimal integer in the range `1` to `65535`. The option argument can be passed either directly adjacent to the flag (e.g., `-n20`) or as a separate argument (e.g., `-n 20`).

## OPERANDS
* *file*  
  A pathname of an input file. If no *file* operands are specified, or if a *file* operand is `-`, the standard input is used.

## EXIT STATUS
The **`head`** utility exits with one of the following values:

* **`0`** — Successful completion.
* **`1`** — An error occurred (e.g., invalid command-line options, inability to open an input file, or an I/O error).

## ENVIRONMENT
`head` depends on standard cpmensch 65816 execution environment conventions:
* **Register state at entry:**  
  * `A` = 0  
  * `X` = Direct Page offset of the `argv` table  
  * `Y` = `argc` (argument count)  
* **Standard file descriptors:**  
  * `0` — Standard input  
  * `1` — Standard output  
  * `2` — Standard error  

## SYSTEM CALLS USED
* **`IO_OPEN` (60)** — Open file for reading (`O_RDONLY = $0001`).
* **`IO_CLOSE` (62)** — Close open file descriptor.
* **`IO_READ` (64)** — Read block of bytes into memory buffer.
* **`IO_WRITE` (66)** — Write output buffer to standard output or error message to standard error.
* **`PROC_EXIT` (4)** — Terminate process with exit status code.

## EXAMPLES
Print the first 10 lines of a file:
```sh
head README.TXT
```

Print the first 5 lines of standard input:
```sh
cat LOGFILE.TXT | head -n 5
```

Process multiple files sequentially:
```sh
head -n 20 FILE1.TXT FILE2.TXT
```

Read explicitly from standard input using `-`:
```sh
head -n 15 -
```

## SEE ALSO
`cat(1)`, `strings(1)`, `tail(1)`