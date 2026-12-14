; ****************************************************************************
; Atari Lynx for MEGA65 QNICE ROM
;
; Main program that is used to build m2m-rom.rom by make_rom.sh.
; The ROM is loaded by qnice.vhd
;
; The execution starts at the label START_FIRMWARE.
;
; done by sy2002 in 2023 and licensed under GPL v3
; Atari Lynx port by Paolo Pisati in 2026. The cartridge is a file on the SD
; card that the Shell streams into the cartridge memory of the core
; (lynx_loader.vhd, CRT/ROM loader protocol); the boot ROM is loaded the same
; way at startup (auto-load, no CSR). One virtual drive: the savestates file
; /lynx/states.sav (ss_file.vhd). The Shell is the one of C64MEGA65 (via
; C16-MEGA65 V2.1 and MSX-MEGA65).
; ****************************************************************************

; If the define RELEASE is defined, then the ROM will be a self-contained and
; self-starting ROM that includes the Monitor (QNICE "operating system") and
; jumps to START_FIRMWARE. In this case it is assumed, that the firmware is
; located in ROM and the variables are located in RAM.
;
; If RELEASE is not defined, then it is assumed that we are in the develop and
; debug mode so that the firmware runs in RAM and can be changed/loaded using
; the standard QNICE Monitor mechanisms such as "M/L" or QTransfer.

#define RELEASE

; ----------------------------------------------------------------------------
; Firmware: M2M system
; ----------------------------------------------------------------------------

; main.asm is the mandatory, so always include it
; It jumps to START_FIRMWARE (see below) after the QNICE "operating system"
; called "Monitor" has been included and initialized
#include "../../M2M/rom/main.asm"

; The Lynx core uses the Shell of MiSTer2MEGA65 in the version of C64MEGA65
#include "../../M2M/rom/shell.asm"

; ----------------------------------------------------------------------------
; Firmware: Main Code
; ----------------------------------------------------------------------------

START_FIRMWARE  RBRA    START_SHELL, 1

; ----------------------------------------------------------------------------
; Core specific callback functions: Submenus
; ----------------------------------------------------------------------------

; SUBMENU_SUMMARY callback function:
;
; Called when displaying the main menu for every %s that is found in the
; "headline" / starting point of any submenu in config.vhd: You are able to
; change the standard semantics when it comes to summarizing the status of the
; very submenu that is meant by the "headline" / starting point.
;
; Input:
;   R8: pointer to the string that includes the "%s"
;   R9: pointer to the menu item within the M2M$CFG_OPTM_GROUPS structure
;  R10: end-of-menu-marker: if R9 == R10: we reached end of the menu structure
; Output:
;   R8: 0, if no custom SUBMENU_SUMMARY, else:
;       string pointer to completely new headline (do not modify/re-use R8)
;   R9, R10: unchanged

SUBMENU_SUMMARY XOR     R8, R8                  ; R8 = 0 = no custom string
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: File browsing and disk image mounting
; ----------------------------------------------------------------------------

; FILTER_FILES callback function:
;
; Called by the file- and directory browser. Used to make sure that the 
; browser is only showing valid files and directories.
;
;
; Input:
;   R8: Name of the file in capital letters
;   R9: 0=file, 1=directory
;  R10: Context (CTX_* constants in sysdef.asm)
;  R11: Menu group id (see config.vhd) of the menu item that is responsible
;       for triggering FILTER_FILES
; Output:
;   R8: 0=do not filter file, i.e. show file
; Lynx: in the context of loading a file, show only cartridges: *.LNX and
; *.LYX, and BS93 homebrew (*.O). Folders are always shown.
; P4: for the states file (the only virtual drive): only *.SAV.
FILTER_FILES    INCRB
                MOVE    R9, R0                  ; R0: save R9

                CMP     1, R9                   ; do not filter directories
                RBRA    _FF_SHOW, Z
                MOVE    LYNX_EXT_SAV, R9
                CMP     CTX_MOUNT_DISKIMG, R10  ; the states file?
                RBRA    _FF_LAST, Z
                CMP     CTX_LOAD_ROM, R10       ; only filter in these contexts
                RBRA    _FF_SHOW, !Z

                MOVE    LYNX_EXT_LNX, R9
                RSUB    M2M$CHK_EXT, 1          ; Carry = 1: right extension
                RBRA    _FF_SHOW, C
                MOVE    LYNX_EXT_LYX, R9
                RSUB    M2M$CHK_EXT, 1
                RBRA    _FF_SHOW, C
                MOVE    LYNX_EXT_O, R9
_FF_LAST        RSUB    M2M$CHK_EXT, 1
                RBRA    _FF_SHOW, C
                MOVE    1, R8                   ; filter it
                RBRA    _FF_RET, 1

_FF_SHOW        XOR     R8, R8                  ; show it
_FF_RET         MOVE    R0, R9
                DECRB
                RET

; PREP_LOAD_IMAGE callback function:
;
; Some images need to be parsed, for example to extract configuration data or
; to move the file read pointer to the start position of the actual data.
; Sanity checks ("is this a valid file") can also be implemented here.
; Last but not least: The mount system supports the concept of a 2-bit
; "image type". In case this is used at the core of your choice, make sure
; you return the correct image type.
;
; Input:
;   R8: File handle: You are allowed to modify the read pointer of the handle
;   R9: Context (CTX_* constants in sysdef.asm)
;  R10: Menu group id (see config.vhd) of the menu item that is responsible
;       for triggering PREP_LOAD_IMAGE
; Output:
;   R8: 0=OK, error code otherwise
;   R9: image type if R8=0, otherwise 0 or optional ptr to error msg string
; Lynx: the cartridge has to fit the cartridge memory of the core: 512 KB
; and the 64 bytes of a .lnx header, 524352 bytes (0x0008:0040). The device
; checks it again, exactly: 512 KB for a file without the header. Empty files
; are rejected, too.
; P4: the states file (the only virtual drive) must have exactly 512 KB, the
; four slots: with another size it is not mounted and the savestates stay in
; memory only.
PREP_LOAD_IMAGE INCRB

                MOVE    R8, R0
                ADD     FAT32$FDH_SIZE_LO, R0
                MOVE    @R0, R0                 ; R0: size, low word
                MOVE    R8, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R1                 ; R1: size, high word

                CMP     CTX_MOUNT_DISKIMG, R9   ; the states file?
                RBRA    _PLI_SS, Z
                CMP     CTX_LOAD_ROM, R9
                RBRA    _PLI_OK, !Z

                CMP     0, R1                   ; empty file?
                RBRA    _PLI_LIMIT, !Z
                CMP     0, R0
                RBRA    _PLI_EMPTY, Z
_PLI_LIMIT      CMP     LYNX_MAX_HI, R1         ; size <= 0x0008:0040?
                RBRA    _PLI_OK, N              ; high word below the limit
                RBRA    _PLI_BIG, !Z            ; high word above the limit
                CMP     LYNX_MAX_LO, R0         ; high word = limit: the low
                RBRA    _PLI_OK, N              ; word must not be above it
                RBRA    _PLI_OK, Z

_PLI_BIG        MOVE    1, R8
                MOVE    LYNX_S_TOO_BIG, R9
                RBRA    _PLI_RET, 1
_PLI_EMPTY      MOVE    1, R8
                MOVE    LYNX_S_EMPTY, R9
                RBRA    _PLI_RET, 1

