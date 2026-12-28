{$mode objfpc}{$H+}{$B+}
unit test_z8010;

{ Z8010 MMU conformance suite (ports tests/test_z8010_conformance.py):
  translation arithmetic, limit ranges, attribute matrix, REF/CHG
  bookkeeping, pass-through/gating, VTR latching, write warnings, bus
  status, command interface. 79 checks.
}

interface

function RunZ8010: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Mmu, z8001_kit;

{ An MMU that is switched on: master enable and translation. }
function FreshMmu: TZ8010;
begin
  Result := TZ8010.Create;
  MmuCmdWrite(Result, $00, M_MSEN or M_TRNS);
end;

{ Writes descriptor Seg through the command interface, as a program would. }
procedure SetDesc(Z: TZ8010; Seg: Integer; Base: Word; Limit, Attr: Byte);
begin
  MmuCmdWrite(Z, $01, Seg);
  MmuCmdWrite(Z, $20, 0);
  MmuCmdWrite(Z, $0B, Base shr 8);
  MmuCmdWrite(Z, $0B, Base and $FF);
  MmuCmdWrite(Z, $0B, Limit);
  MmuCmdWrite(Z, $0B, Attr);
end;

{ Three small wrappers around Translate. Each returns only one of its
  results, which keeps the checks short: Tr the physical address, TrFlags
  the violation flags and TrSup whether the access is suppressed. }
function Tr(Z: TZ8010; Seg, Off: LongWord; NsNormal: Boolean = False;
  IsWrite: Boolean = False; IsFetch: Boolean = False; IsDma: Boolean = False;
  Status: Byte = 0): LongWord;
var
  Fl: Byte;
  Sup: Boolean;
begin
  Result := Z.Translate(Seg, Off, NsNormal, IsWrite, IsFetch, IsDma,
    Status, Fl, Sup);
end;

function TrFlags(Z: TZ8010; Seg, Off: LongWord; NsNormal: Boolean = False;
  IsWrite: Boolean = False; IsFetch: Boolean = False; IsDma: Boolean = False;
  Status: Byte = 0): Byte;
var
  Sup: Boolean;
begin
  Z.Translate(Seg, Off, NsNormal, IsWrite, IsFetch, IsDma, Status, Result, Sup);
end;

function TrSup(Z: TZ8010; Seg, Off: LongWord; IsWrite: Boolean = False;
  IsDma: Boolean = False): Boolean;
var
  Fl: Byte;
begin
  Z.Translate(Seg, Off, False, IsWrite, False, IsDma, 0, Fl, Result);
end;

{ Physical address = base * 256 + offset. The low 8 bits of the offset
  never pass through the adder of the chip. }
procedure TestTranslationArithmetic;
var
  Z: TZ8010;
begin
  Z := FreshMmu;
  SetDesc(Z, 5, $1234, 10, 0);
  Check('base only', Tr(Z, 5, $0000) = $123400, IntToHex(Tr(Z, 5, 0), 6));
  Check('base + offset carry into hi', Tr(Z, 5, $0201) = $123601, '');
  Check('low byte bypasses', Tr(Z, 5, $00FF) = $1234FF, '');
  { The result has 24 bits; a carry out of them is lost. }
  SetDesc(Z, 6, $FFFF, 255, 0);
  Check('bit-24 carry dropped', Tr(Z, 6, $0100) = $000000, '');
  SetDesc(Z, 7, $FFFF, 255, 0);
  Check('top of physical space', Tr(Z, 7, $00FF) = $FFFFFF, '');
  Z.Free;
end;

{ A normal segment allows blocks 0 to N. A stack segment (DIRW) grows
  downwards, so it allows blocks N to 255. }
procedure TestLimitRanges;
var
  Z: TZ8010;
