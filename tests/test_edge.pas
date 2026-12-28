{$mode objfpc}{$H+}{$B+}
unit test_edge;

{ Edge-case suite (ports tests/test_z8001_edge.py @ 0c58b81): boundary
  flag behaviour, width/packing corners, addressing edges, branch-distance
  limits, stack alignment, trap edges. fresh() here is NON-segmented,
  non-system (FCW=0) per the Python kit.
}

interface

function RunEdge: Integer;

implementation

uses
  SysUtils,
  C900P.Cpu.K, C900P.Cpu, z8001_kit;

{ Limits of the signed and unsigned ranges: overflow without carry, and
  carry without overflow. }
procedure TestAddFlagBoundaries;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(2, $7FFF);
  Step1(C, [AsmWord('Z01_0000_dddd_imm16', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0), $0001]);
  Check('add 0x7FFF+1 V', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  Check('add 0x7FFF+1 no C', (C.Fcw and F_C) = 0, Hex16(C.Fcw));
  Check('add 0x7FFF+1 S', (C.Fcw and F_S) <> 0, Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.SetRw(2, $FFFF);
  Step1(C, [AsmWord('Z01_0000_dddd_imm16', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0), $0001]);
  Check('add 0xFFFF+1 C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('add 0xFFFF+1 Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  C.Free;

  { Byte addition also keeps the half carry (H, out of bit 3) and the DA
    flag, which tells DAB whether the last operation was a subtraction. }
  C := FreshEdge;
  C.Fcw := F_DA;
  C.SetRw(2, $0800);
  C.SetRb(2, $08);
  Step1(C, [AsmWord('Z00_0000_dddd_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0), $0008]);
  Check('addb H', (C.Fcw and F_H) <> 0, Hex16(C.Fcw));
  Check('addb clears DA', (C.Fcw and F_DA) = 0, Hex16(C.Fcw));
  C.Free;

  { 0 - 1 borrows out of both digits. }
  C := FreshEdge;
  C.SetRb(2, $00);
  Step1(C, [AsmWord('Z02_0000_dddd_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0), $0001]);
  Check('subb 0-1 H', (C.Fcw and F_H) <> 0, Hex16(C.Fcw));
  Check('subb sets DA', (C.Fcw and F_DA) <> 0, Hex16(C.Fcw));
  Check('subb 0-1 C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;
end;

{ INC and DEC set overflow but never touch carry, so a loop can count while
  it adds numbers of several words. }
procedure TestIncDecLeaveC;
var
  C: TCore;
begin
  C := FreshEdge;
  C.Fcw := F_C;
  C.SetRw(2, $00FE);
  Step1(C, [AsmWord('ZA9_dddd_imm4m1', -1, 2, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('inc C untouched', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('inc value', C.Rw(2) = $00FF, Hex16(C.Rw(2)));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_C;
  C.SetRw(2, $0000);
  Step1(C, [AsmWord('ZAB_dddd_imm4m1', -1, 2, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('dec C untouched', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('dec 0-1 no V (fits)', (C.Fcw and F_PV) = 0, Hex16(C.Fcw));
  C.Free;

  { 8000 - 1 leaves the signed range. }
  C := FreshEdge;
  C.SetRw(2, $8000);
  Step1(C, [AsmWord('ZAB_dddd_imm4m1', -1, 2, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('dec 0x8000-1 sets V', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  Check('dec 0x8000-1 result', C.Rw(2) = $7FFF, Hex16(C.Rw(2)));
  C.Free;
end;

{ NEG is 0 - x: it borrows for everything except 0. }
procedure TestNegCarryRule;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(2, $0005);
  Step1(C, [AsmWord('Z8D_dddd_0010', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('neg 5 C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('neg 5 value', C.Rw(2) = $FFFB, Hex16(C.Rw(2)));
  C.Free;

  C := FreshEdge;
  C.SetRw(2, $0000);
  Step1(C, [AsmWord('Z8D_dddd_0010', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('neg 0 C clear', (C.Fcw and F_C) = 0, Hex16(C.Fcw));
  Check('neg 0 Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  C.Free;
end;

{ Logical operations keep carry. The word forms also keep P/V, while the
  byte forms put parity there. }
procedure TestLogicalFlagConventions;
var
  C: TCore;
begin
  C := FreshEdge;
  C.Fcw := F_PV or F_C;
  C.SetRw(2, $FFFF);
  Step1(C, [AsmWord('Z8D_dddd_0000', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('com word PV untouched', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  Check('com word C untouched', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('com word Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.SetRb(2, $FF);
  Step1(C, [AsmWord('Z8C_dddd_0000', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('comb result', C.Rb(2) = $00, Hex8(C.Rb(2)));
  Check('comb PV (parity even)', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_PV or F_C;
  C.SetRw(2, $0000);
  Step1(C, [AsmWord('Z8D_dddd_0100', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('test Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  Check('test PV untouched', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  C.Free;
end;

{ CP must not change H and DA: a later DAB still needs them. }
procedure TestCpLeavesHDa;
var
  C: TCore;
begin
  C := FreshEdge;
  C.Fcw := F_H or F_DA;
  C.SetRw(2, $0005);
  C.SetRw(3, $0003);
  Step1(C, [AsmWord('Z8B_ssss_dddd', 3, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('cp H untouched', (C.Fcw and F_H) <> 0, Hex16(C.Fcw));
  Check('cp DA untouched', (C.Fcw and F_DA) <> 0, Hex16(C.Fcw));
  Check('cp no writeback', C.Rw(2) = $0005, Hex16(C.Rw(2)));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_H or F_DA;
  C.SetRw(4, $0300);
  C.WrB($0300, $22);
  Step1(C, [AsmWord('Z0C_ddN0_0001_imm8', -1, 4, -1, -1, -1, 0, -1, -1, -1, 0), $0022]);
  Check('cpb @rd Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  Check('cpb @rd H untouched', (C.Fcw and F_H) <> 0, Hex16(C.Fcw));
  C.Free;
end;

{ DAB corrects a byte after decimal arithmetic. The expected values are
  those of the Z8000 core in MAME. }
procedure TestDabMameExact;
var
  C: TCore;
begin
  { 9A needs both corrections: +06 for the low digit, +60 for the high one. }
  C := FreshEdge;
  C.SetRb(2, $9A);
  Step1(C, [AsmWord('ZB0_dddd_0000', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('dab 0x9A -> 0x00', C.Rb(2) = $00, Hex8(C.Rb(2)));
  Check('dab 0x9A C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('dab 0x9A Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  C.Free;

  { After a subtraction with borrow, 60 is subtracted instead. }
  C := FreshEdge;
  C.Fcw := F_DA or F_C;
  C.SetRb(2, $86);
  Step1(C, [AsmWord('ZB0_dddd_0000', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('dab sub 0x86 -> 0x26', C.Rb(2) = $26, Hex8(C.Rb(2)));
  C.Free;

  { A value that is already decimal stays as it is. }
  C := FreshEdge;
  C.SetRb(2, $25);
  Step1(C, [AsmWord('ZB0_dddd_0000', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('dab 0x25 unchanged', C.Rb(2) = $25, Hex8(C.Rb(2)));
  Check('dab 0x25 C clear', (C.Fcw and F_C) = 0, Hex16(C.Fcw));
  C.Free;
end;

{ Shift counts at their limits. }
procedure TestShiftCorners;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(2, $8000);
  Step1(C, [AsmWord('ZB3_dddd_0001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0), $0001]);
  Check('sll 0x8000,#1 value', C.Rw(2) = $0000, Hex16(C.Rw(2)));
  Check('sll 0x8000,#1 C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;

  { All 16 bits leave the register. }
  C := FreshEdge;
  C.SetRw(2, $FFFF);
  Step1(C, [AsmWord('ZB3_dddd_0001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0), $0010]);
  Check('sll #16 value', C.Rw(2) = $0000, Hex16(C.Rw(2)));
  Check('sll #16 Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  C.Free;

  { Count 0 changes nothing. }
  C := FreshEdge;
  C.SetRw(2, $1234);
  Step1(C, [AsmWord('ZB3_dddd_0001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0), $0000]);
  Check('sll #0 unchanged', C.Rw(2) = $1234, Hex16(C.Rw(2)));
  C.Free;

  { A negative count turns the left shift into a right shift. }
  C := FreshEdge;
  C.SetRw(2, $0001);
  Step1(C, [AsmWord('ZB3_dddd_0001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0), $FFFF]);
  Check('imm16 sign selects srl', C.Rw(2) = $0000, Hex16(C.Rw(2)));
  Check('srl 0x0001,#1 C (bit out)', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;
end;

{ RR copies the bit that wraps around into the carry flag, so C and S agree
  after a rotation by one. }
procedure TestRrCarryConvention;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(2, $0002);
  Step1(C, [AsmWord('ZB3_dddd_01I0', -1, 2, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('rr 0x0002 value', C.Rw(2) = $0001, Hex16(C.Rw(2)));
  Check('rr 0x0002 C clear', (C.Fcw and F_C) = 0, Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.SetRw(2, $0001);
  Step1(C, [AsmWord('ZB3_dddd_01I0', -1, 2, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('rr 0x0001 value', C.Rw(2) = $8000, Hex16(C.Rw(2)));
  Check('rr 0x0001 C==S', ((C.Fcw and F_C) <> 0) and ((C.Fcw and F_S) <> 0),
        Hex16(C.Fcw));
  C.Free;

  { Rotation by two places. }
  C := FreshEdge;
  C.SetRw(2, $0003);
  Step1(C, [AsmWord('ZB3_dddd_01I0', -1, 2, 1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('rr #2 value', C.Rw(2) = $C000, Hex16(C.Rw(2)));
  Check('rr #2 C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;
end;

{ RLC shifts the old carry in before it stores the new one. }
procedure TestRlcCarryInOrder;
var
  C: TCore;
begin
  C := FreshEdge;
  C.Fcw := F_C;
  C.SetRw(2, $0000);
  Step1(C, [AsmWord('ZB3_dddd_10I0', -1, 2, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('rlc carry-in value', C.Rw(2) = $0001, Hex16(C.Rw(2)));
  Check('rlc C now clear', (C.Fcw and F_C) = 0, Hex16(C.Fcw));
  C.Free;
end;

{ MULT uses only the low word of the destination pair. The high word
  ($DEAD) is overwritten by the product. }
procedure TestMultTruncation;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(10, $DEAD);
  C.SetRw(11, $FFFF);
  C.SetRw(3, $0002);
  Step1(C, [AsmWord('Z99_ssss_dddd', 3, 10, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('mult low-word truncation', C.Rl(10) = $FFFFFFFE, IntToHex(C.Rl(10), 8));
  C.Free;
end;

{ DIV has several failure cases, told apart by the flags. }
procedure TestDivCase4AndZero;
var
  C: TCore;
begin
  { "Case 4": the quotient fits in 17 bits but not in 16. S, V and C are
    set. }
  C := FreshEdge;
  C.SetRw(6, $FFFF);
  C.SetRw(7, $0000);
  C.SetRw(3, $0001);
  Step1(C, [AsmWord('Z9B_ssss_dddd', 3, 6, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('div case4 V', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  Check('div case4 S', (C.Fcw and F_S) <> 0, Hex16(C.Fcw));
  Check('div case4 C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('div case4 Z clear', (C.Fcw and F_Z) = 0, Hex16(C.Fcw));
  Check('div case4 low word', C.Rw(7) = $0000, Hex16(C.Rw(7)));
  C.Free;

  { A normal division, for comparison. }
  C := FreshEdge;
  C.SetRw(6, $0000);
  C.SetRw(7, 100);
  C.SetRw(3, 7);
  Step1(C, [AsmWord('Z9B_ssss_dddd', 3, 6, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('div quot', C.Rw(7) = 14, Hex16(C.Rw(7)));
  Check('div rem', C.Rw(6) = 2, Hex16(C.Rw(6)));
  C.Free;

  { Division by zero sets Z and V and leaves the operand alone. }
  C := FreshEdge;
  C.SetRw(6, $1234);
  C.SetRw(7, $5678);
  C.SetRw(3, $0000);
  Step1(C, [AsmWord('Z9B_ssss_dddd', 3, 6, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('div0 Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  Check('div0 V', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  Check('div0 dest unchanged', (C.Rw(6) = $1234) and (C.Rw(7) = $5678),
        Hex16(C.Rw(6)) + Hex16(C.Rw(7)));
  C.Free;
end;

{ How registers and memory overlap: byte registers inside word registers,
  bytes in memory high byte first, and word registers inside a long. }
procedure TestWidthPacking;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(2, $0000);
  C.SetRb(2, $AB);
  Check('rb<8 is high byte', C.Rw(2) = $AB00, Hex16(C.Rw(2)));
  C.SetRb(10, $CD);
  Check('rb>=8 is low byte', C.Rw(2) = $ABCD, Hex16(C.Rw(2)));
  C.Free;

  C := FreshEdge;
  C.WrW($100, $1234);
  Check('memory big-endian hi', C.RdB($100) = $12, Hex8(C.RdB($100)));
  Check('memory big-endian lo', C.RdB($101) = $34, Hex8(C.RdB($101)));
  C.Free;

  C := FreshEdge;
  C.SetRl(8, $CAFEBABE);
  Check('rl packing', (C.Rw(8) = $CAFE) and (C.Rw(9) = $BABE),
        Hex16(C.Rw(8)) + ' ' + Hex16(C.Rw(9)));
  C.Free;
end;

{ EXTS spreads the sign of the low half over the high half. The byte form
  is encoded with sub-operation 0, the word form with 1010. }
procedure TestExtsWordSelection;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(10, $0000);
  C.SetRw(11, $8001);
  Step1(C, [AsmWord('ZB1_dddd_1010', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('exts uses low word', (C.Rw(10) = $FFFF) and (C.Rw(11) = $8001),
        Hex16(C.Rw(10)) + ' ' + Hex16(C.Rw(11)));
  C.Free;

  C := FreshEdge;
  C.SetRw(10, $0000);
  C.SetRw(11, $7FFF);
  Step1(C, [AsmWord('ZB1_dddd_1010', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('exts positive low word', C.Rw(10) = $0000, Hex16(C.Rw(10)));
  C.Free;

  C := FreshEdge;
  C.SetRw(2, $FF80);
  Step1(C, [AsmWord('ZB1_dddd_0000', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('extsb word low byte', C.Rw(2) = $FF80, Hex16(C.Rw(2)));
  C.Free;

  C := FreshEdge;
  C.SetRw(2, $FF7F);
  Step1(C, [AsmWord('ZB1_dddd_0000', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('extsb positive byte', C.Rw(2) = $007F, Hex16(C.Rw(2)));
  C.Free;
end;

{ The short LDB is one word long, so the PC moves by 2 only. }
procedure TestLdbZcSingleWord;
var
  C: TCore;
begin
  C := FreshEdge;
  Step1(C, [AsmWord('ZC_dddd_imm8', -1, 10, -1, -1, -1, $5A, -1, -1, -1, 0)]);
  Check('ldb ZC value', C.Rb(10) = $5A, Hex8(C.Rb(10)));
  Check('ldb ZC single word', C.Pc = $0002, IntToHex(C.Pc, 4));
  C.Free;
end;

{ Source and destination are the same register: the address must be
  computed before the register is written. }
procedure TestLdaAddrRsOrdering;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(5, $1234);
  Step1(C, [AsmWord('Z76_ssN0_dddd_addr', 5, 5, -1, -1, -1, 0, -1, -1, -1, 0), $0100]);
  Check('lda dst==src', C.Rw(5) = ($0100 + $1234) and $FFFF, Hex16(C.Rw(5)));
  C.Free;
end;

{ Direct address plus index with CP, SET and INC. All must read their
  address words in the right order and leave the PC after the last one. }
procedure TestBaseOffsetAddrForms;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(4, $0010);
  C.WrW($0510, $1234);
  Step1(C, [AsmWord('Z4D_ddN0_0001_addr_imm16', -1, 4, -1, -1, -1, 0, -1, -1, -1, 0),
            $0500, $1234]);
  Check('cp addr(rd) Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  Check('cp addr(rd) 3 words', C.Pc = $0006, IntToHex(C.Pc, 4));
  C.Free;

  C := FreshEdge;
  C.SetRw(4, $0010);
  C.WrW($0610, $00F0);
  Step1(C, [AsmWord('Z65_ddN0_imm4_addr', -1, 4, 3, -1, -1, 0, -1, -1, -1, 0), $0600]);
  Check('set addr(rd)', C.RdW($0610) = $00F8, Hex16(C.RdW($0610)));
  C.Free;

  C := FreshEdge;
  C.SetRw(4, $0010);
  C.WrW($0710, $00FF);
  Step1(C, [AsmWord('Z69_ddN0_imm4m1_addr', -1, 4, 0, -1, -1, 0, -1, -1, -1, 0), $0700]);
  Check('inc addr(rd)', C.RdW($0710) = $0100, Hex16(C.RdW($0710)));
  C.Free;
end;

{ An odd stack pointer is not legal. The core drops the lowest bit in the
  bus address, and these checks pin what is left in the register. }
procedure TestPushPopOddSp;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(15, $2001);
  C.SetRw(3, $BEEF);
  Step1(C, [AsmWord('Z93_ddN0_ssss', 3, 15, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('push odd SP write addr', C.RdW($1FFE) = $BEEF, Hex16(C.RdW($1FFE)));
  Check('push odd SP aligns down', C.Rw(15) = $1FFE, Hex16(C.Rw(15)));
  C.Free;

  C := FreshEdge;
  C.SetRw(15, $1FFF);
  C.WrW($1FFE, $BEEF);
  Step1(C, [AsmWord('Z97_ssN0_dddd', 15, 3, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('pop odd SP value', C.Rw(3) = $BEEF, Hex16(C.Rw(3)));
  Check('pop odd SP aligns up', C.Rw(15) = $2000, Hex16(C.Rw(15)));
  C.Free;
end;

{ Long pushes and pops from memory to memory. }
procedure TestPushlPoplIndirect;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(15, $2100);
  C.SetRw(4, $0300);
  C.WrL($0300, $11223344);
  Step1(C, [AsmWord('Z11_ddN0_ssN0', 4, 15, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('pushl @rd,@rs', C.RdL($20FC) = $11223344, IntToHex(C.RdL($20FC), 8));
  C.Free;

  C := FreshEdge;
  C.SetRw(15, $20FC);
  C.SetRw(4, $0300);
  C.WrL($20FC, $CAFEBABE);
  Step1(C, [AsmWord('Z15_ssN0_ddN0', 15, 4, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('popl @rd,@rs to memory', C.RdL($0300) = $CAFEBABE,
        IntToHex(C.RdL($0300), 8));
  Check('popl stack advanced', C.Rw(15) = $2100, Hex16(C.Rw(15)));
  C.Free;
end;

{ JR distances at both ends of the 8-bit range. All start at 1000, so the
  next instruction is at 1002. }
procedure TestJrDisp8Boundaries;
var
  C: TCore;
begin
  { Condition 0 is "never", even with a distance. }
  C := FreshEdge;
  Step1(C, [AsmWord('ZE_cccc_dsp8', -1, -1, -1, 0, -1, 0, -1, -1, -1, $7F)], $1000);
  Check('jr cc=0 never jumps', C.Pc = $1002, IntToHex(C.Pc, 4));
  C.Free;

  C := FreshEdge;
  Step1(C, [AsmWord('ZE_cccc_dsp8', -1, -1, -1, 8, -1, 0, -1, -1, -1, $7F)], $1000);
  Check('jr +127', C.Pc = $1000 + 2 + 254, IntToHex(C.Pc, 4));
  C.Free;

  C := FreshEdge;
  Step1(C, [AsmWord('ZE_cccc_dsp8', -1, -1, -1, 8, -1, 0, -1, -1, -1, $80)], $1000);
  Check('jr -128', C.Pc = $1000 + 2 - 256, IntToHex(C.Pc, 4));
  C.Free;

  C := FreshEdge;
  Step1(C, [AsmWord('ZE_cccc_dsp8', -1, -1, -1, 8, -1, 0, -1, -1, -1, 0)], $1000);
  Check('jr 0 lands on next insn', C.Pc = $1002, IntToHex(C.Pc, 4));
  C.Free;
end;

{ CALR distances at both ends of the 12-bit range. The distance is
  subtracted, which makes the backward and forward ranges unequal. }
procedure TestCalrEncodingEdges;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(15, $1000);
  Step1(C, [AsmWord('ZD_dsp12', -1, -1, -1, -1, -1, 0, -1, -1, -1, $800)], $1000);
  Check('calr forward max', C.Pc = $1000 + 2 + 4096, IntToHex(C.Pc, 4));
  Check('calr pushed return addr', C.RdW($0FFE) = $1002, Hex16(C.RdW($0FFE)));
  C.Free;

  C := FreshEdge;
  Step1(C, [AsmWord('ZD_dsp12', -1, -1, -1, -1, -1, 0, -1, -1, -1, $7FF)], $1000);
  Check('calr backward max', C.Pc = $1000 + 2 - 4094, IntToHex(C.Pc, 4));
  C.Free;

  C := FreshEdge;
  Step1(C, [AsmWord('ZD_dsp12', -1, -1, -1, -1, -1, 0, -1, -1, -1, $FFF)], $1000);
  Check('calr forward min (+2)', C.Pc = $1000 + 2 + 2, IntToHex(C.Pc, 4));
  C.Free;
end;

{ The last pass of a DJNZ loop falls through to the next instruction. }
procedure TestDjnzNoJumpOnZero;
var
  C: TCore;
begin
  C := FreshEdge;
  C.SetRw(2, $0001);
  Step1(C, [AsmWord('ZF_dddd_1dsp7', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)], $1000);
  Check('djnz decrements', C.Rw(2) = 0, Hex16(C.Rw(2)));
  Check('djnz no jump on zero', C.Pc = $1002, IntToHex(C.Pc, 4));
  C.Free;

  C := FreshEdge;
  C.SetRw(2, $0002);
  Step1(C, [AsmWord('ZF_dddd_1dsp7', -1, 2, -1, -1, -1, 0, -1, -1, -1, 4)], $1000);
  Check('djnz jumps when nonzero', C.Pc = $1002 - 8, IntToHex(C.Pc, 4));
  C.Free;
end;

{ DI and EI choose the interrupts with two bits that are active low: 0
  selects both kinds, 1 only the vectored one, 2 only the non-vectored one,
  and 3 neither. }
procedure TestDiEiBits;
var
  C: TCore;
begin
  C := FreshEdge;
  C.Fcw := F_SN or F_VIE or F_NVIE;
  Step1(C, [AsmWord('Z7C_0000_00ii', -1, -1, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('di 0 clears both', (C.Fcw and (F_VIE or F_NVIE)) = 0, Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_SN or F_VIE or F_NVIE;
  Step1(C, [AsmWord('Z7C_0000_00ii', -1, -1, 3, -1, -1, 0, -1, -1, -1, 0)]);
  Check('di 3 is a no-op', (C.Fcw and (F_VIE or F_NVIE)) <> 0, Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_SN;
  Step1(C, [AsmWord('Z7C_0000_01ii', -1, -1, 1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('ei 1 sets VIE only', ((C.Fcw and F_VIE) <> 0) and ((C.Fcw and F_NVIE) = 0),
        Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_SN;
  Step1(C, [AsmWord('Z7C_0000_01ii', -1, -1, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('ei 0 sets both', (C.Fcw and (F_VIE or F_NVIE)) <> 0, Hex16(C.Fcw));
  C.Free;

  { DI is privileged: in normal mode the FCW must not change. }
  C := FreshEdge;
  C.Fcw := F_VIE or F_NVIE;
  Step1(C, [AsmWord('Z7C_0000_00ii', -1, -1, 0, -1, -1, 0, -1, -1, -1, 0)]);
  Check('di traps outside system mode', C.Fcw = (F_VIE or F_NVIE), Hex16(C.Fcw));
  C.Free;
end;

{ An opcode that means nothing must trap, and the PC must point back at it
  so that the handler can report it. }
procedure TestReservedTrapRollback;
var
  W: LongWord;
  Found: Boolean;
  C: TCore;
begin
  { Take the first free code instead of a fixed one, so the test survives
    changes in the opcode table. }
  Found := False;
  for W := $0E00 to $FFFF do
    if OpMnem[W] = 0 then
    begin
      Found := True;
      Break;
    end;
  Check('found unmapped opcode', Found, IntToHex(W, 4));
  C := FreshEdge;
  Step1(C, [Word(W)], $1000);
  Check('reserved trap raised', C.TrapReq = TRAP_RESERVED, IntToStr(C.TrapReq));
  Check('reserved trap PC rollback', C.Pc = $1000, IntToHex(C.Pc, 4));
  C.Free;
end;

{ The multi-micro instructions, for several CPUs on one bus. They are
  privileged. The C900 has one CPU, and its input line is tied to
  "granted". }
procedure TestMultibusPrivileged;
var
  C: TCore;
begin
  C := FreshEdge;
  Step1(C, [AsmWord('Z7B_0000_1000')]);
  Check('mset traps outside system mode', C.TrapReq = TRAP_PRIVILEGED,
        IntToStr(C.TrapReq));
  C.Free;

  C := FreshEdge;
  Step1(C, [AsmWord('Z7B_0000_1001')]);
  Check('mres traps outside system mode', C.TrapReq = TRAP_PRIVILEGED,
        IntToStr(C.TrapReq));
  C.Free;

  C := FreshEdge;
  Step1(C, [AsmWord('Z7B_0000_1010')]);
  Check('mbit traps outside system mode', C.TrapReq = TRAP_PRIVILEGED,
        IntToStr(C.TrapReq));
  C.Free;

  C := FreshEdge;
  Step1(C, [AsmWord('Z7B_dddd_1101', -1, 0, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('mreq traps outside system mode', C.TrapReq = TRAP_PRIVILEGED,
        IntToStr(C.TrapReq));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_SN;
  Step1(C, [AsmWord('Z7B_0000_1010')]);
  Check('mbit sets S (MI tied asserted)',
        ((C.Fcw and F_SN) <> 0) and ((C.Fcw and F_S) <> 0), Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_SN;
  Step1(C, [AsmWord('Z7B_dddd_1101', -1, 0, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('mreq granted: S and Z set',
        ((C.Fcw and F_SN) <> 0) and ((C.Fcw and F_S) <> 0) and
        ((C.Fcw and F_Z) <> 0), Hex16(C.Fcw));
  C.Free;
end;

{ SBC with and without an incoming borrow, as in long subtraction. Unused
  AsmWord arguments are left to their defaults here. }
procedure TestSbcBorrowChain;
var
  C: TCore;
begin
  C := FreshEdge;
  C.Fcw := F_C;
  C.SetRw(2, $0000);
  C.SetRw(3, $0000);
  Step1(C, [AsmWord('ZB7_ssss_dddd', 3, 2)]);
  Check('sbc 0-0-C=1 borrows', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('sbc 0-0-C=1 result', C.Rw(2) = $FFFF, Hex16(C.Rw(2)));
  Check('sbc 0-0-C=1 S', (C.Fcw and F_S) <> 0, Hex16(C.Fcw));
  Check('sbc 0-0-C=1 no Z', (C.Fcw and F_Z) = 0, Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.SetRw(2, $0005);
  C.SetRw(3, $0003);
  Step1(C, [AsmWord('ZB7_ssss_dddd', 3, 2)]);
  Check('sbc 5-3 no borrow', (C.Fcw and F_C) = 0, Hex16(C.Fcw));
  Check('sbc 5-3 result', C.Rw(2) = $0002, Hex16(C.Rw(2)));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_C;
  C.SetRb(2, $00);
  C.SetRb(3, $00);
  Step1(C, [AsmWord('ZB6_ssss_dddd', 3, 2)]);
  Check('sbcb 0-0-C=1 borrows', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  Check('sbcb 0-0-C=1 result', C.Rb(2) = $FF, Hex8(C.Rb(2)));
  C.Free;
end;

{ The flag instructions must not disturb the mode bits and the decimal
  flags beside them. }
procedure TestFlagOpsPreserveOthers;
var
  C: TCore;
begin
  C := FreshEdge;
  C.Fcw := F_SEG or F_SN or F_H or F_DA;
  Step1(C, [AsmWord('Z8D_imm4_0001', -1, -1, $C, -1, -1, 0, -1, -1, -1, 0)]);
  Check('setflg sets C,Z', (C.Fcw and (F_C or F_Z)) = (F_C or F_Z),
        Hex16(C.Fcw));
  Check('setflg preserves SEG/SN/H/DA',
        (C.Fcw and (F_SEG or F_SN or F_H or F_DA)) =
        (F_SEG or F_SN or F_H or F_DA), Hex16(C.Fcw));
  Step1(C, [AsmWord('Z8D_imm4_0011', -1, -1, $C, -1, -1, 0, -1, -1, -1, 0)]);
  Check('resflg clears C,Z', (C.Fcw and (F_C or F_Z)) = 0, Hex16(C.Fcw));
  Check('resflg preserves SEG/SN/H/DA',
        (C.Fcw and (F_SEG or F_SN or F_H or F_DA)) =
        (F_SEG or F_SN or F_H or F_DA), Hex16(C.Fcw));
  C.Free;

  C := FreshEdge;
  C.Fcw := F_SEG or F_SN;
  Step1(C, [AsmWord('Z8D_imm4_0101', -1, -1, 2, -1, -1, 0, -1, -1, -1, 0)]);
  Check('comflg sets only S',
        ((C.Fcw and F_S) <> 0) and
        ((C.Fcw and not F_S) = (F_SEG or F_SN)), Hex16(C.Fcw));
  Step1(C, [AsmWord('Z8D_imm4_0101', -1, -1, 2, -1, -1, 0, -1, -1, -1, 0)]);
  Check('comflg twice restores S', (C.Fcw and F_S) = 0, Hex16(C.Fcw));
  C.Free;
end;

{ Runs the suite; returns 0 when every check passed. }
function RunEdge: Integer;
begin
  ResetCounts;
  TestAddFlagBoundaries;
  TestIncDecLeaveC;
  TestNegCarryRule;
  TestLogicalFlagConventions;
  TestCpLeavesHDa;
  TestDabMameExact;
  TestShiftCorners;
  TestRrCarryConvention;
  TestRlcCarryInOrder;
  TestMultTruncation;
  TestDivCase4AndZero;
  TestWidthPacking;
  TestExtsWordSelection;
  TestLdbZcSingleWord;
  TestLdaAddrRsOrdering;
  TestBaseOffsetAddrForms;
  TestPushPopOddSp;
  TestPushlPoplIndirect;
  TestJrDisp8Boundaries;
  TestCalrEncodingEdges;
  TestDjnzNoJumpOnZero;
  TestDiEiBits;
  TestReservedTrapRollback;
  TestMultibusPrivileged;
  TestSbcBorrowChain;
  TestFlagOpsPreserveOthers;
  Result := Summary('edge');
end;

end.
