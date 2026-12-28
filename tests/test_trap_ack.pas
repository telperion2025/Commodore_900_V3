{$mode objfpc}{$H+}{$B+}
unit test_trap_ack;

{ Trap-delivery / segment-trap-acknowledge suite (ports
  tests/test_trap_ack.py): the architectural trap cycle (PSA vectoring,
  program-status push, mode switch) and the machine-layer Z8010
  segment-trap acknowledge cycle (request, acknowledge data on the
  stack, SEGTRAP delivery, VTR retention, re-arm).
  64 checks + 1 ROM-gated skip without ROMs (70 with).
}

interface

function RunTrapAck: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Mmu,
  C900P.Loader, z8001_kit;

{ A machine small enough to follow by hand: 1 MB of RAM from address 0 and
  one MMU with four segments. ModeExtra adds bits to the MMU mode register;
  the chip returns them in the acknowledge cycle. }
procedure SegTrapMachine(out C: TCore; out B: TBoard; out Mmu: TZ8010;
  ModeExtra: Byte);
begin
  C := TCore.Create;
  B := TBoard.Create(C, TBus.Create);
  { RAM normally starts at segment 8. Moving it to 0 puts the test programs
    and the vector table in plain RAM. }
  B.Mem.RamSegLo := 0;
  B.Mem.RamSegHi := $0F;
  Mmu := TZ8010.Create;
  B.AttachMmu(Mmu, $FC, 'MMU_U2');
  Mmu.Mode := M_MSEN or M_TRNS or ModeExtra;
  { Segment 0: code and vectors, mapped to itself. Segment 1: stack.
    Segment 2: read only. Segment 3: system mode only. }
  Mmu.Desc[0].Base := $0000;
  Mmu.Desc[0].Limit := $3F;
  Mmu.Desc[0].Attr := $00;
  Mmu.Desc[1].Base := $0100;
  Mmu.Desc[1].Limit := $FF;
  Mmu.Desc[1].Attr := $00;
  Mmu.Desc[2].Base := $0500;
  Mmu.Desc[2].Limit := $3F;
  Mmu.Desc[2].Attr := A_RD;
  Mmu.Desc[3].Base := $0600;
  Mmu.Desc[3].Limit := $3F;
  Mmu.Desc[3].Attr := A_SYS;
end;

{ A privileged instruction in normal mode. The trap pushes four words on
  the system stack (PC segment, PC offset, FCW, opcode) and loads a new FCW
  and PC from the vector table. }
procedure TestPrivilegedTrapCycle;
var
  C: TCore;
  Sp: LongWord;
