; farcalls.inc - dual-mode far-call macros for handwritten libc modules (D212).
; Include from cpp-processed asm sources via .include "farcalls.inc" and build
; near (plain cpp) for the default JSR/RTS ABI, or with -D __FAR_CALLS for a
; -F image (uniform JSL/RTL). Every near expansion reproduces the original
; source line, so near objects stay byte-identical to the pre-D212 sources.
; ca65 never sees this file (libc modules are cpp+asm816 only), so %ifdef here
; is safe.
;
; JSL pushes a 3-byte return (pcl,pch,pbr) where JSR pushes 2 (pcl,pch): the
; return address bytes sit at the same S+1/S+2 offsets, and only the extra pbr
; byte at S+3 shifts every stack argument up by one. Stack allocs, boundary
; bytes and S-relative pointer arithmetic are unaffected (the byte at entry S
; is free stack in both ABIs), so no prologue/epilogue S adjustment is needed:
; only argument reads move, via the offset macros below, and the return
; instruction must match the call (FRET).
;
; FFAR: tags the object as far-call (.farcalls -> o65 mode bit 10) so ld816
; accepts it only alongside other -F modules. One line per module.
; FRET: function return -- rts near, rtl far. Replaces every exit rts.
; SA3/SA5/SA7/SA8/SA131: stack-argument offsets for lda N,s argument reads
; (near value / far value = near+1). SA8 covers the __sread/__swrite tagged
; buffer path, whose lda sits one byte lower after phb/pha/plb.
; SA131: __sgetwd's post-alloc argument read (128-byte alloc active).
; FPBASE: string.asm __strlen's frame-base immediate (adc #FPBASE); its myfp
; cell sits at entry S-2 in both ABIs, so the last-arg offset is fp+5 near,
; fp+6 far.

%ifdef __FAR_CALLS
%define FFAR .farcalls
%define FRET rtl
%define SA3 4
%define SA5 6
%define SA7 8
%define SA8 9
%define SA131 132
%define FPBASE $0006
%else
%define FFAR ;
%define FRET rts
%define SA3 3
%define SA5 5
%define SA7 7
%define SA8 8
%define SA131 131
%define FPBASE $0005
%endif