_PLI_SS         CMP     0, R0                   ; 0x0008:0000 bytes?
                RBRA    _PLI_SSBAD, !Z
                CMP     LYNX_SS_SIZE_HI, R1
                RBRA    _PLI_OK, Z
_PLI_SSBAD      MOVE    1, R8
                MOVE    LYNX_S_SS_SIZE, R9
                RBRA    _PLI_RET, 1

_PLI_OK         XOR     R8, R8                  ; OK, image type 0
                XOR     R9, R9
_PLI_RET        DECRB
                RET

; UNLOAD_CRTROM callback function:
;
; Called by the Shell when the user presses Space on the menu line of a
; manually loadable CRT/ROM that is loaded (HANDLE_MOUNTING in shell.asm).
; The core decides what Space means there.
;
; Lynx: Space on the Cartridge line ejects the cartridge (CRTROM_M_UNLD sets
; the CSR status "idle", lynx_loader.vhd then clears the cartridge memory and
; sends the core a file of size 0; the Lynx restarts without a cartridge).
;
; Input:  R8: CRT/ROM id (the first OPTM_G_LOAD_ROM line in config.vhd is 0)
; Output: Carry=1: Space is handled; Carry=0: Space works like Return
;         R8, R9: unchanged
UNLOAD_CRTROM   CMP     LYNX_CR_CART, R8
                RBRA    _UNL_EJECT, Z
                AND     0xFFFB, SR              ; Carry = 0
                RET
_UNL_EJECT      RSUB    CRTROM_M_UNLD, 1
                OR      0x0004, SR              ; Carry = 1
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: Custom tasks
; ----------------------------------------------------------------------------

; PREP_START callback function:
;
; Called right before the core is being started. At this point, the core
; is ready to run, settings are loaded (if the core uses settings) and the
; core is still held in reset (if RESET_KEEP is on). So at this point in time,
; you can execute tasks that change the run-state of the core.
;
; Input: None
; Output:
;   R8: 0=OK, else pointer to string with error message
;   R9: 0=OK, else error code
; Lynx: the Shell has streamed the boot ROM (C_CRTROMS_AUTO in globals.vhd)
; into the boot RAM of the core, if it is on the SD card. Without it only
; BS93 homebrew runs: tell the user once, then continue.
; P4: first the states file /lynx/states.sav is mounted (LYNX_SS_AUTO).
PREP_START      INCRB

                ; Apply the saved HDMI Filter selection (from C16-MEGA65 V2.1):
                ; the framework has loaded its default into the ascal
                ; polyphase RAM and HELP_MENU_INIT the saved settings into
                ; M2M$CFM_DATA; the default in config.vhd is Scanlines, the
                ; same pair as the framework default.
                RSUB    LOAD_HDMI_FILTER, 1

                MOVE    LYNX_SS_AUTO, R8        ; P4: the states file, in an
                XOR     R9, R9                  ; invisible menu session
                RSUB    SC$SESSION, 1

                MOVE    CRTROM_AUT_LDF, R0      ; boot ROM on the SD card?
                ADD     LYNX_AUTO_BOOT, R0
                CMP     0, @R0
                RBRA    _MPS_RET, !Z
                MOVE    LYNX_L_NO_BOOT, R8      ; no: help screen
                RSUB    LYNX_MSG_SCREEN, 1

_MPS_RET        XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; LYNX_SS_AUTO: mount the states file /lynx/states.sav (P4)
;
; As PCE_BRAM_AUTO of PCE-MEGA65 P2B: runs once at the start inside the
; invisible menu session of PREP_START (SC$SESSION): HANDLE_MOUNTING mounts the
; file as drive 0 just as if the user had picked it on the menu line States
; file (preselected file, HM_PRESELECT, like VD_NEXT_DISK in vdrives.asm), and
; the line shows it as mounted. Without an SD card, without the file or with
; a file of another size nothing happens and nothing is shown: the savestates
; stay in memory, as in P3, until the user picks a file in the menu. The
; checks below keep HANDLE_MOUNTING away from its error windows, which wait
; for a key, and from its FATAL error for a preselected file that cannot be
; opened. The folder /lynx becomes the active directory of HANDLE_DEV first:
; the name in the menu line is the preselected name, states.sav.
;
; Input:  R8: the argument of SC$SESSION (unused)
; Output: R8: 0 = mounted, 1 = not (no SD card, no usable file, not mounted)
;         R9 .. R12: not preserved (SC$IN_SESSION restores them)
LYNX_SS_AUTO    INCRB
                MOVE    1, R6                   ; R6: result: not mounted

                ; the SD card of HANDLE_DEV, as in HANDLE_MOUNTING: after a
                ; change of the card it needs a new mount
                MOVE    SD_CHANGED, R0
                CMP     0, @R0
                RBRA    _LSA_MNT, Z
                MOVE    0, @R0
                MOVE    HANDLE_DEV, R0
                MOVE    0, @R0
                RSUB    FB_RE_INIT, 1
_LSA_MNT        MOVE    HANDLE_DEV, R8
                CMP     0, @R8                  ; SD card mounted already?
                RBRA    _LSA_CD, !Z             ; yes
                RSUB    WAIT_FOR_SD, 1
                MOVE    1, R9                   ; partition 1
                SYSCALL(f32_mnt_sd, 1)
                MOVE    VD_SDGEN, R0            ; a new mount of the card
                ADD     1, @R0
                CMP     0, R9                   ; R9: error code, 0 = OK
                RBRA    _LSA_CD, Z
                MOVE    HANDLE_DEV, R0          ; failed: not mounted
                MOVE    0, @R0
                RBRA    _LSA_RET, 1

                ; /lynx/states.sav with exactly 512 KB?
_LSA_CD         MOVE    HANDLE_DEV, R8
                MOVE    LYNX_SS_DIR, R9
                XOR     R10, R10                ; separator: /
                SYSCALL(f32_cd, 1)              ; R9: error code, 0 = OK
                CMP     0, R9
                RBRA    _LSA_RET, !Z
                MOVE    HANDLE_DEV, R8
                MOVE    _DIRBR_FH, R9           ; the scratch file handle
                MOVE    LYNX_SS_FILE, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)           ; R10: error code, 0 = OK
                CMP     0, R10
                RBRA    _LSA_RET, !Z
                MOVE    R9, R8                  ; R8: file handle
                MOVE    CTX_MOUNT_DISKIMG, R9
                MOVE    LYNX_OPTM_G_SS_FILE, R10
                RSUB    PREP_LOAD_IMAGE, 1
                CMP     0, R8
                RBRA    _LSA_RET, !Z

                ; mount it like a file picked in the file browser
                MOVE    HM_PRESELECT, R0
                MOVE    LYNX_SS_FILE, @R0
                XOR     R8, R8                  ; R8: drive 0
                XOR     R9, R9                  ; R9: no Space
                XOR     R10, R10                ; R10: virtual drive mode
                RSUB    HANDLE_MOUNTING, 1
                MOVE    0, @R0                  ; the preselection is used up
                XOR     R8, R8
                RSUB    VD_MOUNTED, 1           ; Carry = 1: the drive is mounted
                RBRA    _LSA_RET, !C

                ; select the menu line and set its menu bit, as the menu does
                ; for a mount by the user
                RSUB    VD_MENGRP, 1            ; R9: menu index of the drive
                RBRA    _LSA_RET, !C
                MOVE    R9, R8
                MOVE    1, R9
                RSUB    M2M$FORCE_MENU, 1
                XOR     R6, R6                  ; R6: result: mounted

_LSA_RET        MOVE    R6, R8
                DECRB
                RET