begin
  Z := FreshMmu;
  SetDesc(Z, 2, $0100, 0, 0);
  Check('N=0 last legal offset ok', TrFlags(Z, 2, $00FF) = 0, '');
  Check('N=0 one past legal -> SLV', TrFlags(Z, 2, $0100) = V_SLV, '');
  Check('SLV suppresses', TrSup(Z, 2, $0100), 'no suppress');
  MmuCmdWrite(Z, $11, 0);  { clear the violation register before the next case }
  SetDesc(Z, 3, $0100, 255, 0);
  Check('N=255 offset FFFF ok', TrFlags(Z, 3, $FFFF) = 0, '');
  SetDesc(Z, 4, $0100, 1, A_DIRW);
  Check('DIRW lowest legal ok', TrFlags(Z, 4, $0100) = 0, '');
  Check('DIRW below legal -> SLV', TrFlags(Z, 4, $00FF) = V_SLV, '');
  Check('DIRW top legal ok', TrFlags(Z, 4, $FFFF) = 0, '');
  Z.Free;
end;

{ Each protection attribute with an access that breaks it and one that does
  not. }
procedure TestAttributeMatrix;
var
  Z: TZ8010;
begin
  Z := FreshMmu;
  SetDesc(Z, 1, $0000, 255, A_RD);  { read only }
  Check('RD write -> RDV + suppress',
        (TrFlags(Z, 1, 0, False, True) = V_RDV) and TrSup(Z, 1, 0, True), '');
  Check('RD read ok', TrFlags(Z, 1, 0) = 0, '');
  Z.Free;

  Z := FreshMmu;
  SetDesc(Z, 1, 0, 255, A_SYS);  { system mode only }
  Check('SYS normal access -> SYSV', TrFlags(Z, 1, 0, True) = V_SYSV, '');
  Check('SYS system access ok', TrFlags(Z, 1, 0) = 0, '');
  Z.Free;

  Z := FreshMmu;
  SetDesc(Z, 1, 0, 255, A_CPUI);  { closed to the CPU }
  Check('CPUI CPU access -> CPUIV', TrFlags(Z, 1, 0) = V_CPUIV, '');
  Check('CPUI DMA access ok, no suppress',
        (TrFlags(Z, 1, 0, False, False, False, True) = 0) and
        (not TrSup(Z, 1, 0, False, True)), '');
  Z.Free;

  Z := FreshMmu;
  SetDesc(Z, 1, 0, 255, A_DMAI);  { closed to DMA }
  Check('DMAI DMA -> suppress only, no VTR',
        TrSup(Z, 1, 0, False, True) and (TrFlags(Z, 1, 0, False, False, False, True) = 0)
        and (Z.Vtr = 0), Hex8(Z.Vtr));
  Check('DMAI CPU access ok', TrFlags(Z, 1, 0) = 0, '');
  Z.Free;

  Z := FreshMmu;
  SetDesc(Z, 1, 0, 255, A_EXC);  { execute only }
  Check('EXC data access -> EXCV', TrFlags(Z, 1, 0) = V_EXCV, '');
  Check('EXC fetch access ok', TrFlags(Z, 1, 0, False, False, True) = 0, '');
  Check('EXC fetch/rel cycle legal regardless of R/W [C]',
        TrFlags(Z, 1, 0, False, True, True) = 0, '');
  Z.Free;
end;

{ REF is set by any legal access, CHG by any legal write. An operating
  system uses them to choose what to swap out. }
procedure TestRefChg;
var
  Z: TZ8010;
