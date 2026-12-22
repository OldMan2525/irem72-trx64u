; irem72 S2 bench program: hand-written V30 test (NASM, 186 ops). Loaded at physical 0x01000 (CS=0x0100, org 0). Own code, no game data.
; Data at DS=SS=0x5000 (physical 0x50000). Every result is stored with a memory write, so the bus WRITE trace is the register/flag dump.
bits 16
cpu 186
org 0
start:
    cli
    xor ax, ax
    mov es, ax
    mov word [es:0x80], hwint        ; vector 0x20 (hardware INT from the PIC model)
    mov word [es:0x82], 0x0100
    mov word [es:0x84], swint        ; vector 0x21 (INT 21h)
    mov word [es:0x86], 0x0100
    mov ax, 0x5000
    mov ds, ax
    mov ss, ax
    mov sp, 0x1000
    ; --- ALU, flags
    mov ax, 0x1234
    mov bx, 0x00ff
    add ax, bx
    mov [0x00], ax
    pushf
    pop cx
    mov [0x02], cx
    sub ax, 0x0200
    mov [0x04], ax
    pushf
    pop cx
    mov [0x06], cx
    mov ax, 0x8000
    cmp ax, 1
    pushf
    pop cx
    mov [0x08], cx
    stc
    mov ax, 5
    adc ax, 7
    mov [0x0a], ax
    sbb ax, 3
    mov [0x0c], ax
    neg ax
    mov [0x0e], ax
    mov ax, 0x00f3
    mov bl, 0x11
    mul bl
    mov [0x10], ax
    mov ax, 1000
    mov bl, 7
    div bl
    mov [0x12], ax
    mov dx, 0
    mov ax, 0x7fff
    mov cx, 0x0123
    mul cx
    mov [0x14], ax
    mov [0x16], dx
    mov ax, 0xff80
    cbw
    cwd
    mov [0x18], dx
    xchg ax, bx
    mov [0x1a], ax
    mov [0x1c], bx
    lea si, [bx+0x12]
    mov [0x1e], si
    ; --- stack, call/ret, 186 ops
    mov ax, 0x1111
    push ax
    push word 0x2222
    push byte -2
    pop bx
    pop cx
    pop dx
    mov [0x20], bx
    mov [0x22], cx
    mov [0x24], dx
    call near sub1
    mov [0x26], ax
    enter 8, 0
    mov word [bp-2], 0x55aa
    mov ax, [bp-2]
    leave
    mov [0x28], ax
    mov ax, 0x8001
    shl ax, 3
    mov [0x2a], ax
    mov ax, 0x8421
    sar ax, 1
    mov [0x2c], ax
    mov ax, 0x1234
    ror ax, 4
    mov [0x2e], ax
    imul ax, bx, 3
    mov [0x30], ax
    mov [0x32], sp
    ; --- strings and odd addresses
    cld
    mov ax, ds
    mov es, ax
    mov di, 0x200
    mov cx, 4
    mov ax, 0xabcd
    rep stosw
    mov si, 0x200
    mov di, 0x300
    mov cx, 4
    rep movsw
    mov byte [0x401], 0x77
    mov byte [0x400], 0x66
    mov ax, [0x401]                  ; unaligned word read
    mov [0x34], ax
    mov word [0x403], 0xbeef         ; unaligned word write
    mov si, 0x200
    lodsb
    mov [0x36], al
    mov di, 0x300
    mov al, 0xcd
    scasb
    pushf
    pop cx
    mov [0x38], cx
    mov si, 0x200
    mov di, 0x300
    cmpsb
    mov [0x3a], si
    mov bx, 0x500
    mov byte [bx+3], 0x5a
    mov al, 3
    xlatb
    mov [0x3c], al
    ; --- IO (byte, word, odd port, dx)
    in al, 0x10
    mov [0x3e], al
    in ax, 0x20
    mov [0x40], ax
    mov al, 0x9a
    out 0x30, al
    mov dx, 0x40
    mov ax, 0x1357
    out dx, ax
    mov dx, 0x43
    in al, dx
    mov [0x42], al
    mov dx, 0x44
    in ax, dx
    mov [0x44], ax
    ; --- loop, conditional jumps
    mov cx, 5
    xor ax, ax
l1: add ax, cx
    loop l1
    mov [0x46], ax
    ; --- far jump / far call
    jmp 0x0100:far1
far1:
    mov ax, cs
    mov [0x48], ax
    call 0x0100:farsub
    mov [0x4a], ax
    ; --- software INT / IRET
    int 0x21
    mov [0x4c], ax
    ; --- hardware interrupt via the PIC model (INT request is held from reset; IF=0 until here)
    mov word [0x4e], 0
    sti
hl: jmp hl                           ; hwint discards its frame and continues at after_hw
after_hw:
    cli
    mov ax, [0x4e]
    mov [0x50], ax
    ; --- final register dump
    mov [0x60], ax
    mov [0x62], bx
    mov [0x64], cx
    mov [0x66], dx
    mov [0x68], si
    mov [0x6a], di
    mov [0x6c], bp
    mov [0x6e], sp
    mov ax, ds
    mov [0x70], ax
    mov ax, es
    mov [0x72], ax
    mov ax, ss
    mov [0x74], ax
    ; --- S12: IO writes at many instruction distances (each must reach a `ce`-gated device exactly once)
    mov cx, 24
    mov dx, 0x40
ioloop:
    mov al, cl
    out 0x40, al
    out dx, al
    nop
    out 0x42, al
    mov bx, cx
    out 0x44, ax
    add bx, [0x00]
    out 0x46, al
    loop ioloop
    mov al, 0
    out 0xfe, al                     ; end marker
dead: jmp dead

sub1:
    mov ax, 0x4321
    ret
farsub:
    mov ax, 0x0f0f
    retf
swint:
    mov ax, 0x7777
    iret
hwint:
    mov word [0x4e], 0x4242
    add sp, 6                        ; drop FLAGS, CS, IP pushed by the interrupt
    jmp 0x0100:after_hw