; LYNX_MSG_SCREEN: show strings in the large window of the OSM and wait until
; the user pressed and released Return, like the Shell does after an error
; of the SD card (HANDLE_MOUNTING in shell.asm).
; Input:  R8: zero-terminated list of strings
; Output: none, R8 .. R12 are destroyed
LYNX_MSG_SCREEN INCRB
                MOVE    R8, R0
                RSUB    SCR$OSM_OFF, 1
                RSUB    FRAME_FULLSCR, 1
                MOVE    1, R8
                MOVE    1, R9
                RSUB    SCR$GOTOXY, 1
                RSUB    SCR$OSM_M_ON, 1
_LMS_PRINT      MOVE    @R0++, R8
                RBRA    _LMS_KEYS, Z
                RSUB    SCR$PRINTSTR, 1
                RBRA    _LMS_PRINT, 1
_LMS_KEYS       RSUB    WAIT333MS, 1
_LMS_DOWN       MOVE    M2M$KEYBOARD, R8        ; wait for Return (low active)
                MOVE    @R8, R8
                AND     M2M$KEY_RETURN, R8
                RBRA    _LMS_DOWN, !Z
_LMS_UP         MOVE    M2M$KEYBOARD, R8        ; and its release
                MOVE    @R8, R8
                AND     M2M$KEY_RETURN, R8
                RBRA    _LMS_UP, Z
                RSUB    SCR$OSM_OFF, 1
                DECRB
                RET

; HANDLE_CORE_IO callback function:
;
; Called from HANDLE_IO in every iteration of the main loop and of all
; blocking wait loops (see shell.asm). P4 step 2: the CSR to the register of
; the stick test screen (PT_CORE_IO of the padkit file stick_test.asm): the
; core gives the Lynx the sticks of a port only while the joystick bit of
; that port is on, as the framework does with the lines (it never gates the
; paddle pins, where buttons 2 and 3 are).
;
; Input/Output: none; all registers are preserved
HANDLE_CORE_IO  RBRA    PT_CORE_IO, 1           ; a jump: it returns for us

; OSM_SEL_POST callback function:
;
; Called each time the user selects something in the on-screen-menu (OSM),
; and while the OSM is still visible. This means, that this callback function
; is called on each press of one of the valid selection keys with the
; exception that pressing a selection key while hovering over a submenu entry
; or exit point does not call this function. All the functionality and
; semantics associated with a certain menu item is already handled by the
; framework when OSM_SELECTED is called, so you are not able to change the
; basic semantics but you are able to add core specific additional
; "intelligent" semantics and behaviors.
;
; Input:
;   R8: selected menu group (as defined in config.vhd)
;   R9: selected item within menu group
;       in case of single selected items: 0=not selected, 1=selected
;   R10: OPTM_KEY_SELECT (by default means "Return") or
;        OPTM_KEY_SELALT (by default means "Space")
; Output:
;   R8: 0=OK, else pointer to string with error message
;   R9: 0=OK, else error code
OSM_SEL_POST    INCRB
                CMP     LYNX_OPTM_G_SS_SAVE, R8         ; P3: Save state
                RBRA    _OSM_SEL_SAVE, Z
                CMP     LYNX_OPTM_G_SS_LOAD, R8         ; P3: Load state
                RBRA    _OSM_SEL_LOAD, Z
                CMP     LYNX_OPTM_G_PAD_TEST, R8        ; P4 step 2: Test the
                RBRA    _OSM_SEL_PADT, Z                ; sticks
                CMP     LYNX_OPTM_G_DEF_STICKS, R8      ; P4C: Default sticks
                RBRA    _OSM_SEL_DSTK, Z
                CMP     LYNX_OPTM_G_DEF_KEYS, R8        ; P4C: Default keys
                RBRA    _OSM_SEL_DKEY, Z
                CMP     LYNX_OPTM_G_HDMI_FILTER, R8     ; HDMI Filter changed:
                RBRA    _OSM_SEL_PST_R, !Z              ; new coefficients, no
                RSUB    LOAD_HDMI_FILTER, 1             ; reset
                RBRA    _OSM_SEL_PST_R, 1

                ; Save state and Load state are actions, not settings: the
                ; line is cleared again at once (never shown as selected,
                ; never saved as selected), then the core saves or loads the
                ; slot of the menu. The menu stays open; with Pause when menu
                ; open the core stays paused (lynx_core.sv lifts the pause
                ; while a save waits for an idle point of the Lynx).
_OSM_SEL_SAVE   MOVE    LYNX_OSM_SS_SAVE, R8
                MOVE    LYNX_SS_SAVE, R0
                RBRA    _OSM_SEL_SS, 1
_OSM_SEL_LOAD   MOVE    LYNX_OSM_SS_LOAD, R8
                MOVE    LYNX_SS_LOAD, R0
_OSM_SEL_SS     XOR     R9, R9
                RSUB    M2M$FORCE_MENU, 1
                RSUB    LYNX_SS_SLOT, 1                 ; R8: the slot
                MOVE    R8, R9
                MOVE    R0, R8
                RSUB    LYNX_SS_RUN, 1

                RBRA    _OSM_SEL_PST_R, 1

                ; Test the sticks is an action, as Save state: the line is
                ; cleared at once, then the stick test screen runs until a
                ; key (PT_RUN of the padkit file stick_test.asm), which
                ; draws the menu again when it ends
_OSM_SEL_PADT   MOVE    LYNX_OSM_PAD_TEST, R8
                XOR     R9, R9
                RSUB    M2M$FORCE_MENU, 1
                RSUB    PT_RUN, 1
                RBRA    _OSM_SEL_PST_R, 1

                ; P4C: Default sticks and Default keys are actions too: the
                ; line is cleared at once, then the lists of the submenu go
                ; back to their defaults (LYNX_DEFAULTS) and the submenu is
                ; drawn again, so that each "%s" shows the new selection.
                ; The menu stays open (OPTM_RUN draws the cursor again); the
                ; settings file gets the change when the menu closes.
_OSM_SEL_DSTK   MOVE    LYNX_OSM_DEF_STICKS, R8
                MOVE    LYNX_DEF_TYPES, R0              ; the two stick types
                MOVE    7, R1                           ; and the five lists
                RBRA    _OSM_SEL_DEF, 1                 ; of PT_LISTS
_OSM_SEL_DKEY   MOVE    LYNX_OSM_DEF_KEYS, R8
                MOVE    PT_KEYLISTS, R0                 ; the five Keys lists
                MOVE    5, R1
_OSM_SEL_DEF    XOR     R9, R9
                RSUB    M2M$FORCE_MENU, 1
                MOVE    R0, R8
                MOVE    R1, R9
                RSUB    LYNX_DEFAULTS, 1
                RSUB    OPTM_SHOW, 1

_OSM_SEL_PST_R  XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; OSM_SEL_PRE callback function:
;
; Identical to the OSM_SEL_POST callback function (see above) but it is being
; called before the functionality and semantics associated with a certain
; menu item has been handled by the framework.
OSM_SEL_PRE     INCRB
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; P4C: LYNX_DEFAULTS sets the radio lists of a table back to their default
; line, the line that config.vhd marks with OPTM_G_STDSEL (the window
; M2M$CFG_OPTM_STDSEL of the config device: one word per menu line, 1 on such
; a line). R8: the table (pairs: the first line of a list, its number of
; lines), R9: the number of pairs. A list that shows its default already
; stays as it is (OPTM_SET goes fatal when the selected line of a group is
; set again), a list without a default line too. M2M$FORCE_MENU sets the
; setting and the menu and clears the old line of the group; the core takes
; the change through its radio_hold (mega65.vhd), the settings file when the
; menu closes (ROSM_SAVE). The device selection is kept; R8, R9 unchanged.
; ----------------------------------------------------------------------------
LYNX_DEFAULTS   SYSCALL(enter, 1)
                MOVE    R8, R0                  ; R0: the next pair
                MOVE    R9, R1                  ; R1: the pairs left
                SUB     2, SP                   ; the device selection of the
                MOVE    SP, R8                  ; caller
                RSUB    SAVE_DEVSEL, 1