begin
  Z := FreshMmu;
  SetDesc(Z, 1, 0, 255, 0);
  Tr(Z, 1, $10);
  Check('REF set on read', (Z.Desc[1].Attr and A_REF) <> 0, Hex8(Z.Desc[1].Attr));
  Check('CHG clear after read', (Z.Desc[1].Attr and A_CHG) = 0, '');
  Tr(Z, 1, $10, False, True);
  Check('CHG set on write', (Z.Desc[1].Attr and A_CHG) <> 0,
        Hex8(Z.Desc[1].Attr));
  Z.Free;

  Z := FreshMmu;
  SetDesc(Z, 1, 0, 255, A_RD);
  Tr(Z, 1, 0, False, True);
  Check('violation sets no REF', (Z.Desc[1].Attr and A_REF) = 0,
        Hex8(Z.Desc[1].Attr));
  Z.Free;

  { A write to the last block of a stack segment only warns, so it counts
    as a legal write. }
  Z := FreshMmu;
  SetDesc(Z, 1, $0100, 1, A_DIRW);
  MmuCmdWrite(Z, $11, 0);
  Tr(Z, 1, $100, False, True);
  Check('warning write still sets REF/CHG [C]',
        ((Z.Desc[1].Attr and A_REF) <> 0) and ((Z.Desc[1].Attr and A_CHG) <> 0),
        Hex8(Z.Desc[1].Attr));
  Z.Free;
end;

{ The conditions under which the chip leaves an address alone. }
procedure TestPassthroughGating;
var
  Z: TZ8010;
begin
  { Enabled without translation: addresses pass through unchecked. }
  Z := TZ8010.Create;
  MmuCmdWrite(Z, $00, M_MSEN);
  SetDesc(Z, 1, $BEEF, 0, A_RD or A_SYS);
  Check('pass-through address', Tr(Z, 1, $1234, True, True) = $11234, '');
  Check('pass-through no checks',
        (TrFlags(Z, 1, $1234, True, True) = 0) and (not TrSup(Z, 1, $1234, True)), '');
  Check('pass-through no REF', (Z.Desc[1].Attr and A_REF) = 0, '');
  Z.Free;

  { Fully disabled. }
  Z := TZ8010.Create;
  Check('disabled MMU bypass', (Tr(Z, 2, $BEEF) = $2BEEF) and
        (TrFlags(Z, 2, $BEEF) = 0), '');
  Z.Free;

  { One chip handles 64 of the 128 segments; the URS bit says which half.
    The other half belongs to the second chip. }
  Z := FreshMmu;
  SetDesc(Z, 1, $1000, 255, 0);
  Check('URS=0 translates low half', Tr(Z, 1, 0) = $100000, '');
  SetDesc(Z, 65, $2000, 255, 0);
  Check('URS=0 bypasses high half', (Tr(Z, 65, 0) = (65 shl 16)) and
        (TrFlags(Z, 65, 0) = 0), '');
  Z.Free;

  { With MST set, the chip reacts only to accesses in the mode chosen by
    the NMS bit. That allows separate maps for system and normal mode. }
  Z := FreshMmu;
  MmuCmdWrite(Z, $00, M_MSEN or M_TRNS or M_MST);
  SetDesc(Z, 1, $3000, 255, 0);
  Check('MST/NMS=0 system access translates', Tr(Z, 1, 0) = $300000, '');
  Check('MST/NMS=0 normal access bypasses', Tr(Z, 1, 0, True) = $10000, '');
  Z.Free;
end;

{ The first violation freezes everything the trap handler needs: the type,
  the data address and the instruction address. Later violations set only
  FAIL. }
procedure TestVtrLatching;
var
  Z: TZ8010;
