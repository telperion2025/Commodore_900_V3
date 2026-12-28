{$mode objfpc}{$H+}{$B+}
unit test_video_lores;

{ Console video card suite (ports tests/test_video_lores.py): CRTC
  port protocol, VRAM window through device-memory regions, static
  renderer, attribute decode + byte-order auto-detection, and the two
  ROM-gated boot gates (ROM banner + Coherent Low.Res boot), plus an
  unprogrammed-CRTC edge case; the Coherent gate also logs in on the
  video getty and types a shifted, piped line (handover item 8). 39
  checks + 2 ROM-gated skips fresh-clone (55 with ROMs).
}

interface

function RunVideoLores: Integer;

implementation

uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Crtc,
  C900P.Machine, C900P.Video.Lores, C900P.Cio, C900P.Keyboard, z8001_kit;

{ Programs the controller through its ports, in the way the ROM does. Each
  table entry has the register number in the high byte and the value in the
  low one. }
procedure LoadRomParams(V: TLoresConsole);
var
  I: Integer;
begin
  for I := 0 to 15 do
  begin
    V.Write(0, LORES_REG_PORT, ROM_HD6845_PARAMS[I] shr 8);
    V.Write(0, LORES_DATA_PORT, ROM_HD6845_PARAMS[I] and $FF);
  end;
end;

{ The ports of the card: register select, register data and a strobe port
  of which the emulator only keeps a log. }
procedure TestPortProtocol;
var
  V: TLoresConsole;
  Cols, Rows, Start: LongWord;
begin
  V := TLoresConsole.Create;
  V.Write(0, LORES_STROBE_PORT, $00);
  LoadRomParams(V);
  V.Write(0, LORES_STROBE_PORT, $28);
  Check('strobe 0x00 then 0x28 logged',
    (Length(V.StrobeLog) = 2) and (V.StrobeLog[0] = $00) and
    (V.StrobeLog[1] = $28), '');
  Check('CRTC R1 = 80 columns after table load', V.Crtc.Regs[1] = $50,
    Hex8(V.Crtc.Regs[1]));
  Check('CRTC R6 = 25 rows after table load', V.Crtc.Regs[6] = $19,
    Hex8(V.Crtc.Regs[6]));
  Check('CRTC R9 = 13 (14-line cells)', V.Crtc.Regs[9] = $0D,
    Hex8(V.Crtc.Regs[9]));
  V.ScreenGeometry(Cols, Rows, Start);
  Check('geometry 80x25 from register file',
    (Cols = 80) and (Rows = 25) and (Start = 0), '');
  V.Write(0, LORES_REG_PORT, $0E);
  V.Write(0, LORES_DATA_PORT, $00);
  V.Write(0, LORES_REG_PORT, $0F);
  V.Write(0, LORES_DATA_PORT, $A0);
  Check('cursor R14/R15 read back through ports',
    V.Crtc.CursorAddress = $00A0, IntToHex(V.Crtc.CursorAddress, 4));
  V.Write(0, LORES_REG_PORT, $0F);
  Check('R15 reads back through the data port',
    V.Read(0, LORES_DATA_PORT) = $A0, Hex8(V.Read(0, LORES_DATA_PORT)));
  Check('select-port read returns status (0x00 idle)',
    V.Read(0, LORES_REG_PORT) = $00, Hex8(V.Read(0, LORES_REG_PORT)));
  V.Free;
end;

{ Video memory is ordinary memory for the CPU. The card gives the board its
  buffer, and both must see the same bytes. }
procedure TestVramWindow;
var
  C: TCore;
  B: TBoard;
  V: TLoresConsole;
  Raised: Boolean;