_LYNX_DEF_LIST  MOVE    @R0++, R2               ; R2: a line of the list
                MOVE    @R0++, R3               ; R3: the lines left
_LYNX_DEF_LINE  MOVE    M2M$RAMROM_DEV, R4      ; the default flag of line R2
                MOVE    M2M$CONFIG, @R4
                MOVE    M2M$RAMROM_4KWIN, R4
                MOVE    M2M$CFG_OPTM_STDSEL, @R4
                MOVE    M2M$RAMROM_DATA, R4
                ADD     R2, R4
                CMP     0, @R4
                RBRA    _LYNX_DEF_SET, !Z       ; the default line
                ADD     1, R2
                SUB     1, R3
                RBRA    _LYNX_DEF_LINE, !Z
                RBRA    _LYNX_DEF_NEXT, 1       ; no default line: no change

_LYNX_DEF_SET   MOVE    R2, R8                  ; selected already: no change
                RSUB    M2M$GET_SETTING, 1
                CMP     0, R9
                RBRA    _LYNX_DEF_NEXT, !Z
                MOVE    R2, R8
                MOVE    1, R9
                RSUB    M2M$FORCE_MENU, 1

_LYNX_DEF_NEXT  SUB     1, R1
                RBRA    _LYNX_DEF_LIST, !Z

                MOVE    SP, R8
                RSUB    RESTORE_DEVSEL, 1
                ADD     2, SP
                SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; Savestates (P3): the core saves and loads its state itself, into four slots
; in the HyperRAM (../vhdl/lynx_savestate.vhd, device LYNX_SS_DEV): register 0
; takes a command (bits 1:0 = 1 save, 2 load; bits 5:4 = slot) and gives the
; status (bit 15 = busy, bits 2:0 = result: 0 failed, 1 saved, 2 loaded,
; 3 empty slot, 4 a slot of another game (P4)), register 1 the time of the
; last command in microseconds.
; P4: the slots are the mount buffer of the states file (drive 0,
; ../vhdl/ss_file.vhd): after a save LYNX_SS_RUN marks the 131 sectors of the
; slot (the state and its check record) for the write-back of the Shell
; (M2M/rom/vdsector.asm) and sets the dirty flag of the drive.
; ----------------------------------------------------------------------------

; LYNX_SS_RUN: run a save or a load in the core and wait for its end (a save
; takes a few milliseconds; at most about 1.3 seconds, then it has failed)
;
; Input:  R8: LYNX_SS_SAVE or LYNX_SS_LOAD
;         R9: slot (0 .. 3)
; Output: R8: result: 0 = failed, 1 = saved, 2 = loaded, 3 = the slot is empty,
;             4 = the slot is of another game
;         R9: time in microseconds (65535: 65 ms or more)
LYNX_SS_RUN     SYSCALL(enter, 1)
                MOVE    R8, R4                  ; R4: operation
                MOVE    R9, R5                  ; R5: slot
                MOVE    M2M$RAMROM_DEV, R0      ; select the device, window 0;
                MOVE    @R0, R6                 ; R6, R7: restored at the end
                MOVE    LYNX_SS_DEV, @R0
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R7
                MOVE    0, @R1
                MOVE    M2M$RAMROM_DATA, R2     ; R2: command and status

                RSUB    _LSR_WAIT, 1            ; defensive: an older command
                MOVE    R5, R3                  ; the command
                SHL     4, R3
                AND     0x0030, R3
                OR      R4, R3
                MOVE    R3, @R2
                RSUB    _LSR_WAIT, 1            ; R8 = 0: done, 1: no answer
                MOVE    R8, R3                  ; R3: no answer

                MOVE    @R2, R8                 ; R8: result
                AND     7, R8
                CMP     0, R3
                RBRA    _LSR_TIME, Z
                XOR     R8, R8                  ; no answer: failed
_LSR_TIME       MOVE    R2, R3
                ADD     1, R3
                MOVE    @R3, R9                 ; R9: time in microseconds

                ; P4: a saved slot goes to the states file, if one is mounted:
                ; its sectors from slot * 128 KB on (VDS_MARK takes at most
                ; 65535 bytes: two halves), then the dirty flag
                CMP     1, R8                   ; saved?
                RBRA    _LSR_RESTORE, !Z
                MOVE    R8, R2                  ; R2, R3: the result
                MOVE    R9, R3
                XOR     R8, R8                  ; drive 0
                RSUB    VD_MOUNTED, 1           ; Carry = 1: a file is mounted
                RBRA    _LSR_KEEP, !C
                XOR     R9, R9                  ; R10|R9: slot * 0x0002:0000
                MOVE    R5, R10
                ADD     R10, R10
                MOVE    LYNX_SS_HALF, R11
                RSUB    VDS_MARK, 1
                ADD     R11, R9                 ; the second half
                RSUB    VDS_MARK, 1
                MOVE    VD_CACHE_DIRTY, R9
                MOVE    1, R10
                RSUB    VD_DRV_WRITE, 1
_LSR_KEEP       MOVE    R2, R8
                MOVE    R3, R9

_LSR_RESTORE    MOVE    R6, @R0                 ; restore device and window
                MOVE    R7, @R1
                MOVE    R8, @--SP               ; return R8 and R9 through leave
                MOVE    R9, @--SP
                SYSCALL(leave, 1)
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET

; wait while the selected device is busy, at most 1000 ticks of IO$CYC_MID
; (1.3 s); returns R8 = 0 (not busy) or 1 (no answer)
_LSR_WAIT       INCRB
                MOVE    IO$CYC_MID, R0
                MOVE    @R0, R1                 ; R1: start
                MOVE    M2M$RAMROM_DATA, R2
_LSR_WAIT_L     XOR     R8, R8
                MOVE    @R2, R3
                AND     0x8000, R3
                RBRA    _LSR_WAIT_R, Z          ; not busy
                MOVE    1, R8
                MOVE    @R0, R3
                SUB     R1, R3                  ; ticks since the start
                CMP     1000, R3
                RBRA    _LSR_WAIT_L, N          ; less than 1000: wait on
_LSR_WAIT_R     DECRB
                RET

; LYNX_SS_SLOT: the slot that the menu selects (Savestates: Slot 1 .. 4)
;
; Output: R8: slot (0 .. 3; 0 if none is selected); R9 unchanged
LYNX_SS_SLOT    INCRB
                MOVE    R9, R2
                XOR     R0, R0                  ; R0: slot
_LSS_LOOP       MOVE    LYNX_OSM_SS_SLOT1, R8
                ADD     R0, R8
                RSUB    M2M$GET_SETTING, 1      ; R9 = 1: selected
                CMP     1, R9
                RBRA    _LSS_RET, Z
                ADD     1, R0
                CMP     4, R0
                RBRA    _LSS_LOOP, !Z
                XOR     R0, R0                  ; none: slot 1