begin
  C := TCore.Create;
  { The handler is LD R9,#BEEF, so R9 shows that it ran. }
  PsaEntry(C.Mem, PSA_TRAP, $C000, 0, $1000);
  WordsAt(C.Mem, $1000, [$2109, $BEEF]);
  WordsAt(C.Mem, $2000, [$7A00, $8D00]);  { HALT, which is privileged }
  C.ChangeFcw(F_SEG);
  { The system stack pointer while the CPU is in normal mode: segment 1,
    offset 8000. }
  C.NspSeg := $0100;
  C.NspOff := $8000;
  C.SetPc($2000);
  { The first Step finds the trap and only records it. The second one
    delivers it and runs the first instruction of the handler. }
  Step(C);
  Check('privileged trap requested', C.TrapReq = TRAP_PRIVILEGED,
    IntToStr(C.TrapReq));
  Check('faulting PC rewound', C.Pc = $2000, IntToHex(C.Pc, 6));
  Step(C);
  Check('delivered via TRAP vector (handler runs)',
    (C.Pc = $1004) and (C.Rw(9) = $BEEF),
    IntToHex(C.Pc, 6) + ' r9=' + Hex16(C.Rw(9)));
  Check('new FCW from PSA entry', C.Fcw = $C000, Hex16(C.Fcw));
  Check('mode switched to segmented system', C.SegMode and C.SysMode,
    Hex16(C.Fcw));
  Check('request cleared', C.TrapReq = 0, IntToStr(C.TrapReq));
  Check('last trap recorded', C.LastTrap = TRAP_PRIVILEGED,
    IntToStr(C.LastTrap));
  Check('SP after 4 pushed words', C.Rw(15) = $7FF8, Hex16(C.Rw(15)));  { 8000 minus 8 bytes }
  Sp := (1 shl 16) or C.Rw(15);
  Check('stack: opcode word on top', C.RdW(Sp) = $7A00, Hex16(C.RdW(Sp)));
  Check('stack: old FCW', C.RdW(Sp + 2) = F_SEG, Hex16(C.RdW(Sp + 2)));
  Check('stack: pushed PC = faulting instruction',
    (C.RdW(Sp + 4) = $0000) and (C.RdW(Sp + 6) = $2000),
    Hex16(C.RdW(Sp + 4)) + ' ' + Hex16(C.RdW(Sp + 6)));
  C.Free;
end;

{ The same for an opcode that does not exist. The test looks one up in the
  opcode table. }
procedure TestReservedTrapCycle;
var
  C: TCore;
  Op, Bad: Word;
  Sp: LongWord;
begin
  C := TCore.Create;
  PsaEntry(C.Mem, PSA_TRAP, $C000, 0, $1000);
  WordsAt(C.Mem, $1000, [$2109, $BEEF]);
  Bad := 0;
  for Op := 0 to $FFFF do
    if TMnem(OpMnem[Op]) = mnReserved then
    begin
      Bad := Op;
      Break;
    end;
  WordsAt(C.Mem, $2000, [Bad]);
  C.ChangeFcw(F_SEG);
  C.NspSeg := $0100;
  C.NspOff := $8000;
  C.SetPc($2000);
  Step(C);
  Check('reserved trap requested', C.TrapReq = TRAP_RESERVED,
    IntToStr(C.TrapReq));
  Step(C);
  Check('reserved trap delivered via TRAP vector',
    (C.Pc = $1004) and (C.Rw(9) = $BEEF), IntToHex(C.Pc, 6));
  Sp := (1 shl 16) or C.Rw(15);
  Check('stack: bad opcode word on top', C.RdW(Sp) = Bad,
    Hex16(C.RdW(Sp)));
  Check('last trap recorded', C.LastTrap = TRAP_RESERVED,
    IntToStr(C.LastTrap));
  C.Free;
end;

{ SC, the system call. The pushed PC points after the instruction, because
  the call must not be repeated. }
procedure TestSyscallTrapCycle;
var
  C: TCore;
  Sp: LongWord;
begin
  C := TCore.Create;
  PsaEntry(C.Mem, PSA_SYSCALL, $C000, 0, $1400);  { LD R8,#CAFE at 1400 }
  WordsAt(C.Mem, $1400, [$2108, $CAFE]);
  C.ChangeFcw(F_SEG or F_SN);
  C.SetRw(14, $0100);
  C.SetRw(15, $8000);
  WordsAt(C.Mem, $2000, [$7F00, $8D00]);  { SC #0 }
  C.SetPc($2000);
  Step(C);
  Check('syscall trap requested', C.TrapReq = TRAP_SYSCALL,
    IntToStr(C.TrapReq));
  Step(C);
  Check('delivered via SYSCALL vector',
    (C.Pc = $1404) and (C.Rw(8) = $CAFE),
    IntToHex(C.Pc, 6) + ' r8=' + Hex16(C.Rw(8)));
  Sp := (1 shl 16) or C.Rw(15);
  Check('pushed PC = next instruction', C.RdW(Sp + 6) = $2002,
    Hex16(C.RdW(Sp + 6)));
  C.Free;
end;

{ The whole life of a segment trap: the MMU refuses a write, the
  instruction still ends, the CPU then runs an acknowledge cycle in which
  the chip identifies itself, and the handler starts. }
procedure TestSegmentTrapAck;
var
  C: TCore;
  B: TBoard;
  Mmu: TZ8010;
  Sp: LongWord;
begin
  SegTrapMachine(C, B, Mmu, $03);
  PsaEntry(C.Mem, PSA_SEGTRAP, $C000, 0, $3000);
  WordsAt(C.Mem, $3000, [$2107, $1234]);
  C.ChangeFcw(F_SEG or F_SN);
  C.SetRw(14, $0100);
  C.SetRw(15, $8000);
  { LDB to segment 2, offset 0100, with the constant AA. That segment is
    read only. }
  WordsAt(C.Mem, $2000, [$4C05, $8200, $0100, $00AA, $8D00]);
  C.SetPc($2000);
  B.Step;
  Check('violation latched: V_RDV', (Mmu.Vtr and V_RDV) <> 0, Hex8(Mmu.Vtr));
  Check('segment trap requested', Mmu.SegmentTrap, 'not set');
  Check('request not yet delivered', C.TrapReq = 0, IntToStr(C.TrapReq));
  Check('suppressed write', B.Mem.ReadB($050100) = 0,
    Hex8(B.Mem.ReadB($050100)));
  B.Step;
  Check('delivered via SEGTRAP vector (handler runs)',
    (C.Pc = $3004) and (C.Rw(7) = $1234),
    IntToHex(C.Pc, 6) + ' r7=' + Hex16(C.Rw(7)));
  Check('new FCW from SEGTRAP entry', C.Fcw = $C000, Hex16(C.Fcw));
  Check('request re-armed', not Mmu.SegmentTrap, 'still set');
  Check('acknowledge logged',
    (Length(B.SegTrapLog) = 1) and (B.SegTrapLog[0].Name = 'MMU_U2') and
    (B.SegTrapLog[0].Ack = ((M_MSEN or M_TRNS or $03) and $FF)),
    IntToStr(Length(B.SegTrapLog)));
  Check('VTR retains violation after ack', (Mmu.Vtr and V_RDV) <> 0,
    Hex8(Mmu.Vtr));
  Check('last trap recorded', C.LastTrap = TRAP_SEGMENT,
    IntToStr(C.LastTrap));
  Sp := (1 shl 16) or C.Rw(15);
  { The word on top is what the MMU answered in the acknowledge cycle, not
    an opcode. }
  Check('stack: ack data on top', C.RdW(Sp) = (M_MSEN or M_TRNS or $03),
    Hex16(C.RdW(Sp)));
  Check('stack: old FCW', C.RdW(Sp + 2) = (F_SEG or F_SN),
    Hex16(C.RdW(Sp + 2)));
  { The write itself was finished (without effect), so the pushed PC is
    that of the next instruction. }
  Check('stack: pushed PC = next instruction (faulting one completed)',
    (C.RdW(Sp + 4) = $0000) and (C.RdW(Sp + 6) = $2008),
    Hex16(C.RdW(Sp + 4)) + ' ' + Hex16(C.RdW(Sp + 6)));
  Check('violation segment latched', Mmu.VSeg = 2, IntToStr(Mmu.VSeg));
  MmuCmdWrite(Mmu, $11, 0);
  Check('VTR reset clears violation', Mmu.Vtr = 0, Hex8(Mmu.Vtr));
  C.Free;
end;

{ A program in normal mode reads a segment that only the kernel may use.
  The read gives 0 and then the trap follows. }
procedure TestSystemOnlyViolationNormalMode;
var
  C: TCore;
  B: TBoard;
  Mmu: TZ8010;
begin
  SegTrapMachine(C, B, Mmu, 0);
  PsaEntry(C.Mem, PSA_SEGTRAP, $C000, 0, $3000);
  WordsAt(C.Mem, $3000, [$2107, $1234]);
  WordsAt(C.Mem, $2000, [$6001, $8300, $0100]);
  C.ChangeFcw(F_SEG);
  C.NspSeg := $0100;
  C.NspOff := $8000;
  C.SetPc($2000);
  B.Step;
  Check('SYSV latched', (Mmu.Vtr and V_SYSV) <> 0, Hex8(Mmu.Vtr));
  Check('suppressed read returns 0', C.Rb(1) = 0, Hex8(C.Rb(1)));
  B.Step;
  Check('segment trap delivered (handler runs)',
    (C.Pc = $3004) and (C.Rw(7) = $1234),
    IntToHex(C.Pc, 6) + ' r7=' + Hex16(C.Rw(7)));
  C.Free;
end;

{ After a reset the MMU is off and must pass addresses through unchanged.
  Otherwise the ROM could never start. }
procedure TestTranslationPassthrough;
var
  C: TCore;
  B: TBoard;
  Mmu: TZ8010;
  Img: array of Byte;
  I: LongWord;
begin
  C := TCore.Create;
  B := TBoard.Create(C, TBus.Create);
  Mmu := TZ8010.Create;
  B.AttachMmu(Mmu, $FC, 'MMU_U2');
  SetLength(Img, $8000);
  for I := 0 to $7FFF do
    Img[I] := 0;
  { A reset record (FCW C000, PC 0020) and the instruction LD R0,#1234,
    byte by byte. }
  Img[2] := $C0;
  Img[3] := $00;
  Img[4] := $80;
  Img[6] := $00;
  Img[7] := $20;
  Img[$20] := $21;
  Img[$21] := $00;
  Img[$22] := $12;
  Img[$23] := $34;
  B.Reset(Img, 0);
  B.Mem.RamSegLo := 0;
  B.Run(2);
  Check('reset FCW from PSA word 2', C.Fcw = $C000, Hex16(C.Fcw));
  Check('pass-through boot code ran', C.Rw(0) = $1234, Hex16(C.Rw(0)));
  Check('no traps raised', (C.TrapReq = 0) and (Length(B.SegTrapLog) = 0),
    IntToStr(C.TrapReq));
  C.Free;
end;

{ The same program with translation on and segment 0 mapped to itself. }
procedure TestMmuTranslatedBoot;
var
  C: TCore;
  B: TBoard;
  Mmu: TZ8010;
begin
  SegTrapMachine(C, B, Mmu, 0);
  PsaEntry(C.Mem, 0, $C000, 0, $20);
  WordsAt(C.Mem, $20, [$2100, $1234]);
  C.ChangeFcw($C000);
  C.SetPcLong($80000020);
  B.Run(2);
  Check('translated boot code ran', C.Rw(0) = $1234, Hex16(C.Rw(0)));
  Check('no violations with identity map', Mmu.Vtr = 0, Hex8(Mmu.Vtr));
  C.Free;
end;

{ Runs 400,000 instructions of the real ROM: it must reach its memory test,
  switch the MMU on and cause no violation. }
procedure TestRealRomSegmentTrap;
var
  C: TCore;
  B: TBoard;
  Mmu: TZ8010;
  I: LongWord;
  SeenRamCheck: Boolean;
  Raised: Boolean;
  ErrMsg: string;
begin
  if not HaveRoms then
  begin
    Skip('real-ROM segment trap gate');
    Exit;
  end;
  MakeServerRoms(C, B);
  Mmu := B.Mmus[0].Mmu;
  Check('real ROM reset FCW = PSA word 2', C.Fcw = $C000, Hex16(C.Fcw));
  SeenRamCheck := False;
  Raised := False;
  ErrMsg := '';
  try
    for I := 1 to 400000 do
    begin
      if (C.Pc >= $0DC0) and (C.Pc <= $0DCC) then
        SeenRamCheck := True;
      B.Step;
    end;
  except
    on E: EMachineError do
    begin
      Raised := True;
      ErrMsg := E.Message;
    end;
  end;
  Check('400k board steps without core error', not Raised, ErrMsg);
  { 0x0DC0..0x0DCC is the Commodore EPROM's RAM_check loop: an address
    pin that only applies to that image (any other ROM skips it) }
  if HaveRealRoms then
    Check('reached the RAM_check loop', SeenRamCheck, 'RAM_check not seen')
  else
    Skip('RAM_check loop address (Commodore EPROM pin)');
  Check('ROM enabled translation (MSEN seen)', (Mmu.Mode and $80) <> 0,
    Hex8(Mmu.Mode));
  Check('no spurious violation on the way to the getchar gate',
    (Mmu.Vtr = 0) and (Length(B.SegTrapLog) = 0),
    'vtr=' + Hex8(Mmu.Vtr) + ' log=' + IntToStr(Length(B.SegTrapLog)));
  Check('trap request not pending', not Mmu.SegmentTrap, 'still set');
  C.Free;
end;

{ Opcode 0Exx asks for an arithmetic coprocessor (EPU), which the C900 does
  not have. With the EPU bit clear in the FCW the CPU traps. The PC then
  points at the second word. }
procedure TestExtEpuTrapCycle;
var
  C: TCore;
  Sp: LongWord;
begin
  C := TCore.Create;
  PsaEntry(C.Mem, PSA_EPU, $C000, 0, $1000);
  WordsAt(C.Mem, $1000, [$2109, $BEEF]);
  WordsAt(C.Mem, $2000, [$0E55, $8D00]);
  C.ChangeFcw(F_SEG);
  C.NspSeg := $0100;
  C.NspOff := $8000;
  C.SetPc($2000);
  Step(C);
  Check('EPU trap requested', C.TrapReq = TRAP_EPU, IntToStr(C.TrapReq));
  Check('PC left at the second word (0x2002)', C.Pc = $2002,
    IntToHex(C.Pc, 6));
  Step(C);
  Check('delivered via EPU vector (handler runs)',
    (C.Pc = $1004) and (C.Rw(9) = $BEEF),
    IntToHex(C.Pc, 6) + ' r9=' + Hex16(C.Rw(9)));
  Check('new FCW from EPU PSA entry', C.Fcw = $C000, Hex16(C.Fcw));
  Check('request cleared', C.TrapReq = 0, IntToStr(C.TrapReq));
  Check('last trap recorded', C.LastTrap = TRAP_EPU, IntToStr(C.LastTrap));
  Sp := (1 shl 16) or C.Rw(15);
  Check('stack: opcode word on top', C.RdW(Sp) = $0E55, Hex16(C.RdW(Sp)));
  Check('stack: pushed PC = 0x2002 (second word)',
    (C.RdW(Sp + 4) = $0000) and (C.RdW(Sp + 6) = $2002),
    Hex16(C.RdW(Sp + 4)) + ' ' + Hex16(C.RdW(Sp + 6)));
  C.Free;
end;

{ With the EPU bit set, the CPU assumes that the coprocessor takes the
  instruction, and goes on. }
procedure TestExtEpuEnabledNoop;
var
  C: TCore;
begin
  C := TCore.Create;
  WordsAt(C.Mem, $2000, [$0E55, $8D00, $8D00]);
  C.ChangeFcw(F_SEG or F_EPU);
  C.SetPc($2000);
  Step(C);
  Check('ext0e enabled: no trap', C.TrapReq = 0, IntToStr(C.TrapReq));
  Check('ext0e enabled: single-word consume', C.Pc = $2002,
    IntToHex(C.Pc, 6));
  C.Free;
end;

{ BPT, the breakpoint instruction. It uses the same vector as the other
  traps. }
procedure TestBptTrapCycle;
var
  C: TCore;
  Sp: LongWord;
begin
  C := TCore.Create;
  PsaEntry(C.Mem, PSA_TRAP, $C000, 0, $1000);
  WordsAt(C.Mem, $1000, [$2109, $BEEF]);
  WordsAt(C.Mem, $2000, [$3600, $8D00]);
  C.ChangeFcw(F_SEG);
  C.NspSeg := $0100;
  C.NspOff := $8000;
  C.SetPc($2000);
  Step(C);
  Check('bpt trap requested', C.TrapReq = TRAP_BREAKPOINT,
    IntToStr(C.TrapReq));
  Step(C);
  Check('delivered via TRAP vector (handler runs)',
    (C.Pc = $1004) and (C.Rw(9) = $BEEF),
    IntToHex(C.Pc, 6) + ' r9=' + Hex16(C.Rw(9)));
  Sp := (1 shl 16) or C.Rw(15);
  Check('stack: bpt opcode word on top', C.RdW(Sp) = $3600,
    Hex16(C.RdW(Sp)));
  C.Free;
end;

{ IRET must undo the trap completely: PC, FCW, stack pointer and the user's
  own registers. }
procedure TestIretRoundTrip;
var
  C: TCore;
begin
  C := TCore.Create;
  PsaEntry(C.Mem, PSA_TRAP, $C000, 0, $1000);
  WordsAt(C.Mem, $1000, [$2109, $BEEF, $7B00]);
  WordsAt(C.Mem, $2000, [$7A00, $8D00]);
  C.ChangeFcw(F_SEG);
  C.NspSeg := $0100;
  C.NspOff := $8000;
  C.SetPc($2000);
  Step(C);
  Step(C);
  Check('trap delivered to handler', C.Pc = $1004, IntToHex(C.Pc, 6));
  Step(C);
  Check('iret restores faulting PC', C.Pc = $2000, IntToHex(C.Pc, 6));
  Check('iret restores FCW', C.Fcw = F_SEG, Hex16(C.Fcw));
  Check('iret fully pops the system stack', C.NspOff = $8000,
    Hex16(C.NspOff));
  Check('user SP register untouched by the trap/iret', C.Rw(15) = $0000,
    Hex16(C.Rw(15)));
  Check('no new trap from iret', C.TrapReq = 0, IntToStr(C.TrapReq));
  C.Free;
end;

{ HALT stops the CPU in system mode and traps in normal mode. }
procedure TestHaltPrivilegeEdge;
var
  C: TCore;
begin
  C := TCore.Create;
  C.ChangeFcw(F_SEG);
  C.SetPc($2000);
  WordsAt(C.Mem, $2000, [$7A00]);
  Step(C);
  Check('halt in normal mode raises privileged trap',
    C.TrapReq = TRAP_PRIVILEGED, IntToStr(C.TrapReq));
  Check('halt in normal mode does not halt', not C.Halt, '');
  C.Free;

  C := TCore.Create;
  C.ChangeFcw(F_SEG or F_SN);
  C.SetPc($2000);
  WordsAt(C.Mem, $2000, [$7A00]);
  Step(C);
  Check('halt in system mode halts', C.Halt, '');
  Check('halt in system mode raises no trap', C.TrapReq = 0,
    IntToStr(C.TrapReq));
  C.Free;
end;

function RunTrapAck: Integer;
begin
  ResetCounts;
  TestPrivilegedTrapCycle;
  TestReservedTrapCycle;
  TestSyscallTrapCycle;
  TestSegmentTrapAck;
  TestSystemOnlyViolationNormalMode;
  TestTranslationPassthrough;
  TestMmuTranslatedBoot;
  TestRealRomSegmentTrap;
  TestExtEpuTrapCycle;
  TestExtEpuEnabledNoop;
  TestBptTrapCycle;
  TestIretRoundTrip;
  TestHaltPrivilegeEdge;
  Result := Summary('trap-ack');
end;

end.
