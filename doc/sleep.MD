# SLEEP(1) - User Commands Manual

## NAME
**sleep** — suspend execution for a specified interval

## SYNOPSIS
**sleep** *number* [**-t**]

## DESCRIPTION
The **sleep** utility suspends program execution for a period of time specified by *number*. 

By default, the time interval is interpreted in seconds. Each second corresponds to 100 system timer ticks (10ms per tick).

If the **-t** option is specified, the input *number* is interpreted directly as system ticks rather than seconds.

## OPTIONS
- **-t**  
  Interpret the duration parameter as system ticks (10ms units) instead of seconds.

## EXERCISES & EXAMPLES

Pause execution for 5 seconds:
```sh
$ sleep 5
```

Pause execution for 50 system ticks (500 milliseconds):
```sh
$ sleep 50 -t
```

Use in a shell script loop to poll or retry a command:
```sh
$ while true; do echo "pinging..."; sleep 2; done
```

## DIAGNOSTICS
The **sleep** utility exits 0 on success, and >0 if an error occurs.

Error messages are written to standard error (`fd 2`):

- **`sleep: usage: sleep <seconds|ticks> [-t]`**  
  The utility was invoked without arguments, with an invalid option, or with a non-numeric/overflowing duration value.

## EXIT STATUS
- **0** : The requested time delay completed successfully.
- **1** : Invalid command-line usage or numeric overflow.

## COMPATIBILITY & IMPLEMENTATION NOTES
- Built for the **CP/Mensch** operating system running on the W65C816S processor.
- Utilizes the **`PROC_SLEEP`** (`cop #8`) kernel system call to suspend execution cooperatively without busy-waiting.
- The maximum supported delay in seconds is capped at 655 seconds to prevent 16-bit tick conversion overflow ($655 \times 100 \le 65535$).

## SEE ALSO
**head**(1), **cat**(1)