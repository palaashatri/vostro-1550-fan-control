; smmcall.asm - trigger a software SMI with preset registers.
; SmmTrigger(EAXin, EBXin, ECXin, EDXin, OutRegs*) -> VOID
;   RCX = EAX input, RDX = EBX input, R8 = ECX input, R9 = EDX input,
;   [rsp+28h] (5th arg) = pointer to UINT32[4] {EAX,EBX,ECX,EDX} outputs.
; The byte written to APMC port 0xB2 is AL (= EAX low byte, 0xA3 for i8k
; commands), which routes to the registered SW-SMI handler. On RSM the
; registers hold handler-modified values; we store them to the out block.

.code

SmmTrigger PROC
    push rbx
    push rsi
    push rdi
    push rbp
    sub rsp, 20h

    mov eax, ecx        ; EAX = in.EAX
    mov ebx, edx        ; EBX = in.EBX
    mov ecx, r8d        ; ECX = in.ECX
    mov edx, r9d        ; EDX = in.EDX (preserved: imm8 OUT does not use DX)

    out 0B2h, al        ; trigger SMI; AL selects handler (0xA3)

    mov r10, [rsp + 68h] ; 5th argument pointer (after 4 pushes + sub 20h: offset 40h+28h)
    mov [r10 + 0], eax
    mov [r10 + 4], ebx
    mov [r10 + 8], ecx
    mov [r10 + 12], edx

    add rsp, 20h
    pop rbp
    pop rdi
    pop rsi
    pop rbx
    ret
SmmTrigger ENDP

END