_LSS_RET        MOVE    R0, R8
                MOVE    R2, R9
                DECRB
                RET

; LYNX_SS_TOAST: show the result of a savestate key for one second, e.g.
; "Saved to slot 1 (2.9 ms)", "Loaded slot 2 (4.4 ms)", "Slot 3 is empty",
; "Slot 4 is from another game" (P4)
;
; Input:  R8: result (LYNX_SS_RUN), R9: time in microseconds, R10: slot
; Output: all registers unchanged
LYNX_SS_TOAST   SYSCALL(enter, 1)
                MOVE    R8, R1                  ; R1: result
                MOVE    R9, R2                  ; R2: time
                SUB     16, SP                  ; R5: strings on the stack:
                MOVE    SP, R5                  ; the slot digit at R5, the
                MOVE    R10, R0                 ; decimal number at R5 + 2
                AND     3, R0
                ADD     0x0031, R0              ; "1" .. "4"
                MOVE    R0, @R5
                MOVE    R5, R0
                ADD     1, R0
                MOVE    0, @R0

                CMP     1, R1
                RBRA    _LST_SAVED, Z
                CMP     2, R1
                RBRA    _LST_LOADED, Z
                MOVE    LYNX_S_SS_EMPTY, R6
                CMP     3, R1
                RBRA    _LST_SLOT, Z
                MOVE    LYNX_S_SS_OTHER, R6
                CMP     4, R1
                RBRA    _LST_SLOT, Z
                MOVE    LYNX_S_SS_FAIL, R8      ; no answer from the core
                RSUB    SC$MSG_START, 1
                RBRA    _LST_SHOW, 1

_LST_SLOT       MOVE    LYNX_S_SS_SLOT, R8      ; Slot 3 is empty, Slot 4 is
                RSUB    SC$MSG_START, 1         ; from another game
                MOVE    R5, R8
                RSUB    SC$MSG_ADD, 1
                MOVE    R6, R8
                RSUB    SC$MSG_ADD, 1
                RBRA    _LST_SHOW, 1

_LST_SAVED      MOVE    LYNX_S_SS_SAVED, R8
                RBRA    _LST_TIME, 1
_LST_LOADED     MOVE    LYNX_S_SS_LOADED, R8
_LST_TIME       RSUB    SC$MSG_START, 1
                MOVE    R5, R8
                RSUB    SC$MSG_ADD, 1
                MOVE    LYNX_S_SS_OPEN, R8
                RSUB    SC$MSG_ADD, 1

                ; the time in milliseconds with one decimal (cut, not
                ; rounded): the decimal digits of the microseconds, a dot
                ; before the last three, and only the first of these three
                MOVE    R2, R8
                XOR     R9, R9
                MOVE    R5, R10
                ADD     2, R10
                SYSCALL(h2dstr, 1)              ; R11: the digits
                MOVE    R11, R8
                SYSCALL(strlen, 1)              ; R9: their number
                CMP     4, R9
                RBRA    _LST_MS, !N             ; 1 ms or more
                MOVE    LYNX_S_SS_ZERO, R8      ; less: "0." and the digit of
                RSUB    SC$MSG_ADD, 1           ; the tenths (0 below 100 us)
                CMP     3, R9
                RBRA    _LST_TENTH0, !Z
                MOVE    R11, R0                 ; three digits: the first one
                ADD     1, R0
                MOVE    0, @R0
                MOVE    R11, R8
                RSUB    SC$MSG_ADD, 1
                RBRA    _LST_UNIT, 1
_LST_TENTH0     MOVE    LYNX_S_SS_DIGIT0, R8
                RSUB    SC$MSG_ADD, 1
                RBRA    _LST_UNIT, 1
_LST_MS         MOVE    R11, R0                 ; R0: the third last digit
                ADD     R9, R0
                SUB     3, R0
                MOVE    @R0, R1                 ; R1: that digit
                MOVE    0, @R0
                MOVE    R11, R8                 ; the whole milliseconds
                RSUB    SC$MSG_ADD, 1
                MOVE    LYNX_S_SS_DOT, R8
                RSUB    SC$MSG_ADD, 1
                MOVE    R1, @R0                 ; and the tenths digit
                ADD     1, R0
                MOVE    0, @R0
                SUB     1, R0
                MOVE    R0, R8
                RSUB    SC$MSG_ADD, 1
_LST_UNIT       MOVE    LYNX_S_SS_MS, R8
                RSUB    SC$MSG_ADD, 1

_LST_SHOW       RSUB    SC$MSG_SHOW, 1
                ADD     16, SP
                SYSCALL(leave, 1)
                RET

; LYNX_SS_NEXT: select the next slot (1, 2, 3, 4, 1, ...) in the menu, save
; the settings a little later and show the slot for one second
;
; Output: all registers unchanged
LYNX_SS_NEXT    SYSCALL(enter, 1)
                RSUB    LYNX_SS_SLOT, 1         ; R8: slot
                MOVE    R8, R0
                ADD     LYNX_OSM_SS_SLOT1, R8   ; its line off
                XOR     R9, R9
                RSUB    M2M$SET_SETTING, 1
                ADD     1, R0                   ; the next slot
                AND     3, R0
                MOVE    R0, R8
                ADD     LYNX_OSM_SS_SLOT1, R8   ; its line on
                MOVE    1, R9
                RSUB    M2M$SET_SETTING, 1
                RSUB    SC$SAVE_LATER, 1

                SUB     2, SP                   ; "Savestate slot 2"
                MOVE    SP, R1
                ADD     0x0031, R0
                MOVE    R0, @R1++
                MOVE    0, @R1
                MOVE    LYNX_S_SS_NEXT, R8
                RSUB    SC$MSG_START, 1
                MOVE    SP, R8
                RSUB    SC$MSG_ADD, 1
                RSUB    SC$MSG_SHOW, 1
                ADD     2, SP
                SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: Custom messages
; ----------------------------------------------------------------------------

; CUSTOM_MSG callback function:
;
; Called in various situations where the Shell needs to output a message
; to the end user. The situations and contexts are described in sysdef.asm
;
; Input:
;   R8: Situation (CMSG_* constants in sysdef.asm)
;   R9: Context   (CTX_* constants in sysdef.asm)
; Output:
;   R8: 0=no custom message available, otherwise pointer to string

CUSTOM_MSG      XOR     R8, R8                  ; no custom messages
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: Keyboard shortcuts
; ----------------------------------------------------------------------------

; The SC_KEY callback lives in its own file so that a testbed can include it
#include "shortcuts_lynx.asm"

; ----------------------------------------------------------------------------
; Core specific constants and strings
; ----------------------------------------------------------------------------

; ----------------------------------------------------------------------------
; HDMI Filter (from C64MEGA65)
; ----------------------------------------------------------------------------

