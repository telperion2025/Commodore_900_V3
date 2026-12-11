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
  HIRES_VRAM_BASE = $3E0000;
  HIRES_VRAM_SIZE = $19000;
  SCANLINE = $80;
  ROW_BASE = $1200;
  ROW_PITCH = $1000;
  ROW_SCANLINES = 22;
  HCOLS = 64;
  CHARGEN = $45FE;
  GLYPH_BYTES = 66;
  TPL_FIRST = 9;
  TPL_ROWS = 22;

  KCOLS = 85;
  KROWS = 32;
  KCELL_W = 12;
  KCELL_H = 25;
  KGLYPH_ROWS = 20;
  KGLYPH_TOP = 5;
  KFONT_ENTRY = 50;
  KFONT_CODES = 128;
  KFONT_MIN_CODE = $20;

type
  TGlyphWords = array[0..TPL_ROWS - 1] of Word;
  TKernRows = array[0..KGLYPH_ROWS - 1] of LongWord;

  TRevEntry = record
    Code: Byte;
    Words: TGlyphWords;
  end;

  TKernRevEntry = record
    Code: Byte;
    Rows: TKernRows;
  end;

  THiResConsole = class(TObject)
  public
    Vram: PByteArray;
    Templates: array[$20..$7E] of TGlyphWords;
    TemplateValid: array[$20..$7E] of Boolean;
    Rev: array of TRevEntry;
    KernelTemplates: array[$20..$7F] of TKernRows;
    KernelValid: array[$20..$7F] of Boolean;
    KRev: array of TKernRevEntry;
    KernelFontBase: LongWord;
    ChargenBase: LongWord;   { image offset of the glyph records found }
    constructor Create;
    destructor Destroy; override;
    procedure LoadChargen(const Rom: array of Byte);
    function LoadKernelFont(Mem: PByteArray; Hint: LongWord): LongWord;
    procedure ScreenGeometry(out Cols, Rows: LongWord);
    procedure CellWords(Row, Col: LongWord; out W: TGlyphWords);
    procedure Stamp(Row, Col: LongWord; Code: Byte);
    function Text: string;
    function TextJoined: string;
    procedure KernelCellRows(Row, Col: LongWord; out R: TKernRows);
    function KernelText: string;
    function KernelTextJoined: string;
  private
    function KernelFontValid(Mem: PByteArray; Base: LongWord): Boolean;
    function KernelFontScan(Mem: PByteArray; Hint: LongWord): LongWord;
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
  E := Base + $20 * KFONT_ENTRY;
  for R := 0 to KFONT_ENTRY - 1 do
    if Mem^[E + R] <> 0 then
      Exit(False);
  E := Base + 108 * KFONT_ENTRY;
  AnyL := False;
  for R := 0 to KFONT_ENTRY - 1 do
    if Mem^[E + R] <> 0 then
      AnyL := True;
  if not AnyL then
    Exit(False);
  for Code := 46 to KFONT_CODES - 1 do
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
      KernelTemplates[Code][R] :=
        ((LongWord(Mem^[E + 2 * R]) shl 8) or Mem^[E + 2 * R + 1]) shr 4;
    KernelValid[Code] := True;
    SetLength(KRev, Length(KRev) + 1);
    KRev[High(KRev)].Code := Code;
    KRev[High(KRev)].Rows := KernelTemplates[Code];
  end;
end;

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
            W[S] := (not W[S]) and $FF;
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

function THiResConsole.TextJoined: string;
begin
  Result := Text;
end;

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
        if Rows[RI] <> $FFF then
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