begin
  Z := FreshMmu;
  SetDesc(Z, 1, 0, 255, A_RD);
  { The board reports each instruction address before the instruction runs.
    Here: segment 0A, offset 1234. }
  Z.NoteInstruction($0A, $1234);
  Tr(Z, 1, $0055, False, True);
  Check('RDV latched', (Z.Vtr and V_RDV) <> 0, Hex8(Z.Vtr));
  Check('violation segment latched', Z.VSeg = 1, Hex8(Z.VSeg));
  Check('violation offset hi latched', Z.VOffHi = $00, Hex8(Z.VOffHi));
  Check('instruction segment latched', Z.ISeg = $0A, Hex8(Z.ISeg));
  Check('instruction offset latched', Z.IOffHi = $12, Hex8(Z.IOffHi));
  Check('segment trap raised', Z.SegmentTrap, 'no trap');
  Z.NoteInstruction($0B, $9999);
  SetDesc(Z, 2, 0, 255, A_RD);
  Check('second violation latches FAIL', (TrFlags(Z, 2, $0011, False, True) and V_FAIL) <> 0, '');
  Check('instruction latch still first', Z.ISeg = $0A, Hex8(Z.ISeg));
  Z.SegmentTrap := False;
  Tr(Z, 2, $0012, False, True);
  Check('FAIL blocks further traps', not Z.SegmentTrap, 'trap raised');
  MmuCmdWrite(Z, $11, 0);  { command 11: clear all violation flags }
  Check('VTR reset clears', Z.Vtr = 0, Hex8(Z.Vtr));
  Check('VTR reset re-arms trap', not Z.SegmentTrap, 'trap stuck');
  Tr(Z, 2, $0012, False, True);
  Check('trap re-raised after reset', Z.SegmentTrap, 'no trap');
  Z.Vtr := Z.Vtr or V_SWW or V_FAIL;
  MmuCmdWrite(Z, $13, 0);  { command 13: clear the second-warning flag }
  Check('SWW reset', (Z.Vtr and V_SWW) = 0, Hex8(Z.Vtr));
  MmuCmdWrite(Z, $14, 0);  { command 14: clear the FAIL flag }
  Check('FAIL reset', (Z.Vtr and V_FAIL) = 0, Hex8(Z.Vtr));
  Z.Free;
end;

{ Write warnings. A write into the last block of a stack still succeeds but
  traps, so the kernel can make the stack bigger in time. }
procedure TestWriteWarningFlow;
var
  Z: TZ8010;
begin
  Z := FreshMmu;
  SetDesc(Z, 4, $0100, 1, A_DIRW);
  Check('PWW warning flags', TrFlags(Z, 4, $0100, False, True) = V_PWW, '');  { primary write warning }
  Check('PWW does not suppress', not TrSup(Z, 4, $0100, True), 'suppressed');
  Check('PWW traps', Z.SegmentTrap, 'no trap');
  Check('PWW physical still translated', Tr(Z, 4, $0100) = $010100, '');
  Check('write above warning block ok', TrFlags(Z, 4, $0200, False, True) = 0, '');
  MmuCmdWrite(Z, $11, 0);
  { Now make another violation first. A warning that comes while a
    violation is still recorded gives SWW (secondary warning). }
  SetDesc(Z, 2, $0100, 255, A_SYS);
  Tr(Z, 2, 0, True);
  Check('SWW on flagged VTR', TrFlags(Z, 4, $0100, False, True) = V_SWW, '');
  Z.SegmentTrap := False;
  Check('second warning no trap, no new flag',
        (TrFlags(Z, 4, $0101, False, True) = 0) and (not Z.SegmentTrap), '');
  MmuCmdWrite(Z, $11, 0);
  Tr(Z, 2, 0, True);
  Z.SegmentTrap := False;
  Check('Normal-mode warning on flagged VTR -> FAIL',
        TrFlags(Z, 4, $0100, True, True) = V_FAIL, '');
  Check('the warning that sets FAIL traps', Z.SegmentTrap, 'no trap');
  Z.SegmentTrap := False;
  TrFlags(Z, 4, $0100, True, True);
  Check('a warning after FAIL does not trap', not Z.SegmentTrap, 'trap raised');
  Z.Free;
end;

{ The bus status register keeps the kind of access that failed: the CPU
  status code, bit 3 for a read, bit 4 for normal mode. }
procedure TestBusStatus;
var
  Z: TZ8010;
begin
  Z := FreshMmu;
  SetDesc(Z, 1, 0, 255, A_RD);
  Tr(Z, 1, 0, False, True, False, False, 5);
  Check('bus status: code + write + system', Z.BusStatus = 5,
        Hex8(Z.BusStatus));
  MmuCmdWrite(Z, $11, 0);
  SetDesc(Z, 1, 0, 255, A_SYS);
  Tr(Z, 1, 0, True, False, False, False, 2);
  Check('bus status: code + read + normal', Z.BusStatus = 2 or $08 or $10,
        Hex8(Z.BusStatus));
  Z.Free;