; LOAD_HDMI_FILTER: Read the saved HDMI Filter selection from M2M$CFM_DATA
; and configure ascal accordingly. Called from PREP_START (boot) and
; OSM_SEL_POST (runtime). Eight options, single-select: exactly one of the
; LYNX_OSM_HDMI_FLT_* bits is set at any time -- OPTM_G_STDSEL in config.vhd
; guarantees a default ("Scanlines") if the saved SD config file is missing
; or empty.
;
; Two execution shapes, both encoded in HDMI_FLT_TABLE rows
; (OSM_bit, ASCAL_MODE_word, H_label, V_label):
;
;   * Native modes (No Filter / Sharp Bilinear / Bicubic) -> write the
;                  matching mode word (NEAREST / SBILINEAR / BICUBIC) to
;                  M2M$ASCAL_MODE. The H/V labels are 0 sentinels: we skip
;                  the polyphase RAM write entirely and let ascal run its
;                  built-in scaler datapath.
;   * Polyphase modes (Smooth / Lanczos / Scanlines / CRT (S-Video) /
;                  CRT (Composite)) -> write POLYPHASE then push the
;                  (H_label, V_label) pair into the ascal polyphase RAM
;                  via M2M$LOAD_POLYPHASE.
;
; This routine assumes ASCAL_USAGE=1 (AUSE_CUSTOM) in config.vhd, which
; tells ASCAL_INIT to clear M2M$CSR bit 11 and leave M2M$ASCAL_MODE
; writable. If a future core sets ASCAL_USAGE back to 2 (AUSE_AUTO), the
; mode writes below silently no-op.
;
; Input:  None
; Output: R8 = 0, R9 = 0 on success
LOAD_HDMI_FILTER INCRB
                MOVE    HDMI_FLT_TABLE, R0
                MOVE    8, R1                   ; option count

_LHF_LOOP       MOVE    @R0++, R8               ; R8 = OSM bit for this option
                RSUB    M2M$GET_SETTING, 1
                CMP     1, R9                   ; selected?
                RBRA    _LHF_FOUND, Z           ; yes -> apply this row
                ADD     4, R0                   ; no -> skip MODE, H, V, HSRC
                SUB     1, R1
                RBRA    _LHF_LOOP, !Z

                ; Defensive fallback: no bit set. Force Scanlines preset
                ; (polyphase mode + Lanczos2_12 / Scan_Br_110_80).
                MOVE    M2M$ASCAL_MODE, R2
                MOVE    M2M$ASCAL_POLYPHASE, @R2
                MOVE    LANCZOS2_12,    R8
                MOVE    SCAN_BR_110_80, R9
                RSUB    M2M$LOAD_POLYPHASE, 1
                RBRA    _LHF_RET, 1

_LHF_FOUND      MOVE    @R0++, R3               ; R3 = ASCAL_MODE word
                MOVE    M2M$ASCAL_MODE, R2
                MOVE    R3, @R2                 ; write mode register
                MOVE    @R0++, R8               ; R8 = H label (0 = sentinel)
                MOVE    @R0++, R9               ; R9 = V label (0 = sentinel)
                MOVE    R9, R5                  ; R9 is reused below, keep V
                MOVE    @R0,   R4               ; R4 = HSRC (0 = H is in ROM)
                ; HSRC is checked first: on a BRAM row the H column is unused
                ; and holds 0, which would otherwise look like the native-mode
                ; sentinel and skip the polyphase write altogether.
                CMP     0, R4                   ; H in the video-filter BRAM?
                RBRA    _LHF_BRAM, !Z           ; yes -> stream it into ascal
                CMP     0, R8                   ; native-mode sentinel?
                RBRA    _LHF_RET, Z             ; yes -> done, no RAM write
                RBRA    _LHF_GO, 1              ; no -> H and V are ROM pointers

                ; H lives in the video-filter BRAM: stream it into the ascal
                ; polyphase RAM. This runs once per filter selection and is not
                ; performance critical, so it copies word by word rather than
                ; buffering a blob in QNICE RAM, which would cost 256 words of
                ; a RAM budget that has far less slack than it looks.
_LHF_BRAM       SUB     1, R4                   ; R4 = BRAM slot
                MOVE    R4, R8
                MOVE    M2M$ASCAL_PP_HORIZ, R9
                RSUB    _LHF_STREAM, 1          ; H half -> ascal
                CMP     LYNX_FLT_SAME, R5        ; V = the same blob as H?
                RBRA    _LHF_BRAM_V, !Z         ; no -> V is a ROM pointer
                MOVE    R4, R8                  ; yes -> stream the same slot
                MOVE    M2M$ASCAL_PP_VERT, R9
                RSUB    _LHF_STREAM, 1
                RBRA    _LHF_RET, 1

                ; V still lives in the Shell ROM: copy it the framework way.
                ; R0 holds the table pointer, so use R6 for the device register.
_LHF_BRAM_V     MOVE    M2M$RAMROM_DEV, R6
                MOVE    M2M$ASCAL_PPHASE, @R6
                MOVE    M2M$RAMROM_4KWIN, R6
                MOVE    0, @R6
                MOVE    R5, R8                  ; R8 = V pointer (Shell ROM)
                MOVE    M2M$RAMROM_DATA, R9
                ADD     M2M$ASCAL_PP_VERT, R9
                MOVE    ASCAL_FILTER_LEN, R10
                SYSCALL(memcpy, 1)
                RBRA    _LHF_RET, 1

_LHF_GO         RSUB    M2M$LOAD_POLYPHASE, 1

_LHF_RET        XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; _LHF_STREAM Copy one 256-word coefficient blob from the video-filter BRAM
;             (C_DEV_VFILTERS) straight into the ascal polyphase RAM, one
;             word at a time, flipping the QNICE device select between the two.
;
;             M2M$LOAD_POLYPHASE cannot do this for us: it takes ordinary
;             memory pointers and claims the 4K window for the ascal device
;             itself, and only one device can be selected at a time. The blob
;             sits at slot * 0x100 inside window 0, matching the layout in
;             ../vhdl/video_filters.vhd and the generator in make_rom.sh.
;
;             M2M$RAMROM_4KWIN is a single global register, not per device, so
;             it is set once; only the device select alternates in the loop.
;
; Input:  R8 = BRAM slot (0 .. 2)
;         R9 = ascal offset (M2M$ASCAL_PP_HORIZ or M2M$ASCAL_PP_VERT)
; Output: -   (enter/leave preserve R8..R12 for the caller)
_LHF_STREAM     SYSCALL(enter, 1)

                MOVE    M2M$RAMROM_4KWIN, R0    ; both devices use window 0
                MOVE    0, @R0
                MOVE    M2M$RAMROM_DEV, R0      ; R0 = device select register

                MOVE    R8, R1                  ; R1 = source pointer
                SHL     8, R1                   ; slot * 0x100
                ADD     M2M$RAMROM_DATA, R1
                MOVE    M2M$RAMROM_DATA, R2     ; R2 = destination pointer
                ADD     R9, R2
                MOVE    ASCAL_FILTER_LEN, R3    ; R3 = words to go

_LHF_STRM_L     MOVE    VFILTERS_DEV, @R0       ; select the filter BRAM
                MOVE    @R1++, R5               ; read one coefficient
                MOVE    M2M$ASCAL_PPHASE, @R0   ; select the ascal polyphase RAM
                MOVE    R5, @R2++               ; write it
                SUB     1, R3
                RBRA    _LHF_STRM_L, !Z

                SYSCALL(leave, 1)
                RET

