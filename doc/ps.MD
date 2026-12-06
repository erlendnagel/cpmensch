# NAME

`ps` — process status utility to list active tasks and process statistics

# SYNOPSIS

`ps`

# DESCRIPTION

The `ps` utility reports live task metrics and enumerates active process slots in the operating system. It queries system kernel state via system calls (`MEM_INFO`, `PROC_GETPID`, and `PROC_STAT`) and formats process attributes to standard output.

Output begins with two global summary lines followed by individual status records for all occupied process slots (up to 32 slots maximum).

# OUTPUT FORMAT

### Summary Lines

1. **System Slot Usage:**
   ```text
   ps: <live_tasks> tasks live, <free_slots> slots free
   ```
   Reports the count of currently active task slots and available system slots (retrieved via `MEM_INFO`).

2. **Caller Process Context:**
   ```text
   ps: pid <caller_pid> ppid <caller_ppid>
   ```
   Reports the caller's Process ID (`pid`) and Parent Process ID (`ppid`) (retrieved via `PROC_GETPID`).

### Per-Slot Records

For each active task slot (where status is not `NEW`/free), `ps` outputs a formatted row:
```text
  pid <pid> ppid <ppid> st <ST> <name>
```

#### Field Descriptions:

- `pid`: Process ID of the task in the slot.
- `ppid`: Parent Process ID of the task.
- `st`: 3-character process execution state string.
- `<name>`: The command/program name string associated with the process (up to 8 characters). If no name is set, a single dash (`-`) is displayed.

# PROCESS STATES

Process slot states (`st`) map to the following identifiers:

| State Code | Name | Description |
| :--- | :--- | :--- |
| `NEW` | Unused / Free | Slot is empty/unallocated (skipped in listing). |
| `RDY` | Ready | Task is queued and ready for execution. |
| `RUN` | Running | Task is actively executing. |
| `WAI` | Waiting | Task is blocked or waiting on I/O / IPC signals. |
| `DEA` | Dead / Zombie | Task has terminated and is pending cleanup. |

# SYSTEM CALL DEPENDENCIES

`ps` relies on the following 65816 kernel vector COP operations:

- `PROC_EXIT` (4): Process exit.
- `PROC_GETPID` (12): Fetch caller PID & PPID.
- `MEM_INFO` (44): Fetch global task slot allocation counts.
- `PROC_STAT` (48): Query per-slot process statistics (16-byte record).
- `IO_WRITE` (66): Output text buffer writes.

# EXIT STATUS

`0`
: Successful completion.

`1`
: An error occurred (e.g., `MEM_INFO` system call failure).

# DIAGNOSTICS

`ps: mem_info failed (<errno>)`
: Printed to standard output when the `MEM_INFO` call fails, accompanied by the numeric kernel error code.

# EXAMPLES

Sample output when running `ps`:

```text
ps: 2 tasks live, 30 slots free
ps: pid 3 ppid 1
  pid 1 ppid 0 st RUN init
  pid 3 ppid 1 st RUN ps
```

# SEE ALSO

`ar`(1), `strip`(1), `strings`(1)