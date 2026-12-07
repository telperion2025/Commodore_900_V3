{$mode objfpc}{$H+}{$B+}
unit test_mmu_wiring;

{ Z8010 Special I/O wiring suite (ports tests/test_mmu_wiring.py):
  port = (cmd << 8) | port-low, MMUs at 0xFC/0xF8, byte-wide command
  port with visible errors on wrong mode / word access / bad command,
  SAR wraparound at the descriptor-table edge, and translate limit
  boundary. 35 checks.
}

interface

function RunMmuWiring: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Mmu,
  z8001_kit;

procedure FreshWiring(out C: TCore; out B: TBoard; out MmuFC, MmuF8: TZ8010);
begin
  C := TCore.Create;
  B := TBoard.Create(C, TBus.Create);
  MmuFC := TZ8010.Create;
  MmuF8 := TZ8010.Create;
  B.AttachMmu(MmuFC, $FC, 'MMU_U2');
  B.AttachMmu(MmuF8, $F8, 'MMU_U6');
end;

procedure ExpectRaise(const Label_: string; Raised: Boolean);
begin
  Check(Label_, Raised);
end;

procedure TestPortEncoding;
var
  C: TCore;
  B: TBoard;
  Z, Z2: TZ8010;
  Raised: Boolean;
begin
  FreshWiring(C, B, Z, Z2);
  C.IoWriteB(1, $01FC, 7);
  Check('SAR write via port 0x01FC', Z.Sar = 7, Hex8(Z.Sar));
  Check('SAR readback via port 0x01FC', C.IoReadB(1, $01FC) = 7,
        Hex8(C.IoReadB(1, $01FC)));
  C.IoWriteB(1, $00FC, $55);
  Check('mode write via port 0x00FC', Z.Mode = $55, Hex8(Z.Mode));
  Check('mode readback via port 0x00FC', C.IoReadB(1, $00FC) = $55,
        Hex8(C.IoReadB(1, $00FC)));
  C.IoWriteB(1, $20FC, 2);
  Check('DSC write via port 0x20FC', Z.Dsc = 2, Hex8(Z.Dsc));
  Raised := False;
  try
    C.IoReadB(1, $11FC);
  except
    on E: EMmuCommandError do Raised := True;
  end;
  ExpectRaise('write-only VTR read via port 0x11FC raises', Raised);
  C.Free;
end;

procedure TestDescriptorStream;
var
  C: TCore;
  B: TBoard;
  Z, Z2: TZ8010;
  V: Byte;
begin
  FreshWiring(C, B, Z, Z2);
  C.IoWriteB(1, $01FC, 9);
  C.IoWriteB(1, $0FFC, $12);
  C.IoWriteB(1, $0FFC, $34);
  C.IoWriteB(1, $0FFC, $08);
  C.IoWriteB(1, $0FFC, $80);
  Check('descriptor streamed via 0x0FFC',
        (Z.Desc[9].Base = $1234) and (Z.Desc[9].Limit = 8) and
        (Z.Desc[9].Attr = $80), '');
  Check('SAR auto-incremented past the field', Z.Sar = 10, Hex8(Z.Sar));
  C.IoWriteB(1, $01FC, 9);
  C.IoWriteB(1, $20FC, 0);
  V := C.IoReadB(1, $08FC);
  Check('BAH readback via 0x08FC', V = $12, Hex8(V));
  C.IoWriteB(1, $20FC, 1);
  V := C.IoReadB(1, $08FC);
  Check('BAL readback via 0x08FC', V = $34, Hex8(V));
  C.Free;
end;

procedure TestTwoInstances;
var
  C: TCore;
  B: TBoard;
  A, Bm: TZ8010;