; Filter table: (OSM_bit, ASCAL_MODE_word, H_label, V_label) per option, in
; OPTM_ITEMS display order. The first three rows use ascal native modes
; (NEAREST / SBILINEAR / BICUBIC); their H and V are 0 sentinels so the
; dispatcher skips the polyphase RAM write for them. The remaining five
; rows all select polyphase (mode 100) and provide real coefficient table
; labels.
;
; See M2M/video_filters/README.md for per-blob perceptual notes and
; CORE/vhdl/config.vhd for the OPTM_ITEMS / OPTM_GROUPS structure.
HDMI_FLT_TABLE  .DW LYNX_OSM_HDMI_FLT_NO_FILTER,     M2M$ASCAL_NEAREST,   0,                   0,                LYNX_FLT_ROM
                .DW LYNX_OSM_HDMI_FLT_SHARP,         M2M$ASCAL_SBILINEAR, 0,                   0,                LYNX_FLT_ROM
                .DW LYNX_OSM_HDMI_FLT_BICUBIC,       M2M$ASCAL_BICUBIC,   0,                   0,                LYNX_FLT_ROM
                .DW LYNX_OSM_HDMI_FLT_SMOOTH,        M2M$ASCAL_POLYPHASE, 0,                   LYNX_FLT_SAME,     LYNX_FLT_GS_SHARP
                .DW LYNX_OSM_HDMI_FLT_LANCZOS,       M2M$ASCAL_POLYPHASE, LANCZOS2_12,         LANCZOS2_12,      LYNX_FLT_ROM
                .DW LYNX_OSM_HDMI_FLT_SCANLINES,     M2M$ASCAL_POLYPHASE, LANCZOS2_12,         SCAN_BR_110_80,   LYNX_FLT_ROM

                ; As long as we are not supporting the full filter and
                ; post-processing chain of MiSTer:
                ;
                ; Both CRT rows reuse SCAN_BR_110_80 as the V file (same as
                ; Scanlines mode). CRT_Sim_*_V is a deep ~40% mid-phase plateau
                ; designed to be combined with the MiSTer gamma LUT + shadow mask;
                ; M2M V2.1 supports neither, so standalone the plateau crushes
                ; bright content into a dark band. The Composite vs S-Video
                ; character lives entirely in the H file (Composite has heavy
                ; horizontal blur, S-Video has mild softening), so swapping only
                ; the V file preserves the perceptual distinction while restoring
                ; near-unity mean brightness.
                .DW LYNX_OSM_HDMI_FLT_CRT_SVIDEO,    M2M$ASCAL_POLYPHASE, 0,                   SCAN_BR_110_80,   LYNX_FLT_CRT_SVID
                .DW LYNX_OSM_HDMI_FLT_CRT_COMPOSITE, M2M$ASCAL_POLYPHASE, 0,                   SCAN_BR_110_80,   LYNX_FLT_CRT_COMP

; Coefficient blob sources for the 5 polyphase options.
;
; LANCZOS2_12 and SCAN_BR_110_80 stay in the Shell ROM: they are linked via the
; M2M framework file M2M/rom/filters.asm (included from M2M/rom/shell.asm) and
; M2M/rom/gencfg.asm calls LOAD_ASCAL_FLT for them at boot.
;
; The three other blobs live in the video-filter BRAM
; (../vhdl/video_filters.vhd, generated as ../vhdl/video_filters.rom by
; make_rom.sh). Their HSRC values below are slot + 1, because 0 means that
; the H column is an ordinary memory pointer.
LYNX_FLT_ROM         .EQU 0x0000     ; H column is a memory pointer (or 0 = native)
LYNX_FLT_GS_SHARP    .EQU 0x0001     ; BRAM slot 0: GS_Sharpness_050
LYNX_FLT_CRT_COMP    .EQU 0x0002     ; BRAM slot 1: CRT_Sim_Composite_H
LYNX_FLT_CRT_SVID    .EQU 0x0003     ; BRAM slot 2: CRT_Sim_SVideo_H
LYNX_FLT_SAME        .EQU 0xFFFF     ; V column: use the same staged blob as H
VFILTERS_DEV        .EQU 0x010B     ; C_DEV_VFILTERS in ../vhdl/globals.vhd


; auto-generated file that constains the menu indexes from mega65.vhd
#include "osm_const.asm"

; P4 step 2: the stick test screen, a copy of shell/stick_test.asm of padkit
; (the padkit commit is in ../p4/NOTES.md). Its register is the QNICE device
; PT_DEVICE (../vhdl/padkit/pad_register.vhd); PT_LISTS are the lists of the
; Sticks submenu that name the buttons of the sticks on the screen.
; P4C: "Default sticks" sets the 7 lists from LYNX_DEF_TYPES on back to their
; defaults (LYNX_DEFAULTS): PT_LISTS must follow LYNX_DEF_TYPES at once.
PT_DEVICE       .EQU    0x0105                  ; C_DEV_LYNX_PAD in ../vhdl/globals.vhd
LYNX_DEF_TYPES  .DW     LYNX_OSM_PAD1_1BTN, 6   ; Port 1, Port 2: the 6 stick
                .DW     LYNX_OSM_PAD2_1BTN, 6   ; types
PT_LISTS        .DW     LYNX_OSM_MAP_FIRE_A, 6  ; Fire, B2, B3, Select, Start: the
                .DW     LYNX_OSM_MAP_B2_A, 6    ; first line and the size of each
                .DW     LYNX_OSM_MAP_B3_A, 6    ; list (A, B, Option 1, Option 2,
                .DW     LYNX_OSM_MAP_SELECT_A, 6 ; Pause, Nothing)
                .DW     LYNX_OSM_MAP_START_A, 6
; P4C: the lists of the Keys submenu (A, B, Option 1, Option 2, Pause: 13
; keys each), for "Default keys" (LYNX_DEFAULTS) and the KEYS block of the
; stick test screen, in the order of bits 4-8 of register 8 of PT_DEVICE
; (keyboard.vhd); PT_KEYBTNS: the names of those Lynx buttons on the screen
PT_KEYLISTS     .DW     LYNX_OSM_KEY_A_Z, 13
                .DW     LYNX_OSM_KEY_B_Z, 13
                .DW     LYNX_OSM_KEY_OPT1_Z, 13
                .DW     LYNX_OSM_KEY_OPT2_Z, 13
                .DW     LYNX_OSM_KEY_PAUSE_Z, 13
PT_KEYBTNS      .DW     PT_KB_A, PT_KB_B, PT_KB_OPT1, PT_KB_OPT2, PT_KB_PAUSE
PT_KB_A         .ASCII_W "A"
PT_KB_B         .ASCII_W "B"
PT_KB_OPT1      .ASCII_W "Option 1"
PT_KB_OPT2      .ASCII_W "Option 2"
PT_KB_PAUSE     .ASCII_W "Pause"
#include "stick_test.asm"

; CRT/ROM ids: the order of C_CRTROMS_MAN in globals.vhd and of the
; OPTM_G_LOAD_ROM lines in config.vhd
LYNX_CR_CART    .EQU    0

; auto-loads: the order of C_CRTROMS_AUTO in globals.vhd
LYNX_AUTO_BOOT  .EQU    0

; largest cartridge file: 512 KB and the 64 bytes of a .lnx header
LYNX_MAX_HI     .EQU    0x0008
LYNX_MAX_LO     .EQU    0x0040

; savestates (P3)
LYNX_SS_DEV     .EQU    0x0102                  ; C_DEV_LYNX_SS in ../vhdl/globals.vhd
LYNX_SS_SAVE    .EQU    1
LYNX_SS_LOAD    .EQU    2
LYNX_S_SS_SAVED .ASCII_W "Saved to slot "
LYNX_S_SS_LOADED .ASCII_W "Loaded slot "
LYNX_S_SS_SLOT  .ASCII_W "Slot "
LYNX_S_SS_EMPTY .ASCII_W " is empty"
LYNX_S_SS_FAIL  .ASCII_W "Savestate: no answer from the core"
LYNX_S_SS_NEXT  .ASCII_W "Savestate slot "
LYNX_S_SS_OPEN  .ASCII_W " ("
LYNX_S_SS_MS    .ASCII_W " ms)"
LYNX_S_SS_ZERO  .ASCII_W "0."
LYNX_S_SS_DOT   .ASCII_W "."
LYNX_S_SS_DIGIT0 .ASCII_W "0"

