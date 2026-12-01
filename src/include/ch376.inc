; CH376S single-source include (canvas §10h/§26b: never retyped).
; UNV = unverified placeholder, must be checked against docs/CH376DS1.PDF
; before Phase 1 commit. A build containing any UNV constant is
; bring-up code, not a release.
;
; Parallel-bus ports: /CS decode, A0 = data(0) / cmd(1) (canvas §2/§4:
; $DF10 data, $DF11 command).
CH_DATA = $00DF10   ; data port (8-bit)
CH_CMD  = $00DF11   ; command port; READ returns interrupt status and
                    ; auto-clears INT#

; Command set (canvas §10h)
CMD_CHECK_EXIST   = $06   ; UNV  arg $AA -> echo of complement
CMD_SET_USB_MODE  = $15   ; UNV  arg 6 = SD-card host mode
CMD_GET_STATUS    = $22   ; UNV
CMD_RD_USB_DATA0  = $27   ; UNV  read interrupt data block
CMD_WR_REQ_DATA   = $2D   ; UNV  request to write data block
CMD_DISK_CONNECT  = $30   ; UNV
CMD_DISK_MOUNT    = $31   ; UNV
CMD_DISK_READ     = $32   ; UNV  args: LBA u32, low byte first
CMD_DISK_WRITE    = $33   ; UNV  args: LBA u32, low byte first

; Interrupt status values (canvas §10h)
USB_INT_SUCCESS    = $51  ; UNV
USB_INT_DISK_READ  = $1D  ; UNV  one block ready to read
USB_INT_DISK_WRITE = $1E  ; UNV  chip ready for block data