begin
  FreshWiring(C, B, A, Bm);
  C.IoWriteB(1, $01FC, 5);
  C.IoWriteB(1, $01F8, 40);
  Check('primary MMU SAR', A.Sar = 5, Hex8(A.Sar));
  Check('second MMU SAR independent', Bm.Sar = 40, Hex8(Bm.Sar));
  Check('second MMU descriptors untouched by primary',
        (A.Desc[5].Base = 0) and (A.Desc[5].Limit = 0) and
        (A.Desc[5].Attr = 0) and (Bm.Desc[40].Base = 0), 'leak');
  C.IoWriteB(1, $0FF8, $AB);
  C.IoWriteB(1, $0FF8, $CD);
  C.IoWriteB(1, $0FF8, $02);
  C.IoWriteB(1, $0FF8, $10);
  Check('second MMU descriptor via 0x0FF8',
        (Bm.Desc[40].Base = $ABCD) and (Bm.Desc[40].Limit = 2) and
        (Bm.Desc[40].Attr = $10), '');
  C.Free;
end;

procedure TestErrorVisibility;
var
  C: TCore;
  B: TBoard;
  Z, Z2: TZ8010;
  Raised: Boolean;
begin
  FreshWiring(C, B, Z, Z2);
  Raised := False;
  try
    C.IoReadB(0, $01FC);
  except on E: EMachineError do Raised := True; end;
  ExpectRaise('mode-0 access to MMU port raises', Raised);

  Raised := False;
  try
    C.IoWriteB(0, $01FC, 1);
  except on E: EMachineError do Raised := True; end;
  ExpectRaise('mode-0 write to MMU port raises', Raised);

  Raised := False;
  try
    C.IoReadW(1, $01FC);
  except on E: EMachineError do Raised := True; end;
  ExpectRaise('word read via MMU port raises', Raised);

  Raised := False;
  try
    C.IoWriteW(1, $00FC, $1234);
  except on E: EMachineError do Raised := True; end;
  ExpectRaise('word write via MMU port raises', Raised);

  Check('unassigned SIO port reads 0', C.IoReadB(1, $0001) = 0, 'nonzero');

  Raised := False;
  try
    C.IoWriteB(1, $21FC, 0);
  except on E: EMachineError do Raised := True; end;
  ExpectRaise('command byte 0x21 raises', Raised);

  Check('unclaimed low byte reads 0 (not an error)', C.IoReadB(1, $0158) = 0,
        'nonzero');

  Raised := False;
  try
    C.IoWriteB(1, $19FC, 0);
  except on E: EMmuCommandError do Raised := True; end;
  ExpectRaise('unknown MMU command 0x19 raises', Raised);
  C.Free;
end;

procedure TestBankRouting;
var
  C: TCore;
  B: TBoard;
  Z, Z2: TZ8010;
begin
  FreshWiring(C, B, Z, Z2);
  Check('single SIO bank registered', B.Bus.DeviceCount = 1,
        IntToStr(B.Bus.DeviceCount));
  Check('bank covers the I/O port space (lowest precedence)',
        (TZ8010SioBank(B.Bus.Device(0)).RangeLo = 0) and
        (TZ8010SioBank(B.Bus.Device(0)).RangeHi = $FFFF), '');
  C.IoWriteB(1, $00F8, $5A);
  Check('bank routes 0xF8 to the second MMU mode reg', Z2.Mode = $5A,
        Hex8(Z2.Mode));
  Check('primary MMU mode untouched', Z.Mode = $00, Hex8(Z.Mode));
  C.Free;
end;

procedure TestCoreInstructionPath;
var
  C: TCore;
  B: TBoard;
  Z, Z2: TZ8010;
begin
  FreshWiring(C, B, Z, Z2);
  C.SetRw(0, 7);
  C.IoWriteB(1, $01FC, 7);
  Check('SIO write through core hook path', Z.Sar = 7, Hex8(Z.Sar));
  C.Free;
end;

procedure TestSarWrap;
var
  C: TCore;
  B: TBoard;
  Z, Z2: TZ8010;