; the states file (P4): drive 0, four slots of 128 KB
LYNX_SS_SIZE_HI .EQU    0x0008                  ; 512 KB = 0x0008:0000
LYNX_SS_HALF    .EQU    33536                   ; 2 * 33536 = 131 sectors of a slot
LYNX_SS_DIR     .ASCII_W "/lynx"
LYNX_SS_FILE    .ASCII_W "states.sav"
LYNX_S_SS_OTHER .ASCII_W " is from another game"
LYNX_S_SS_SIZE  .ASCII_W "\n\nThe states file must have\n512 KB (524288 bytes).\n"
LYNX_EXT_SAV    .ASCII_W ".SAV"

LYNX_EXT_LNX    .ASCII_W ".LNX"
LYNX_EXT_LYX    .ASCII_W ".LYX"
LYNX_EXT_O      .ASCII_W ".O"

LYNX_S_TOO_BIG  .ASCII_W "\n\nThe cartridge is too big:\nup to 512 KB (and the 64 bytes\nof a .lnx header).\n"
LYNX_S_EMPTY    .ASCII_W "\n\nThe file is empty.\n"

LYNX_S_NO_BOOT  .ASCII_W "No boot ROM: /lynx/lynxboot.img\nis not on the SD card.\n\nCartridges (*.lnx, *.lyx) need\nthe boot ROM of the Lynx (512\nbytes, not included). BS93\nhomebrew (*.o) runs without it.\n"
LYNX_S_PRESS    .ASCII_W "\n\nPress Return to continue."
LYNX_L_NO_BOOT  .DW     LYNX_S_NO_BOOT, LYNX_S_PRESS, 0

; This needs to be the last thing before the "Variables" sections starts
END_OF_ROM      .DW 0

; ----------------------------------------------------------------------------
; Variables: Need to be located in RAM
; ----------------------------------------------------------------------------

#ifdef RELEASE
                .ORG    0x8000                  ; RAM starts at 0x8000
#endif

; M2M shell variables
#include "../../M2M/rom/shell_vars.asm"
#include "../../M2M/rom/shortcuts_vars.asm"

; P4 step 2: the variables of the stick test screen (padkit)
#include "stick_test_vars.asm"


; ----------------------------------------------------------------------------
; Heap and Stack: Need to be located in RAM after the variables
; ----------------------------------------------------------------------------

; The On-Screen-Menu uses the heap for several data structures. This heap
; is located before the main system heap in memory.
; You need to deduct MENU_HEAP_SIZE from the actual heap size below.
; Example: If your HEAP_SIZE would be 30194, then you write 30194-5149=25045
; instead, but when doing the sanity check calculations, you use 30194
;
; 5149 words comfortably fit the current menu: 333 items, 24 submenus and a
; 2903-character OPTM_ITEMS string give budget 1 = 22 + 2903 + 4*333 = 4257
; words (record header + item string + the groups/stdsel/lines/dependency
; arrays, one word per item each). Budget 2 = (2 * VDRIVES_NUM + submenus +
; CRTROM_MAN_NUM) * OSM width = 27 x 26 = 702 words for the "%s" replacement
; strings and one parking slot per virtual drive (see HELP_MENU). It does
; NOT depend on the item count: it grows by one OSM width (26 words) per
; submenu and per manually loadable CRT/ROM and by two OSM widths per virtual
; drive. Peak use is 4257 + 702 = 4959, leaving 190 words of headroom (see
; LOG_HEAP1/LOG_HEAP2 on the serial console for the live numbers). Keep this
; as small as it safely can be: every word reserved here is one word less
; for the (sorted) file browser heap. Cross-check with
; "python3 M2M/rom/tests/menu_test.py verify".
;
; The OPTM_ITEMS string is read through a 4K window of config.vhd, so it must
; stay below 4096 characters (2903 now).
; P4 step 2: the Controls submenu (179 more lines, 14 more submenus) took the
; menu heap from 2656 to 4996 words and the file browser heap down by as much.
; P4B, second build: a trailing space on the 65 one-letter names of the
; Controls lists (" A ", without it the menu shows "Fire: As") made OPTM_ITEMS
; 65 characters longer: the menu heap 5061 words, the file browser heap 65 less.
; P4C: the menu of 333 lines (Controls a headline over Sticks and Keys, the
; Default lines; Paolo, 2026-12-14): 60 characters and 7 lines more, so the
; menu heap 5149 words (190 of headroom again), the file browser heap 88
; words less, and 14 more for the stack (the total 30208 to 30194, see there).
MENU_HEAP_SIZE  .EQU 5149

#ifndef RELEASE

; heap for storing the sorted structure of the current directory entries
; this needs to be the last variable before the monitor variables as it is
; only defined as "BLOCK 1" to avoid a large amount of null-values in
; the ROM file
HEAP_SIZE       .EQU 2019                       ; 7168 - 5149 = 2019
HEAP            .BLOCK 1

; in RELEASE mode: 27k of heap which leads to a better user experience when
; it comes to folders with a lot of files
#else

HEAP_SIZE       .EQU 25045                      ; 30194 - 5149 = 25045
HEAP            .BLOCK 1

; The monitor variables use 22 words, round to 32 for being safe and subtract
; it from FF00 because this is at the moment the highest address that we
; can use as RAM: 0xFEE0
; The stack starts at 0xFEE0 (search var VAR$STACK_START in m2m-rom.lis to
; calculate the address). To see, if there is enough room for the stack
; given the HEAP_SIZE do this calculation: Add 30194 words to HEAP which
; is currently 0x82DA and subtract the result from 0xFEE0. This yields
; currently a stack size of 1556, which is more than 1.5k words, and therefore
; sufficient for this program.
; Mind the menu: OPTM_RUN and OPTM_SHOW each reserve one stack word per menu
; line (333 lines today), so a much larger menu needs a larger stack.
; P4 step 2: the browser keeps B_STACK_SIZE (768) at the top of the stack, so
; 774 words were left below it; while a callback of the menu draws the menu
; again (a help page, the stick test screen) OPTM_RUN and OPTM_SHOW hold
; 2 x 327 + 3 = 657 of them, 117 stayed free. C64MEGA65 runs 340 lines in a
; stack of 1599 words (its m2m-rom.asm, December 2026).
; P4C: 2 x 334 + 3 = 671 for 333 lines (also for Default sticks and Default
; keys, which draw the menu again from the callback); the heap total is 14
; words smaller (30194 instead of 30208), so 788 words were below
; B_STACK_SIZE and 117 free, as before. The KEYS block of the stick test
; screen adds 2 words of variables (HEAP 0x82DA): 786 below B_STACK_SIZE,
; 115 free (tests/rom_listing_test.py computes it from the listing and wants
; at least 100).

                .ORG    0xFEE0                  ; @TODO: automate calculation
#endif

; STACK_SIZE: Size of the global stack and should be a minimum of 768 words
; after you subtract B_STACK_SIZE.
; B_STACK_SIZE: Size of local stack of the the file- and directory browser. It
; should also have a minimum size of 768 words. If you are not using the
; Shell, then B_STACK_SIZE is not used.
STACK_SIZE      .EQU    1536
B_STACK_SIZE    .EQU    768

#include "../../M2M/rom/main_vars.asm"