end;

{ The command set: registers, and the different ways to read and write
  descriptors. }
procedure TestCommandInterface;
const
  ExpLimit: array[0..3] of Word = (4, 8, 1, 2);
var
  Z: TZ8010;
  Raised: Boolean;
  I: Integer;
  Ok: Boolean;
begin
  Z := FreshMmu;
  MmuCmdWrite(Z, $00, $C5);
  Check('mode readback', MmuCmdRead(Z, $00) = $C5, '');
  MmuCmdWrite(Z, $01, $33);
  Check('SAR is 6 bits', MmuCmdRead(Z, $01) = $33 and 63, '');
  MmuCmdWrite(Z, $20, 3);
  Check('DSC readback', MmuCmdRead(Z, $20) = 3, '');
  MmuCmdWrite(Z, $01, 7);
  MmuCmdWrite(Z, $20, 0);
  MmuCmdWrite(Z, $08, $12);  { command 08: base byte chosen by the pointer }
  MmuCmdWrite(Z, $20, 1);
  MmuCmdWrite(Z, $08, $34);
  Check('base via DSC', Z.Desc[7].Base = $1234, '');
  MmuCmdWrite(Z, $20, 0);
  Check('BAH read', MmuCmdRead(Z, $08) = $12, '');
  MmuCmdWrite(Z, $01, 9);
  MmuCmdWrite(Z, $20, 0);
  MmuCmdWrite(Z, $0B, $AA);  { command 0B: walk through the four bytes }
  MmuCmdWrite(Z, $0B, $BB);
  MmuCmdWrite(Z, $0B, 3);
  MmuCmdWrite(Z, $0B, $C7);
  Check('descriptor walk stored',
        (Z.Desc[9].Base = $AABB) and (Z.Desc[9].Limit = 3) and
        (Z.Desc[9].Attr = $C7), '');
  MmuCmdWrite(Z, $20, 0);
  Ok := (MmuCmdRead(Z, $0B) = $AA) and (MmuCmdRead(Z, $0B) = $BB) and
        (MmuCmdRead(Z, $0B) = 3) and (MmuCmdRead(Z, $0B) = $C7);
  Check('descriptor walk reads back', Ok, 'walk mismatch');
  MmuCmdWrite(Z, $01, 0);
  MmuCmdWrite(Z, $0D, $11);  { command 0D: limit byte, then next descriptor }
  MmuCmdWrite(Z, $0D, $22);
  Check('auto-inc wrote descriptors 0 and 1',
        (Z.Desc[0].Limit = $11) and (Z.Desc[1].Limit = $22), '');
  Check('SAR advanced twice', MmuCmdRead(Z, $01) = 2, '');
  MmuCmdWrite(Z, $01, 63);
  MmuCmdWrite(Z, $0D, 9);
  Check('SAR wraps to 0', MmuCmdRead(Z, $01) = 0, '');

  Z.Free;
  Z := FreshMmu;
  { Command 0F again, for four descriptors in a row. }
  MmuCmdWrite(Z, $01, 12);
  MmuCmdWrite(Z, $20, 0);
  MmuCmdWrite(Z, $0F, $01);
  MmuCmdWrite(Z, $0F, $00);
  MmuCmdWrite(Z, $0F, 4);
  MmuCmdWrite(Z, $0F, A_REF);
  MmuCmdWrite(Z, $20, 0);
  MmuCmdWrite(Z, $0F, $02);
  MmuCmdWrite(Z, $0F, $00);
  MmuCmdWrite(Z, $0F, 8);
  MmuCmdWrite(Z, $0F, A_REF);
  MmuCmdWrite(Z, $20, 0);
  MmuCmdWrite(Z, $0F, $03);
  MmuCmdWrite(Z, $0F, $00);
  MmuCmdWrite(Z, $0F, 1);
  MmuCmdWrite(Z, $0F, A_REF);
  MmuCmdWrite(Z, $20, 0);
  MmuCmdWrite(Z, $0F, $04);
  MmuCmdWrite(Z, $0F, $00);
  MmuCmdWrite(Z, $0F, 2);
  MmuCmdWrite(Z, $0F, A_REF);
  Ok := True;
  for I := 0 to 3 do
    if (Z.Desc[12 + I].Base <> $0100 * (I + 1)) or
       (Z.Desc[12 + I].Limit <> ExpLimit[I]) then
      Ok := False;
  Check('block load via auto-inc', Ok, '');

  Z.Free;
  Z := FreshMmu;
  MmuCmdWrite(Z, $15, 0);  { command 15: CPU-inhibit in all descriptors }
  Ok := True;
  for I := 0 to 63 do
    if (Z.Desc[I].Attr and A_CPUI) = 0 then
      Ok := False;
  Check('set all CPUI', Ok, 'not all');
  MmuCmdWrite(Z, $16, 0);  { command 16: DMA-inhibit in all descriptors }
  Ok := True;
  for I := 0 to 63 do
    if (Z.Desc[I].Attr and A_DMAI) = 0 then
      Ok := False;
  Check('set all DMAI', Ok, 'not all');
  Raised := False;
  try
    MmuCmdRead(Z, $11);
  except on E: EMmuCommandError do Raised := True; end;
  Check('write-only command read rejected', Raised, '');
  Z.Free;