begin
  FreshWiring(C, B, Z, Z2);
  C.IoWriteB(1, $01FC, 63);
  Check('SAR set to 63', Z.Sar = 63, Hex8(Z.Sar));
  C.IoWriteB(1, $0FFC, $11);
  C.IoWriteB(1, $0FFC, $22);
  C.IoWriteB(1, $0FFC, $08);
  C.IoWriteB(1, $0FFC, $00);
  Check('SAR wraps 63 to 0 after a full descriptor', Z.Sar = 0,
        Hex8(Z.Sar));
  Check('descriptor 63 streamed',
        (Z.Desc[63].Base = $1122) and (Z.Desc[63].Limit = 8) and
        (Z.Desc[63].Attr = 0), '');
  Check('descriptor 0 untouched by the wrap',
        (Z.Desc[0].Base = 0) and (Z.Desc[0].Attr = 0), '');
  C.Free;
end;

procedure TestTranslateLimitBoundary;
var
  C: TCore;
  B: TBoard;
  Z, Z2: TZ8010;
  Vtr: Byte;
  Supp: Boolean;
  Phys: LongWord;
begin
  FreshWiring(C, B, Z, Z2);
  C.IoWriteB(1, $01FC, 5);
  C.IoWriteB(1, $0FFC, $12);
  C.IoWriteB(1, $0FFC, $34);
  C.IoWriteB(1, $0FFC, $08);
  C.IoWriteB(1, $0FFC, $00);
  C.IoWriteB(1, $00FC, M_MSEN or M_TRNS);
  Phys := Z.Translate(5, 256 * 8 + 255, True, False, False, False, 0, Vtr,
        Supp);
  Check('translate at limit-1 is legal', (Vtr = 0) and (not Supp), Hex8(Vtr));
  Check('translate maps base+offset', Phys = $123CFF, IntToHex(Phys, 8));
  Phys := Z.Translate(5, 256 * 8 + 256, True, False, False, False, 0, Vtr,
        Supp);
  Check('translate past limit flags SLV', (Vtr and V_SLV) <> 0, Hex8(Vtr));
  Check('translate past limit suppressed', Supp, '');
  C.Free;
end;

procedure TestMemoXlateOption;
var
  C: TCore;
  B: TBoard;
  Z, Z2: TZ8010;
begin
  FreshWiring(C, B, Z, Z2);
  { the board's translation MMU is the last attached one (FMmu0 = Z2) }
  MmuCmdWrite(Z2, $00, M_MSEN or M_TRNS);
  MmuCmdWrite(Z2, $01, 1);
  MmuCmdWrite(Z2, $20, 0);
  MmuCmdWrite(Z2, $0B, $10 shr 8);
  MmuCmdWrite(Z2, $0B, $10 and $FF);
  MmuCmdWrite(Z2, $0B, 8);
  MmuCmdWrite(Z2, $0B, 0);
  { strict mode: board-path read latches A_REF through Translate }
  C.MemoXlate := False;
  C.RdW($10000);
  Check('strict MemoXlate=False latches A_REF via board path',
    (Z2.Desc[1].Attr and A_REF) <> 0, Hex8(Z2.Desc[1].Attr));
  { fast mode: memo hit skips the latch (documented trade-off) }
  Z2.Desc[1].Attr := 0;
  C.MemoXlate := True;
  C.RdW($10000);            { miss: populates memo, latches }
  Z2.Desc[1].Attr := 0;     { clear the bit between accesses }
  C.RdW($10002);            { same 256B line: memo hit, no latch }
  Check('fast MemoXlate=True skips A_REF latch on memo hit',
    (Z2.Desc[1].Attr and A_REF) = 0, Hex8(Z2.Desc[1].Attr));
  C.Free;
end;

function RunMmuWiring: Integer;
begin
  ResetCounts;
  TestPortEncoding;
  TestDescriptorStream;
  TestTwoInstances;
  TestErrorVisibility;
  TestBankRouting;
  TestCoreInstructionPath;
  TestSarWrap;
  TestTranslateLimitBoundary;
  TestMemoXlateOption;
  Result := Summary('mmu-wiring');
end;

end.
