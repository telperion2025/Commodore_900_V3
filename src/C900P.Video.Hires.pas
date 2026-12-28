{$mode objfpc}{$H+}{$B+}
unit C900P.Video.Hires;

{ Hi-resolution bitmap card, Tier 1 (spec 01 section 6.4; ports
  c900/video/hires.py). 1024x800 1bpp bitmap at physical 0x3E0000
  (0x19000 bytes); boot-ROM glyph templates (66-byte records, word 4 =
  (code<<8)|0x0010, pixel words 9..30; at image 0x45FE in the Commodore
  EPROMs, found by a structural scan of the 95 record tags in any other
  boot image, e.g. the clean-room synthetic ROM's own font) with a strict
  template-match text renderer (64 cols x 24 rows, rows at 0x1200 +
  n*0x1000, 128-byte scanlines); kernel font signature scan + 85x32
  kernel renderer with inverted polarity.
}

interface

uses
  Classes, C900P.Cpu.K;

const
  { The bitmap: 800 lines of 128 bytes, the leftmost pixel in the top bit. }
  HIRES_VRAM_BASE = $3E0000;
  HIRES_VRAM_SIZE = $19000;
  SCANLINE = $80;  { bytes per scan line }
  { Layout of the boot ROM's text screen. Each character is 16 pixels wide,
    and rows are 32 scan lines apart. }
  ROW_BASE = $1200;  { offset of row 0 }
  ROW_PITCH = $1000;  { bytes from one row to the next }
  ROW_SCANLINES = 22;  { scan lines of a character }
  HCOLS = 64;  { characters in a row }
  CHARGEN = $45FE;  { where Commodore's ROM keeps its glyphs }
  GLYPH_BYTES = 66;  { size of one glyph record }
  TPL_FIRST = 9;  { first word of the record that holds pixels }
  TPL_ROWS = 22;  { number of such words }

  { Layout of the Coherent kernel's text screen, which packs in smaller
    characters. }
  KCOLS = 85;  { characters in a row }
  KROWS = 32;  { rows }
  KCELL_W = 12;  { cell size in pixels }
  KCELL_H = 25;
  KGLYPH_ROWS = 20;  { scan lines that the font covers }
  KGLYPH_TOP = 5;  { blank scan lines above the glyph in its cell }
  KFONT_ENTRY = 50;  { bytes per font entry: 25 lines of 2 bytes }
  KFONT_CODES = 128;  { characters in the font }
  KFONT_MIN_CODE = $20;  { first one worth matching }

type
  { A character's pixels, one word for each scan line, for the ROM and the
    kernel font. }
  TGlyphWords = array[0..TPL_ROWS - 1] of Word;
  TKernRows = array[0..KGLYPH_ROWS - 1] of LongWord;

  { One entry of the tables that turn pixels back into a character code. }
  TRevEntry = record
    Code: Byte;
    Words: TGlyphWords;
  end;

  TKernRevEntry = record
    Code: Byte;
    Rows: TKernRows;
  end;

  { The card itself is only the bitmap. Everything else here is for reading
    text back off it, so that the console can be shown in a terminal and
    checked by the tests. }
  THiResConsole = class(TObject)
  public
    Vram: PByteArray;  { the bitmap, mapped into the machine's memory }
    Templates: array[$20..$7E] of TGlyphWords;  { the boot ROM's glyphs }
    TemplateValid: array[$20..$7E] of Boolean;
    Rev: array of TRevEntry;  { the same, for searching }
    KernelTemplates: array[$20..$7F] of TKernRows;  { the kernel's glyphs }
    KernelValid: array[$20..$7F] of Boolean;
    KRev: array of TKernRevEntry;  { the same, for searching }
    KernelFontBase: LongWord;  { where the kernel font was found, or $FFFFFFFF }
    ChargenBase: LongWord;   { image offset of the glyph records found }
    constructor Create;
    destructor Destroy; override;
    { Take the ROM's glyphs from a boot image. Raises EMachineError if
      there are none. }
    procedure LoadChargen(const Rom: array of Byte);
    { Find the kernel's font in memory and load it. Hint is tried first.
      Returns its address, or $FFFFFFFF if it is not there, for example
      because the kernel has not been loaded yet. }
    function LoadKernelFont(Mem: PByteArray; Hint: LongWord): LongWord;
    { Size of the ROM's text screen, in characters. }
    procedure ScreenGeometry(out Cols, Rows: LongWord);
    { The pixels of one character cell of the ROM's screen. }
    procedure CellWords(Row, Col: LongWord; out W: TGlyphWords);
    { Draw a character in the ROM's font. For the tests. }
    procedure Stamp(Row, Col: LongWord; Code: Byte);
    { The ROM's screen as text, lines separated by line feeds. }
    function Text: string;
    function TextJoined: string;
    { The same three things for the kernel's screen. }
    procedure KernelCellRows(Row, Col: LongWord; out R: TKernRows);
    function KernelText: string;
    function KernelTextJoined: string;
  private
    { Whether a kernel font could be at Base. }
    function KernelFontValid(Mem: PByteArray; Base: LongWord): Boolean;
    { Search the whole of memory for one. }
    function KernelFontScan(Mem: PByteArray; Hint: LongWord): LongWord;
    { The character whose glyph is exactly these pixels, or -1. }
    function RevCode(const W: TGlyphWords): Integer;
    function KRevCode(const R: TKernRows): Integer;
  end;

implementation

uses
  SysUtils;

constructor THiResConsole.Create;
var
  C: Integer;
begin
  inherited Create;
  GetMem(Vram, HIRES_VRAM_SIZE);
  FillChar(Vram^, HIRES_VRAM_SIZE, 0);
  for C := $20 to $7E do
    TemplateValid[C] := False;
  SetLength(Rev, 0);
  for C := $20 to $7F do
    KernelValid[C] := False;
  SetLength(KRev, 0);
  KernelFontBase := $FFFFFFFF;
  ChargenBase := $FFFFFFFF;
end;

destructor THiResConsole.Destroy;
begin
  FreeMem(Vram, HIRES_VRAM_SIZE);
  inherited Destroy;
end;

{ True if a set of glyph records starts at Base. Each record carries its
  character code and a fixed tag, and all 95 printable characters must have
  them. }
function ChargenAt(const Rom: array of Byte; Base: LongWord): Boolean;
var
  Code: Integer;
  B: LongWord;
begin
  Result := False;
  if Base + LongWord(GLYPH_BYTES) * $7F > LongWord(Length(Rom)) then
    Exit;
  for Code := $20 to $7E do
  begin
    B := Base + LongWord(Code) * GLYPH_BYTES;
    if (Rom[B + 8] <> Code) or (Rom[B + 9] <> $10) then
      Exit;
  end;
  Result := True;
end;

{ Try the known place first, then every offset in the image. -1 if there
  are no glyphs. }
function FindChargen(const Rom: array of Byte): LongInt;
var
  B: LongWord;
begin
  if ChargenAt(Rom, CHARGEN) then
    Exit(CHARGEN);
  B := 0;
  while B + LongWord(GLYPH_BYTES) * $7F <= LongWord(Length(Rom)) do
  begin
    if ChargenAt(Rom, B) then
      Exit(B);
    Inc(B);
  end;
  Result := -1;
end;

procedure THiResConsole.LoadChargen(const Rom: array of Byte);
var
  Code, I: Integer;
  Base: LongWord;
  Found: LongInt;
begin
  if Length(Rom) < GLYPH_BYTES * $7F then
    raise EMachineError.Create('boot image too small for the chargen');
  Found := FindChargen(Rom);
  if Found < 0 then
    raise EMachineError.Create(
      'boot image has no chargen (no 95 records tagged (code<<8)|0x10)');
  ChargenBase := Found;
  SetLength(Rev, 0);
  for Code := $20 to $7E do
  begin
    Base := LongWord(Found) + LongWord(Code) * GLYPH_BYTES;
    for I := 0 to TPL_ROWS - 1 do
      Templates[Code][I] := (Word(Rom[Base + 2 * (TPL_FIRST + I)]) shl 8) or
                            Rom[Base + 2 * (TPL_FIRST + I) + 1];
    TemplateValid[Code] := True;
    SetLength(Rev, Length(Rev) + 1);
    Rev[High(Rev)].Code := Code;
    Rev[High(Rev)].Words := Templates[Code];
  end;
end;

{ The kernel font has no marker, so it is recognised by its shape: the
  space is blank, the letter l is not, and the characters from the full
  stop on leave the last 5 of their 25 lines empty. }
function THiResConsole.KernelFontValid(Mem: C900P.Cpu.K.PByteArray;
  Base: LongWord): Boolean;
var
  Code, R: Integer;
  E: LongWord;
  AnyL, AnyTail: Boolean;
begin
  if (Base >= MEM_SIZE) or
     (Base + KFONT_CODES * KFONT_ENTRY > MEM_SIZE) then
    Exit(False);
  E := Base + $20 * KFONT_ENTRY;  { the space }
  for R := 0 to KFONT_ENTRY - 1 do
    if Mem^[E + R] <> 0 then
      Exit(False);
  E := Base + 108 * KFONT_ENTRY;  { the letter l }
  AnyL := False;
  for R := 0 to KFONT_ENTRY - 1 do
    if Mem^[E + R] <> 0 then
      AnyL := True;
  if not AnyL then
    Exit(False);
  for Code := 46 to KFONT_CODES - 1 do  { the full stop, code 46, onwards }
  begin
    E := Base + Code * KFONT_ENTRY + 2 * KGLYPH_ROWS;
    AnyTail := False;
    for R := 0 to 2 * (KCELL_H - KGLYPH_ROWS) - 1 do
      if Mem^[E + R] <> 0 then
        AnyTail := True;
    if AnyTail then
      Exit(False);
  end;
  Result := True;
end;

{ A font contains a whole blank entry, the space, so every run of 50 zero
  bytes is a candidate. Work back from it to where character 0 would be and
  test that. }
function THiResConsole.KernelFontScan(Mem: C900P.Cpu.K.PByteArray;
  Hint: LongWord): LongWord;
var
  Pos, Run: LongWord;
  Base: Int64;
begin
  if KernelFontValid(Mem, Hint) then
    Exit(Hint);
  Pos := 0;
  Run := 0;
  while Pos < MEM_SIZE do
  begin
    if Mem^[Pos] = 0 then
    begin
      Inc(Run);
      if Run >= KFONT_ENTRY then
      begin
        Base := Int64(Pos) - KFONT_ENTRY + 1 - $20 * KFONT_ENTRY;
        if (Base >= 0) and KernelFontValid(Mem, Base) then
          Exit(Base);
      end;
    end
    else
      Run := 0;
    Inc(Pos);
  end;
  Result := $FFFFFFFF;
end;

function THiResConsole.LoadKernelFont(Mem: C900P.Cpu.K.PByteArray;
  Hint: LongWord): LongWord;
var
  Code, R: Integer;
  Base, E: LongWord;
begin
  Result := KernelFontScan(Mem, Hint);
  if Result = $FFFFFFFF then
    Exit;
  KernelFontBase := Result;
  SetLength(KRev, 0);
  for Code := KFONT_MIN_CODE to KFONT_CODES - 1 do
  begin
    E := Result + Code * KFONT_ENTRY;
    for R := 0 to KGLYPH_ROWS - 1 do
      { Only 12 of the 16 bits in each line are part of the glyph. }
      KernelTemplates[Code][R] :=
        ((LongWord(Mem^[E + 2 * R]) shl 8) or Mem^[E + 2 * R + 1]) shr 4;
    KernelValid[Code] := True;
    SetLength(KRev, Length(KRev) + 1);
    KRev[High(KRev)].Code := Code;
    KRev[High(KRev)].Rows := KernelTemplates[Code];
  end;
end;

{ As many rows as fit into the bitmap. }
procedure THiResConsole.ScreenGeometry(out Cols, Rows: LongWord);
begin
  Cols := HCOLS;
  Rows := 0;
  while (ROW_BASE + Rows * ROW_PITCH + ROW_SCANLINES * SCANLINE
         <= HIRES_VRAM_SIZE) do
    Inc(Rows);
end;

procedure THiResConsole.CellWords(Row, Col: LongWord; out W: TGlyphWords);
var
  Base, S: LongWord;
begin
  Base := ROW_BASE + Row * ROW_PITCH + Col * 2;
  for S := 0 to ROW_SCANLINES - 1 do
    W[S] := (Word(Vram^[Base + S * SCANLINE]) shl 8) or
            Vram^[Base + S * SCANLINE + 1];
end;

procedure THiResConsole.Stamp(Row, Col: LongWord; Code: Byte);
var
  Base, S: LongWord;
begin
  Base := ROW_BASE + Row * ROW_PITCH + Col * 2;
  for S := 0 to ROW_SCANLINES - 1 do
  begin
    Vram^[Base + S * SCANLINE] := Templates[Code][S] shr 8;
    Vram^[Base + S * SCANLINE + 1] := Templates[Code][S] and $FF;
  end;
end;

{ Compare against each glyph in turn. The first match, and so the lowest
  code, wins. }
function THiResConsole.RevCode(const W: TGlyphWords): Integer;
var
  I, J: Integer;
  Match: Boolean;
begin
  for I := 0 to High(Rev) do
  begin
    Match := True;
    for J := 0 to TPL_ROWS - 1 do
      if Rev[I].Words[J] <> W[J] then
      begin
        Match := False;
        Break;
      end;
    if Match then
      Exit(Rev[I].Code);
  end;
  Result := -1;
end;

{ Decode the screen cell by cell. A blank cell is a space, and one that
  matches no glyph becomes a question mark. }
function THiResConsole.Text: string;
var
  Cols, Rows, S: LongWord;
  R, C: Integer;
  W: TGlyphWords;
  Any: Boolean;
  Code: Integer;
  Line: string;
begin
  ScreenGeometry(Cols, Rows);
  Result := '';
  for R := 0 to Rows - 1 do
  begin
    if R > 0 then
      Result := Result + #10;
    Line := '';
    for C := 0 to Cols - 1 do
    begin
      CellWords(R, C, W);
      Any := False;
      for S := 0 to TPL_ROWS - 1 do
        if W[S] <> 0 then
          Any := True;
      if not Any then
        Line := Line + ' '
      else
      begin
        Code := RevCode(W);
        if Code < 0 then
        begin
          { inverse-video cell: retry with the glyph rows re-inverted }
          for S := 0 to TPL_ROWS - 1 do
            W[S] := (not W[S]) and $FFFF;  { a row of a cell is 16 pixels }
          Code := RevCode(W);
        end;
        if Code >= 0 then
          Line := Line + Chr(Code)
        else
          Line := Line + '?';
      end;
    end;
    Result := Result + Line;
  end;
end;

{ The names Text and TextJoined both exist to match the reference; here
  they are the same. }
function THiResConsole.TextJoined: string;
begin
  Result := Text;
end;

{ Collect one cell's pixels, a bit at a time because 12-pixel cells do not
  start on byte boundaries. The kernel draws dark on light, so the bits are
  inverted to match the font. }
procedure THiResConsole.KernelCellRows(Row, Col: LongWord;
  out R: TKernRows);
var
  I, RI: LongWord;
  Px0, Sl, P, Bit, V: LongWord;
begin
  for RI := 0 to KGLYPH_ROWS - 1 do
  begin
    V := 0;
    Px0 := Col * KCELL_W;
    Sl := (Row * KCELL_H + KGLYPH_TOP + RI) * SCANLINE;
    for I := 0 to KCELL_W - 1 do
    begin
      P := Px0 + I;
      Bit := (Vram^[Sl + P div 8] shr (7 - P mod 8)) and 1;
      V := (V shl 1) or (1 - Bit);
    end;
    R[RI] := V;
  end;
end;

function THiResConsole.KRevCode(const R: TKernRows): Integer;
var
  I, J: Integer;
  Match: Boolean;
begin
  for I := 0 to High(KRev) do
  begin
    Match := True;
    for J := 0 to KGLYPH_ROWS - 1 do
      if KRev[I].Rows[J] <> R[J] then
      begin
        Match := False;
        Break;
      end;
    if Match then
      Exit(KRev[I].Code);
  end;
  Result := -1;
end;

{ As Text, for the kernel's screen. The cursor shows up as a question mark. }
function THiResConsole.KernelText: string;
var
  R, C, RI: LongWord;
  Rows: TKernRows;
  AllBlank: Boolean;
  Code: Integer;
  Line: string;
begin
  Result := '';
  for R := 0 to KROWS - 1 do
  begin
    if R > 0 then
      Result := Result + #10;
    Line := '';
    for C := 0 to KCOLS - 1 do
    begin
      KernelCellRows(R, C, Rows);
      AllBlank := True;
      for RI := 0 to KGLYPH_ROWS - 1 do
        if Rows[RI] <> $FFF then  { after the inversion, an empty cell is all ones }
          AllBlank := False;
      if AllBlank then
        Line := Line + ' '
      else
      begin
        Code := KRevCode(Rows);
        if Code < 0 then
        begin
          { inverse-video cell (highlighted prompt): retry with the rows
            re-inverted so highlighted text decodes instead of '?' }
          for RI := 0 to KGLYPH_ROWS - 1 do
            Rows[RI] := (not Rows[RI]) and ((LongWord(1) shl KCELL_W) - 1);
          Code := KRevCode(Rows);
        end;
        if Code >= 0 then
          Line := Line + Chr(Code)
        else
          Line := Line + '?';
      end;
    end;
    Result := Result + Line;
  end;
end;

function THiResConsole.KernelTextJoined: string;
begin
  Result := KernelText;
end;

end.