begin
  C := TCore.Create;
  B := TBoard.Create(C, TBus.Create);
  V := TLoresConsole.Create;
  B.Attach(LORES_REG_PORT, LORES_STROBE_PORT, V);
  B.AttachMemory(LORES_VRAM_BASE, LORES_VRAM_BASE + LORES_VRAM_SIZE,
    V.Vram, LORES_VRAM_SIZE);
  Check('VRAM window absent before probe covers',
    not B.Mem.Populated(LORES_VRAM_BASE - 1), '');
  Check('VRAM window populated', B.Mem.Populated(LORES_VRAM_BASE), '');
  Check('VRAM end populated',
    B.Mem.Populated(LORES_VRAM_BASE + LORES_VRAM_SIZE - 1), '');
  Check('past VRAM not populated',
    not B.Mem.Populated(LORES_VRAM_BASE + LORES_VRAM_SIZE), '');
  B.Mem.WriteB(LORES_VRAM_BASE + $101, $43);
  Check('CPU write lands in console VRAM', V.Vram^[$101] = $43,
    Hex8(V.Vram^[$101]));
  B.Mem.WriteB(LORES_VRAM_BASE + $101, $00);
  Check('console VRAM write visible to CPU',
    B.Mem.ReadB(LORES_VRAM_BASE + $101) = $00, '');
  V.Vram^[5] := $5A;
  { A reset clears RAM, but the card's own memory is not on the CPU board. }
  B.Reset;
  Check('reset() does not clear device VRAM', V.Vram^[5] = $5A,
    Hex8(V.Vram^[5]));
  Raised := False;
  try
    B.AttachMemory(LORES_VRAM_BASE, LORES_VRAM_BASE + 8, V.Vram, 16);
  except
    on E: EMachineError do Raised := True;
  end;
  Check('attach_memory rejects size mismatch', Raised, '');
  C.Free;
end;

{ Turns video memory into text. Every cell has two bytes: character and
  attribute. }
procedure TestRenderer;
var
  V: TLoresConsole;
  Base, I: LongWord;
  Lines: string;
  NLines, I2: Integer;
  AllWide: Boolean;
  LineLen: Integer;
begin
  V := TLoresConsole.Create;
  LoadRomParams(V);
  Base := (0 + 1 * 80 + 0) * 2;  { row 1, column 0 }
  V.Vram^[Base] := Ord('H');
  V.Vram^[Base + 1] := $20;
  V.Vram^[Base + 2] := Ord('i');
  V.Vram^[Base + 3] := $20;
  { Fill row 0 with the character code 07. It has no printable form and
    must come out as a blank. }
  for I := 0 to 159 do
    if I mod 2 = 0 then
    begin
      V.Vram^[I] := $07;
      V.Vram^[I + 1] := $20;
    end;
  Lines := V.Text;
  { Count the lines and measure each one. }
  NLines := 1;
  for I2 := 1 to Length(Lines) do
    if Lines[I2] = #10 then
      Inc(NLines);
  Check('renderer returns R6 rows', NLines = 25, IntToStr(NLines));
  AllWide := True;
  LineLen := 0;
  for I2 := 1 to Length(Lines) + 1 do
  begin
    if (I2 > Length(Lines)) or (Lines[I2] = #10) then
    begin
      if LineLen <> 80 then
        AllWide := False;
      LineLen := 0;
    end
    else
      Inc(LineLen);
  end;
  Check('renderer rows are R1 wide', AllWide, '');
  Check('row 0 blank fill renders as spaces',
    Copy(Lines, 1, 80) = StringOfChar(' ', 80), '');
  Check('text renders at the stamped cell',
    Copy(Lines, 82, 3) = 'Hi ', Copy(Lines, 82, 3));
  Check('joined text has the banner line', Pos('Hi', V.TextJoined) > 0, '');
  V.Free;
end;

{ The attribute bits: 80 flash, 40 reverse, 10 underline, 08 half
  brightness. }
procedure TestAttributes;
var
  V, V2: TLoresConsole;
  F: TAttrFlags;
  Base: LongWord;
  C2: TLoresCell;
  Attr: Byte;
begin
  V := TLoresConsole.Create;
  LoadRomParams(V);
  F := V.AttrFlagsOf($20);
  Check('ROM boot attr 0x20 decodes as normal',
    (not F.Flash) and (not F.Reverse) and (not F.Underline) and
    (not F.HalfBright), '');
  F := V.AttrFlagsOf($07);
  Check('Coherent attr 0x07 decodes as normal',
    (not F.Flash) and (not F.Reverse) and (not F.Underline) and
    (not F.HalfBright), '');
  Check('attr 0x80 decodes as flash', V.AttrFlagsOf($80).Flash, '');
  Check('attr 0x40 decodes as reverse', V.AttrFlagsOf($40).Reverse, '');
  Check('attr 0x10 decodes as underline', V.AttrFlagsOf($10).Underline, '');
  Check('attr 0x08 decodes as half-brightness',
    V.AttrFlagsOf($08).HalfBright, '');
  { The ROM writes character, attribute. Coherent writes attribute,
    character. The card finds out which order is in use from the printable
    bytes. }
  Base := (2 * 80 + 0) * 2;
  V.Vram^[Base] := Ord('R');
  V.Vram^[Base + 1] := $40;
  V.Vram^[Base + 2] := Ord('V');
  V.Vram^[Base + 3] := $80;
  C2 := V.RenderCell(2, 0);
  Check('render() applies reverse to the cell',
    (C2.Ch = 'R') and C2.Flags.Reverse and (not C2.Flags.Flash) and
    (not C2.Flags.Underline) and (not C2.Flags.HalfBright), '');
  C2 := V.RenderCell(2, 1);
  Check('render() applies flash to the cell',
    (C2.Ch = 'V') and C2.Flags.Flash and (not C2.Flags.Reverse), '');
  Check('ROM-order stamp auto-detected as rom', V.CellOrder = 'rom',
    V.CellOrder);
  Check('ROM-order cells() returns (char, attr)',
    (V.CellsChar(2, 0, Attr) = Ord('R')) and (Attr = $40), '');
  Check('console_text decodes ROM-order text',
    Copy(V.ConsoleTextLine(2), 1, 3) = 'RV ', V.ConsoleTextLine(2));
  V.Free;
  { The same cells in Coherent's order. }
  V2 := TLoresConsole.Create;
  LoadRomParams(V2);
  Base := (2 * 80 + 0) * 2;
  V2.Vram^[Base] := $07;
  V2.Vram^[Base + 1] := Ord('H');
  V2.Vram^[Base + 2] := $07;
  V2.Vram^[Base + 3] := Ord('i');
  Check('Coherent-order stamp auto-detected as coherent',
    V2.CellOrder = 'coherent', V2.CellOrder);
  Check('Coherent-order cells() returns (char, attr)',
    (V2.CellsChar(2, 0, Attr) = Ord('H')) and (Attr = $07), '');
  Check('console_text decodes Coherent-order text',
    Copy(V2.ConsoleTextLine(2), 1, 3) = 'Hi ', V2.ConsoleTextLine(2));
  C2 := V2.RenderCell(2, 0);
  F := V2.AttrFlagsOf($07);
  Check('Coherent-order render carries the attr',
    (C2.Ch = 'H') and (C2.Flags.Flash = F.Flash) and
    (C2.Flags.Reverse = F.Reverse) and (C2.Flags.Underline = F.Underline) and
    (C2.Flags.HalfBright = F.HalfBright), '');
  V2.Free;
end;

{ Before anyone programs the controller, the screen has no size. }
procedure TestUnprogrammedCrtc;
var
  V: TLoresConsole;
begin
  V := TLoresConsole.Create;
  Check('unprogrammed CRTC renders blank text without crashing', V.Text = '', '');
  Check('unprogrammed CRTC cell order is rom (no printable cells)', V.CellOrder = 'rom', V.CellOrder);
  Check('unprogrammed CRTC console text is blank', V.ConsoleTextJoined = '', '');
  V.Free;
end;

{ Number of lines in a text: line feeds plus one. }
function CountLines(const S: string): Integer;
var
  I: Integer;
begin
  Result := 1;
  for I := 1 to Length(S) do
    if S[I] = #10 then
      Inc(Result);
end;

{ Boots the ROM with the text card and reads its messages from the screen. }
procedure TestLoresGate;
var
  C: TCore;
  B: TBoard;
  V: TLoresConsole;
  Steps: LongWord;
  Text: string;
begin
  if not HaveRoms then
  begin
    Skip('lores boot gate');
    Exit;
  end;
  MakeMachine('lores', C, B, ImageHiRes, '', RomLoPath, RomHiPath, 1024);
  Check('board.video is the console', B.Video <> nil, '');
  V := TLoresConsole(B.Video);
  Text := '';
  for Steps := 1 to 9000000 do
  begin
    B.Step;
    if (Steps mod 100000 = 0) then  { decoding the screen is slow, so do it rarely }
    begin
      Text := V.TextJoined;
      if Pos('Automatic boot in progress', Text) > 0 then
        Break;
    end;
  end;
  Check('boot reaches the automatic-boot line',
    Pos('Automatic boot in progress', Text) > 0,
    'steps=' + IntToStr(Steps) + ' pc=' + IntToHex(C.Pc, 6));
  Check('screen has 25 rows', CountLines(Text) = 25, IntToStr(CountLines(Text)));
  Check('banner renders from video RAM',
    Pos('Commodore C900 diagnostics V1.0 (6/14/85)', Text) > 0, '');
  Check('memory-test line renders', Pos('Memory test: 1024K OK', Text) > 0, '');
  Check('CIO1 register-test line renders OK',
    Pos('CIO1 (U78) register test: OK', Text) > 0, '');
  Check('CIO2 register-test line renders OK',
    Pos('CIO2 (U66) register test: OK', Text) > 0, '');
  Check('ROM programmed CRTC R1/R6',
    (V.Crtc.Regs[1] = $50) and (V.Crtc.Regs[6] = $19), '');
  Check('CRTC cursor advanced past the text',
    V.Crtc.CursorAddress >= 7 * 80, IntToHex(V.Crtc.CursorAddress, 4));
  C.Free;
end;

{ True when some screen row, stripped of surrounding blanks, equals Want. }
function ScreenHasRow(const Screen, Want: string): Boolean;
var
  L: TStringList;
  I: Integer;
begin
  Result := False;
  L := TStringList.Create;
  try
    L.Text := Screen;
    for I := 0 to L.Count - 1 do
      if Trim(L[I]) = Want then
        Exit(True);
  finally
    L.Free;
  end;
end;

{ Boots the Low.Res disk of Coherent up to the login prompt on the screen,
  logs in and types a command. }
procedure TestCoherentLoresGate;
var
  C: TCore;
  B: TBoard;
  V: TLoresConsole;
  Steps: LongWord;
  Cols, Rows, Start: LongWord;
  R, Cc: Integer;
  Attr: Byte;
  Ch: Byte;
  Nonblank, BadAttr: Integer;
  Text: string;
  Kbd: TZ8036CIO;

  { Types a text with the keyboard events of a person: wait until each key
    is taken, pause, and give the command time to finish. }
  procedure TypeText(const S: string);
  var
    Ev: TKeyEvents;
    EI: Integer;
    J: LongWord;
  begin
    Ev := TextEvents(S);
    for EI := 0 to High(Ev) do
    begin
      SendEvent(Kbd, Ev[EI]);
      for J := 1 to 600000 do
      begin
        B.Step;
        if not Kbd.KeyPending then
          Break;
      end;
      for J := 1 to 100000 do
        B.Step;
    end;
    for J := 1 to 4000000 do
      B.Step;
  end;

begin
  if not (HaveRoms and FileExists(ImageLoRes)) then
  begin
    Skip('Coherent lo-res boot gate');
    Exit;
  end;
  MakeMachine('lores', C, B, ImageLoRes, ImageLoRes, RomLoPath, RomHiPath,
    1024);
  V := TLoresConsole(B.Video);
  for Steps := 1 to 9600000 do
  begin
    B.Step;
    if (Steps mod 50000 = 0) then
    begin
          if Pos('login:', V.ConsoleTextJoined) > 0 then
        Break;
    end;
  end;
  Check('Low.Res boots on the lores config to the idle park',
    C.Pc = $300FC2, 'steps=' + IntToStr(Steps) + ' pc=' + IntToHex(C.Pc, 6));
  Text := V.ConsoleTextJoined;
  Check('Coherent screen decodes under auto-detected order',
    Pos('Coherent login:', Text) > 0, Copy(Text, Length(Text) - 119, 120));
  Check('byte order auto-detected as coherent', V.CellOrder = 'coherent',
    V.CellOrder);
  Check('cursor sits just past the login prompt',
    V.Crtc.CursorAddress = $60, IntToHex(V.Crtc.CursorAddress, 4));
  { Look at every cell that is not empty: the kernel always writes
    attribute 07. }
  V.ScreenGeometry(Cols, Rows, Start);
  Nonblank := 0;
  BadAttr := 0;
  for R := 0 to Rows - 1 do
    for Cc := 0 to Cols - 1 do
    begin
      Ch := V.CellsChar(R, Cc, Attr);
      if (Ch <> $20) and (Ch <> $07) then
      begin
        Inc(Nonblank);
        if Attr <> $07 then
          Inc(BadAttr);
      end;
    end;
  Check('every Coherent-written cell carries attr 0x07',
    (Nonblank > 0) and (BadAttr = 0), IntToStr(BadAttr));

  { Shift, key release and Backspace on the lo-res console: log in as
    root on the video getty, then type a shifted, piped line [C: kernel
    ktab + Port A ISR, Python oracle docs/07 s15.7] }
  Kbd := TZ8036CIO(B.Keyboard);
  TypeText('root'#13);
  TypeText('echo Ab'#8'Cd | cat'#13);
  Text := V.ConsoleText;
  Check('lo-res console: ''# echo ACd | cat'' typed (capitals, Shift release, Backspace, |)',
    ScreenHasRow(Text, '# echo ACd | cat'), Text);
  Check('lo-res console: pipe output ''ACd'' on its own row',
    ScreenHasRow(Text, 'ACd'), '');
  C.Free;
end;

function RunVideoLores: Integer;
begin
  ResetCounts;
  TestPortProtocol; 
  TestVramWindow; 
  TestRenderer; 
  TestAttributes; 
  TestUnprogrammedCrtc;
  TestLoresGate; 
  TestCoherentLoresGate; 
  Result := Summary('video-lores');
end;

end.