end;

{ An unknown command must raise. }
procedure TestUnknownCommand;
var
  Z: TZ8010;
  Raised: Boolean;
begin
  Z := FreshMmu;
  Raised := False;
  try
    MmuCmdWrite(Z, $99, 0);
  except on E: EMmuCommandError do Raised := True; end;
  Check('unknown command visible error', Raised, '');
  Z.Free;
end;

{ If an access breaks two rules, the execute-only violation is not reported
  beside the other one. }
procedure TestExcSuppressedByOtherViolation;
var
  Z: TZ8010;
  F: Byte;
begin
  Z := FreshMmu;
  SetDesc(Z, 1, 0, 0, A_EXC);
  { read the flags once: a second violation also latches V_FAIL, and the
    order in which a compiler evaluates arguments is not defined }
  F := TrFlags(Z, 1, $0100);
  Check('EXC+SLV reports SLV only (EXCV suppressed)', F = V_SLV, Hex8(F));
  MmuCmdWrite(Z, $11, 0);
  Z.SegmentTrap := False;
  F := TrFlags(Z, 1, $00FF);
  Check('EXC alone still fires on data access', F = V_EXCV, Hex8(F));
  Z.Free;
end;

{ The emulator caches translations inside the MMU. Rewriting a descriptor
  must throw the cached result away. }
procedure TestDescriptorRewriteInvalidatesCache;
var
  Z: TZ8010;
begin
  Z := FreshMmu;
  SetDesc(Z, 5, $1234, 10, 0);
  Check('first mapping cached', Tr(Z, 5, $0000) = $123400,
    IntToHex(Tr(Z, 5, 0), 6));
  SetDesc(Z, 5, $2000, 10, 0);
  Check('rewrite descriptor takes effect (cache invalidated)',
    Tr(Z, 5, $0000) = $200000, IntToHex(Tr(Z, 5, 0), 6));
  Z.Free;
end;

function RunZ8010: Integer;
begin
  ResetCounts;
  TestTranslationArithmetic;
  TestLimitRanges;
  TestAttributeMatrix;
  TestRefChg;
  TestPassthroughGating;
  TestVtrLatching;
  TestWriteWarningFlow;
  TestBusStatus;
  TestCommandInterface;
  TestUnknownCommand;
  TestExcSuppressedByOtherViolation;
  TestDescriptorRewriteInvalidatesCache;
  Result := Summary('mmu');
end;

end.
