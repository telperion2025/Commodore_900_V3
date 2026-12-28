{$mode objfpc}{$H+}{$B+}
unit test_crtc;

{ MOS 6545-1 CRTC model suite (ports tests/test_crtc6545.py):
  address-register select, write-only/read-back split, bit masks, ROM
  parameter table, status register, /RES and light-pen behaviour,
  character-clock counter walk, unmodelled-register and vsync-window
  edges. 43 checks.
}

interface

function RunCrtc: Integer;

implementation

uses
  SysUtils, C900P.Crtc, z8001_kit;

{ Selects register N of the video controller and writes it, as software
  does with two OUT instructions. }
procedure Poke(C: TCrtc6545; N, Value: Byte);
begin
  C.SelectRegister(N);
  C.WriteData(Value);
end;

{ The same for reading. }
function Peek(C: TCrtc6545; N: Byte): Byte;
begin
  C.SelectRegister(N);
  Result := C.ReadData;
end;

{ A controller loaded with the table that the boot ROM programs: 80 by 25
  characters. }
function NewC: TCrtc6545;
begin
  Result := TCrtc6545.Create;
  Result.LoadRomParams;
end;

{ Limits that the main test leaves out. }
procedure TestCrtcEdges;
var
  C, C2: TCrtc6545;
begin
  C := TCrtc6545.Create;
  { The address register has 5 bits, but the chip has fewer registers.
    Writes to the missing ones are harmless. }
  C.SelectRegister($1F);
  C.WriteData($FF);
  Check('R31 (unmodelled) write is unmasked', C.Regs[31] = $FF,
    Hex8(C.Regs[31]));
  Check('R31 still reads 0x00', C.ReadData = $00, Hex8(C.ReadData));
  C.Ma := $FFFF;  { the current memory address, all bits set }
  C.LpStrobe;
  Check('light pen latch masks to 14 bits', C.LightPen = $3FFF,
    IntToHex(C.LightPen, 4));
  C.Free;

  { The width of the vertical sync pulse is a 4-bit field in which 0 means
    16 lines. }
  C2 := TCrtc6545.Create;
  C2.Regs[3] := $00;
  C2.Regs[7] := 0;
  C2.ResetCounters;
  C2.Ra := 15;
  C2.Tick;
  Check('vsync width 0 means 16 lines: ra 15 inside', C2.Vsync, '');
  C2.ResetCounters;
  C2.Ra := 16;
  C2.Tick;
  Check('vsync width 0 means 16 lines: ra 16 outside', not C2.Vsync, '');
  C2.Regs[3] := $20;
  C2.ResetCounters;
  C2.Ra := 1;
  C2.Tick;
  Check('vsync width 2: ra 1 inside', C2.Vsync, '');
  C2.ResetCounters;
  C2.Ra := 2;
  C2.Tick;
  Check('vsync width 2: ra 2 outside', not C2.Vsync, '');
  C2.Free;
end;

{ Runs the suite. Each group uses a new controller (C, C2, C3 and so on),
  so nothing is left over from the one before. }
function RunCrtc: Integer;
var
  C, C2, C3, C4, C5, C6, C7, C8, C9, C10, C11: TCrtc6545;
  I: Integer;
  Ok: Boolean;
  Field, Ticks: LongWord;
  SawVblank, DeInside, DeOutside: Boolean;
