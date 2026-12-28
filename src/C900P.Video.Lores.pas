{$mode objfpc}{$H+}{$B+}
unit C900P.Video.Lores;

{ Low-resolution console card, Tier 1 (spec 01 section 6.4; ports
  c900/video/lores.py). CRTC ports 0x0410 select / 0x0412 data /
  0x0418 strobe wired into the 6545-1 model; 16 KB character VRAM at
  physical 0x370000; text renderer with geometry from the CRTC
  register file and per-screen cell byte-order auto-detection
  (ROM order vs the Coherent kernel's byte-swapped order).
}

interface

uses
  Classes, C900P.Cpu.K, C900P.Bus, C900P.Crtc;

const
  { The card's I/O ports and text memory. }
  LORES_REG_PORT    = $0410;
  LORES_DATA_PORT   = $0412;
  LORES_STROBE_PORT = $0418;
  LORES_VRAM_BASE   = $370000;
  LORES_VRAM_SIZE   = $4000;

type
  { The attributes of one character cell. }
  TAttrFlags = record
    Flash, Reverse, Underline, HalfBright: Boolean;
  end;

  { A character with its attributes. }
  TLoresCell = record
    Ch: Char;
    Flags: TAttrFlags;
  end;

  { The card is an 80 x 25 text display: a 6545 CRT controller and 16 KB of
    text memory, two bytes to a character. Nothing is drawn here; the
    methods below give the screen as text.

    The boot ROM and the Coherent kernel store the two bytes of a cell in
    opposite orders. The methods with Console or Cells in their name work
    out which order is in use. The others assume the ROM's. }
  TLoresConsole = class(TBusDevice)
  public
    Crtc: TCrtc6545;  { the CRT controller }
    Vram: PByteArray;  { text memory, mapped into the machine's memory }
    Strobe: Byte;  { last value written to the strobe port }
    StrobeLog: array of Byte;  { all of them, for the tests }
    constructor Create;
    destructor Destroy; override;
    { TBusDevice: the CRTC port block 0x0410-0x0418 }
    function RangeLo: LongWord; override;
    function RangeHi: LongWord; override;
    function Read(Mode, Addr: LongWord): Byte; override;
    procedure Write(Mode, Addr: LongWord; Value: Byte); override;
    { rendering }
    { Columns, rows and the first cell shown, all from the CRT controller's
      registers. }
    procedure ScreenGeometry(out Cols, Rows: LongWord; out StartCell: LongWord);
    { Attributes and character of one cell, in the ROM's byte order. }
    function Cell(Row, Col: LongWord): TAttrFlags;
    function CellChar(Row, Col: LongWord): Byte;
    { One row or the whole screen as text, in the ROM's byte order. }
    function TextLine(Row: LongWord): string;
    function Text: string;
    function TextJoined: string;
    { 'rom' or 'coherent', whichever fits the present contents. }
    function CellOrder: string;
    { The character and attribute of one cell, in the detected order. }
    function CellsChar(Row, Col: LongWord; out Attr: Byte): Byte;
    { One row or the whole screen as text, in the detected order. }
    function ConsoleTextLine(Row: LongWord): string;
    function ConsoleText: string;
    function ConsoleTextJoined: string;
    { Split an attribute byte into its flags. }
    function AttrFlagsOf(Attr: Byte): TAttrFlags;
    function RenderCell(Row, Col: LongWord): TLoresCell;
  end;

implementation

uses
  SysUtils;

constructor TLoresConsole.Create;
begin
  inherited Create;
  Crtc := TCrtc6545.Create(LORES_REG_PORT, LORES_DATA_PORT,
    LORES_STROBE_PORT);
  GetMem(Vram, LORES_VRAM_SIZE);
  FillChar(Vram^, LORES_VRAM_SIZE, 0);
  Strobe := 0;
  SetLength(StrobeLog, 0);
end;

destructor TLoresConsole.Destroy;
begin
  FreeMem(Vram, LORES_VRAM_SIZE);
  Crtc.Free;
  inherited Destroy;
end;

function TLoresConsole.RangeLo: LongWord;
begin
  Result := LORES_REG_PORT;
end;

function TLoresConsole.RangeHi: LongWord;
begin
  Result := LORES_STROBE_PORT;
end;

{ The register ports go to the CRT controller. }
function TLoresConsole.Read(Mode, Addr: LongWord): Byte;
begin
  if Addr = LORES_REG_PORT then
    Result := Crtc.ReadStatus
  else if Addr = LORES_DATA_PORT then
    Result := Crtc.ReadData
  else
    Result := $00;
end;

procedure TLoresConsole.Write(Mode, Addr: LongWord; Value: Byte);
begin
  Value := Value and $FF;
  if Addr = LORES_REG_PORT then
    Crtc.SelectRegister(Value)
  else if Addr = LORES_DATA_PORT then
    Crtc.WriteData(Value)
  { The strobe is only recorded. It is not passed on to the CRT controller. }
  else if Addr = LORES_STROBE_PORT then
  begin
    Strobe := Value;
    SetLength(StrobeLog, Length(StrobeLog) + 1);
    StrobeLog[High(StrobeLog)] := Value;
  end;
end;

procedure TLoresConsole.ScreenGeometry(out Cols, Rows: LongWord;
  out StartCell: LongWord);
begin
  Cols := Crtc.Regs[1];
  Rows := Crtc.Regs[6];
  StartCell := Crtc.StartAddress;
end;

function TLoresConsole.CellChar(Row, Col: LongWord): Byte;
var
  Cols, Rows, Start: LongWord;
begin
  ScreenGeometry(Cols, Rows, Start);
  Result := Vram^[(Start + Row * Cols + Col) * 2];
end;

function TLoresConsole.Cell(Row, Col: LongWord): TAttrFlags;
var
  Cols, Rows, Start: LongWord;
begin
  ScreenGeometry(Cols, Rows, Start);
  Result := AttrFlagsOf(Vram^[(Start + Row * Cols + Col) * 2 + 1]);
end;

function TLoresConsole.CellsChar(Row, Col: LongWord; out Attr: Byte): Byte;
var
  Cols, Rows, Start: LongWord;
  Idx: LongWord;
begin
  ScreenGeometry(Cols, Rows, Start);
  Idx := (Start + Row * Cols + Col) * 2;
  if CellOrder = 'coherent' then
  begin
    Result := Vram^[Idx + 1];
    Attr := Vram^[Idx];
  end
  else
  begin
    Result := Vram^[Idx];
    Attr := Vram^[Idx + 1];
  end;
end;

function TLoresConsole.TextLine(Row: LongWord): string;
var
  Cols, Rows, Start, Idx: LongWord;
  C: Integer;
  Ch: Byte;
begin
  ScreenGeometry(Cols, Rows, Start);
  SetLength(Result, Cols);
  for C := 0 to Cols - 1 do
  begin
    Idx := (Start + Row * Cols + C) * 2;
    Ch := Vram^[Idx];
    { Anything unprintable is shown as a space. }
    if (Ch >= $20) and (Ch < $7F) then
      Result[C + 1] := Chr(Ch)
    else
      Result[C + 1] := ' ';
  end;
end;

function TLoresConsole.Text: string;
var
  Cols, Rows, Start: LongWord;
  R: Integer;
begin
  ScreenGeometry(Cols, Rows, Start);
  Result := '';
  for R := 0 to Rows - 1 do
  begin
    if R > 0 then
      Result := Result + #10;
    Result := Result + TextLine(R);
  end;
end;

function TLoresConsole.TextJoined: string;
begin
  Result := Text;
end;

{ Guess the byte order. The character bytes are nearly all printable and
  the attribute bytes are not, so count the printable bytes in each half of
  the cells and take the half with more. }
function TLoresConsole.CellOrder: string;
var
  Cols, Rows, Start, Idx, EvenCnt, OddCnt: LongWord;
  R, C: Integer;
begin
  ScreenGeometry(Cols, Rows, Start);
  EvenCnt := 0;
  OddCnt := 0;
  for R := 0 to Rows - 1 do
    for C := 0 to Cols - 1 do
    begin
      Idx := (Start + R * Cols + C) * 2;
      if (Vram^[Idx] >= $20) and (Vram^[Idx] < $7F) then
        Inc(EvenCnt);
      if (Vram^[Idx + 1] >= $20) and (Vram^[Idx + 1] < $7F) then
        Inc(OddCnt);
    end;
  if OddCnt > EvenCnt then
    Result := 'coherent'
  else
    Result := 'rom';
end;

function TLoresConsole.ConsoleTextLine(Row: LongWord): string;
var
  Cols, Rows, Start: LongWord;
  C: Integer;
  Ch, Attr: Byte;
begin
  ScreenGeometry(Cols, Rows, Start);
  SetLength(Result, Cols);
  for C := 0 to Cols - 1 do
  begin
    Ch := CellsChar(Row, C, Attr);
    if (Ch >= $20) and (Ch < $7F) then
      Result[C + 1] := Chr(Ch)
    else
      Result[C + 1] := ' ';
  end;
end;

function TLoresConsole.ConsoleText: string;
var
  Cols, Rows, Start: LongWord;
  R: Integer;
begin
  ScreenGeometry(Cols, Rows, Start);
  Result := '';
  for R := 0 to Rows - 1 do
  begin
    if R > 0 then
      Result := Result + #10;
    Result := Result + ConsoleTextLine(R);
  end;
end;

function TLoresConsole.ConsoleTextJoined: string;
begin
  Result := ConsoleText;
end;

function TLoresConsole.AttrFlagsOf(Attr: Byte): TAttrFlags;
begin
  Result.Flash := (Attr and $80) <> 0;
  Result.Reverse := (Attr and $40) <> 0;
  Result.Underline := (Attr and $10) <> 0;
  Result.HalfBright := (Attr and $08) <> 0;
end;

function TLoresConsole.RenderCell(Row, Col: LongWord): TLoresCell;
var
  Ch, Attr: Byte;
begin
  Ch := CellsChar(Row, Col, Attr);
  if (Ch >= $20) and (Ch < $7F) then
    Result.Ch := Chr(Ch)
  else
    Result.Ch := ' ';
  Result.Flags := AttrFlagsOf(Attr);
end;

end.