begin
  ResetCounts;
  { Register select and masks. Most registers are write-only; only 12 to 17
    can be read. }
  C := TCrtc6545.Create;
  C.SelectRegister($25);
  Check('addr 5-bit select', C.Addr = $05, IntToHex(C.Addr, 2));
  C.SelectRegister($1F);
  Check('addr max 0x1F', C.Addr = $1F, IntToHex(C.Addr, 2));

  Poke(C, 1, $50);
  Check('R1 write-only reads 0x00', Peek(C, 1) = $00, Hex8(Peek(C, 1)));
  Poke(C, 9, $0D);
  Check('R9 write-only reads 0x00', Peek(C, 9) = $00, Hex8(Peek(C, 9)));
  Poke(C, 12, $3F);
  Poke(C, 13, $A5);
  Check('R12/R13 read back', (Peek(C, 12) = $3F) and (Peek(C, 13) = $A5),
    Hex8(Peek(C, 12)) + ' ' + Hex8(Peek(C, 13)));
  Check('start address 14 bits', C.StartAddress = ($3FA5 and $3FFF),
    IntToHex(C.StartAddress, 4));
  Poke(C, 12, $40);
  Check('R12 6-bit mask', Peek(C, 12) = $00, Hex8(Peek(C, 12)));
  Poke(C, 14, $11);
  Poke(C, 15, $22);
  Check('cursor address', C.CursorAddress = $1122,
    IntToHex(C.CursorAddress, 4));
  Poke(C, 14, $80);
  Check('R14 6-bit mask', Peek(C, 14) = $00, Hex8(Peek(C, 14)));
  Poke(C, 16, $15);
  Poke(C, 17, $27);
  Check('light pen read back', C.LightPen = $1527, IntToHex(C.LightPen, 4));

  Poke(C, 5, $3F);
  Check('R5 5-bit mask', C.Regs[5] = $1F, Hex8(C.Regs[5]));
  Poke(C, 9, $FF);
  Check('R9 5-bit mask', C.Regs[9] = $1F, Hex8(C.Regs[9]));
  C.Free;

  { The ROM's parameter table. }
  C2 := NewC;
  Ok := True;
  for I := 0 to 15 do
    if C2.Regs[I] <> (ROM_HD6845_PARAMS[I] and $FF) then
      Ok := False;
  Check('ROM params R0-R15', Ok, '');
  Check('ROM table has 16 entries', Length(ROM_HD6845_PARAMS) = 16, '');
  Check('ROM frame 80 cols', C2.Regs[1] = 80, IntToStr(C2.Regs[1]));
  Check('ROM frame 25 rows', C2.Regs[6] = 25, IntToStr(C2.Regs[6]));
  C2.Free;

  { Status register: vertical blank and light pen. }
  C3 := TCrtc6545.Create;
  Check('status idle 0x00', C3.ReadStatus = $00, Hex8(C3.ReadStatus));
  C3.InVblank := True;
  Check('status VBLANK bit', C3.ReadStatus = ST_VBLANK,
    Hex8(C3.ReadStatus));
  C3.InVblank := False;
  C3.LpStrobe;
  Check('status LPEN bit', C3.ReadStatus = ST_LPEN, Hex8(C3.ReadStatus));
  Peek(C3, 16);
  Check('LPEN bit clears on R16 read', C3.ReadStatus = $00,
    Hex8(C3.ReadStatus));
  C3.Free;

  { A light pen pulse stores the current address. }
  C4 := NewC;
  C4.Ma := $1234;
  C4.LpStrobe;
  Check('LPEN latches refresh counter', C4.LightPen = $1234,
    IntToHex(C4.LightPen, 4));
  C4.Free;

  { The reset input clears the counters but keeps the programmed registers. }
  C5 := NewC;
  C5.Tick;
  C5.InVblank := False;
  C5.ResetCounters;
  Check('RES clears h_count', C5.HCount = 0, IntToStr(C5.HCount));
  Check('RES clears row/ra/ma',
    (C5.Row = 0) and (C5.Ra = 0) and (C5.Ma = 0), '');
  Check('RES keeps registers', C5.Regs[1] = $50, Hex8(C5.Regs[1]));
  C5.Free;

  { R0 is the line length minus one, so R0 + 1 ticks are one scan line. }
  C6 := NewC;
  C6.ResetCounters;
  for I := 1 to C6.Regs[0] + 1 do
    C6.Tick;
  Check('h_count wraps at R0+1', C6.HCount = 0, IntToStr(C6.HCount));
  Check('scan line advances', C6.Ra = 1, IntToStr(C6.Ra));
  C6.Free;

  { The address counts up inside the visible part and starts over on each
    line of the same character row. }
  C7 := NewC;
  C7.ResetCounters;
  C7.Tick;
  Check('MA increments in display window', C7.Ma = 1, IntToHex(C7.Ma, 4));
  for I := 1 to 97 do
    C7.Tick;
  Check('MA restarts each line', C7.Ma = 0, IntToHex(C7.Ma, 4));
  Check('scan line 1', C7.Ra = 1, IntToStr(C7.Ra));
  C7.Free;

  { A whole picture: (R4 + 1) rows of (R9 + 1) lines, plus R5 lines of
    adjustment. }
  C8 := NewC;
  C8.ResetCounters;
  Field := (C8.Regs[4] + 1) * (C8.Regs[9] + 1) + C8.Regs[5];
  Ticks := 0;
  SawVblank := False;
  for I := 1 to Field * (C8.Regs[0] + 1) + 99 do
  begin
    C8.Tick;
    Inc(Ticks);
    if C8.InVblank then
      SawVblank := True;
    { Finished when all counters are back at the start. }
    if (C8.Row = 0) and (C8.Ra = 0) and (C8.HCount = 0) and
       (Ticks > C8.Regs[0] + 1) then
      Break;
  end;
  Check('field completes and reloads',
    (C8.Ma = C8.StartAddress) and (C8.Row = 0) and (C8.Ra = 0),
    'ticks=' + IntToStr(Ticks) + ' ma=' + IntToHex(C8.Ma, 4));
  Check('vblank observed', SawVblank, '');
  Check('field length in lines', Ticks div (C8.Regs[0] + 1) = Field,
    IntToStr(Ticks div (C8.Regs[0] + 1)));
  C8.Free;

  { The display is on for the first 80 (R1) of 98 character times. }
  C9 := NewC;
  C9.ResetCounters;
  DeInside := False;
  DeOutside := False;
  for I := 0 to 97 do
  begin
    C9.Tick;
    if I < 80 then
      DeInside := DeInside or C9.DisplayEnable
    else
      DeOutside := DeOutside or C9.DisplayEnable;
  end;
  Check('display enable inside R1 window', DeInside, '');
  Check('no display enable past R1', not DeOutside, '');
  C9.Free;

  { Cursor position, from registers 14 and 15. }
  C10 := NewC;
  C10.ResetCounters;
  Poke(C10, 14, $00);
  Poke(C10, 15, $05);
  C10.Tick;
  C10.Tick;
  Check('cursor address property', C10.CursorAddress = 5,
    IntToHex(C10.CursorAddress, 4));
  C10.Free;

  { Register 20 does not exist. }
  C11 := TCrtc6545.Create;
  C11.SelectRegister(20);
  C11.WriteData($AA);
  Check('R20 write accepted, reads 0x00', C11.ReadData = $00,
    Hex8(C11.ReadData));
  C11.Free;

  TestCrtcEdges;
  Result := Summary('crtc');
end;

end.
